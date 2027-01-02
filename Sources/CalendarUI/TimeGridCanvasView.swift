import AppKit
import CalendarCore

/// 60/120Hz battery-friendly AppKit canvas for the `1–9` Day Time Grid (`VISUAL_SPEC.md` §7.1 & §8).
/// Uses `TaktTheme` + `TaktMetrics` + `TaktTypography`, supports hybrid 2-event stagger overlaps,
/// Google special event types (`focusTime`, `outOfOffice`), continuous 1:1 horizontal pan offsets,
/// drag-to-create/move/resize, DST-safe day durations, current-time indicator, and native `NSMenu` context menus.
@MainActor
public final class TimeGridCanvasView: NSView {
    private enum InteractionState {
        case idle
        case creating(anchorDay: Int, anchorMinute: Int, currentDay: Int, currentMinute: Int)
        case moving(
            event: TaktGridEventItem,
            originDay: Int,
            originStartMinute: Int,
            originEndMinute: Int,
            originalSliceStartDate: Date,
            grabOffsetMinutes: Int,
            sliceDurationMinutes: Int,
            isMultiDay: Bool,
            currentDay: Int,
            currentStartMinute: Int,
            isDuplicate: Bool
        )
        case resizingTop(
            event: TaktGridEventItem,
            dayIndex: Int,
            originalStartMinute: Int,
            originalEndMinute: Int,
            fixedEndDate: Date,
            currentStartMinute: Int
        )
        case resizingBottom(
            event: TaktGridEventItem,
            dayIndex: Int,
            originalStartMinute: Int,
            originalEndMinute: Int,
            fixedStartDate: Date,
            currentEndMinute: Int
        )
        case selectingAvailability(dayIndex: Int, anchorMinute: Int, currentMinute: Int)
    }

    private struct LayoutKey: Equatable {
        let days: [Date]
        let taktEvents: [TaktGridEventItem]
        let hourHeight: CGFloat
        let primaryTimeZone: TimeZone
        let bufferDayCount: Int
        let width: CGFloat
        let rightGutterFraction: CGFloat
    }

    public var theme: TaktTheme = .taktDark {
        didSet {
            guard oldValue != theme else { return }
            layer?.backgroundColor = theme.bgCanvas.cgColor
            updateCurrentTimeLayer()
            needsDisplay = true
        }
    }
    public var days: [Date] = [] {
        didSet {
            guard oldValue != days else { return }
            updateCanvasDuration()
            if !isBatchUpdating {
                recomputeLayout()
            }
        }
    }
    public var bufferDayCount: Int = 2 {
        didSet {
            if bufferDayCount < 0 {
                bufferDayCount = 0
                return
            }
            guard oldValue != bufferDayCount else { return }
            if !isBatchUpdating {
                recomputeLayout()
            }
        }
    }
    public var panOffsetX: CGFloat = 0 {
        didSet {
            if !panOffsetX.isFinite {
                panOffsetX = 0
                return
            }
            if abs(oldValue - panOffsetX) > 0.01 {
                updateCurrentTimeLayer()
                scheduleOverlaySyncIfNeeded()
                needsDisplay = true
            }
        }
    }
    public var taktEvents: [TaktGridEventItem] = [] {
        didSet {
            guard oldValue != taktEvents else { return }
            if !isBatchUpdating {
                recomputeLayout()
            }
        }
    }
    /// Legacy compatibility setter forwarding into `taktEvents`.
    public var events: [TimeGridEvent] = [] {
        didSet {
            taktEvents = events.map(TaktGridEventItem.from(legacy:))
        }
    }
    public var selectedEventID: String? {
        didSet {
            guard oldValue != selectedEventID else { return }
            needsDisplay = true
        }
    }
    /// Transient unsaved draft rendered on the grid while the user finishes editing it
    /// in the Inspector or floating popover after drag-to-create.
    public var draftEvent: TaktGridEventItem? {
        didSet {
            if oldValue != draftEvent {
                needsDisplay = true
            }
        }
    }
    public var hourHeight: CGFloat = GridDensity.default.hourHeight {
        didSet {
            if !hourHeight.isFinite || hourHeight <= 0 {
                hourHeight = oldValue.isFinite && oldValue > 0 ? oldValue : GridDensity.default.hourHeight
                return
            }
            guard oldValue != hourHeight else { return }
            invalidateIntrinsicContentSize()
            if !isBatchUpdating {
                recomputeLayout()
            }
        }
    }
    public var primaryTimeZone: TimeZone = .current {
        didSet {
            guard oldValue != primaryTimeZone else { return }
            cachedCalendar = TimeGridRenderCache.gregorianCalendar(for: primaryTimeZone)
            updateCanvasDuration()
            if !isBatchUpdating {
                recomputeLayout()
            }
        }
    }
    public var workingHoursStart: Int = 9 {
        didSet {
            guard oldValue != workingHoursStart else { return }
            needsDisplay = true
        }
    }
    public var workingHoursEnd: Int = 18 {
        didSet {
            guard oldValue != workingHoursEnd else { return }
            needsDisplay = true
        }
    }
    public var rightGutterFraction: CGFloat = 0.0 {
        didSet {
            let clamped = rightGutterFraction.isFinite ? min(max(rightGutterFraction, 0), 0.25) : 0
            if rightGutterFraction != clamped {
                rightGutterFraction = clamped
                return
            }
            guard oldValue != rightGutterFraction else { return }
            if !isBatchUpdating {
                recomputeLayout()
            }
        }
    }
    public var hourLineOpacity: CGFloat? {
        didSet {
            if let value = hourLineOpacity, !value.isFinite {
                hourLineOpacity = nil
                return
            }
            guard oldValue != hourLineOpacity else { return }
            needsDisplay = true
        }
    }
    public var showWeekendShading: Bool = true {
        didSet {
            guard oldValue != showWeekendShading else { return }
            needsDisplay = true
        }
    }
    public var isAvailabilityMode: Bool = false
    public var use24HourTime: Bool = false {
        didSet {
            guard oldValue != use24HourTime else { return }
            if !isBatchUpdating {
                rebuildTooltips()
            }
            needsDisplay = true
        }
    }
    public var availableCalendars: [CalendarSource] = []
    public var menuHandlers = TaktEventContextMenuHandlers()
    public var callbacks = TimeGridCallbacks()
    public var currentDate: Date = Date() {
        didSet { updateCurrentTimeLayer() }
    }

    /// Buffered day list covering `(-bufferDayCount)...(days.count - 1 + bufferDayCount)`.
    private var renderDays: [Date] = []
    private var renderDayDurationsMinutes: [Int] = []
    private var placedByRenderDay: [[TaktPlacedTimedEvent]] = []
    private var interaction: InteractionState = .idle
    internal private(set) var hoveredEventID: String?
    internal private(set) var layoutRecomputeCount: Int = 0
    internal private(set) var overlayRefreshCount: Int = 0
    internal private(set) var canvasHours: CGFloat = 24
    private var lastOverlayPanOffsetX: CGFloat = 0
    private var trackingArea: NSTrackingArea?
    nonisolated(unsafe) internal private(set) var tooltipTextByTag: [NSView.ToolTipTag: String] = [:]
    private var lastLayoutKey: LayoutKey?
    private var isBatchUpdating = false
    private var didSetNonArrowCursor = false
    nonisolated(unsafe) private var overlaySyncTimer: Timer?
    nonisolated(unsafe) private var resignKeyObserver: NSObjectProtocol?

    private static let eventCardCornerRadius: CGFloat = TaktMetrics.eventCornerRadius
    private static func lineHeight(for font: NSFont) -> CGFloat {
        ceil(font.ascender - font.descender)
    }
    private static let wrappingStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.lineBreakStrategy = []
        return style
    }()
    private static let charWrappingStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byCharWrapping
        style.lineBreakStrategy = []
        return style
    }()

    private static let ultraShortTinyTitleFont: NSFont = .systemFont(ofSize: 8.5, weight: .semibold)
    private static let ultraShortTinyTimeFont: NSFont = .monospacedDigitSystemFont(ofSize: 8.0, weight: .regular)
    private static let ultraShortSmallTitleFont: NSFont = .systemFont(ofSize: 9.5, weight: .semibold)
    private static let ultraShortSmallTimeFont: NSFont = .monospacedDigitSystemFont(ofSize: 8.5, weight: .regular)
    private static let ultraShortMedTitleFont: NSFont = .systemFont(ofSize: 10.5, weight: .semibold)
    private static let ultraShortMedTimeFont: NSFont = .monospacedDigitSystemFont(ofSize: 9.5, weight: .regular)

    private lazy var cachedCalendar: Calendar = TimeGridRenderCache.gregorianCalendar(for: primaryTimeZone)
    private lazy var titleAttrs: [NSAttributedString.Key: Any] = [
        .font: TaktTypography.eventTitleNSFont,
        .paragraphStyle: TimeGridRenderCache.truncatingTailStyle
    ]
    private lazy var wrappingTitleAttrs: [NSAttributedString.Key: Any] = [
        .font: TaktTypography.eventTitleNSFont,
        .paragraphStyle: Self.wrappingStyle
    ]
    private lazy var compactTitleAttrs: [NSAttributedString.Key: Any] = [
        .font: TaktTypography.eventCompactTitleNSFont,
        .paragraphStyle: TimeGridRenderCache.truncatingTailStyle
    ]
    private lazy var ultraShortTitleAttrs: [NSAttributedString.Key: Any] = [
        .font: Self.ultraShortMedTitleFont,
        .paragraphStyle: TimeGridRenderCache.truncatingTailStyle
    ]
    private lazy var ultraShortTimeAttrs: [NSAttributedString.Key: Any] = [
        .font: Self.ultraShortMedTimeFont
    ]
    private lazy var timeAttrs: [NSAttributedString.Key: Any] = [
        .font: TaktTypography.eventTimeNSFont,
        .paragraphStyle: TimeGridRenderCache.truncatingTailStyle
    ]
    private lazy var inlineTimeAttrs: [NSAttributedString.Key: Any] = [
        .font: TaktTypography.eventTimeNSFont
    ]
    private lazy var selectedShadow: NSShadow = {
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowBlurRadius = 8
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        return shadow
    }()
    private lazy var hoverShadow: NSShadow = {
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 4
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.16)
        return shadow
    }()

    private let dragPreviewLayer = CALayer()
    private let dragLabelLayer = CATextLayer()
    private let dragPillLayer = CALayer()
    private let dragPillTextLayer = CATextLayer()
    private let dragGhostLayer = CAShapeLayer()
    nonisolated(unsafe) internal private(set) var multiDayDragLayers: [CALayer] = []
    private var createDragStartPoint: CGPoint?
    private var didDragCreate = false
    private let currentTimeLayer = CALayer()
    private let currentTimeDotHaloLayer = CALayer()
    private let currentTimeDotLayer = CALayer()
    private var nonTodayNowLayers: [CALayer] = []

    internal var contentHeight: CGFloat {
        let raw = canvasHours * hourHeight
        return raw.isFinite && raw > 0 ? raw : 24 * GridDensity.default.hourHeight
    }

    internal var totalHours: Int {
        let h = canvasHours.isFinite && canvasHours > 0 ? ceil(canvasHours) : 24
        return max(1, min(48, Int(h)))
    }

    internal var isInteracting: Bool {
        if case .idle = interaction {
            return false
        }
        return true
    }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayers()
    }

    deinit {
        if let timer = overlaySyncTimer {
            if Thread.isMainThread {
                timer.invalidate()
            } else {
                nonisolated(unsafe) let detachedTimer = timer
                DispatchQueue.main.async {
                    detachedTimer.invalidate()
                }
            }
            overlaySyncTimer = nil
        }
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            resignKeyObserver = nil
        }
        tooltipTextByTag.removeAll()
        multiDayDragLayers.removeAll()
    }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: contentHeight)
    }

    // MARK: - Pure DST & Drag Clamping Helpers

    /// Returns the tallest visible day duration in hours (e.g. `23` on single-day spring-forward,
    /// `24` normally, `25` when any visible day is a fall-back DST transition).
    internal static func canvasDurationHours(for days: [Date], calendar: Calendar) -> CGFloat {
        guard !days.isEmpty else { return 24 }
        var maxMinutes = 0
        for dayStart in days {
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
            let rawMinutes = dayEnd.timeIntervalSince(dayStart) / 60.0
            let safeMinutes = rawMinutes.isFinite ? max(60.0, min(2880.0, rawMinutes.rounded())) : 1440.0
            let minutes = Int(safeMinutes)
            if minutes > maxMinutes {
                maxMinutes = minutes
            }
        }
        return CGFloat(maxMinutes) / 60.0
    }

    internal static func clampedCreateRange(
        anchorMinute: Int,
        currentMinute: Int,
        snapMinutes: Int,
        dayDurationMinutes: Int
    ) -> (start: Int, end: Int) {
        let minStep = max(1, snapMinutes)
        let maxMinute = max(minStep, dayDurationMinutes)
        var startMin = max(0, min(maxMinute, min(anchorMinute, currentMinute)))
        var endMin = max(startMin + minStep, min(maxMinute, max(anchorMinute, currentMinute)))
        if endMin > maxMinute {
            endMin = maxMinute
            startMin = max(0, endMin - minStep)
        }
        if startMin >= endMin {
            startMin = max(0, endMin - minStep)
        }
        return (startMin, endMin)
    }

    /// Computes a clamped create span that supports dragging forward or backward across day columns.
    internal static func clampedCreateSpan(
        anchorDay: Int,
        anchorMinute: Int,
        currentDay: Int,
        currentMinute: Int,
        dayDurationsMinutes: [Int],
        snapMinutes: Int
    ) -> (startDay: Int, startMinute: Int, endDay: Int, endMinute: Int) {
        let durationForDay: (Int) -> Int = { dayIdx in
            dayDurationsMinutes.indices.contains(dayIdx) ? max(60, dayDurationsMinutes[dayIdx]) : 1440
        }
        let minStep = max(1, snapMinutes)
        if anchorDay == currentDay {
            let range = clampedCreateRange(
                anchorMinute: anchorMinute,
                currentMinute: currentMinute,
                snapMinutes: minStep,
                dayDurationMinutes: durationForDay(anchorDay)
            )
            return (anchorDay, range.start, anchorDay, range.end)
        }
        if currentDay > anchorDay {
            let clampedStart = max(0, min(durationForDay(anchorDay), anchorMinute))
            let clampedEnd = max(0, min(durationForDay(currentDay), currentMinute))
            return (anchorDay, clampedStart, currentDay, clampedEnd)
        }
        let clampedStart = max(0, min(durationForDay(currentDay), currentMinute))
        let clampedEnd = max(0, min(durationForDay(anchorDay), anchorMinute))
        return (currentDay, clampedStart, anchorDay, clampedEnd)
    }

    /// Shifts an event's true `[startDate, endDate]` by the dragged slice delta so multi-day
    /// timed events never lose their true duration when moved from a clipped single-day slice.
    internal static func movedEventDates(
        originalStart: Date,
        originalEnd: Date,
        originalSliceStart: Date,
        targetSliceStart: Date
    ) -> (start: Date, end: Date) {
        let delta = targetSliceStart.timeIntervalSince(originalSliceStart)
        return (
            start: originalStart.addingTimeInterval(delta),
            end: originalEnd.addingTimeInterval(delta)
        )
    }

    internal static func clampedResizeTopDate(
        candidateStart: Date,
        fixedEnd: Date,
        snapMinutes: Int
    ) -> Date {
        let minDuration = TimeInterval(max(1, snapMinutes) * 60)
        return min(candidateStart, fixedEnd.addingTimeInterval(-minDuration))
    }

    internal static func clampedResizeBottomDate(
        candidateEnd: Date,
        fixedStart: Date,
        snapMinutes: Int
    ) -> Date {
        let minDuration = TimeInterval(max(1, snapMinutes) * 60)
        return max(candidateEnd, fixedStart.addingTimeInterval(minDuration))
    }

    internal static func clampedMoveStartMinute(
        pointerY: CGFloat,
        grabOffsetMinutes: Int,
        durationMinutes: Int,
        hourHeight: CGFloat,
        dayDurationMinutes: Int,
        snap: SnapGranularity
    ) -> Int {
        let safeHourHeight = hourHeight.isFinite && hourHeight > 0 ? max(1, hourHeight) : 1
        let safeDuration = max(0, durationMinutes)
        let clampedGrab = max(0, min(safeDuration, grabOffsetMinutes))
        let maxStart = max(0, dayDurationMinutes - safeDuration)
        guard pointerY.isFinite else { return 0 }
        let adjustedY = pointerY - (CGFloat(clampedGrab) / 60.0) * safeHourHeight
        let rawMinutes = (Double(adjustedY) / Double(safeHourHeight)) * 60.0
        guard rawMinutes.isFinite else { return 0 }
        let stepInt = max(1, snap.rawValue)
        let step = Double(stepInt)
        let clampedRaw = max(0, min(Double(maxStart), rawMinutes))
        let snapped = Int((clampedRaw / step).rounded()) * stepInt
        return max(0, min(maxStart, snapped))
    }

    internal static func clampedResizeTopMinute(
        candidateMinute: Int,
        fixedEndMinute: Int,
        snapMinutes: Int
    ) -> Int {
        let minStep = max(1, snapMinutes)
        let maxStart = max(0, fixedEndMinute - minStep)
        return max(0, min(maxStart, candidateMinute))
    }

    internal static func clampedResizeBottomMinute(
        candidateMinute: Int,
        fixedStartMinute: Int,
        snapMinutes: Int,
        dayDurationMinutes: Int
    ) -> Int {
        let minStep = max(1, snapMinutes)
        let minEnd = min(dayDurationMinutes, fixedStartMinute + minStep)
        return max(minEnd, min(dayDurationMinutes, candidateMinute))
    }

    // MARK: - Setup & Lifecycle

    /// Formats a compact Notion-style time range (`8–9:35 AM`, `12:15–1:50 PM`, `8–9:35` for 24h),
    /// omitting `:00` for whole hours and omitting the first meridiem when start and end match.
    internal static func compactTimeRange(
        start: Date,
        end: Date,
        use24HourTime: Bool,
        timeZone: TimeZone
    ) -> String {
        let cal = TimeGridRenderCache.gregorianCalendar(for: timeZone)
        let sComp = cal.dateComponents([.hour, .minute], from: start)
        let eComp = cal.dateComponents([.hour, .minute], from: end)
        let sH = sComp.hour ?? 0
        let sM = sComp.minute ?? 0
        let eH = eComp.hour ?? 0
        let eM = eComp.minute ?? 0

        if use24HourTime {
            let sStr = sM == 0 ? "\(sH)" : String(format: "%d:%02d", sH, sM)
            let eStr = eM == 0 ? "\(eH)" : String(format: "%d:%02d", eH, eM)
            return "\(sStr)–\(eStr)"
        }

        let sIsPM = sH >= 12
        let eIsPM = eH >= 12
        let s12 = (sH % 12 == 0) ? 12 : (sH % 12)
        let e12 = (eH % 12 == 0) ? 12 : (eH % 12)
        let sCore = sM == 0 ? "\(s12)" : String(format: "%d:%02d", s12, sM)
        let eCore = eM == 0 ? "\(e12)" : String(format: "%d:%02d", e12, eM)
        let sMeridiem = sIsPM ? "PM" : "AM"
        let eMeridiem = eIsPM ? "PM" : "AM"
        if sIsPM == eIsPM {
            return "\(sCore)–\(eCore) \(eMeridiem)"
        }
        return "\(sCore) \(sMeridiem)–\(eCore) \(eMeridiem)"
    }

    internal static func formattedDurationLabel(start: Date, end: Date) -> String {
        let interval = end.timeIntervalSince(start)
        guard interval.isFinite, interval > 0 else { return "0m" }
        let totalMinutes = max(1, Int((interval / 60.0).rounded()))
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours == 0 {
            return "\(minutes)m"
        }
        if minutes == 0 {
            return "\(hours)h"
        }
        return "\(hours)h \(minutes)m"
    }

    private func setupLayers() {
        wantsLayer = true
        layer?.backgroundColor = theme.bgCanvas.cgColor

        dragGhostLayer.isHidden = true
        dragGhostLayer.fillColor = NSColor.clear.cgColor
        dragGhostLayer.lineWidth = 1.5
        dragGhostLayer.lineDashPattern = [4, 3]

        dragPreviewLayer.isHidden = true
        dragPreviewLayer.cornerRadius = Self.eventCardCornerRadius
        dragPreviewLayer.borderWidth = 1.5

        dragLabelLayer.font = TaktTypography.eventTimeNSFont
        dragLabelLayer.fontSize = TaktTypography.eventTimeNSFont.pointSize
        dragLabelLayer.contentsScale = window?.backingScaleFactor ?? 2.0
        dragLabelLayer.alignmentMode = .left
        dragLabelLayer.isWrapped = false
        dragLabelLayer.truncationMode = .end
        dragPreviewLayer.addSublayer(dragLabelLayer)

        dragPillLayer.isHidden = true
        dragPillLayer.cornerRadius = 5
        dragPillLayer.borderWidth = 0.75
        dragPillTextLayer.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        dragPillTextLayer.fontSize = 10.5
        dragPillTextLayer.contentsScale = window?.backingScaleFactor ?? 2.0
        dragPillTextLayer.alignmentMode = .center
        dragPillTextLayer.isWrapped = false
        dragPillLayer.addSublayer(dragPillTextLayer)

        currentTimeLayer.backgroundColor = theme.nowLine.cgColor
        let haloSize = TaktMetrics.nowDotDiameter + 6
        currentTimeDotHaloLayer.backgroundColor = theme.nowLine.withOpacity(0.18).cgColor
        currentTimeDotHaloLayer.cornerRadius = haloSize / 2
        currentTimeDotLayer.backgroundColor = theme.nowLine.cgColor
        currentTimeDotLayer.cornerRadius = TaktMetrics.nowDotDiameter / 2

        layer?.addSublayer(dragGhostLayer)
        layer?.addSublayer(dragPreviewLayer)
        layer?.addSublayer(dragPillLayer)
        layer?.addSublayer(currentTimeLayer)
        layer?.addSublayer(currentTimeDotHaloLayer)
        layer?.addSublayer(currentTimeDotLayer)
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            resignKeyObserver = nil
        }
        if newWindow == nil {
            overlaySyncTimer?.invalidate()
            overlaySyncTimer = nil
            clearTooltips()
            if let existing = trackingArea {
                removeTrackingArea(existing)
                trackingArea = nil
            }
            cancelActiveInteraction(clearHover: true)
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        dragLabelLayer.contentsScale = window?.backingScaleFactor ?? 2.0
        updateCurrentTimeLayer()

        if let window {
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    _ = self?.cancelActiveInteraction(clearHover: true)
                }
            }
        }
    }

    public override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result {
            cancelActiveInteraction(clearHover: false)
        }
        return result
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(bounds.width - newSize.width) > 0.5
        super.setFrameSize(newSize)
        if widthChanged {
            recomputeLayout()
        } else {
            updateCurrentTimeLayer()
        }
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: - Batched Update & Layout Idempotency

    internal func applyBatch(
        theme: TaktTheme,
        primaryTimeZone: TimeZone,
        bufferDayCount: Int,
        panOffsetX: CGFloat,
        hourHeight: CGFloat,
        workingHoursStart: Int,
        workingHoursEnd: Int,
        rightGutterFraction: CGFloat = 0.0,
        hourLineOpacity: CGFloat? = nil,
        showWeekendShading: Bool = true,
        days: [Date],
        taktEvents: [TaktGridEventItem],
        selectedEventID: String?,
        draftEvent: TaktGridEventItem?,
        isAvailabilityMode: Bool,
        use24HourTime: Bool,
        availableCalendars: [CalendarSource],
        menuHandlers: TaktEventContextMenuHandlers,
        callbacks: TimeGridCallbacks
    ) {
        let use24Changed = self.use24HourTime != use24HourTime
        isBatchUpdating = true
        self.theme = theme
        self.primaryTimeZone = primaryTimeZone
        self.bufferDayCount = bufferDayCount
        self.panOffsetX = panOffsetX
        self.hourHeight = hourHeight
        self.workingHoursStart = workingHoursStart
        self.workingHoursEnd = workingHoursEnd
        self.rightGutterFraction = rightGutterFraction
        self.hourLineOpacity = hourLineOpacity
        self.showWeekendShading = showWeekendShading
        self.days = days
        self.taktEvents = taktEvents
        self.selectedEventID = selectedEventID
        self.draftEvent = draftEvent
        self.isAvailabilityMode = isAvailabilityMode
        self.use24HourTime = use24HourTime
        self.availableCalendars = availableCalendars
        self.menuHandlers = menuHandlers
        self.callbacks = callbacks
        isBatchUpdating = false

        let didRecompute = recomputeLayout()
        if !didRecompute && use24Changed {
            rebuildTooltips()
        }
    }

    internal func applyLocalDayShift(days nextDays: [Date]) {
        isBatchUpdating = true
        days = nextDays
        panOffsetX = 0
        isBatchUpdating = false
        recomputeLayout()
    }

    private func updateCanvasDuration() {
        let nextHours = Self.canvasDurationHours(for: days, calendar: cachedCalendar)
        if abs(nextHours - canvasHours) > 0.001 {
            canvasHours = nextHours
            invalidateIntrinsicContentSize()
        }
    }

    private var columnWidth: CGFloat {
        let safeWidth = bounds.width.isFinite ? max(1, bounds.width) : 1
        return days.isEmpty ? safeWidth : max(1, safeWidth / CGFloat(days.count))
    }

    private var currentGeometry: TimeGridGeometry {
        TimeGridGeometry(
            days: days,
            calendar: cachedCalendar,
            dayColumnWidth: columnWidth,
            hourHeight: hourHeight
        )
    }

    @discardableResult
    internal func recomputeLayout(force: Bool = false) -> Bool {
        let safeWidth = bounds.width.isFinite ? (bounds.width * 2.0).rounded() / 2.0 : 0
        let key = LayoutKey(
            days: days,
            taktEvents: taktEvents,
            hourHeight: hourHeight,
            primaryTimeZone: primaryTimeZone,
            bufferDayCount: bufferDayCount,
            width: safeWidth,
            rightGutterFraction: rightGutterFraction
        )
        if !force && key == lastLayoutKey {
            return false
        }
        lastLayoutKey = key
        layoutRecomputeCount += 1

        guard let firstDay = days.first,
              bounds.width.isFinite, bounds.width > 0,
              hourHeight.isFinite, hourHeight > 0 else {
            renderDays = []
            renderDayDurationsMinutes = []
            placedByRenderDay = []
            overlaySyncTimer?.invalidate()
            overlaySyncTimer = nil
            clearTooltips()
            updateCurrentTimeLayer()
            needsDisplay = true
            return true
        }

        let cal = cachedCalendar
        let colWidth = columnWidth
        let safeBuffer = max(0, bufferDayCount)

        var buffered: [Date] = []
        var durations: [Int] = []
        buffered.reserveCapacity(days.count + safeBuffer * 2)
        durations.reserveCapacity(days.count + safeBuffer * 2)

        for offset in (-safeBuffer)..<(days.count + safeBuffer) {
            let day = cal.date(byAdding: .day, value: offset, to: firstDay)
                ?? firstDay.addingTimeInterval(Double(offset) * 86_400)
            let dayEnd = cal.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            let rawMinutes = dayEnd.timeIntervalSince(day) / 60.0
            let safeMinutes = rawMinutes.isFinite ? max(60.0, min(2880.0, rawMinutes.rounded())) : 1440.0
            buffered.append(day)
            durations.append(Int(safeMinutes))
        }
        renderDays = buffered
        renderDayDurationsMinutes = durations

        var newPlaced: [[TaktPlacedTimedEvent]] = []
        newPlaced.reserveCapacity(buffered.count)

        for (renderIdx, dayStart) in buffered.enumerated() {
            let visibleIdx = renderIdx - safeBuffer
            let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
            let originX = CGFloat(visibleIdx) * colWidth
            let dayPlaced = TaktGridLayoutEngine.layoutDayEvents(
                taktEvents,
                dayStart: dayStart,
                dayEnd: dayEnd,
                dayIndex: visibleIdx,
                dayOriginX: originX,
                dayWidth: colWidth,
                hourHeight: hourHeight,
                rightGutterFraction: rightGutterFraction
            )
            newPlaced.append(dayPlaced)
        }

        placedByRenderDay = newPlaced

        updateCurrentTimeLayer()
        syncTooltipsAndAccessibilityIfNeeded(force: true)
        needsDisplay = true
        return true
    }

    // MARK: - Current-Time Overlay

    public func updateCurrentTimeLayer() {
        guard !days.isEmpty,
              bounds.width.isFinite, bounds.width > 0,
              panOffsetX.isFinite, hourHeight.isFinite, hourHeight > 0 else {
            currentTimeLayer.isHidden = true
            currentTimeDotHaloLayer.isHidden = true
            currentTimeDotLayer.isHidden = true
            nonTodayNowLayers.forEach { $0.isHidden = true }
            return
        }

        let cal = cachedCalendar
        let colWidth = columnWidth
        let now = currentDate

        var matchedRenderIdx: Int?
        var matchedY: CGFloat?

        for (idx, dayStart) in renderDays.enumerated() {
            guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { continue }
            if now >= dayStart && now < dayEnd {
                matchedRenderIdx = idx
                matchedY = CGFloat(now.timeIntervalSince(dayStart) / 3600.0) * hourHeight
                break
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        currentTimeLayer.backgroundColor = theme.nowLine.cgColor
        currentTimeDotHaloLayer.backgroundColor = theme.nowLine.withOpacity(0.18).cgColor
        currentTimeDotLayer.backgroundColor = theme.nowLine.cgColor

        let rawScale = window?.backingScaleFactor ?? 2.0
        let scale = rawScale.isFinite && rawScale > 0 ? rawScale : 2.0
        let px = TaktMetrics.hairlineWidth(scale: scale)

        if let renderIdx = matchedRenderIdx, let y = matchedY, y.isFinite, colWidth.isFinite {
            let visibleIdx = renderIdx - bufferDayCount
            let todayX = CGFloat(visibleIdx) * colWidth - panOffsetX
            guard todayX.isFinite else {
                currentTimeLayer.isHidden = true
                currentTimeDotHaloLayer.isHidden = true
                currentTimeDotLayer.isHidden = true
                nonTodayNowLayers.forEach { $0.isHidden = true }
                CATransaction.commit()
                return
            }
            currentTimeLayer.isHidden = false
            currentTimeDotHaloLayer.isHidden = true
            currentTimeDotLayer.isHidden = false
            currentTimeLayer.frame = CGRect(x: todayX, y: y - 0.75, width: colWidth, height: 1.5)
            // Crisp vertical cap tick at today's leading edge.
            currentTimeDotLayer.cornerRadius = 1.0
            currentTimeDotLayer.frame = CGRect(x: todayX - 1.0, y: y - 4.0, width: 2.0, height: 8.0)

            // Faint full-width hairline across all visible columns beneath today's thicker bar.
            ensureNonTodayNowLayers(count: 1)
            if let fullLine = nonTodayNowLayers.first {
                fullLine.isHidden = false
                fullLine.backgroundColor = theme.nowLine.withOpacity(0.18).cgColor
                fullLine.frame = CGRect(x: 0, y: y - px / 2, width: bounds.width, height: px)
            }
            if nonTodayNowLayers.count > 1 {
                for extra in nonTodayNowLayers.dropFirst() {
                    extra.isHidden = true
                }
            }
        } else {
            currentTimeLayer.isHidden = true
            currentTimeDotHaloLayer.isHidden = true
            currentTimeDotLayer.isHidden = true
            nonTodayNowLayers.forEach { $0.isHidden = true }
        }
        CATransaction.commit()
    }

    private func ensureNonTodayNowLayers(count: Int) {
        while nonTodayNowLayers.count < count {
            let line = CALayer()
            line.isHidden = true
            layer?.insertSublayer(line, below: currentTimeLayer)
            nonTodayNowLayers.append(line)
        }
    }

    // MARK: - Drawing (60/120Hz On-Demand)

    private func activeInteractionHalfHourRange() -> ClosedRange<Int>? {
        let padding = 90
        switch interaction {
        case .idle:
            return nil
        case .creating(_, let anchorMin, _, let currentMin):
            guard didDragCreate else { return nil }
            return (min(anchorMin, currentMin) - padding)...(max(anchorMin, currentMin) + padding)
        case .moving(_, _, _, _, _, _, let sliceDur, _, _, let currentStart, _):
            return (currentStart - padding)...(currentStart + sliceDur + padding)
        case .resizingTop(_, _, _, let origEnd, _, let currentStart):
            return (currentStart - padding)...(origEnd + padding)
        case .resizingBottom(_, _, let origStart, _, _, let currentEnd):
            return (origStart - padding)...(currentEnd + padding)
        case .selectingAvailability(_, let anchorMin, let currentMin):
            return (min(anchorMin, currentMin) - padding)...(max(anchorMin, currentMin) + padding)
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let cellCanvas = theme.isDark
            ? theme.bgCanvas.nsColor
            : NSColor(srgbRed: 252.0 / 255.0, green: 252.0 / 255.0, blue: 252.0 / 255.0, alpha: 1.0)
        cellCanvas.setFill()
        bounds.fill()
        guard !days.isEmpty, !renderDays.isEmpty,
              bounds.width.isFinite, bounds.height.isFinite,
              dirtyRect.width.isFinite, dirtyRect.height.isFinite,
              panOffsetX.isFinite, hourHeight.isFinite, hourHeight > 0 else { return }

        let rawScale = window?.backingScaleFactor ?? 2.0
        let scale = rawScale.isFinite && rawScale > 0 ? rawScale : 2.0
        let px = TaktMetrics.hairlineWidth(scale: scale)
        let colWidth = columnWidth
        let cal = cachedCalendar
        let now = currentDate
        let offHoursColor = theme.bgOffHours.nsColor.withAlphaComponent(theme.bgOffHours.alpha * 0.72)
        let drawHours = totalHours

        // 1. Airy borderless working-hours, weekend, and DST out-of-day tail shading.
        let clampedWorkStart = max(0, min(24, workingHoursStart))
        let clampedWorkEnd = max(clampedWorkStart, min(24, workingHoursEnd))

        for (renderIdx, dayStart) in renderDays.enumerated() {
            let visibleIdx = renderIdx - bufferDayCount
            let x = CGFloat(visibleIdx) * colWidth - panOffsetX
            let colRect = NSRect(x: x, y: 0, width: colWidth, height: bounds.height)
            guard colRect.intersects(dirtyRect) else { continue }

            let dayDurationHours: CGFloat
            if renderDayDurationsMinutes.indices.contains(renderIdx) {
                dayDurationHours = CGFloat(renderDayDurationsMinutes[renderIdx]) / 60.0
            } else {
                dayDurationHours = 24
            }
            let dayBottomY = dayDurationHours * hourHeight
            let dayColRect = NSRect(x: x, y: 0, width: colWidth, height: min(bounds.height, dayBottomY))

            offHoursColor.setFill()
            if showWeekendShading && TimeGridRenderCache.isWeekend(dayStart, calendar: cal) {
                dayColRect.intersection(dirtyRect).fill()
                if dayBottomY < bounds.height {
                    NSRect(x: x, y: dayBottomY, width: colWidth, height: bounds.height - dayBottomY)
                        .intersection(dirtyRect)
                        .fill()
                }
            } else {
                if clampedWorkStart > 0 {
                    let topH = min(dayBottomY, CGFloat(clampedWorkStart) * hourHeight)
                    NSRect(x: x, y: 0, width: colWidth, height: topH).intersection(dirtyRect).fill()
                }
                let workEndY = min(dayBottomY, CGFloat(clampedWorkEnd) * hourHeight)
                if workEndY < bounds.height {
                    NSRect(x: x, y: workEndY, width: colWidth, height: max(0, bounds.height - workEndY))
                        .intersection(dirtyRect)
                        .fill()
                }
            }

            if cal.isDate(dayStart, inSameDayAs: now) {
                theme.accent.withOpacity(0.025).nsColor.setFill()
                dayColRect.intersection(dirtyRect).fill()
            }
        }

        // 2. Crisp uniform hour hairlines; half-hour guides appear faintly only near active drag/create/resize.
        let effectiveHourOpacity = Double(hourLineOpacity ?? (theme.isDark ? 0.06 : 0.90))
        let hourLineColor = theme.borderGridHour.withOpacity(effectiveHourOpacity).nsColor
        let activeHalfHourRange = activeInteractionHalfHourRange()
        let halfHourPath = NSBezierPath()
        for hour in 0..<drawHours {
            let y = floor(CGFloat(hour) * hourHeight * scale) / scale
            if y >= dirtyRect.minY - 2 && y <= dirtyRect.maxY + 2 {
                hourLineColor.setFill()
                NSRect(x: dirtyRect.minX, y: y, width: dirtyRect.width, height: px).fill()
            }

            if let activeRange = activeHalfHourRange {
                let halfMinute = hour * 60 + 30
                if activeRange.contains(halfMinute) {
                    let halfY = floor((CGFloat(hour) + 0.5) * hourHeight * scale) / scale
                    if halfY >= dirtyRect.minY - 2 && halfY <= dirtyRect.maxY + 2 {
                        halfHourPath.move(to: NSPoint(x: dirtyRect.minX, y: halfY + px / 2))
                        halfHourPath.line(to: NSPoint(x: dirtyRect.maxX, y: halfY + px / 2))
                    }
                }
            }
        }
        if !halfHourPath.isEmpty {
            halfHourPath.lineWidth = px
            halfHourPath.setLineDash([2, 4], count: 2, phase: max(0, dirtyRect.minX).truncatingRemainder(dividingBy: 6))
            theme.borderGridHalfHour.withOpacity(theme.isDark ? 0.08 : 0.22).nsColor.setStroke()
            halfHourPath.stroke()
        }

        // 3. Crisp vertical day column dividers aligned with panOffsetX.
        let vAlpha: CGFloat = theme.isDark ? theme.borderGridVertical.alpha * 0.45 : theme.borderGridVertical.alpha
        theme.borderGridVertical.nsColor.withAlphaComponent(vAlpha).setFill()
        for renderIdx in 0...renderDays.count {
            let visibleIdx = renderIdx - bufferDayCount
            let x = floor((CGFloat(visibleIdx) * colWidth - panOffsetX) * scale) / scale
            if x >= dirtyRect.minX - 2 && x <= dirtyRect.maxX + 2 {
                NSRect(x: x, y: dirtyRect.minY, width: px, height: dirtyRect.height).fill()
            }
        }

        // 4. Event cards with reused cached attribute dictionaries to avoid per-frame heap churn.
        for dayEvents in placedByRenderDay {
            for placed in dayEvents {
                let drawRect = placed.frame.offsetBy(dx: -panOffsetX, dy: 0)
                guard drawRect.insetBy(dx: -6, dy: -6).intersects(dirtyRect) else { continue }
                let verticalInset: CGFloat = drawRect.height < 18 ? 0.5 : 0.75
                let airyRect = drawRect.insetBy(dx: 0.75, dy: verticalInset)
                guard airyRect.width > 2, airyRect.height > 2 else { continue }
                drawEventCard(
                    placed: placed,
                    rect: airyRect,
                    now: now,
                    px: px
                )
            }
        }

        // 5. Active unsaved draft preview (kept visible after mouse-up until saved or cancelled).
        if let draft = draftEvent, !draft.isAllDay {
            drawDraftPreview(
                draft,
                dirtyRect: dirtyRect,
                cal: cal,
                colWidth: colWidth
            )
        }
    }

    private func drawDraftPreview(
        _ draft: TaktGridEventItem,
        dirtyRect: NSRect,
        cal: Calendar,
        colWidth: CGFloat
    ) {
        let tokens = theme.eventCardTokens(forBaseColor: draft.color)
        titleAttrs[.foregroundColor] = tokens.textTitle.nsColor
        titleAttrs[.strikethroughStyle] = 0
        timeAttrs[.foregroundColor] = tokens.textMeta.nsColor

        for (renderIdx, dayStart) in renderDays.enumerated() {
            let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
            let clampedStart = max(draft.startDate, dayStart)
            let clampedEnd = min(draft.endDate, dayEnd)
            if draft.endDate > draft.startDate {
                guard clampedEnd > clampedStart else { continue }
            } else {
                guard draft.startDate >= dayStart && draft.startDate < dayEnd else { continue }
            }

            let dayDurationMin: CGFloat
            if renderDayDurationsMinutes.indices.contains(renderIdx) {
                dayDurationMin = CGFloat(renderDayDurationsMinutes[renderIdx])
            } else {
                dayDurationMin = max(60, CGFloat(dayEnd.timeIntervalSince(dayStart) / 60.0))
            }

            let visibleIdx = renderIdx - bufferDayCount
            let startMin = max(0, CGFloat(clampedStart.timeIntervalSince(dayStart) / 60.0))
            let rawEndMin = max(startMin + 15, CGFloat(clampedEnd.timeIntervalSince(dayStart) / 60.0))
            let endMin = min(dayDurationMin, rawEndMin)

            let x = CGFloat(visibleIdx) * colWidth - panOffsetX + TaktMetrics.eventHorizontalInset
            let width = max(12, colWidth - TaktMetrics.eventHorizontalInset * 2)
            let y = (startMin / 60.0) * hourHeight
            let height = max(18, ((endMin - startMin) / 60.0) * hourHeight)
            let rect = NSRect(x: x, y: y, width: width, height: height)
            guard rect.insetBy(dx: -4, dy: -4).intersects(dirtyRect) else { continue }

            let radius: CGFloat = rect.height < 14
                ? min(Self.eventCardCornerRadius, max(3, rect.height / 3))
                : Self.eventCardCornerRadius
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            tokens.bar.nsColor.withAlphaComponent(0.16).setFill()
            path.fill()

            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            tokens.bar.nsColor.setFill()
            NSRect(x: rect.minX, y: rect.minY, width: TaktMetrics.eventAccentBarWidth, height: rect.height).fill()
            NSGraphicsContext.restoreGraphicsState()

            let borderPath = NSBezierPath(
                roundedRect: rect.insetBy(dx: 0.75, dy: 0.75),
                xRadius: radius,
                yRadius: radius
            )
            borderPath.lineWidth = 1.5
            tokens.bar.nsColor.withAlphaComponent(0.85).setStroke()
            borderPath.stroke()

            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            let contentX = rect.minX + TaktMetrics.eventAccentBarWidth + 8
            let availableWidth = max(0, rect.maxX - 6 - contentX)
            let displayTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "New Event"
                : draft.title
            let titleLineHeight = Self.lineHeight(for: TaktTypography.eventTitleNSFont)
            let timeLineHeight = Self.lineHeight(for: TaktTypography.eventTimeNSFont)
            (displayTitle as NSString).draw(
                in: NSRect(x: contentX, y: rect.minY + 4, width: availableWidth, height: titleLineHeight),
                withAttributes: titleAttrs
            )

            let timeY = rect.minY + 4 + titleLineHeight + 1
            if timeY + timeLineHeight <= rect.maxY - 3 {
                let timeStr = Self.compactTimeRange(
                    start: draft.startDate,
                    end: draft.endDate,
                    use24HourTime: use24HourTime,
                    timeZone: primaryTimeZone
                )
                (timeStr as NSString).draw(
                    in: NSRect(x: contentX, y: timeY, width: availableWidth, height: timeLineHeight),
                    withAttributes: timeAttrs
                )
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private func drawEventCard(
        placed: TaktPlacedTimedEvent,
        rect: NSRect,
        now: Date,
        px: CGFloat
    ) {
        let event = placed.event
        let tokens = theme.eventCardTokens(forBaseColor: event.color)
        let isPast = event.endDate <= now
        let isSelected = event.id == selectedEventID
        let isHovered = event.id == hoveredEventID
        let durationMinutes = max(0, placed.endMinute - placed.startMinute)

        let presentation = TaktEventCardPresentation.compute(
            for: event,
            durationMinutes: durationMinutes,
            cardWidth: rect.width,
            isPast: isPast
        )

        let baseOpacity = CGFloat(presentation.cardOpacity)
        let alpha: CGFloat = (isPast && !event.isDeclined && !isSelected && !isHovered)
            ? min(1.0, baseOpacity * 1.18)
            : baseOpacity
        let isUltraShort = rect.height < 18
        let radius: CGFloat = rect.height < 14
            ? min(Self.eventCardCornerRadius, max(3, rect.height / 3))
            : Self.eventCardCornerRadius

        // Cutout border separating overlapping / staggered cards crisply (Notion Calendar style).
        if placed.isStaggeredOverlay || placed.zIndex > 0 {
            let cutoutRect = rect.insetBy(dx: -1.5, dy: -1.5)
            let cutoutColor = theme.isDark
                ? theme.bgCanvas.nsColor
                : NSColor(srgbRed: 252.0 / 255.0, green: 252.0 / 255.0, blue: 252.0 / 255.0, alpha: 1.0)
            cutoutColor.setFill()
            NSBezierPath(roundedRect: cutoutRect, xRadius: radius + 1.5, yRadius: radius + 1.5).fill()
        }

        let cardPath = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        // Selection shadow (`0 2px 8px rgba(0,0,0,0.28)`) or subtle hover micro-shadow elevation.
        if isSelected && !event.isDeclined {
            NSGraphicsContext.saveGraphicsState()
            selectedShadow.set()
            tokens.fillSelected.nsColor.withAlphaComponent(alpha).setFill()
            cardPath.fill()
            NSGraphicsContext.restoreGraphicsState()
        } else if event.isDeclined {
            // Transparent fill for declined cards.
        } else {
            let fillToken: TaktColor
            if event.isOutOfOffice {
                fillToken = tokens.outOfOfficeFill
            } else if event.isFocusTime {
                fillToken = tokens.focusFill
            } else if isHovered {
                fillToken = tokens.fillHover
            } else {
                fillToken = tokens.fillDefault
            }
            if isHovered {
                NSGraphicsContext.saveGraphicsState()
                hoverShadow.set()
                fillToken.nsColor.withAlphaComponent(alpha).setFill()
                cardPath.fill()
                NSGraphicsContext.restoreGraphicsState()
            } else {
                fillToken.nsColor.withAlphaComponent(alpha).setFill()
                cardPath.fill()
            }
        }

        // Clipped surface patterns & left accent bar.
        NSGraphicsContext.saveGraphicsState()
        cardPath.addClip()

        if presentation.useHatching {
            drawDiagonalStripes(
                in: rect,
                color: tokens.outOfOfficeHatch.nsColor.withAlphaComponent(tokens.outOfOfficeHatch.alpha * alpha),
                stripeWidth: 2,
                pitch: 8
            )
        } else if presentation.useTentativeStripes {
            drawDiagonalStripes(
                in: rect,
                color: tokens.tentativeStripe.nsColor.withAlphaComponent(tokens.tentativeStripe.alpha * alpha),
                stripeWidth: 2,
                pitch: 6
            )
        }

        // Flush 3 pt left accent bar clipped directly inside `cardPath` matching rounded left corners.
        if !event.isDeclined {
            let barBaseToken = event.hasEventColorOverride
                ? theme.eventCardTokens(forBaseColor: event.calendarColor).bar
                : tokens.bar
            let accentBarToken = theme.isDark
                ? barBaseToken
                : barBaseToken.mixed(with: .white, amount: 0.42)
            let barColor: NSColor
            if event.isOutOfOffice {
                barColor = tokens.outOfOfficeBar.nsColor.withAlphaComponent(alpha)
            } else if presentation.useTentativeStripes {
                barColor = accentBarToken.nsColor.withAlphaComponent(0.50 * alpha)
            } else {
                barColor = accentBarToken.nsColor.withAlphaComponent(alpha)
            }
            barColor.setFill()
            NSRect(
                x: rect.minX,
                y: rect.minY,
                width: TaktMetrics.eventAccentBarWidth,
                height: rect.height
            ).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        // Border stroke: refined matte resting cards omit heavy outer stroke.
        let borderWidth: CGFloat
        let borderColor: NSColor
        if isSelected {
            borderWidth = 1.5
            borderColor = tokens.borderSelected.nsColor.withAlphaComponent(alpha)
        } else if isHovered && !event.isDeclined {
            borderWidth = px
            borderColor = tokens.borderHover.nsColor.withAlphaComponent(alpha * 0.78)
        } else if event.isDeclined || presentation.useDashedBorder {
            borderWidth = px
            borderColor = tokens.borderDefault.nsColor.withAlphaComponent(alpha * 0.78)
        } else {
            borderWidth = 0
            borderColor = .clear
        }

        if borderWidth > 0 {
            let borderPath = NSBezierPath(
                roundedRect: rect.insetBy(dx: borderWidth / 2, dy: borderWidth / 2),
                xRadius: radius,
                yRadius: radius
            )
            borderPath.lineWidth = borderWidth
            if presentation.useDashedBorder && !isSelected {
                borderPath.setLineDash([4, 3], count: 2, phase: 0)
            }
            borderColor.setStroke()
            borderPath.stroke()
        }

        // Title & metadata text colors.
        let titleColor: NSColor = event.isOutOfOffice
            ? theme.textSecondary.nsColor.withAlphaComponent(alpha)
            : tokens.textTitle.nsColor.withAlphaComponent(alpha)
        let metaColor: NSColor = event.isOutOfOffice
            ? theme.textMuted.nsColor.withAlphaComponent(alpha)
            : tokens.textMeta.nsColor.withAlphaComponent(alpha)

        let isBusyMultiDay = days.count > 9
        let leftPadding: CGFloat
        let rightPadding: CGFloat
        if rect.width < 52 {
            leftPadding = TaktMetrics.eventAccentBarWidth + 3
            rightPadding = 2
        } else if isBusyMultiDay && rect.width < 88 {
            leftPadding = TaktMetrics.eventAccentBarWidth + 3.5
            rightPadding = 3
        } else if isUltraShort {
            leftPadding = TaktMetrics.eventAccentBarWidth + 4
            rightPadding = 3
        } else {
            leftPadding = presentation.isCompact
                ? (TaktMetrics.eventAccentBarWidth + 4.5)
                : (TaktMetrics.eventAccentBarWidth + 5)
            rightPadding = 4
        }
        var contentX = rect.minX + leftPadding
        var availableWidth = max(0, rect.maxX - rightPadding - contentX)

        // Clip all text, glyphs, and badges strictly inside the rounded card path.
        NSGraphicsContext.saveGraphicsState()
        cardPath.addClip()

        // Leading special-type glyph (`headphones` for Focus Time, `nosign` for Out of Office).
        if presentation.showFocusGlyph || presentation.showOutOfOfficeGlyph {
            let symbolName = presentation.showFocusGlyph ? "headphones" : "nosign"
            let glyphSize: CGFloat = isUltraShort ? min(9, max(7, rect.height - 2)) : 10.5
            if availableWidth >= glyphSize + 4 {
                let glyphY = (presentation.isCompact || isUltraShort)
                    ? rect.midY - glyphSize / 2
                    : rect.minY + 6
                if let tinted = TimeGridRenderCache.tintedSymbol(name: symbolName, pointSize: glyphSize, color: metaColor) {
                    tinted.draw(in: NSRect(x: contentX, y: glyphY, width: glyphSize, height: glyphSize))
                }
                contentX += glyphSize + 4
                availableWidth = max(0, rect.maxX - rightPadding - contentX)
            }
        }

        let strikeRaw = presentation.useStrikethrough ? NSUnderlineStyle.single.rawValue : 0

        if (presentation.isCompact || isUltraShort) && !(rect.width < 48 && rect.height >= 42) {
            // Strictly single-line `Title` + start time; ultra-short cards use tight centered typography.
            let startText = TimeGridRenderCache.compactStartTime(
                date: event.startDate,
                use24HourTime: use24HourTime,
                timeZone: primaryTimeZone
            )
            let activeTitleFont: NSFont
            let activeTimeFont: NSFont
            if isUltraShort {
                if rect.height < 12 {
                    activeTitleFont = Self.ultraShortTinyTitleFont
                    activeTimeFont = Self.ultraShortTinyTimeFont
                } else if rect.height < 15 {
                    activeTitleFont = Self.ultraShortSmallTitleFont
                    activeTimeFont = Self.ultraShortSmallTimeFont
                } else {
                    activeTitleFont = Self.ultraShortMedTitleFont
                    activeTimeFont = Self.ultraShortMedTimeFont
                }
                ultraShortTitleAttrs[.font] = activeTitleFont
                ultraShortTitleAttrs[.foregroundColor] = titleColor
                ultraShortTitleAttrs[.strikethroughStyle] = strikeRaw
                ultraShortTimeAttrs[.font] = activeTimeFont
                ultraShortTimeAttrs[.foregroundColor] = metaColor
            } else {
                activeTitleFont = TaktTypography.eventCompactTitleNSFont
                activeTimeFont = TaktTypography.eventTimeNSFont
                compactTitleAttrs[.foregroundColor] = titleColor
                compactTitleAttrs[.strikethroughStyle] = strikeRaw
                inlineTimeAttrs[.foregroundColor] = metaColor
            }
            let activeTitleAttrs = isUltraShort ? ultraShortTitleAttrs : compactTitleAttrs
            let activeTimeAttrs = isUltraShort ? ultraShortTimeAttrs : inlineTimeAttrs
            let timeSize = (startText as NSString).size(withAttributes: activeTimeAttrs)
            let minTitleWidth: CGFloat = isBusyMultiDay ? 44 : (isUltraShort ? 32 : 38)
            let showInlineTime = availableWidth >= timeSize.width + minTitleWidth
            let rawTitleWidth = (event.title as NSString).size(withAttributes: activeTitleAttrs).width
            let titleWidth = showInlineTime
                ? min(ceil(rawTitleWidth), max(0, availableWidth - timeSize.width - 5))
                : availableWidth
            let titleHeight = Self.lineHeight(for: activeTitleFont)
            let textY = rect.midY - titleHeight / 2
            (event.title as NSString).draw(
                in: NSRect(x: contentX, y: textY, width: titleWidth, height: titleHeight),
                withAttributes: activeTitleAttrs
            )

            if showInlineTime {
                let timeHeight = Self.lineHeight(for: activeTimeFont)
                let drawTimeHeight = max(timeSize.height, timeHeight)
                let timeX = contentX + titleWidth + 5
                let timeRect = NSRect(
                    x: timeX,
                    y: rect.midY - drawTimeHeight / 2,
                    width: timeSize.width,
                    height: drawTimeHeight
                )
                (startText as NSString).draw(in: timeRect, withAttributes: activeTimeAttrs)
            }
        } else {
            // Standard card (`>= 45 min` or `31...44 min` without badges).
            var badgeCount = 0
            if presentation.showPrivateBadge { badgeCount += 1 }
            if presentation.showVideoBadge { badgeCount += 1 }
            if presentation.showRecurringBadge { badgeCount += 1 }

            let badgeSize: CGFloat = 10
            let badgeGap: CGFloat = 3
            let rawTrailingWidth = badgeCount > 0
                ? CGFloat(badgeCount) * badgeSize + CGFloat(badgeCount - 1) * badgeGap + 4
                : 0
            let showBadges = badgeCount > 0 && availableWidth >= rawTrailingWidth + 24
            let trailingWidth = showBadges ? rawTrailingWidth : 0

            let titleWidth = max(0, availableWidth - trailingWidth)
            let titleLineHeight = Self.lineHeight(for: TaktTypography.eventTitleNSFont)
            let timeLineHeight = Self.lineHeight(for: TaktTypography.eventTimeNSFont)
            let topPad: CGFloat = 3.5
            let bottomPad: CGFloat = 2.5
            let lineGap: CGFloat = 0
            let titleDrawHeight: CGFloat
            let canWordWrap = rect.height >= 36 && rect.width >= 48
            let canCharWrap = rect.height >= 42 && rect.width < 48
            if canWordWrap || canCharWrap {
                wrappingTitleAttrs[.paragraphStyle] = canCharWrap ? Self.charWrappingStyle : Self.wrappingStyle
                wrappingTitleAttrs[.foregroundColor] = titleColor
                wrappingTitleAttrs[.strikethroughStyle] = strikeRaw
                let maxTitleHeight = max(titleLineHeight, rect.height - topPad - bottomPad - timeLineHeight - lineGap)
                let measured = (event.title as NSString).boundingRect(
                    with: NSSize(width: titleWidth, height: maxTitleHeight),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: wrappingTitleAttrs
                )
                titleDrawHeight = min(maxTitleHeight, max(titleLineHeight, ceil(measured.height)))
                (event.title as NSString).draw(
                    with: NSRect(x: contentX, y: rect.minY + topPad, width: titleWidth, height: titleDrawHeight),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: wrappingTitleAttrs
                )
            } else {
                titleAttrs[.foregroundColor] = titleColor
                titleAttrs[.strikethroughStyle] = strikeRaw
                titleDrawHeight = titleLineHeight
                (event.title as NSString).draw(
                    in: NSRect(x: contentX, y: rect.minY + topPad, width: titleWidth, height: titleDrawHeight),
                    withAttributes: titleAttrs
                )
            }

            // Trailing micro-badges (`video.fill`, `lock.fill`, `repeat`).
            if showBadges {
                var badgeX = rect.maxX - rightPadding - badgeSize
                if presentation.showPrivateBadge {
                    if let tinted = TimeGridRenderCache.tintedSymbol(name: "lock.fill", pointSize: badgeSize, color: metaColor) {
                        tinted.draw(in: NSRect(x: badgeX, y: rect.minY + 7, width: badgeSize, height: badgeSize))
                    }
                    badgeX -= badgeSize + badgeGap
                }
                if presentation.showVideoBadge {
                    if let tinted = TimeGridRenderCache.tintedSymbol(name: "video.fill", pointSize: badgeSize, color: metaColor) {
                        tinted.draw(in: NSRect(x: badgeX, y: rect.minY + 7, width: badgeSize, height: badgeSize))
                    }
                    badgeX -= badgeSize + badgeGap
                }
                if presentation.showRecurringBadge {
                    let recName = "repeat"
                    if let tinted = TimeGridRenderCache.tintedSymbol(name: recName, pointSize: badgeSize, color: metaColor) {
                        tinted.draw(in: NSRect(x: badgeX, y: rect.minY + 7, width: badgeSize, height: badgeSize))
                    }
                }
            }

            let timeY = rect.minY + topPad + titleDrawHeight + lineGap
            if timeY + timeLineHeight <= rect.maxY - bottomPad {
                let timeStr = Self.compactTimeRange(
                    start: event.startDate,
                    end: event.endDate,
                    use24HourTime: use24HourTime,
                    timeZone: primaryTimeZone
                )
                timeAttrs[.foregroundColor] = metaColor
                (timeStr as NSString).draw(
                    in: NSRect(x: contentX, y: timeY, width: availableWidth, height: timeLineHeight),
                    withAttributes: timeAttrs
                )
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawDiagonalStripes(in rect: NSRect, color: NSColor, stripeWidth: CGFloat, pitch: CGFloat) {
        guard pitch.isFinite, pitch > 0,
              rect.width.isFinite, rect.height.isFinite,
              rect.width > 0, rect.height > 0,
              rect.origin.x.isFinite, rect.origin.y.isFinite else { return }
        let path = NSBezierPath()
        let span = rect.height + rect.width
        guard span.isFinite, span / pitch <= 10_000 else { return }
        var offset: CGFloat = -rect.height
        while offset < span {
            path.move(to: NSPoint(x: rect.minX + offset, y: rect.maxY))
            path.line(to: NSPoint(x: rect.minX + offset + rect.height, y: rect.minY))
            offset += pitch
        }
        path.lineWidth = stripeWidth
        color.setStroke()
        path.stroke()
    }

    // MARK: - Pointer, Hover, Context Menu & Direct Manipulation

    private func hitTestPlaced(at point: NSPoint) -> (event: TaktPlacedTimedEvent, zone: EventHitZone)? {
        guard !days.isEmpty, !placedByRenderDay.isEmpty,
              point.x.isFinite, point.y.isFinite, panOffsetX.isFinite else { return nil }
        let canvasPoint = NSPoint(x: point.x + panOffsetX, y: point.y)
        let ratio = canvasPoint.x / columnWidth
        guard ratio.isFinite, abs(ratio) < Double(Int.max / 2) else { return nil }
        let visibleCol = Int(floor(ratio))
        let renderIdx = visibleCol + bufferDayCount
        guard placedByRenderDay.indices.contains(renderIdx) else { return nil }
        let placed = TaktGridLayoutEngine.hitTest(at: canvasPoint, placedEvents: placedByRenderDay[renderIdx])
        guard let hit = placed else { return nil }
        return (hit.event, effectiveHitZone(for: hit.event, zone: hit.zone))
    }

    private func effectiveHitZone(for placed: TaktPlacedTimedEvent, zone: EventHitZone) -> EventHitZone {
        let geom = currentGeometry
        switch zone {
        case .topEdge:
            let dayStart = geom.date(forDayIndex: placed.dayIndex, minuteOffset: 0)
            return placed.event.startDate < dayStart ? .interior : .topEdge
        case .bottomEdge:
            let dayEnd = geom.date(
                forDayIndex: placed.dayIndex,
                minuteOffset: geom.dayDurationMinutes(forDayIndex: placed.dayIndex)
            )
            return placed.event.endDate > dayEnd ? .interior : .bottomEdge
        case .interior:
            return .interior
        }
    }

    internal func hitTestEventForTesting(at point: NSPoint) -> (id: String, zone: EventHitZone)? {
        guard let hit = hitTestPlaced(at: point) else { return nil }
        return (hit.event.event.id, hit.zone)
    }

    internal func handleContainerScrolled() {
        guard let window, window.isKeyWindow else {
            cancelActiveInteraction(clearHover: true)
            return
        }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if isInteracting {
            applyDragUpdate(at: point, modifiers: NSEvent.modifierFlags)
            return
        }
        guard visibleRect.contains(point) else {
            clearHoverAndResetCursor()
            return
        }
        updateHoverAndCursor(at: point, modifiers: NSEvent.modifierFlags)
    }

    private func updateHoverAndCursor(at point: NSPoint, modifiers: NSEvent.ModifierFlags) {
        let hit = hitTestPlaced(at: point)
        let newHoverID = hit?.event.event.id
        if newHoverID != hoveredEventID {
            hoveredEventID = newHoverID
            needsDisplay = true
        }

        switch hit?.zone {
        case .topEdge, .bottomEdge:
            NSCursor.resizeUpDown.set()
            didSetNonArrowCursor = true
        case .interior:
            NSCursor.pointingHand.set()
            didSetNonArrowCursor = true
        case .none:
            if isAvailabilityMode || modifiers.contains(.shift) {
                NSCursor.crosshair.set()
                didSetNonArrowCursor = true
            } else if didSetNonArrowCursor {
                NSCursor.arrow.set()
                didSetNonArrowCursor = false
            }
        }
    }

    private func clearHoverAndResetCursor() {
        if hoveredEventID != nil {
            hoveredEventID = nil
            needsDisplay = true
        }
        if didSetNonArrowCursor {
            NSCursor.arrow.set()
            didSetNonArrowCursor = false
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        guard case .idle = interaction else { return }
        let point = convert(event.locationInWindow, from: nil)
        updateHoverAndCursor(at: point, modifiers: event.modifierFlags)
    }

    public override func mouseExited(with event: NSEvent) {
        guard case .idle = interaction else { return }
        clearHoverAndResetCursor()
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = hitTestPlaced(at: point) else { return nil }
        callbacks.onSelectTaktEvent?(hit.event.event)
        callbacks.onSelectEvent?(hit.event.event.asTimeGridEvent)
        return TaktEventContextMenuBuilder.buildMenu(
            for: hit.event.event,
            availableCalendars: availableCalendars,
            theme: theme,
            handlers: menuHandlers
        )
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let geom = currentGeometry
        let snap = snapGranularity(for: event.modifierFlags)

        if let hit = hitTestPlaced(at: point) {
            let placed = hit.event
            callbacks.onSelectTaktEvent?(placed.event)
            callbacks.onSelectEvent?(placed.event.asTimeGridEvent)
            if event.clickCount == 2 { return }
            guard !placed.event.isReadOnly else { return }

            switch hit.zone {
            case .topEdge:
                interaction = .resizingTop(
                    event: placed.event,
                    dayIndex: placed.dayIndex,
                    originalStartMinute: placed.startMinute,
                    originalEndMinute: placed.endMinute,
                    fixedEndDate: placed.event.endDate,
                    currentStartMinute: placed.startMinute
                )
                NSCursor.resizeUpDown.set()
                didSetNonArrowCursor = true
            case .bottomEdge:
                interaction = .resizingBottom(
                    event: placed.event,
                    dayIndex: placed.dayIndex,
                    originalStartMinute: placed.startMinute,
                    originalEndMinute: placed.endMinute,
                    fixedStartDate: placed.event.startDate,
                    currentEndMinute: placed.endMinute
                )
                NSCursor.resizeUpDown.set()
                didSetNonArrowCursor = true
            case .interior:
                let sliceDuration = max(snap.rawValue, placed.endMinute - placed.startMinute)
                let pointerMinute = geom.minuteOffset(forY: point.y, dayIndex: placed.dayIndex, snap: .fiveMinutes)
                let rawGrabOffset = pointerMinute - placed.startMinute
                let grabOffset = max(0, min(sliceDuration, rawGrabOffset))
                let sliceStartDate = geom.date(forDayIndex: placed.dayIndex, minuteOffset: placed.startMinute)
                let isMultiDay = placed.event.endDate.timeIntervalSince(placed.event.startDate) > TimeInterval(sliceDuration * 60 + 60)
                let isDuplicate = event.modifierFlags.contains(.option)
                interaction = .moving(
                    event: placed.event,
                    originDay: placed.dayIndex,
                    originStartMinute: placed.startMinute,
                    originEndMinute: placed.endMinute,
                    originalSliceStartDate: sliceStartDate,
                    grabOffsetMinutes: grabOffset,
                    sliceDurationMinutes: sliceDuration,
                    isMultiDay: isMultiDay,
                    currentDay: placed.dayIndex,
                    currentStartMinute: placed.startMinute,
                    isDuplicate: isDuplicate
                )
                (isDuplicate ? NSCursor.dragCopy : NSCursor.closedHand).set()
                didSetNonArrowCursor = true
            }
        } else {
            callbacks.onSelectTaktEvent?(nil)
            callbacks.onSelectEvent?(nil)
            let dayIdx = geom.dayIndex(forX: point.x + panOffsetX)
            let dayDuration = geom.dayDurationMinutes(forDayIndex: dayIdx)
            let minute = geom.minuteOffset(forY: point.y, dayIndex: dayIdx, snap: snap)
            let range = Self.clampedCreateRange(
                anchorMinute: minute,
                currentMinute: minute + snap.rawValue,
                snapMinutes: snap.rawValue,
                dayDurationMinutes: dayDuration
            )
            if isAvailabilityMode || event.modifierFlags.contains(.shift) {
                createDragStartPoint = nil
                didDragCreate = false
                interaction = .selectingAvailability(dayIndex: dayIdx, anchorMinute: range.start, currentMinute: range.end)
            } else if event.clickCount == 2 {
                let doubleClickRange = Self.clampedCreateRange(
                    anchorMinute: minute,
                    currentMinute: minute + 30,
                    snapMinutes: snap.rawValue,
                    dayDurationMinutes: dayDuration
                )
                let startDate = geom.date(forDayIndex: dayIdx, minuteOffset: doubleClickRange.start)
                let endDate = geom.date(forDayIndex: dayIdx, minuteOffset: doubleClickRange.end)
                callbacks.onCreateEvent?(startDate, endDate)
                return
            } else {
                createDragStartPoint = point
                didDragCreate = false
                interaction = .creating(anchorDay: dayIdx, anchorMinute: range.start, currentDay: dayIdx, currentMinute: range.end)
                hideDragPreviewLayer()
                return
            }
        }

        updateDragPreviewLayer(snap: snap)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isInteracting else { return }
        autoscroll(with: event)
        let point = convert(event.locationInWindow, from: nil)
        if case .creating = interaction, !didDragCreate {
            if let start = createDragStartPoint {
                let dist = hypot(point.x - start.x, point.y - start.y)
                let startDay = currentGeometry.dayIndex(forX: start.x + panOffsetX)
                let curDay = currentGeometry.dayIndex(forX: point.x + panOffsetX)
                if dist < 6 && curDay == startDay {
                    return
                }
            }
            didDragCreate = true
        }
        applyDragUpdate(at: point, modifiers: event.modifierFlags)
    }

    public override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard let windowPoint = window?.mouseLocationOutsideOfEventStream else { return }
        let point = convert(windowPoint, from: nil)
        if case .idle = interaction {
            if visibleRect.contains(point) {
                updateHoverAndCursor(at: point, modifiers: event.modifierFlags)
            }
        } else {
            applyDragUpdate(at: point, modifiers: event.modifierFlags)
        }
    }

    public override func mouseUp(with event: NSEvent) {
        let shouldCreate = didDragCreate
        defer {
            interaction = .idle
            createDragStartPoint = nil
            didDragCreate = false
            hideDragPreviewLayer()
            NSCursor.arrow.set()
            didSetNonArrowCursor = false
        }

        let geom = currentGeometry
        let snap = snapGranularity(for: event.modifierFlags)

        switch interaction {
        case .idle:
            break

        case .creating(let anchorDay, let anchorMin, let currentDay, let currentMin):
            guard shouldCreate else { break }
            let durations = visibleDayDurationsMinutes(geom: geom)
            let span = Self.clampedCreateSpan(
                anchorDay: anchorDay,
                anchorMinute: anchorMin,
                currentDay: currentDay,
                currentMinute: currentMin,
                dayDurationsMinutes: durations,
                snapMinutes: snap.rawValue
            )
            let startDate = geom.date(forDayIndex: span.startDay, minuteOffset: span.startMinute)
            let endDate = geom.date(forDayIndex: span.endDay, minuteOffset: span.endMinute)
            callbacks.onCreateEvent?(startDate, endDate)

        case .moving(let movedEvent, _, _, _, let origSliceStart, _, _, _, let currentDay, let currentStartMin, let isDuplicate):
            let targetSliceStart = geom.date(forDayIndex: currentDay, minuteOffset: currentStartMin)
            let moved = Self.movedEventDates(
                originalStart: movedEvent.startDate,
                originalEnd: movedEvent.endDate,
                originalSliceStart: origSliceStart,
                targetSliceStart: targetSliceStart
            )
            if isDuplicate {
                callbacks.onDuplicateTaktEvent?(movedEvent, moved.start, moved.end)
                callbacks.onDuplicateEvent?(movedEvent.asTimeGridEvent, moved.start, moved.end)
            } else if moved.start != movedEvent.startDate || moved.end != movedEvent.endDate {
                callbacks.onMoveTaktEvent?(movedEvent, moved.start, moved.end)
                callbacks.onMoveEvent?(movedEvent.asTimeGridEvent, moved.start, moved.end)
            }

        case .resizingTop(let resizedEvent, let dayIdx, _, _, let fixedEndDate, let currentStartMin):
            let candidateStart = geom.date(forDayIndex: dayIdx, minuteOffset: currentStartMin)
            let startDate = Self.clampedResizeTopDate(
                candidateStart: candidateStart,
                fixedEnd: fixedEndDate,
                snapMinutes: snap.rawValue
            )
            if startDate != resizedEvent.startDate {
                callbacks.onResizeTaktEvent?(resizedEvent, startDate, fixedEndDate)
                callbacks.onResizeEvent?(resizedEvent.asTimeGridEvent, startDate, fixedEndDate)
            }

        case .resizingBottom(let resizedEvent, let dayIdx, _, _, let fixedStartDate, let currentEndMin):
            let candidateEnd = geom.date(forDayIndex: dayIdx, minuteOffset: currentEndMin)
            let endDate = Self.clampedResizeBottomDate(
                candidateEnd: candidateEnd,
                fixedStart: fixedStartDate,
                snapMinutes: snap.rawValue
            )
            if endDate != resizedEvent.endDate {
                callbacks.onResizeTaktEvent?(resizedEvent, fixedStartDate, endDate)
                callbacks.onResizeEvent?(resizedEvent.asTimeGridEvent, fixedStartDate, endDate)
            }

        case .selectingAvailability(let dayIdx, let anchorMin, let currentMin):
            let dayDuration = geom.dayDurationMinutes(forDayIndex: dayIdx)
            let range = Self.clampedCreateRange(
                anchorMinute: anchorMin,
                currentMinute: currentMin,
                snapMinutes: snap.rawValue,
                dayDurationMinutes: dayDuration
            )
            let startDate = geom.date(forDayIndex: dayIdx, minuteOffset: range.start)
            let endDate = geom.date(forDayIndex: dayIdx, minuteOffset: range.end)
            let formatted = AvailabilityFormatter.format(startDate: startDate, endDate: endDate, timeZone: primaryTimeZone)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(formatted, forType: .string)
            callbacks.onCopyAvailability?(formatted, startDate, endDate)
        }
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape cancels active drag/resize/create.
            if cancelActiveInteraction(clearHover: false) {
                return
            }
            super.keyDown(with: event)
            return
        }
        super.keyDown(with: event)
    }

    @discardableResult
    internal func cancelActiveInteraction(clearHover: Bool = false) -> Bool {
        let wasInteracting = isInteracting
        if wasInteracting {
            interaction = .idle
            createDragStartPoint = nil
            didDragCreate = false
            hideDragPreviewLayer()
            NSCursor.arrow.set()
            didSetNonArrowCursor = false
        }
        if clearHover {
            clearHoverAndResetCursor()
        }
        return wasInteracting
    }

    private func applyDragUpdate(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let geom = currentGeometry
        let snap = snapGranularity(for: modifiers)
        let dayIdx = geom.dayIndex(forX: point.x + panOffsetX)

        switch interaction {
        case .idle:
            return
        case .creating(let anchorDay, let anchorMin, _, _):
            let anchorDuration = geom.dayDurationMinutes(forDayIndex: anchorDay)
            let minInCurrentDay = geom.minuteOffset(forY: point.y, dayIndex: dayIdx, snap: snap)
            interaction = .creating(
                anchorDay: anchorDay,
                anchorMinute: max(0, min(anchorDuration, anchorMin)),
                currentDay: dayIdx,
                currentMinute: minInCurrentDay
            )
        case .moving(
            let ev,
            let originDay,
            let originStart,
            let originEnd,
            let origSliceStart,
            let grabOffset,
            let sliceDuration,
            let isMultiDay,
            _,
            _,
            _
        ):
            let dayDuration = geom.dayDurationMinutes(forDayIndex: dayIdx)
            let snappedStart = Self.clampedMoveStartMinute(
                pointerY: point.y,
                grabOffsetMinutes: grabOffset,
                durationMinutes: isMultiDay ? snap.rawValue : sliceDuration,
                hourHeight: hourHeight,
                dayDurationMinutes: dayDuration,
                snap: snap
            )
            let isDuplicate = modifiers.contains(.option)
            interaction = .moving(
                event: ev,
                originDay: originDay,
                originStartMinute: originStart,
                originEndMinute: originEnd,
                originalSliceStartDate: origSliceStart,
                grabOffsetMinutes: grabOffset,
                sliceDurationMinutes: sliceDuration,
                isMultiDay: isMultiDay,
                currentDay: dayIdx,
                currentStartMinute: snappedStart,
                isDuplicate: isDuplicate
            )
            (isDuplicate ? NSCursor.dragCopy : NSCursor.closedHand).set()
            didSetNonArrowCursor = true
        case .resizingTop(let ev, let fixedDay, let origStart, let origEnd, let fixedEndDate, _):
            let minInFixedDay = geom.minuteOffset(forY: point.y, dayIndex: fixedDay, snap: snap)
            let clampedStart = Self.clampedResizeTopMinute(
                candidateMinute: minInFixedDay,
                fixedEndMinute: origEnd,
                snapMinutes: snap.rawValue
            )
            interaction = .resizingTop(
                event: ev,
                dayIndex: fixedDay,
                originalStartMinute: origStart,
                originalEndMinute: origEnd,
                fixedEndDate: fixedEndDate,
                currentStartMinute: clampedStart
            )
        case .resizingBottom(let ev, let fixedDay, let origStart, let origEnd, let fixedStartDate, _):
            let maxMin = geom.dayDurationMinutes(forDayIndex: fixedDay)
            let minInFixedDay = geom.minuteOffset(forY: point.y, dayIndex: fixedDay, snap: snap)
            let clampedEnd = Self.clampedResizeBottomMinute(
                candidateMinute: minInFixedDay,
                fixedStartMinute: origStart,
                snapMinutes: snap.rawValue,
                dayDurationMinutes: maxMin
            )
            interaction = .resizingBottom(
                event: ev,
                dayIndex: fixedDay,
                originalStartMinute: origStart,
                originalEndMinute: origEnd,
                fixedStartDate: fixedStartDate,
                currentEndMinute: clampedEnd
            )
        case .selectingAvailability(let fixedDay, let anchorMin, _):
            let minInFixedDay = geom.minuteOffset(forY: point.y, dayIndex: fixedDay, snap: snap)
            interaction = .selectingAvailability(dayIndex: fixedDay, anchorMinute: anchorMin, currentMinute: minInFixedDay)
        }

        updateDragPreviewLayer(snap: snap)
    }

    private func snapGranularity(for modifiers: NSEvent.ModifierFlags) -> SnapGranularity {
        modifiers.contains(.option) ? .fiveMinutes : .fifteenMinutes
    }

    private func visibleDayDurationsMinutes(geom: TimeGridGeometry) -> [Int] {
        days.indices.map { geom.dayDurationMinutes(forDayIndex: $0) }
    }

    private func updateDragPreviewLayer(snap: SnapGranularity) {
        let geom = currentGeometry
        var ghostSpec: (dayIndex: Int, startMin: Int, endMin: Int, color: TaktColor)?
        let previewSpec: (startDay: Int, endDay: Int, startMin: Int, endMin: Int, color: TaktColor, prefix: String, labelStart: Date, labelEnd: Date)?

        switch interaction {
        case .idle:
            previewSpec = nil
        case .creating(let anchorDay, let anchor, let currentDay, let current):
            guard didDragCreate else {
                hideDragPreviewLayer()
                return
            }
            let span = Self.clampedCreateSpan(
                anchorDay: anchorDay,
                anchorMinute: anchor,
                currentDay: currentDay,
                currentMinute: current,
                dayDurationsMinutes: visibleDayDurationsMinutes(geom: geom),
                snapMinutes: snap.rawValue
            )
            let sDate = geom.date(forDayIndex: span.startDay, minuteOffset: span.startMinute)
            let eDate = geom.date(forDayIndex: span.endDay, minuteOffset: span.endMinute)
            previewSpec = (span.startDay, span.endDay, span.startMinute, span.endMinute, theme.accent, "New Event", sDate, eDate)
        case .moving(let ev, let originDay, let originStart, let originEnd, let origSliceStart, _, let sliceDur, _, let day, let startMin, let isDup):
            let targetSliceStart = geom.date(forDayIndex: day, minuteOffset: startMin)
            let moved = Self.movedEventDates(
                originalStart: ev.startDate,
                originalEnd: ev.endDate,
                originalSliceStart: origSliceStart,
                targetSliceStart: targetSliceStart
            )
            ghostSpec = (originDay, originStart, originEnd, ev.color)
            previewSpec = (day, day, startMin, startMin + sliceDur, ev.color, isDup ? "Copy: \(ev.title)" : ev.title, moved.start, moved.end)
        case .resizingTop(let ev, let day, let origStart, let origEnd, let fixedEndDate, let startMin):
            let sDate = Self.clampedResizeTopDate(
                candidateStart: geom.date(forDayIndex: day, minuteOffset: startMin),
                fixedEnd: fixedEndDate,
                snapMinutes: snap.rawValue
            )
            ghostSpec = (day, origStart, origEnd, ev.color)
            previewSpec = (day, day, startMin, origEnd, ev.color, ev.title, sDate, fixedEndDate)
        case .resizingBottom(let ev, let day, let origStart, let origEnd, let fixedStartDate, let endMin):
            let eDate = Self.clampedResizeBottomDate(
                candidateEnd: geom.date(forDayIndex: day, minuteOffset: endMin),
                fixedStart: fixedStartDate,
                snapMinutes: snap.rawValue
            )
            ghostSpec = (day, origStart, origEnd, ev.color)
            previewSpec = (day, day, origStart, endMin, ev.color, ev.title, fixedStartDate, eDate)
        case .selectingAvailability(let day, let anchor, let current):
            let range = Self.clampedCreateRange(
                anchorMinute: anchor,
                currentMinute: current,
                snapMinutes: snap.rawValue,
                dayDurationMinutes: geom.dayDurationMinutes(forDayIndex: day)
            )
            let sDate = geom.date(forDayIndex: day, minuteOffset: range.start)
            let eDate = geom.date(forDayIndex: day, minuteOffset: range.end)
            previewSpec = (day, day, range.start, range.end, theme.eventPalette.teal, "Copy Free Slot", sDate, eDate)
        }

        guard let spec = previewSpec else {
            hideDragPreviewLayer()
            return
        }

        let rangeStr = Self.compactTimeRange(
            start: spec.labelStart,
            end: spec.labelEnd,
            use24HourTime: use24HourTime,
            timeZone: primaryTimeZone
        )
        let durationStr = Self.formattedDurationLabel(start: spec.labelStart, end: spec.labelEnd)
        let rangeText = "\(spec.prefix) · \(rangeStr)"
        let pillText = "\(rangeStr) · \(durationStr)"
        let tokens = theme.eventCardTokens(forBaseColor: spec.color)

        needsDisplay = true

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let rawScale = window?.backingScaleFactor ?? 2.0
        let scale = rawScale.isFinite && rawScale > 0 ? rawScale : 2.0
        let pillFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        let pillSize = (pillText as NSString).size(withAttributes: [.font: pillFont])
        let pillW = ceil(pillSize.width) + 14
        let pillH: CGFloat = 20
        let anchorX = CGFloat(spec.startDay) * geom.dayColumnWidth - panOffsetX + TaktMetrics.eventHorizontalInset
        let anchorY = (CGFloat(spec.startMin) / 60.0) * hourHeight
        let pillX = max(4, min(max(4, bounds.width - pillW - 4), anchorX + 4))
        let pillY = anchorY - pillH - 4 >= 2 ? (anchorY - pillH - 4) : (anchorY + 4)
        dragPillLayer.isHidden = false
        dragPillLayer.frame = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)
        dragPillLayer.backgroundColor = theme.bgElevated.withOpacity(0.96).cgColor
        dragPillLayer.borderColor = tokens.bar.withOpacity(0.55).cgColor
        dragPillTextLayer.contentsScale = scale
        dragPillTextLayer.foregroundColor = theme.textPrimary.cgColor
        dragPillTextLayer.string = pillText
        dragPillTextLayer.frame = CGRect(x: 4, y: (pillH - ceil(pillSize.height)) / 2, width: pillW - 8, height: ceil(pillSize.height))

        if let ghost = ghostSpec {
            let gx = CGFloat(ghost.dayIndex) * geom.dayColumnWidth - panOffsetX + TaktMetrics.eventHorizontalInset
            let gWidth = max(12, geom.dayColumnWidth - TaktMetrics.eventHorizontalInset * 2)
            let gy = (CGFloat(ghost.startMin) / 60.0) * hourHeight
            let gh = max(18, (CGFloat(ghost.endMin - ghost.startMin) / 60.0) * hourHeight)
            let ghostRect = CGRect(x: gx, y: gy, width: gWidth, height: gh)
            dragGhostLayer.isHidden = false
            dragGhostLayer.path = CGPath(
                roundedRect: ghostRect,
                cornerWidth: Self.eventCardCornerRadius,
                cornerHeight: Self.eventCardCornerRadius,
                transform: nil
            )
            dragGhostLayer.strokeColor = ghost.color.withOpacity(0.40).cgColor
        } else {
            dragGhostLayer.isHidden = true
        }

        if spec.startDay < spec.endDay {
            dragPreviewLayer.isHidden = true
            let sliceCount = spec.endDay - spec.startDay + 1
            guard sliceCount > 0, sliceCount <= 366 else {
                hideDragPreviewLayer()
                CATransaction.commit()
                return
            }
            let durations = visibleDayDurationsMinutes(geom: geom)
            let radius = Self.eventCardCornerRadius
            let rawScale = window?.backingScaleFactor ?? 2.0
            let scale = rawScale.isFinite && rawScale > 0 ? rawScale : 2.0

            while multiDayDragLayers.count < sliceCount {
                let sliceLayer = CALayer()
                sliceLayer.borderWidth = 1.5
                sliceLayer.contentsScale = scale
                layer?.addSublayer(sliceLayer)
                multiDayDragLayers.append(sliceLayer)
            }

            for (idx, sliceLayer) in multiDayDragLayers.enumerated() {
                guard idx < sliceCount else {
                    sliceLayer.isHidden = true
                    continue
                }
                let dayIdx = spec.startDay + idx
                let dayDur = durations.indices.contains(dayIdx) ? durations[dayIdx] : 1440
                let isFirst = idx == 0
                let isLast = idx == sliceCount - 1
                let sliceStart = isFirst ? spec.startMin : 0
                let sliceEnd = isLast ? max(15, spec.endMin) : dayDur

                let sx = CGFloat(dayIdx) * geom.dayColumnWidth - panOffsetX + TaktMetrics.eventHorizontalInset
                let sWidth = max(12, geom.dayColumnWidth - TaktMetrics.eventHorizontalInset * 2)
                let sy = (CGFloat(sliceStart) / 60.0) * hourHeight
                let sHeight = max(18, (CGFloat(max(15, sliceEnd - sliceStart)) / 60.0) * hourHeight)
                guard sx.isFinite, sy.isFinite, sWidth.isFinite, sHeight.isFinite else {
                    sliceLayer.isHidden = true
                    continue
                }

                sliceLayer.isHidden = false
                sliceLayer.opacity = 0.85
                sliceLayer.frame = CGRect(x: sx, y: sy, width: sWidth, height: sHeight)
                sliceLayer.backgroundColor = tokens.fillSelected.cgColor
                sliceLayer.borderColor = tokens.borderSelected.cgColor
                sliceLayer.cornerRadius = (isFirst || isLast) ? radius : 0
                if isFirst && !isLast {
                    sliceLayer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                } else if isLast && !isFirst {
                    sliceLayer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                } else {
                    sliceLayer.maskedCorners = []
                }

                if isFirst {
                    dragLabelLayer.removeFromSuperlayer()
                    sliceLayer.addSublayer(dragLabelLayer)
                    dragLabelLayer.contentsScale = scale
                    dragLabelLayer.foregroundColor = tokens.textTitle.cgColor
                    dragLabelLayer.string = rangeText
                    let labelY: CGFloat = sHeight < 24 ? max(1, (sHeight - 14) / 2) : 4
                    dragLabelLayer.frame = CGRect(x: 7, y: labelY, width: max(0, sWidth - 14), height: 15)
                }
            }
        } else {
            clearMultiDayDragLayers()
            let x = CGFloat(spec.startDay) * geom.dayColumnWidth - panOffsetX + TaktMetrics.eventHorizontalInset
            let width = max(12, geom.dayColumnWidth - TaktMetrics.eventHorizontalInset * 2)
            let y = (CGFloat(spec.startMin) / 60.0) * hourHeight
            let height = max(18, (CGFloat(spec.endMin - spec.startMin) / 60.0) * hourHeight)
            guard x.isFinite, y.isFinite, width.isFinite, height.isFinite else {
                dragPreviewLayer.isHidden = true
                CATransaction.commit()
                return
            }

            let rawScale = window?.backingScaleFactor ?? 2.0
            let scale = rawScale.isFinite && rawScale > 0 ? rawScale : 2.0
            dragPreviewLayer.isHidden = false
            dragPreviewLayer.opacity = 0.85
            dragPreviewLayer.frame = CGRect(x: x, y: y, width: width, height: height)
            dragPreviewLayer.backgroundColor = tokens.fillSelected.cgColor
            dragPreviewLayer.borderColor = tokens.borderSelected.cgColor
            dragLabelLayer.contentsScale = scale
            dragLabelLayer.foregroundColor = tokens.textTitle.cgColor
            dragLabelLayer.string = rangeText
            let labelY: CGFloat = height < 24 ? max(1, (height - 14) / 2) : 4
            dragLabelLayer.frame = CGRect(x: 7, y: labelY, width: max(0, width - 14), height: 15)
        }
        CATransaction.commit()
    }

    private func clearMultiDayDragLayers() {
        if dragLabelLayer.superlayer !== dragPreviewLayer {
            dragLabelLayer.removeFromSuperlayer()
            dragPreviewLayer.addSublayer(dragLabelLayer)
        }
        for sliceLayer in multiDayDragLayers {
            sliceLayer.removeFromSuperlayer()
        }
        multiDayDragLayers.removeAll()
    }

    internal func hideDragPreviewLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dragPreviewLayer.isHidden = true
        dragPillLayer.isHidden = true
        dragGhostLayer.isHidden = true
        clearMultiDayDragLayers()
        CATransaction.commit()
        needsDisplay = true
    }

    // MARK: - Tooltips & Accessibility

    private func scheduleOverlaySyncIfNeeded() {
        guard panOffsetX.isFinite, abs(panOffsetX - lastOverlayPanOffsetX) > 0.5 else { return }
        overlaySyncTimer?.invalidate()
        let timer = Timer(timeInterval: 0.12, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncTooltipsAndAccessibilityIfNeeded()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        overlaySyncTimer = timer
    }

    internal func syncTooltipsAndAccessibilityIfNeeded(force: Bool = false) {
        overlaySyncTimer?.invalidate()
        overlaySyncTimer = nil
        guard panOffsetX.isFinite else { return }
        if !force && abs(panOffsetX - lastOverlayPanOffsetX) <= 0.5 {
            return
        }
        lastOverlayPanOffsetX = panOffsetX
        overlayRefreshCount += 1
        rebuildTooltips()
        updateAccessibilityChildren()
    }

    internal func clearTooltips() {
        guard Thread.isMainThread else { return }
        tooltipTextByTag.removeAll()
        removeAllToolTips()
    }

    internal func rebuildTooltips() {
        clearTooltips()
        guard Thread.isMainThread else { return }
        guard bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0,
              panOffsetX.isFinite else { return }
        for dayEvents in placedByRenderDay {
            for placed in dayEvents {
                let rect = placed.frame.offsetBy(dx: -panOffsetX, dy: 0)
                guard rect.origin.x.isFinite,
                      rect.origin.y.isFinite,
                      rect.size.width.isFinite,
                      rect.size.height.isFinite else { continue }
                let clippedRect = rect.intersection(bounds)
                guard !clippedRect.isNull, !clippedRect.isEmpty,
                      clippedRect.width > 0, clippedRect.height > 0 else { continue }
                let timeStr = TimeGridRenderCache.timeRange(
                    start: placed.event.startDate,
                    end: placed.event.endDate,
                    use24HourTime: use24HourTime,
                    timeZone: primaryTimeZone
                )
                let tip = "\(placed.event.title)\n\(timeStr)"
                let tag = addToolTip(clippedRect, owner: self, userData: nil)
                tooltipTextByTag[tag] = tip
            }
        }
    }

    private func updateAccessibilityChildren() {
        let elements: [NSAccessibilityElement] = placedByRenderDay.flatMap { dayEvents in
            dayEvents.compactMap { placed -> NSAccessibilityElement? in
                let localFrame = placed.frame.offsetBy(dx: -panOffsetX, dy: 0)
                guard localFrame.origin.x.isFinite,
                      localFrame.origin.y.isFinite,
                      localFrame.size.width.isFinite,
                      localFrame.size.height.isFinite else { return nil }
                let element = NSAccessibilityElement()
                element.setAccessibilityParent(self)
                element.setAccessibilityRole(.button)
                let timeStr = TimeGridRenderCache.timeRange(
                    start: placed.event.startDate,
                    end: placed.event.endDate,
                    use24HourTime: use24HourTime,
                    timeZone: primaryTimeZone
                )
                element.setAccessibilityLabel("\(placed.event.title), \(timeStr)")
                let frameInScreen = window?.convertToScreen(convert(localFrame, to: nil)) ?? localFrame
                element.setAccessibilityFrame(frameInScreen)
                return element
            }
        }
        setAccessibilityChildren(elements)
    }
}

extension TimeGridCanvasView: NSViewToolTipOwner {
    @objc(view:stringForToolTip:point:userData:)
    public func view(
        _ view: NSView,
        stringForToolTip tag: NSView.ToolTipTag,
        point: NSPoint,
        userData data: UnsafeMutableRawPointer?
    ) -> String {
        guard view === self, let text = tooltipTextByTag[tag] else { return "" }
        return text
    }
}
