import AppKit
import CalendarCore

// MARK: - Shared Render Cache (Zero Per-Frame Allocation)

/// Main-actor cache for `DateFormatter`, `Calendar`, `NSParagraphStyle`, and tinted SF Symbols
/// shared across all time-grid AppKit views to eliminate per-frame churn during 60/120Hz panning.
@MainActor
internal enum TimeGridRenderCache {
    private struct FormatterKey: Hashable {
        let format: String
        let timeZone: TimeZone
    }

    private struct TintedSymbolKey: Hashable {
        let name: String
        let pointSize: CGFloat
        let colorRGBA: UInt32
    }

    private static var dateFormatters: [FormatterKey: DateFormatter] = [:]
    private static var calendars: [TimeZone: Calendar] = [:]
    private static var tintedSymbols: [TintedSymbolKey: NSImage] = [:]

    static let rightAlignedStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        return style
    }()

    static let centerAlignedStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        return style
    }()

    static let truncatingTailStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    static func gregorianCalendar(for timeZone: TimeZone) -> Calendar {
        if let cached = calendars[timeZone] {
            return cached
        }
        if calendars.count >= 32 {
            calendars.removeAll(keepingCapacity: true)
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        calendars[timeZone] = cal
        return cal
    }

    static func dateFormatter(format: String, timeZone: TimeZone) -> DateFormatter {
        let key = FormatterKey(format: format, timeZone: timeZone)
        if let cached = dateFormatters[key] {
            return cached
        }
        if dateFormatters.count >= 64 {
            dateFormatters.removeAll(keepingCapacity: true)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = gregorianCalendar(for: timeZone)
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        dateFormatters[key] = formatter
        return formatter
    }

    static func hourLabel(date: Date, use24HourTime: Bool, timeZone: TimeZone) -> String {
        dateFormatter(format: use24HourTime ? "HH:mm" : "h a", timeZone: timeZone).string(from: date)
    }

    static func timeLabel(date: Date, use24HourTime: Bool, timeZone: TimeZone) -> String {
        dateFormatter(format: use24HourTime ? "HH:mm" : "h:mm a", timeZone: timeZone).string(from: date)
    }

    static func compactStartTime(date: Date, use24HourTime: Bool, timeZone: TimeZone) -> String {
        if use24HourTime {
            return dateFormatter(format: "HH:mm", timeZone: timeZone).string(from: date)
        }
        let cal = gregorianCalendar(for: timeZone)
        let mins = cal.component(.minute, from: date)
        let fmt = mins == 0 ? "h a" : "h:mm a"
        return dateFormatter(format: fmt, timeZone: timeZone).string(from: date).uppercased()
    }

    static func nowBadgeLabel(date: Date, use24HourTime: Bool, timeZone: TimeZone) -> String {
        dateFormatter(format: use24HourTime ? "HH:mm" : "h:mma", timeZone: timeZone)
            .string(from: date)
            .uppercased()
    }

    static func timeRange(start: Date, end: Date, use24HourTime: Bool, timeZone: TimeZone) -> String {
        let fmt = dateFormatter(format: use24HourTime ? "HH:mm" : "h:mm a", timeZone: timeZone)
        return "\(fmt.string(from: start)) – \(fmt.string(from: end))"
    }

    static func timezoneAcronym(for timeZone: TimeZone, at date: Date) -> String {
        (timeZone.abbreviation(for: date) ?? "LOC").uppercased()
    }

    static func isWeekend(_ date: Date, calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 || weekday == 7
    }

    static func tintedSymbol(name: String, pointSize: CGFloat, color: NSColor) -> NSImage? {
        guard pointSize.isFinite, pointSize > 0 else { return nil }
        guard let rgba = rgbaKey(for: color) else {
            return renderTintedSymbol(name: name, pointSize: pointSize, color: color)
        }
        let key = TintedSymbolKey(name: name, pointSize: pointSize, colorRGBA: rgba)
        if let cached = tintedSymbols[key] {
            return cached
        }
        guard let rendered = renderTintedSymbol(name: name, pointSize: pointSize, color: color) else {
            return nil
        }
        if tintedSymbols.count >= 256 {
            tintedSymbols.removeAll(keepingCapacity: true)
        }
        tintedSymbols[key] = rendered
        return rendered
    }

    private static func rgbaKey(for color: NSColor) -> UInt32? {
        guard let srgb = color.usingColorSpace(.sRGB),
              srgb.redComponent.isFinite,
              srgb.greenComponent.isFinite,
              srgb.blueComponent.isFinite,
              srgb.alphaComponent.isFinite else { return nil }
        let r = UInt32(max(0, min(255, Int((srgb.redComponent * 255.0).rounded()))))
        let g = UInt32(max(0, min(255, Int((srgb.greenComponent * 255.0).rounded()))))
        let b = UInt32(max(0, min(255, Int((srgb.blueComponent * 255.0).rounded()))))
        let a = UInt32(max(0, min(255, Int((srgb.alphaComponent * 255.0).rounded()))))
        return (r << 24) | (g << 16) | (b << 8) | a
    }

    private static func renderTintedSymbol(name: String, pointSize: CGFloat, color: NSColor) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        let size = NSSize(width: pointSize, height: pointSize)
        return NSImage(size: size, flipped: false) { rect in
            symbol.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}

// MARK: - Pure Pan Physics & Axis-Lock State Machine

/// Pure velocity-aware snap math and axis-lock state machine for horizontal day panning.
internal enum TimeGridPanPhysics {
    enum AxisLock: Equatable, Sendable {
        case none
        case horizontal
        case vertical
    }

    enum AxisDecision: Equatable, Sendable {
        case swallow
        case passThrough
        case handleHorizontal
        case endHorizontalSnap
        case endHorizontalCancel
        case endMomentum
    }

    struct AxisState: Equatable, Sendable {
        var activeLock: AxisLock = .none
        var lastCommittedAxis: AxisLock = .none
        var suppressingMomentum: Bool = false

        mutating func reset() {
            activeLock = .none
            lastCommittedAxis = .none
            suppressingMomentum = false
        }
    }

    struct VelocitySample: Equatable, Sendable {
        let time: CFTimeInterval
        let deltaX: CGFloat
    }

    static let lockThreshold: CGFloat = 2.5
    static let lockAxisRatio: CGFloat = 1.15
    static let flickVelocityThreshold: CGFloat = 240
    static let velocityProjectionSeconds: CGFloat = 0.28
    static let minSnapDuration: TimeInterval = 0.11
    static let maxSnapDuration: TimeInterval = 0.24

    /// Evaluates one scroll-wheel event against the current axis-lock state and returns the action to take.
    static func advanceAxisState(
        _ state: inout AxisState,
        dx: CGFloat,
        dy: CGFloat,
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase
    ) -> AxisDecision {
        let isTouchStart = phase == .mayBegin || phase == .began
        let isTouchEnd = phase == .ended
        let isTouchCancel = phase == .cancelled
        let isMomentumEnd = momentumPhase == .ended || momentumPhase == .cancelled

        // A new physical two-finger gesture always cancels residual momentum suppression.
        if isTouchStart && momentumPhase == [] {
            state.reset()
        }

        // Ignore trailing momentum events after a horizontal snap has already been launched.
        if state.suppressingMomentum {
            if isMomentumEnd {
                state.reset()
                return .endMomentum
            }
            if momentumPhase != [] {
                return .swallow
            }
            // No momentum phase present (e.g., synthetic event after a gesture ended).
            state.reset()
        }

        // Preserve vertical lock across touch-end -> momentum handoff so diagonal momentum tails
        // cannot accidentally trigger a horizontal day pan.
        if state.activeLock == .none && phase == [] && momentumPhase == .began {
            if state.lastCommittedAxis == .vertical {
                state.activeLock = .vertical
                return .passThrough
            }
        }

        if state.activeLock == .none {
            if abs(dx) > lockThreshold && abs(dx) > abs(dy) * lockAxisRatio {
                state.activeLock = .horizontal
            } else if abs(dy) > lockThreshold && abs(dy) >= abs(dx) * lockAxisRatio {
                state.activeLock = .vertical
            } else {
                if isTouchCancel || isMomentumEnd {
                    state.reset()
                } else if isTouchEnd {
                    state.activeLock = .none
                }
                if abs(dx) > abs(dy) && abs(dx) > 0.5 {
                    return .swallow
                }
                return .passThrough
            }
        }

        if state.activeLock == .vertical {
            if isTouchCancel || isMomentumEnd {
                state.reset()
            } else if isTouchEnd {
                state.activeLock = .none
                state.lastCommittedAxis = .vertical
            }
            return .passThrough
        }

        // activeLock == .horizontal
        if isTouchCancel {
            state.reset()
            return .endHorizontalCancel
        }
        if isTouchEnd {
            state.activeLock = .none
            state.lastCommittedAxis = .horizontal
            state.suppressingMomentum = true
            return .endHorizontalSnap
        }
        if isMomentumEnd {
            state.reset()
            return .endHorizontalSnap
        }
        return .handleHorizontal
    }

    /// Computes horizontal pan velocity (pt/s, positive = toward later days) over the recent rolling window.
    static func computeVelocityX(
        samples: [VelocitySample],
        now: CFTimeInterval,
        windowSeconds: CFTimeInterval = 0.10
    ) -> CGFloat {
        guard now.isFinite, windowSeconds.isFinite, windowSeconds > 0 else { return 0 }
        let cutoff = now - windowSeconds
        let recent = samples.filter { $0.time.isFinite && $0.time >= cutoff && $0.time <= now }
        guard let first = recent.first, let last = recent.last else { return 0 }
        // If the pointer paused before release, treat velocity as zero rather than launching a stale flick.
        guard now - last.time <= 0.05 else { return 0 }
        let totalDelta = recent.reduce(CGFloat(0)) { $0 + ($1.deltaX.isFinite ? $1.deltaX : 0) }
        let span = max(now - first.time, last.time - first.time)
        if span <= 0.004 {
            // Very short burst fallback using nominal 60Hz frame interval.
            let raw = totalDelta / CGFloat(1.0 / 60.0)
            return raw.isFinite ? raw : 0
        }
        let velocity = totalDelta / CGFloat(span)
        return velocity.isFinite ? velocity : 0
    }

    /// Returns the snapped integer day shift (`-maxShift...maxShift`), honoring flick velocity
    /// so fast swipes advance or reverse even when dragged less than 50% of a column width.
    static func targetDayShift(
        panOffsetX: CGFloat,
        velocityX: CGFloat,
        columnWidth: CGFloat,
        maxShift: Int,
        flickVelocityThreshold: CGFloat = flickVelocityThreshold,
        velocityProjectionSeconds: CGFloat = velocityProjectionSeconds
    ) -> Int {
        guard columnWidth.isFinite, columnWidth > 0, maxShift > 0,
              panOffsetX.isFinite, velocityX.isFinite,
              flickVelocityThreshold.isFinite, velocityProjectionSeconds.isFinite else { return 0 }
        let currentPages = Double(panOffsetX / columnWidth)
        guard currentPages.isFinite else { return 0 }
        let bound = Double(maxShift) + 1.0
        let clampedCurrentPages = max(-bound, min(bound, currentPages))
        let baseShift = Int(clampedCurrentPages.rounded())
        let shift: Int

        if abs(velocityX) >= flickVelocityThreshold {
            let projectedPages = Double((panOffsetX + velocityX * velocityProjectionSeconds) / columnWidth)
            let clampedProjectedPages = projectedPages.isFinite ? max(-bound, min(bound, projectedPages)) : clampedCurrentPages
            let projectedShift = Int(clampedProjectedPages.rounded())
            if velocityX > 0 {
                shift = max(baseShift, projectedShift, Int(floor(clampedCurrentPages)) + 1)
            } else {
                shift = min(baseShift, projectedShift, Int(ceil(clampedCurrentPages)) - 1)
            }
        } else {
            shift = baseShift
        }

        return max(-maxShift, min(maxShift, shift))
    }

    static func snapDuration(distance: CGFloat, columnWidth: CGFloat) -> TimeInterval {
        guard distance.isFinite, columnWidth.isFinite, columnWidth > 0 else { return minSnapDuration }
        let colCount = Double(abs(distance) / max(1, columnWidth))
        guard colCount.isFinite else { return maxSnapDuration }
        return min(maxSnapDuration, max(minSnapDuration, 0.14 + 0.05 * colCount))
    }

    static func easeOutCubic(_ progress: Double) -> Double {
        guard progress.isFinite else { return 1.0 }
        let clamped = max(0, min(1, progress))
        return 1.0 - pow(1.0 - clamped, 3.0)
    }
}

/// Weak proxy target so `CADisplayLink` never creates a retain cycle with `TimeGridContainerView`.
@MainActor
private final class DisplayLinkProxy: NSObject {
    weak var owner: TimeGridContainerView?

    init(owner: TimeGridContainerView) {
        self.owner = owner
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.stepPanSnapAnimation(timestamp: link.timestamp)
    }
}

// MARK: - Container View

/// Composite AppKit container hosting:
/// - Pinned top-left timezone acronym header (`PST`)
/// - Day Column Header row (`34 pt` standard, `52 pt` with `Working Location` pills, hover pill,
///   single-click select date, double-click drill-down to Day view)
/// - Collapsible All-Day / Multi-Day strip (`0 pt` when empty, max 3 rows + `+N more`)
/// - Pinned left timezone gutter (`54 pt`, live red current-time badge)
/// - Scrollable `TimeGridCanvasView` with continuous 1:1 horizontal trackpad panning,
///   vertical axis-lock, velocity-aware snap-to-day deceleration, and launch scroll anchoring (`now - 2h`, clamped `07:00–15:00`).
@MainActor
public final class TimeGridContainerView: NSView {
    private struct ContainerLayoutKey: Equatable {
        let days: [Date]
        let events: [TaktGridEventItem]
        let hourHeight: CGFloat
        let primaryTimeZone: TimeZone
        let rightGutterFraction: CGFloat
    }

    private let timezoneHeaderView = TimezoneGutterHeaderView()
    private let dayHeaderView = DayHeaderRowView()
    private let dayCountStepperView = DayCountStepperView()
    private let allDayStripView = AllDayStripView()
    private let gutterView = TimeGutterView()
    private let scrollView = HorizontalPanInterceptingScrollView()
    private let canvasView = TimeGridCanvasView()

    private var gutterWidthConstraint: NSLayoutConstraint?
    private var dayHeaderHeightConstraint: NSLayoutConstraint?
    private var allDayHeightConstraint: NSLayoutConstraint?
    private var didPerformInitialScroll = false

    // Horizontal trackpad pan state
    private let bufferDayCount = 5
    private var panOffsetX: CGFloat = 0
    private var accumulatedPanShift: Int = 0
    private var axisState = TimeGridPanPhysics.AxisState()
    private var velocitySamples: [TimeGridPanPhysics.VelocitySample] = []
    nonisolated(unsafe) private var panSnapDisplayLink: CADisplayLink?
    private var panSnapStartOffset: CGFloat = 0
    private var panSnapTargetOffset: CGFloat = 0
    private var panSnapTargetShift: Int = 0
    private var panSnapStartTime: CFTimeInterval = 0
    private var panSnapDuration: TimeInterval = 0.16

    public var weatherByDayKey: [String: DailyWeatherSummary] = [:] {
        didSet {
            guard oldValue != weatherByDayKey else { return }
            dayHeaderView.weatherByDayKey = weatherByDayKey
        }
    }
    public var weatherUseCelsius: Bool = false {
        didSet {
            guard oldValue != weatherUseCelsius else { return }
            dayHeaderView.weatherUseCelsius = weatherUseCelsius
        }
    }

    private var currentDays: [Date] = []
    private var currentCallbacks = TimeGridCallbacks()
    private var currentTimeZone: TimeZone = .current
    private var currentLaunchAnchorHour: Int = 9
    private var lastContainerLayoutKey: ContainerLayoutKey?

    nonisolated(unsafe) private var minuteTimer: Timer?
    nonisolated(unsafe) private var scrollObserver: NSObjectProtocol?
    nonisolated(unsafe) private var resignKeyObserver: NSObjectProtocol?
    nonisolated(unsafe) private var wakeObserver: NSObjectProtocol?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupHierarchy()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupHierarchy()
    }

    deinit {
        if let link = panSnapDisplayLink {
            if Thread.isMainThread {
                link.invalidate()
            } else {
                nonisolated(unsafe) let detachedLink = link
                DispatchQueue.main.async {
                    detachedLink.invalidate()
                }
            }
            panSnapDisplayLink = nil
        }
        if let timer = minuteTimer {
            if Thread.isMainThread {
                timer.invalidate()
            } else {
                nonisolated(unsafe) let detachedTimer = timer
                DispatchQueue.main.async {
                    detachedTimer.invalidate()
                }
            }
            minuteTimer = nil
        }
        if let observer = scrollObserver {
            NotificationCenter.default.removeObserver(observer)
            scrollObserver = nil
        }
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            resignKeyObserver = nil
        }
        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            wakeObserver = nil
        }
    }

    private func setupHierarchy() {
        wantsLayer = true
        clipsToBounds = true
        layer?.masksToBounds = true

        timezoneHeaderView.translatesAutoresizingMaskIntoConstraints = false
        dayHeaderView.translatesAutoresizingMaskIntoConstraints = false
        dayCountStepperView.translatesAutoresizingMaskIntoConstraints = false
        allDayStripView.translatesAutoresizingMaskIntoConstraints = false
        gutterView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        timezoneHeaderView.clipsToBounds = true
        dayHeaderView.clipsToBounds = true
        allDayStripView.clipsToBounds = true
        gutterView.clipsToBounds = true

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = true
        scrollView.backgroundColor = TaktTheme.taktDark.bgCanvas.nsColor
        scrollView.contentView.drawsBackground = true
        scrollView.contentView.backgroundColor = TaktTheme.taktDark.bgCanvas.nsColor
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
        scrollView.documentView = canvasView
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.onScrollWheel = { [weak self] event in
            self?.handleScrollWheel(event) ?? false
        }
        dayHeaderView.onScrollWheel = { [weak self] event in
            self?.handleScrollWheel(event) ?? false
        }
        allDayStripView.onScrollWheel = { [weak self] event in
            self?.handleScrollWheel(event) ?? false
        }
        allDayStripView.onExpandedChanged = { [weak self] newHeight in
            guard let self, let constraint = self.allDayHeightConstraint else { return }
            self.timezoneHeaderView.isAllDayCollapsed = self.allDayStripView.isCollapsed
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    ctx.allowsImplicitAnimation = true
                    constraint.animator().constant = newHeight
                    self.layoutSubtreeIfNeeded()
                }
            } else {
                constraint.constant = newHeight
                self.needsLayout = true
            }
        }

        addSubview(timezoneHeaderView)
        addSubview(dayHeaderView)
        addSubview(allDayStripView)
        addSubview(gutterView)
        addSubview(scrollView)
        addSubview(dayCountStepperView)
        dayCountStepperView.isHidden = true

        let gutterWidth = gutterView.widthAnchor.constraint(equalToConstant: gutterView.requiredWidth)
        let headerHeight = dayHeaderView.heightAnchor.constraint(equalToConstant: TaktMetrics.dayHeaderHeight)
        let allDayHeight = allDayStripView.heightAnchor.constraint(equalToConstant: 0)
        gutterWidthConstraint = gutterWidth
        dayHeaderHeightConstraint = headerHeight
        allDayHeightConstraint = allDayHeight

        NSLayoutConstraint.activate([
            timezoneHeaderView.topAnchor.constraint(equalTo: topAnchor),
            timezoneHeaderView.leadingAnchor.constraint(equalTo: leadingAnchor),
            timezoneHeaderView.widthAnchor.constraint(equalTo: gutterView.widthAnchor),
            timezoneHeaderView.bottomAnchor.constraint(equalTo: allDayStripView.bottomAnchor),

            dayHeaderView.topAnchor.constraint(equalTo: topAnchor),
            dayHeaderView.leadingAnchor.constraint(equalTo: gutterView.trailingAnchor),
            dayHeaderView.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerHeight,

            dayCountStepperView.trailingAnchor.constraint(equalTo: dayHeaderView.trailingAnchor, constant: -6),
            dayCountStepperView.topAnchor.constraint(equalTo: dayHeaderView.topAnchor, constant: 5),
            dayCountStepperView.widthAnchor.constraint(equalToConstant: DayCountStepperView.preferredWidth),
            dayCountStepperView.heightAnchor.constraint(equalToConstant: DayCountStepperView.preferredHeight),

            allDayStripView.topAnchor.constraint(equalTo: dayHeaderView.bottomAnchor),
            allDayStripView.leadingAnchor.constraint(equalTo: gutterView.trailingAnchor),
            allDayStripView.trailingAnchor.constraint(equalTo: trailingAnchor),
            allDayHeight,

            gutterView.topAnchor.constraint(equalTo: allDayStripView.bottomAnchor),
            gutterView.leadingAnchor.constraint(equalTo: leadingAnchor),
            gutterView.bottomAnchor.constraint(equalTo: bottomAnchor),
            gutterWidth,

            scrollView.topAnchor.constraint(equalTo: allDayStripView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: gutterView.trailingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncGutterScroll()
                self?.canvasView.handleContainerScrolled()
            }
        }
    }

    public override func layout() {
        super.layout()
        let rawWidth = scrollView.contentSize.width
        let contentWidth = rawWidth.isFinite ? max(1, rawWidth) : 1
        let rawViewportHeight = scrollView.contentSize.height
        let viewportHeight = rawViewportHeight.isFinite ? max(0, rawViewportHeight) : 0
        let contentHeight = max(canvasView.contentHeight, viewportHeight)
        if contentHeight.isFinite && contentHeight > 0
            && (abs(canvasView.frame.width - contentWidth) > 0.5 || abs(canvasView.frame.height - contentHeight) > 0.5) {
            canvasView.frame = NSRect(x: 0, y: 0, width: contentWidth, height: contentHeight)
        }
        gutterView.totalHours = canvasView.totalHours
        syncGutterScroll()

        if !didPerformInitialScroll && scrollView.contentSize.height > 10 {
            didPerformInitialScroll = true
            scrollToHour(currentLaunchAnchorHour, animated: false)
        }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            resignKeyObserver = nil
        }
        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            wakeObserver = nil
        }
        if newWindow == nil {
            minuteTimer?.invalidate()
            minuteTimer = nil
            finishInterruptedPan()
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            startMinuteTimer()
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.finishInterruptedPan()
                }
            }
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.refreshCurrentTime()
                    self.startMinuteTimer()
                }
            }
        }
    }

    // MARK: - Rich Takt Apply API

    public func applyTakt(
        days: [Date],
        events: [TaktGridEventItem],
        selectedDate: Date,
        selectedEventID: String?,
        draftEvent: TaktGridEventItem? = nil,
        theme: TaktTheme,
        preferences: TaktPreferences,
        primaryTimeZone: TimeZone = .current,
        secondaryTimeZone: TimeZone? = nil,
        availableCalendars: [CalendarSource] = [],
        weatherByDayKey: [String: DailyWeatherSummary] = [:],
        weatherUseCelsius: Bool = false,
        menuHandlers: TaktEventContextMenuHandlers = TaktEventContextMenuHandlers(),
        callbacks: TimeGridCallbacks = TimeGridCallbacks()
    ) {
        self.weatherByDayKey = weatherByDayKey
        self.weatherUseCelsius = weatherUseCelsius
        let filteredEvents = TaktGridLayoutEngine.filterEvents(events, showDeclinedEvents: preferences.showDeclinedEvents)
        let density = preferences.gridDensity
        let rawHourHeight = density.hourHeight * preferences.hourHeightScale
        let scaledHourHeight: CGFloat = rawHourHeight.isFinite
            ? min(max(rawHourHeight, 22), 140)
            : density.hourHeight
        let use24HourTime = preferences.timeFormat.uses24HourTime()
        currentLaunchAnchorHour = preferences.launchScrollAnchorHour()

        applyInternal(
            days: days,
            taktEvents: filteredEvents,
            selectedDate: selectedDate,
            selectedEventID: selectedEventID,
            draftEvent: draftEvent,
            hourHeight: scaledHourHeight,
            primaryTimeZone: primaryTimeZone,
            secondaryTimeZone: secondaryTimeZone,
            workingHoursStart: preferences.workingHoursStart,
            workingHoursEnd: preferences.workingHoursEnd,
            rightGutterFraction: preferences.eventRightGutterFraction,
            hourLineOpacity: CGFloat(preferences.gridLineContrast.hourLineOpacity(isDark: theme.isDark)),
            showWeekendShading: preferences.showWeekendShading,
            isAvailabilityMode: false,
            use24HourTime: use24HourTime,
            theme: theme,
            availableCalendars: availableCalendars,
            menuHandlers: menuHandlers,
            callbacks: callbacks
        )
    }

    // MARK: - Legacy Compatibility Apply API

    public func apply(
        days: [Date],
        events: [TimeGridEvent],
        selectedEventID: String?,
        density: TimeGridDensity,
        primaryTimeZone: TimeZone,
        secondaryTimeZone: TimeZone?,
        isAvailabilityMode: Bool,
        use24HourTime: Bool,
        theme: TaktTheme = .taktDark,
        callbacks: TimeGridCallbacks
    ) {
        applyInternal(
            days: days,
            taktEvents: events.map(TaktGridEventItem.from(legacy:)),
            selectedDate: days.first ?? Date(),
            selectedEventID: selectedEventID,
            draftEvent: nil,
            hourHeight: density.hourHeight,
            primaryTimeZone: primaryTimeZone,
            secondaryTimeZone: secondaryTimeZone,
            workingHoursStart: 9,
            workingHoursEnd: 18,
            rightGutterFraction: 0.0,
            hourLineOpacity: nil,
            showWeekendShading: true,
            isAvailabilityMode: isAvailabilityMode,
            use24HourTime: use24HourTime,
            theme: theme,
            availableCalendars: [],
            menuHandlers: TaktEventContextMenuHandlers(),
            callbacks: callbacks
        )
    }

    private func applyInternal(
        days: [Date],
        taktEvents: [TaktGridEventItem],
        selectedDate: Date,
        selectedEventID: String?,
        draftEvent: TaktGridEventItem?,
        hourHeight: CGFloat,
        primaryTimeZone: TimeZone,
        secondaryTimeZone: TimeZone?,
        workingHoursStart: Int,
        workingHoursEnd: Int,
        rightGutterFraction: CGFloat,
        hourLineOpacity: CGFloat?,
        showWeekendShading: Bool,
        isAvailabilityMode: Bool,
        use24HourTime: Bool,
        theme: TaktTheme,
        availableCalendars: [CalendarSource],
        menuHandlers: TaktEventContextMenuHandlers,
        callbacks: TimeGridCallbacks
    ) {
        currentDays = days
        currentCallbacks = callbacks
        currentTimeZone = primaryTimeZone

        let layoutKey = ContainerLayoutKey(
            days: days,
            events: taktEvents,
            hourHeight: hourHeight,
            primaryTimeZone: primaryTimeZone,
            rightGutterFraction: rightGutterFraction
        )
        let layoutInputsChanged = layoutKey != lastContainerLayoutKey
        lastContainerLayoutKey = layoutKey

        if layer?.backgroundColor != theme.bgCanvas.cgColor {
            layer?.backgroundColor = theme.bgCanvas.cgColor
        }
        scrollView.drawsBackground = true
        scrollView.backgroundColor = theme.bgCanvas.nsColor
        scrollView.contentView.drawsBackground = true
        scrollView.contentView.backgroundColor = theme.bgCanvas.nsColor

        timezoneHeaderView.theme = theme
        timezoneHeaderView.primaryTimeZone = primaryTimeZone
        timezoneHeaderView.secondaryTimeZone = secondaryTimeZone
        timezoneHeaderView.anchorDate = days.first ?? Date()
        timezoneHeaderView.onChangeSecondaryTimeZone = callbacks.onChangeSecondaryTimeZone
        timezoneHeaderView.onToggleAllDayCollapse = { [weak self] in
            guard let self else { return }
            self.allDayStripView.isCollapsed.toggle()
            self.timezoneHeaderView.isAllDayCollapsed = self.allDayStripView.isCollapsed
        }

        dayHeaderView.theme = theme
        dayHeaderView.bufferDayOffset = bufferDayCount
        dayHeaderView.panOffsetX = panOffsetX
        dayHeaderView.selectedDate = selectedDate
        dayHeaderView.primaryTimeZone = primaryTimeZone
        dayHeaderView.weatherByDayKey = weatherByDayKey
        dayHeaderView.weatherUseCelsius = weatherUseCelsius
        dayHeaderView.onSelectDate = callbacks.onSelectDate
        dayHeaderView.onDrillDownDay = callbacks.onDrillDownDay

        dayCountStepperView.theme = theme
        dayCountStepperView.isHidden = callbacks.onChangeDayCount == nil
        dayCountStepperView.dayCount = max(1, min(31, days.count))
        dayCountStepperView.onStep = callbacks.onChangeDayCount

        allDayStripView.theme = theme
        allDayStripView.dayCount = max(1, days.count)
        allDayStripView.bufferDayOffset = bufferDayCount
        allDayStripView.panOffsetX = panOffsetX
        allDayStripView.selectedEventID = selectedEventID
        allDayStripView.availableCalendars = availableCalendars
        allDayStripView.menuHandlers = menuHandlers
        allDayStripView.onSelectTaktEvent = { item in
            callbacks.onSelectTaktEvent?(item)
        }
        allDayStripView.onSelectEvent = { event in
            callbacks.onSelectEvent?(event)
        }

        if layoutInputsChanged {
            let cal = TimeGridRenderCache.gregorianCalendar(for: primaryTimeZone)
            let bufferedDays = makeBufferedDays(from: days, calendar: cal)
            let workingLocations = TaktGridLayoutEngine.workingLocationsByDay(
                events: taktEvents,
                days: bufferedDays,
                calendar: cal
            )
            let visibleHasWorkingLocation = workingLocations.keys.contains { idx in
                idx >= bufferDayCount && idx < bufferDayCount + days.count
            }
            let headerHeight = TaktGridLayoutEngine.dayHeaderHeight(hasWorkingLocation: visibleHasWorkingLocation)
            if dayHeaderHeightConstraint?.constant != headerHeight {
                dayHeaderHeightConstraint?.constant = headerHeight
            }
            timezoneHeaderView.dayHeaderHeight = headerHeight

            dayHeaderView.days = days
            dayHeaderView.bufferedDays = bufferedDays
            dayHeaderView.workingLocationsByBufferedDay = workingLocations

            let placedAllDay = TaktGridLayoutEngine.layoutAllDayEvents(
                taktEvents,
                days: bufferedDays,
                calendar: cal
            )
            allDayStripView.taktPlacedEvents = placedAllDay
            timezoneHeaderView.hasAllDayEvents = !placedAllDay.isEmpty
            timezoneHeaderView.isAllDayCollapsed = allDayStripView.isCollapsed
            let requiredAllDay = allDayStripView.requiredHeight
            if allDayHeightConstraint?.constant != requiredAllDay {
                allDayHeightConstraint?.constant = requiredAllDay
            }
        }

        let previousHourHeight = canvasView.hourHeight
        let previousScrollY = scrollView.contentView.bounds.origin.y
        let viewportHeight = scrollView.contentSize.height

        canvasView.applyBatch(
            theme: theme,
            primaryTimeZone: primaryTimeZone,
            bufferDayCount: bufferDayCount,
            panOffsetX: panOffsetX,
            hourHeight: hourHeight,
            workingHoursStart: workingHoursStart,
            workingHoursEnd: workingHoursEnd,
            rightGutterFraction: rightGutterFraction,
            hourLineOpacity: hourLineOpacity,
            showWeekendShading: showWeekendShading,
            days: days,
            taktEvents: taktEvents,
            selectedEventID: selectedEventID,
            draftEvent: draftEvent,
            isAvailabilityMode: isAvailabilityMode,
            use24HourTime: use24HourTime,
            availableCalendars: availableCalendars,
            menuHandlers: menuHandlers,
            callbacks: callbacks
        )

        gutterView.theme = theme
        gutterView.primaryTimeZone = primaryTimeZone
        gutterView.secondaryTimeZone = secondaryTimeZone
        gutterView.anchorDate = days.first ?? Date()
        gutterView.hourHeight = hourHeight
        gutterView.totalHours = canvasView.totalHours
        gutterView.use24HourTime = use24HourTime
        let requiredGutter = gutterView.requiredWidth
        if gutterWidthConstraint?.constant != requiredGutter {
            gutterWidthConstraint?.constant = requiredGutter
        }

        let rawViewportHeight = viewportHeight.isFinite ? max(0, viewportHeight) : 0
        let newContentHeight = max(canvasView.contentHeight, rawViewportHeight)
        let hourHeightChanged = previousHourHeight.isFinite
            && previousHourHeight > 0
            && hourHeight.isFinite
            && hourHeight > 0
            && abs(previousHourHeight - hourHeight) > 0.01
        let heightChanged = newContentHeight.isFinite
            && newContentHeight > 0
            && abs(canvasView.frame.height - newContentHeight) > 0.5

        if didPerformInitialScroll && (hourHeightChanged || heightChanged) && rawViewportHeight > 10 {
            let contentWidth = scrollView.contentSize.width.isFinite ? max(1, scrollView.contentSize.width) : 1
            if newContentHeight.isFinite && newContentHeight > 0 {
                canvasView.frame = NSRect(x: 0, y: 0, width: contentWidth, height: newContentHeight)
                let maxScrollY = max(0, newContentHeight - rawViewportHeight)
                let newScrollY: CGFloat
                if hourHeightChanged {
                    let anchorHour = (previousScrollY + rawViewportHeight * 0.5) / previousHourHeight
                    let targetCenterY = anchorHour * hourHeight
                    newScrollY = min(maxScrollY, max(0, targetCenterY - rawViewportHeight * 0.5))
                } else {
                    newScrollY = min(maxScrollY, max(0, previousScrollY))
                }
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: newScrollY))
                scrollView.reflectScrolledClipView(scrollView.contentView)
                syncGutterScroll()
            }
        }

        refreshCurrentTime()
        if layoutInputsChanged {
            needsLayout = true
        }
    }

    // MARK: - Scrolling Helpers

    public func scrollToHour(_ hour: Int, animated: Bool = false) {
        let maxHour = max(0, canvasView.totalHours - 1)
        let clampedHour = max(0, min(maxHour, hour))
        let maxScrollY = max(0, canvasView.frame.height - scrollView.contentSize.height)
        let targetY = min(maxScrollY, max(0, CGFloat(clampedHour) * canvasView.hourHeight))
        let targetOrigin = NSPoint(x: 0, y: targetY)
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = TaktMetrics.paneAnimationDuration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                ctx.allowsImplicitAnimation = true
                scrollView.contentView.animator().setBoundsOrigin(targetOrigin)
            }
        } else {
            scrollView.contentView.scroll(to: targetOrigin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        syncGutterScroll()
    }

    public func scrollToCurrentTime(animated: Bool = true) {
        let hour = TaktPreferences.default.launchScrollAnchorHour(for: Date(), calendar: currentCalendar)
        scrollToHour(hour, animated: animated)
    }

    private var currentCalendar: Calendar {
        TimeGridRenderCache.gregorianCalendar(for: currentTimeZone)
    }

    private func makeBufferedDays(from days: [Date], calendar: Calendar) -> [Date] {
        guard let firstDay = days.first else { return [] }
        let safeBuffer = max(0, bufferDayCount)
        return ((-safeBuffer)..<(days.count + safeBuffer)).map { offset in
            calendar.date(byAdding: .day, value: offset, to: firstDay)
                ?? firstDay.addingTimeInterval(Double(offset) * 86_400)
        }
    }

    private func syncGutterScroll() {
        gutterView.scrollOffsetY = scrollView.contentView.bounds.origin.y
    }

    // MARK: - Continuous 1:1 Horizontal Trackpad Panning

    private func handleScrollWheel(_ event: NSEvent) -> Bool {
        guard !currentDays.isEmpty,
              scrollView.contentSize.width.isFinite,
              scrollView.contentSize.width > 10 else { return false }

        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        guard dx.isFinite, dy.isFinite else { return false }

        // Discrete scroll wheels (e.g. Shift + mouse wheel) step by ±1 day cleanly.
        if !event.hasPreciseScrollingDeltas {
            guard abs(dx) > abs(dy) && abs(dx) > 0.1,
                  let anchor = currentDays.first else {
                return false
            }
            cancelPanSnapAnimation()
            axisState.reset()
            velocitySamples.removeAll(keepingCapacity: true)
            let step = dx < 0 ? 1 : -1
            let cal = currentCalendar
            if let shifted = cal.date(byAdding: .day, value: step, to: anchor) {
                let nextDays = currentDays.compactMap { cal.date(byAdding: .day, value: step, to: $0) }
                if nextDays.count == currentDays.count {
                    applyLocalDayShift(nextDays, shift: step)
                }
                currentCallbacks.onPanAnchorChanged?(shifted)
            }
            return true
        }

        // Catch an in-flight snap animation seamlessly if the user puts fingers back down.
        if (event.phase == .mayBegin || event.phase == .began) && event.momentumPhase == [] {
            cancelPanSnapAnimation()
            velocitySamples.removeAll(keepingCapacity: true)
        }

        let decision = TimeGridPanPhysics.advanceAxisState(
            &axisState,
            dx: dx,
            dy: dy,
            phase: event.phase,
            momentumPhase: event.momentumPhase
        )

        let colWidth = max(1, scrollView.contentSize.width / CGFloat(currentDays.count))
        let maxPan = colWidth * CGFloat(bufferDayCount)

        switch decision {
        case .passThrough:
            return false
        case .swallow, .endMomentum:
            return true
        case .endHorizontalCancel:
            velocitySamples.removeAll(keepingCapacity: true)
            beginSnapToTargetDay(colWidth: colWidth, velocityX: 0)
            return true
        case .endHorizontalSnap:
            let now = CACurrentMediaTime()
            let velocityX = TimeGridPanPhysics.computeVelocityX(samples: velocitySamples, now: now)
            velocitySamples.removeAll(keepingCapacity: true)
            beginSnapToTargetDay(colWidth: colWidth, velocityX: velocityX)
            return true
        case .handleHorizontal:
            // Swiping left (negative scrollingDeltaX) increases panOffsetX to reveal later days.
            let delta = -dx
            let now = CACurrentMediaTime()
            velocitySamples.append(TimeGridPanPhysics.VelocitySample(time: now, deltaX: delta))
            let cutoff = now - 0.12
            velocitySamples.removeAll { $0.time < cutoff }

            let nextOffset = panOffsetX + delta
            let safeNextOffset = nextOffset.isFinite ? nextOffset : 0
            let pageRatio = Double(safeNextOffset / colWidth)
            let safeWholeDays = pageRatio.isFinite && abs(pageRatio) < Double(Int.max / 2)
                ? Int(pageRatio.rounded(.towardZero))
                : 0
            if safeWholeDays != 0, event.phase != [] || event.momentumPhase != [] {
                let cal = currentCalendar
                let nextDays = currentDays.compactMap { cal.date(byAdding: .day, value: safeWholeDays, to: $0) }
                if nextDays.count == currentDays.count {
                    applyLocalDayShift(nextDays, shift: safeWholeDays)
                    accumulatedPanShift += safeWholeDays
                    let remainder = safeNextOffset - CGFloat(safeWholeDays) * colWidth
                    panOffsetX = remainder.isFinite ? remainder : 0
                    applyPanOffsetX(panOffsetX)
                } else {
                    panOffsetX = max(-maxPan, min(maxPan, safeNextOffset))
                    applyPanOffsetX(panOffsetX)
                }
            } else {
                panOffsetX = max(-maxPan, min(maxPan, safeNextOffset))
                applyPanOffsetX(panOffsetX)
            }

            // Synthetic/phase-less horizontal trackpad events snap immediately.
            if event.phase == [] && event.momentumPhase == [] {
                axisState.reset()
                velocitySamples.removeAll(keepingCapacity: true)
                beginSnapToTargetDay(colWidth: colWidth, velocityX: 0)
            }
            return true
        }
    }

    private func beginSnapToTargetDay(colWidth: CGFloat, velocityX: CGFloat) {
        let targetShift = TimeGridPanPhysics.targetDayShift(
            panOffsetX: panOffsetX,
            velocityX: velocityX,
            columnWidth: colWidth,
            maxShift: bufferDayCount
        )
        let targetOffset = CGFloat(targetShift) * colWidth
        let distance = targetOffset - panOffsetX

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || abs(distance) < 0.5
            || window == nil {
            cancelPanSnapAnimation()
            commitPanSnap(targetShift: targetShift)
            return
        }

        cancelPanSnapAnimation()
        panSnapStartOffset = panOffsetX
        panSnapTargetOffset = targetOffset
        panSnapTargetShift = targetShift
        panSnapStartTime = CACurrentMediaTime()
        panSnapDuration = TimeGridPanPhysics.snapDuration(distance: distance, columnWidth: colWidth)

        let proxy = DisplayLinkProxy(owner: self)
        let link = displayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        panSnapDisplayLink = link
    }

    fileprivate func stepPanSnapAnimation(timestamp: CFTimeInterval) {
        guard timestamp.isFinite, panSnapDuration.isFinite, panSnapDuration > 0 else {
            cancelPanSnapAnimation()
            commitPanSnap(targetShift: panSnapTargetShift)
            return
        }
        let elapsed = max(0, timestamp - panSnapStartTime)
        let progress = min(1.0, elapsed / max(0.001, panSnapDuration))
        let eased = TimeGridPanPhysics.easeOutCubic(progress)
        let interpolated = panSnapStartOffset + (panSnapTargetOffset - panSnapStartOffset) * CGFloat(eased)
        panOffsetX = interpolated.isFinite ? interpolated : 0
        applyPanOffsetX(panOffsetX)

        if progress >= 1.0 {
            cancelPanSnapAnimation()
            commitPanSnap(targetShift: panSnapTargetShift)
        }
    }

    private func finishInterruptedPan() {
        axisState.reset()
        velocitySamples.removeAll(keepingCapacity: true)
        if panSnapDisplayLink != nil {
            let shift = panSnapTargetShift
            cancelPanSnapAnimation()
            commitPanSnap(targetShift: shift)
        } else if abs(panOffsetX) > 0.5 && !currentDays.isEmpty && scrollView.contentSize.width > 10 {
            let colWidth = max(1, scrollView.contentSize.width / CGFloat(currentDays.count))
            let shift = TimeGridPanPhysics.targetDayShift(
                panOffsetX: panOffsetX,
                velocityX: 0,
                columnWidth: colWidth,
                maxShift: bufferDayCount
            )
            commitPanSnap(targetShift: shift)
        } else if panOffsetX != 0 {
            panOffsetX = 0
            applyPanOffsetX(0)
        }
    }

    private func commitPanSnap(targetShift: Int) {
        let totalShift = accumulatedPanShift + targetShift
        accumulatedPanShift = 0
        if targetShift != 0,
           let anchor = currentDays.first,
           let shifted = currentCalendar.date(byAdding: .day, value: targetShift, to: anchor) {
            let cal = currentCalendar
            let nextDays = currentDays.compactMap { cal.date(byAdding: .day, value: targetShift, to: $0) }
            panOffsetX = 0
            if nextDays.count == currentDays.count {
                applyLocalDayShift(nextDays, shift: targetShift)
            } else {
                applyPanOffsetX(0)
            }
            currentCallbacks.onPanAnchorChanged?(shifted)
        } else if totalShift != 0, let anchor = currentDays.first {
            panOffsetX = 0
            applyPanOffsetX(0)
            canvasView.syncTooltipsAndAccessibilityIfNeeded()
            currentCallbacks.onPanAnchorChanged?(anchor)
        } else {
            panOffsetX = 0
            applyPanOffsetX(0)
            canvasView.syncTooltipsAndAccessibilityIfNeeded()
        }
    }

    private func applyLocalDayShift(_ nextDays: [Date], shift: Int) {
        currentDays = nextDays
        let cal = currentCalendar
        let bufferedDays = makeBufferedDays(from: nextDays, calendar: cal)

        var shiftedWorkingLocations: [Int: TaktGridEventItem] = [:]
        for (idx, item) in dayHeaderView.workingLocationsByBufferedDay {
            let newIdx = idx - shift
            if bufferedDays.indices.contains(newIdx) {
                shiftedWorkingLocations[newIdx] = item
            }
        }

        dayHeaderView.days = nextDays
        dayHeaderView.bufferedDays = bufferedDays
        dayHeaderView.workingLocationsByBufferedDay = shiftedWorkingLocations
        dayHeaderView.panOffsetX = 0

        // Shift all-day offset temporarily so pills stay pinned to the same column
        // until the parent calls `applyTakt` with freshly laid-out buffered all-day events.
        allDayStripView.bufferDayOffset += shift
        allDayStripView.panOffsetX = 0

        canvasView.applyLocalDayShift(days: nextDays)
        gutterView.totalHours = canvasView.totalHours
        // Force the next authoritative applyTakt to reconcile even if the parent keeps the old days.
        lastContainerLayoutKey = nil
    }

    private func applyPanOffsetX(_ offset: CGFloat) {
        dayHeaderView.panOffsetX = offset
        allDayStripView.panOffsetX = offset
        canvasView.panOffsetX = offset
    }

    private func cancelPanSnapAnimation() {
        panSnapDisplayLink?.invalidate()
        panSnapDisplayLink = nil
    }

    // MARK: - Current Time Timer (:00-aligned, wake-aware)

    internal static func delayUntilNextMinuteBoundary(from now: Date) -> TimeInterval {
        let timestamp = now.timeIntervalSince1970
        guard timestamp.isFinite else { return 60.0 }
        let rem = timestamp.truncatingRemainder(dividingBy: 60.0)
        let secondsIntoMinute = rem >= 0 ? rem : rem + 60.0
        return max(0.05, 60.0 - secondsIntoMinute + 0.05)
    }

    private func startMinuteTimer() {
        minuteTimer?.invalidate()
        let delay = Self.delayUntilNextMinuteBoundary(from: Date())
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window != nil else { return }
                if self.window?.isVisible == true {
                    self.refreshCurrentTime()
                }
                self.startMinuteTimer()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        minuteTimer = timer
    }

    private func refreshCurrentTime() {
        let now = Date()
        if abs(canvasView.currentDate.timeIntervalSince(now)) >= 1.0 {
            canvasView.currentDate = now
        }
        if abs(gutterView.currentDate.timeIntervalSince(now)) >= 1.0 {
            gutterView.currentDate = now
        }

        let cal = currentCalendar
        let todayStart = cal.startOfDay(for: now)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart.addingTimeInterval(86_400)
        let dayDuration = dayEnd.timeIntervalSince(todayStart)
        let elapsed = now.timeIntervalSince(todayStart)
        if elapsed >= 0 && elapsed <= dayDuration {
            gutterView.currentTimeY = CGFloat(elapsed / 3600.0) * canvasView.hourHeight
        } else {
            gutterView.currentTimeY = nil
        }
    }
}

/// Custom `NSScrollView` subclass allowing `TimeGridContainerView` to intercept horizontal
/// two-finger trackpad swipes while preserving native vertical scrolling momentum.
private final class HorizontalPanInterceptingScrollView: NSScrollView {
    var onScrollWheel: ((NSEvent) -> Bool)?

    override func scrollWheel(with event: NSEvent) {
        if onScrollWheel?(event) == true {
            return
        }
        super.scrollWheel(with: event)
    }
}

/// Pinned top-left cell above `TimeGutterView` showing:
/// - Left `+` button opening a searchable secondary time zone picker popover
/// - Right-aligned primary timezone acronym (`PST`)
/// - Opposing chevron collapse/expand toggle aligned with the All-Day strip row.
@MainActor
private final class TimezoneGutterHeaderView: NSView {
    var theme: TaktTheme = .taktDark {
        didSet {
            guard oldValue != theme else { return }
            rebuildCachedText()
            applyAddButtonStyle()
            needsDisplay = true
        }
    }
    var primaryTimeZone: TimeZone = .current {
        didSet {
            guard oldValue != primaryTimeZone else { return }
            rebuildCachedText()
            needsDisplay = true
        }
    }
    var secondaryTimeZone: TimeZone? {
        didSet {
            guard oldValue != secondaryTimeZone else { return }
            rebuildCachedText()
            needsDisplay = true
        }
    }
    var anchorDate: Date = Date() {
        didSet {
            guard oldValue != anchorDate else { return }
            rebuildCachedText()
            needsDisplay = true
        }
    }
    var dayHeaderHeight: CGFloat = TaktMetrics.dayHeaderHeight {
        didSet {
            guard oldValue != dayHeaderHeight else { return }
            needsDisplay = true
        }
    }
    var hasAllDayEvents: Bool = false {
        didSet {
            guard oldValue != hasAllDayEvents else { return }
            needsDisplay = true
        }
    }
    var isAllDayCollapsed: Bool = false {
        didSet {
            guard oldValue != isAllDayCollapsed else { return }
            needsDisplay = true
        }
    }
    var onChangeSecondaryTimeZone: ((TimeZone?) -> Void)?
    var onToggleAllDayCollapse: (() -> Void)?

    private var cachedAttributedAcronym: NSAttributedString?
    private var cachedSecondaryAcronym: NSAttributedString?
    private let addButton = NSButton()
    private var trackingArea: NSTrackingArea?
    private var hoveredAdd = false
    private var hoveredCollapse = false
    private var tzPopover: NSPopover?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupAddButton()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupAddButton()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            tzPopover?.performClose(nil)
            tzPopover = nil
        }
    }

    private func setupAddButton() {
        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.isBordered = false
        addButton.wantsLayer = true
        addButton.layer?.cornerRadius = 4
        addButton.imagePosition = .imageOnly
        addButton.setButtonType(.momentaryChange)
        addButton.image = NSImage(
            systemSymbolName: "plus",
            accessibilityDescription: "Add secondary time zone"
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .regular))
        addButton.toolTip = "Add secondary time zone"
        addButton.target = self
        addButton.action = #selector(openTimeZonePicker)
        addSubview(addButton)

        NSLayoutConstraint.activate([
            addButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            addButton.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            addButton.widthAnchor.constraint(equalToConstant: 18),
            addButton.heightAnchor.constraint(equalToConstant: 18)
        ])
        applyAddButtonStyle()
    }

    private func applyAddButtonStyle() {
        let isOpen = tzPopover?.isShown == true
        addButton.layer?.backgroundColor = (hoveredAdd || isOpen) ? theme.bgHover.cgColor : NSColor.clear.cgColor
        addButton.contentTintColor = (hoveredAdd || isOpen) ? theme.textPrimary.nsColor : theme.textMuted.nsColor
    }

    override func updateTrackingAreas() {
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

    private func collapseToggleRect() -> NSRect {
        NSRect(
            x: max(0, bounds.width - 28),
            y: dayHeaderHeight + 1,
            width: 22,
            height: 20
        )
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let nextAdd = addButton.frame.insetBy(dx: -2, dy: -2).contains(point)
        let nextCollapse = hasAllDayEvents && collapseToggleRect().contains(point)
        if nextAdd != hoveredAdd {
            hoveredAdd = nextAdd
            applyAddButtonStyle()
        }
        if nextCollapse != hoveredCollapse {
            hoveredCollapse = nextCollapse
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredAdd {
            hoveredAdd = false
            applyAddButtonStyle()
        }
        if hoveredCollapse {
            hoveredCollapse = false
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if hasAllDayEvents && collapseToggleRect().contains(point) {
            onToggleAllDayCollapse?()
            return
        }
        super.mouseDown(with: event)
    }

    @objc private func openTimeZonePicker() {
        if let tzPopover, tzPopover.isShown {
            tzPopover.performClose(nil)
            applyAddButtonStyle()
            return
        }
        let controller = SecondaryTimeZonePickerController(
            theme: theme,
            currentSecondary: secondaryTimeZone,
            onSelect: { [weak self] selected in
                self?.tzPopover?.performClose(nil)
                self?.applyAddButtonStyle()
                self?.onChangeSecondaryTimeZone?(selected)
            }
        )
        let next = NSPopover()
        next.behavior = .transient
        next.animates = true
        next.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        next.contentViewController = controller
        tzPopover = next
        next.show(relativeTo: addButton.bounds, of: addButton, preferredEdge: .maxY)
        applyAddButtonStyle()
    }

    private func rebuildCachedText() {
        let acronym = TimeGridRenderCache.timezoneAcronym(for: primaryTimeZone, at: anchorDate)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .regular),
            .foregroundColor: theme.textMuted.nsColor,
            .paragraphStyle: TimeGridRenderCache.rightAlignedStyle
        ]
        cachedAttributedAcronym = NSAttributedString(string: acronym, attributes: attrs)
        if let sec = secondaryTimeZone {
            let secAcronym = TimeGridRenderCache.timezoneAcronym(for: sec, at: anchorDate)
            let secAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10, weight: .regular),
                .foregroundColor: theme.textMuted.withOpacity(0.75).nsColor,
                .paragraphStyle: TimeGridRenderCache.rightAlignedStyle
            ]
            cachedSecondaryAcronym = NSAttributedString(string: secAcronym, attributes: secAttrs)
        } else {
            cachedSecondaryAcronym = nil
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        theme.bgCanvas.nsColor.setFill()
        dirtyRect.fill()

        if cachedAttributedAcronym == nil {
            rebuildCachedText()
        }

        let rawScale = window?.backingScaleFactor ?? 2.0
        let scale = rawScale.isFinite && rawScale > 0 ? rawScale : 2.0
        let px = TaktMetrics.hairlineWidth(scale: scale)
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else { return }

        let labelY = (dayHeaderHeight - 13) / 2
        if let secText = cachedSecondaryAcronym, bounds.width > TimeGutterView.primaryRailWidth + 10 {
            secText.draw(in: NSRect(x: 24, y: labelY, width: max(0, TimeGutterView.secondaryRailWidth - 26), height: 14))
        }
        cachedAttributedAcronym?.draw(in: NSRect(x: 22, y: labelY, width: max(0, bounds.width - 30), height: 14))

        // Horizontal divider under the Day Header row (separating PST row from All-Day toggle area).
        if hasAllDayEvents {
            theme.borderSubtle.nsColor.setFill()
            let midY = floor((dayHeaderHeight - px) * scale) / scale
            NSRect(x: 0, y: midY, width: bounds.width, height: px).fill()

            // Opposing collapse/expand chevrons (Notion Calendar's v/^ toggle icon).
            let toggleRect = collapseToggleRect()
            if hoveredCollapse {
                theme.bgHover.nsColor.setFill()
                NSBezierPath(roundedRect: toggleRect, xRadius: 4, yRadius: 4).fill()
            }
            let cx = toggleRect.midX
            let cy = toggleRect.midY
            let chevronColor = hoveredCollapse ? theme.textPrimary.nsColor : theme.textMuted.nsColor
            chevronColor.setStroke()
            let path = NSBezierPath()
            path.lineWidth = 1.15
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            if isAllDayCollapsed {
                // Expand icon: ^ over v
                path.move(to: NSPoint(x: cx - 3.5, y: cy - 2))
                path.line(to: NSPoint(x: cx, y: cy - 5.2))
                path.line(to: NSPoint(x: cx + 3.5, y: cy - 2))
                path.move(to: NSPoint(x: cx - 3.5, y: cy + 2))
                path.line(to: NSPoint(x: cx, y: cy + 5.2))
                path.line(to: NSPoint(x: cx + 3.5, y: cy + 2))
            } else {
                // Collapse icon: v over ^
                path.move(to: NSPoint(x: cx - 3.5, y: cy - 4.8))
                path.line(to: NSPoint(x: cx, y: cy - 1.6))
                path.line(to: NSPoint(x: cx + 3.5, y: cy - 4.8))
                path.move(to: NSPoint(x: cx - 3.5, y: cy + 4.8))
                path.line(to: NSPoint(x: cx, y: cy + 1.6))
                path.line(to: NSPoint(x: cx + 3.5, y: cy + 4.8))
            }
            path.stroke()
        }

        // Right hairline (starts below day header row when clean light mode, matching Notion Calendar).
        let vAlpha: CGFloat = theme.isDark ? theme.borderGridVertical.alpha * 0.45 : theme.borderGridVertical.alpha
        theme.borderGridVertical.nsColor.withAlphaComponent(vAlpha).setFill()
        let edgeX = floor((bounds.width - px) * scale) / scale
        let vStartY = hasAllDayEvents ? dayHeaderHeight : bounds.height
        if vStartY < bounds.height {
            NSRect(x: edgeX, y: vStartY, width: px, height: bounds.height - vStartY).fill()
        }
        theme.borderSubtle.nsColor.setFill()
        let bottomY = floor((bounds.height - px) * scale) / scale
        NSRect(x: 0, y: bottomY, width: bounds.width, height: px).fill()
    }
}

@MainActor
private final class SecondaryTimeZonePickerController: NSViewController, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let theme: TaktTheme
    private let currentSecondary: TimeZone?
    private let onSelect: (TimeZone?) -> Void

    private let searchField = NSTextField()
    private let tableView = NSTableView()
    private var filteredIDs: [String] = []
    private static let commonIDs: [String] = [
        "America/Los_Angeles",
        "America/Denver",
        "America/Chicago",
        "America/New_York",
        "Europe/London",
        "Europe/Berlin",
        "Europe/Paris",
        "Asia/Dubai",
        "Asia/Tokyo",
        "Asia/Singapore",
        "Australia/Sydney",
        "UTC"
    ]

    init(theme: TaktTheme, currentSecondary: TimeZone?, onSelect: @escaping (TimeZone?) -> Void) {
        self.theme = theme
        self.currentSecondary = currentSecondary
        self.onSelect = onSelect
        self.filteredIDs = Self.commonIDs
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 248, height: 280))
        root.wantsLayer = true
        root.layer?.backgroundColor = theme.bgElevated.cgColor
        view = root

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = "Add time zone..."
        searchField.font = .systemFont(ofSize: 12)
        searchField.focusRingType = .none
        searchField.delegate = self

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("tz"))
        col.width = 228
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.rowHeight = 26
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        scroll.documentView = tableView

        root.addSubview(searchField)
        root.addSubview(scroll)

        var constraints: [NSLayoutConstraint] = [
            root.widthAnchor.constraint(equalToConstant: 248),
            root.heightAnchor.constraint(equalToConstant: currentSecondary == nil ? 256 : 288),
            searchField.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -6)
        ]

        if currentSecondary != nil {
            let removeButton = NSButton(title: "Remove secondary time zone", target: self, action: #selector(removeSecondary))
            removeButton.translatesAutoresizingMaskIntoConstraints = false
            removeButton.isBordered = false
            removeButton.contentTintColor = theme.nowLine.nsColor
            removeButton.font = .systemFont(ofSize: 11.5, weight: .medium)
            root.addSubview(removeButton)
            constraints.append(contentsOf: [
                scroll.bottomAnchor.constraint(equalTo: removeButton.topAnchor, constant: -6),
                removeButton.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
                removeButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
                removeButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
                removeButton.heightAnchor.constraint(equalToConstant: 22)
            ])
        } else {
            constraints.append(scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8))
        }

        NSLayoutConstraint.activate(constraints)
    }

    func controlTextDidChange(_ obj: Notification) {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty {
            filteredIDs = Self.commonIDs
        } else {
            filteredIDs = TimeZone.knownTimeZoneIdentifiers
                .filter { $0.lowercased().replacingOccurrences(of: "_", with: " ").contains(query) }
                .prefix(40)
                .map { $0 }
        }
        tableView.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        filteredIDs.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard filteredIDs.indices.contains(row) else { return nil }
        let id = filteredIDs[row]
        let tz = TimeZone(identifier: id)
        let abbr = tz?.abbreviation() ?? ""
        let city = id.split(separator: "/").last.map { String($0).replacingOccurrences(of: "_", with: " ") } ?? id

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 228, height: 26))
        let label = NSTextField(labelWithString: city)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 12, weight: id == currentSecondary?.identifier ? .semibold : .regular)
        label.textColor = id == currentSecondary?.identifier ? theme.accent.nsColor : theme.textPrimary.nsColor
        label.lineBreakMode = .byTruncatingTail

        let badge = NSTextField(labelWithString: abbr)
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        badge.textColor = theme.textMuted.nsColor

        container.addSubview(label)
        container.addSubview(badge)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: badge.leadingAnchor, constant: -6),
            badge.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            badge.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        return container
    }

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard filteredIDs.indices.contains(row), let tz = TimeZone(identifier: filteredIDs[row]) else { return }
        onSelect(tz)
    }

    @objc private func removeSecondary() {
        onSelect(nil)
    }
}

/// Whisper-quiet `±` icon at rest that expands into Notion Calendar's sleek dark
/// `− | ± | +` floating pill on hover. Clicking `−`/`+` steps day count immediately;
/// clicking `±` opens a crisp monochrome preset popover (`1–31` days).
@MainActor
private final class DayCountStepperView: NSView {
    static let preferredWidth: CGFloat = 68
    static let preferredHeight: CGFloat = 24
    static let presets: [Int] = [1, 2, 3, 4, 5, 7, 9, 10, 14, 21, 31]

    var theme: TaktTheme = .taktDark {
        didSet {
            guard oldValue != theme else { return }
            applyStyle()
            popoverController?.update(theme: theme, dayCount: dayCount)
            if let popover, popover.isShown {
                popover.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
            }
        }
    }
    var dayCount: Int = 7 {
        didSet {
            guard oldValue != dayCount else { return }
            applyStyle()
            popoverController?.update(theme: theme, dayCount: dayCount)
        }
    }
    var onStep: ((Int) -> Void)?

    private let minusButton = NSButton()
    private let toggleButton = NSButton()
    private let plusButton = NSButton()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var popover: NSPopover?
    private var popoverController: DayCountPopoverContentViewController?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            popover?.performClose(nil)
            isHovered = false
            applyStyle()
        }
    }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = false

        let configureBtn: (NSButton, String, String, Selector, CGFloat) -> Void = { btn, symbol, tip, action, size in
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.isBordered = false
            btn.imagePosition = .imageOnly
            btn.setButtonType(.momentaryChange)
            btn.image = NSImage(
                systemSymbolName: symbol,
                accessibilityDescription: tip
            )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .medium))
            btn.toolTip = tip
            btn.target = self
            btn.action = action
            self.addSubview(btn)
        }

        configureBtn(minusButton, "minus", "Fewer days", #selector(decrementClicked), 9.5)
        configureBtn(toggleButton, "plusminus", "Number of displayed days", #selector(togglePopover), 10.5)
        configureBtn(plusButton, "plus", "More days", #selector(incrementClicked), 9.5)

        NSLayoutConstraint.activate([
            minusButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            minusButton.topAnchor.constraint(equalTo: topAnchor),
            minusButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            minusButton.widthAnchor.constraint(equalToConstant: 20),

            toggleButton.centerXAnchor.constraint(equalTo: centerXAnchor),
            toggleButton.topAnchor.constraint(equalTo: topAnchor),
            toggleButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            toggleButton.widthAnchor.constraint(equalToConstant: 22),

            plusButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            plusButton.topAnchor.constraint(equalTo: topAnchor),
            plusButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            plusButton.widthAnchor.constraint(equalToConstant: 20)
        ])

        applyStyle()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.pointingHand.set()
        applyStyle()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.arrow.set()
        applyStyle()
    }

    private func applyStyle() {
        let isOpen = popover?.isShown == true
        let expanded = isHovered || isOpen
        minusButton.isHidden = !expanded
        plusButton.isHidden = !expanded
        minusButton.isEnabled = dayCount > 1
        plusButton.isEnabled = dayCount < 31

        if expanded {
            let pillBg = theme.isDark
                ? NSColor(srgbRed: 50 / 255, green: 50 / 255, blue: 52 / 255, alpha: 1.0)
                : NSColor(srgbRed: 38 / 255, green: 37 / 255, blue: 35 / 255, alpha: 1.0)
            layer?.backgroundColor = pillBg.cgColor
            layer?.borderWidth = theme.isDark ? 0.75 : 0
            layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = theme.isDark ? 0.35 : 0.18
            layer?.shadowRadius = 6
            layer?.shadowOffset = NSSize(width: 0, height: -2)
            minusButton.contentTintColor = dayCount > 1 ? .white : NSColor.white.withAlphaComponent(0.35)
            toggleButton.contentTintColor = .white
            plusButton.contentTintColor = dayCount < 31 ? .white : NSColor.white.withAlphaComponent(0.35)
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderWidth = 0
            layer?.shadowOpacity = 0
            toggleButton.contentTintColor = theme.textMuted.nsColor
        }
    }

    @objc private func decrementClicked() {
        if dayCount > 1 { onStep?(-1) }
    }

    @objc private func incrementClicked() {
        if dayCount < 31 { onStep?(1) }
    }

    @objc private func togglePopover() {
        if let popover, popover.isShown {
            popover.performClose(nil)
            applyStyle()
            return
        }
        let controller = DayCountPopoverContentViewController(
            theme: theme,
            dayCount: dayCount,
            onStep: { [weak self] delta in
                self?.onStep?(delta)
            },
            onSelectPreset: { [weak self] target in
                guard let self else { return }
                let delta = target - self.dayCount
                if delta != 0 {
                    self.onStep?(delta)
                }
                self.popover?.performClose(nil)
                self.applyStyle()
            }
        )
        popoverController = controller

        let nextPopover = NSPopover()
        nextPopover.behavior = .transient
        nextPopover.animates = true
        nextPopover.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        nextPopover.contentViewController = controller
        nextPopover.delegate = self
        popover = nextPopover

        nextPopover.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
        applyStyle()
    }
}

extension DayCountStepperView: NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
        popoverController = nil
        applyStyle()
    }
}

@MainActor
private final class DayCountPopoverContentViewController: NSViewController {
    private var theme: TaktTheme
    private var dayCount: Int
    private let onStep: (Int) -> Void
    private let onSelectPreset: (Int) -> Void

    private let minusButton = NSButton()
    private let countLabel = NSTextField(labelWithString: "")
    private let plusButton = NSButton()
    private let dividerView = NSView()
    private var presetButtons: [(count: Int, button: NSButton)] = []

    init(
        theme: TaktTheme,
        dayCount: Int,
        onStep: @escaping (Int) -> Void,
        onSelectPreset: @escaping (Int) -> Void
    ) {
        self.theme = theme
        self.dayCount = dayCount
        self.onStep = onStep
        self.onSelectPreset = onSelectPreset
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 204, height: 98))
        root.wantsLayer = true
        view = root

        let stepperStack = NSStackView()
        stepperStack.translatesAutoresizingMaskIntoConstraints = false
        stepperStack.orientation = .horizontal
        stepperStack.alignment = .centerY
        stepperStack.distribution = .fill
        stepperStack.spacing = 6

        for (button, symbol, tip, action) in [
            (minusButton, "minus", "Fewer days", #selector(decrementClicked)),
            (plusButton, "plus", "More days", #selector(incrementClicked))
        ] {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 5
            button.imagePosition = .imageOnly
            button.setButtonType(.momentaryChange)
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold))
            button.toolTip = tip
            button.target = self
            button.action = action
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 26),
                button.heightAnchor.constraint(equalToConstant: 24)
            ])
        }

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.alignment = .center
        countLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        countLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        stepperStack.addArrangedSubview(minusButton)
        stepperStack.addArrangedSubview(countLabel)
        stepperStack.addArrangedSubview(plusButton)

        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.wantsLayer = true

        let row1Presets = [1, 2, 3, 4, 5, 7]
        let row2Presets = [9, 10, 14, 21, 31]

        let row1 = makePresetRow(row1Presets)
        let row2 = makePresetRow(row2Presets)

        let presetsStack = NSStackView(views: [row1, row2])
        presetsStack.translatesAutoresizingMaskIntoConstraints = false
        presetsStack.orientation = .vertical
        presetsStack.alignment = .leading
        presetsStack.spacing = 4

        root.addSubview(stepperStack)
        root.addSubview(dividerView)
        root.addSubview(presetsStack)

        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 204),
            stepperStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            stepperStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            stepperStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),

            dividerView.topAnchor.constraint(equalTo: stepperStack.bottomAnchor, constant: 8),
            dividerView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            dividerView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            dividerView.heightAnchor.constraint(equalToConstant: 0.5),

            presetsStack.topAnchor.constraint(equalTo: dividerView.bottomAnchor, constant: 8),
            presetsStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            presetsStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            presetsStack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10)
        ])

        applyAppearance()
    }

    private func makePresetRow(_ values: [Int]) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 4
        for value in values {
            let button = NSButton(title: "\(value)", target: self, action: #selector(presetClicked(_:)))
            button.translatesAutoresizingMaskIntoConstraints = false
            button.tag = value
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 5
            button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 27),
                button.heightAnchor.constraint(equalToConstant: 22)
            ])
            presetButtons.append((value, button))
            row.addArrangedSubview(button)
        }
        return row
    }

    func update(theme: TaktTheme, dayCount: Int) {
        self.theme = theme
        self.dayCount = dayCount
        if isViewLoaded {
            applyAppearance()
        }
    }

    private func applyAppearance() {
        let surface = theme.isDark ? theme.bgElevated : theme.bgCanvas
        view.layer?.backgroundColor = surface.cgColor
        dividerView.layer?.backgroundColor = theme.borderSubtle.cgColor

        countLabel.stringValue = dayCount == 1 ? "1 day" : "\(dayCount) days"
        countLabel.textColor = theme.textPrimary.nsColor

        let canDec = dayCount > 1
        let canInc = dayCount < 31
        minusButton.isEnabled = canDec
        plusButton.isEnabled = canInc
        let controlBg = theme.isDark ? theme.bgHover.withOpacity(0.85) : theme.bgElevated
        minusButton.layer?.backgroundColor = controlBg.cgColor
        plusButton.layer?.backgroundColor = controlBg.cgColor
        minusButton.contentTintColor = canDec ? theme.textPrimary.nsColor : theme.textMuted.withOpacity(0.35).nsColor
        plusButton.contentTintColor = canInc ? theme.textPrimary.nsColor : theme.textMuted.withOpacity(0.35).nsColor

        for (value, button) in presetButtons {
            let isActive = value == dayCount
            if isActive {
                button.layer?.backgroundColor = theme.textPrimary.cgColor
                button.layer?.borderWidth = 0
                button.layer?.borderColor = NSColor.clear.cgColor
            } else {
                button.layer?.backgroundColor = theme.isDark
                    ? theme.bgHover.withOpacity(0.55).cgColor
                    : theme.bgElevated.withOpacity(0.75).cgColor
                button.layer?.borderWidth = 0.5
                button.layer?.borderColor = theme.borderSubtle.cgColor
            }
            let textColor = isActive ? (theme.isDark ? theme.todayText.nsColor : NSColor.white) : theme.textPrimary.nsColor
            button.attributedTitle = NSAttributedString(
                string: "\(value)",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: isActive ? .semibold : .regular),
                    .foregroundColor: textColor
                ]
            )
        }
    }

    @objc private func decrementClicked() {
        onStep(-1)
    }

    @objc private func incrementClicked() {
        onStep(1)
    }

    @objc private func presetClicked(_ sender: NSButton) {
        onSelectPreset(sender.tag)
    }
}

/// Sticky day column header row (`34 pt` standard, `52 pt` with `Working Location` pills).
/// Supports subtle `bg.hover` pill, single-click select date, and double-click drill-down to Day view.
@MainActor
private final class DayHeaderRowView: NSView {
    var theme: TaktTheme = .taktDark {
        didSet {
            guard oldValue != theme else { return }
            rebuildCachedAttributes()
            needsDisplay = true
        }
    }
    var days: [Date] = [] {
        didSet {
            guard oldValue != days else { return }
            needsDisplay = true
        }
    }
    var bufferedDays: [Date] = [] {
        didSet {
            guard oldValue != bufferedDays else { return }
            needsDisplay = true
        }
    }
    var bufferDayOffset: Int = 0 {
        didSet {
            guard oldValue != bufferDayOffset else { return }
            needsDisplay = true
        }
    }
    var panOffsetX: CGFloat = 0 {
        didSet {
            if !panOffsetX.isFinite {
                panOffsetX = 0
                return
            }
            guard abs(oldValue - panOffsetX) > 0.01 else { return }
            needsDisplay = true
        }
    }
    var selectedDate: Date = Date() {
        didSet {
            guard oldValue != selectedDate else { return }
            needsDisplay = true
        }
    }
    var primaryTimeZone: TimeZone = .current {
        didSet {
            guard oldValue != primaryTimeZone else { return }
            cachedCalendar = TimeGridRenderCache.gregorianCalendar(for: primaryTimeZone)
            cachedWeekdayFormatter = TimeGridRenderCache.dateFormatter(format: "EEE", timeZone: primaryTimeZone)
            needsDisplay = true
        }
    }
    var workingLocationsByBufferedDay: [Int: TaktGridEventItem] = [:] {
        didSet {
            guard oldValue != workingLocationsByBufferedDay else { return }
            needsDisplay = true
        }
    }
    var weatherByDayKey: [String: DailyWeatherSummary] = [:] {
        didSet {
            guard oldValue != weatherByDayKey else { return }
            needsDisplay = true
        }
    }
    var weatherUseCelsius: Bool = false {
        didSet {
            guard oldValue != weatherUseCelsius else { return }
            needsDisplay = true
        }
    }
    var onSelectDate: ((Date) -> Void)?
    var onDrillDownDay: ((Date) -> Void)?
    var onScrollWheel: ((NSEvent) -> Bool)?

    private var hoveredBufferedIndex: Int?
    private var didSetHandCursor = false
    private var trackingArea: NSTrackingArea?
    private var weatherPopover: NSPopover?
    nonisolated(unsafe) private var resignKeyObserver: NSObjectProtocol?

    private lazy var cachedCalendar: Calendar = TimeGridRenderCache.gregorianCalendar(for: primaryTimeZone)
    private lazy var cachedWeekdayFormatter: DateFormatter = TimeGridRenderCache.dateFormatter(
        format: "EEE",
        timeZone: primaryTimeZone
    )
    private var weekdayMutedAttrs: [NSAttributedString.Key: Any] = [:]
    private var weekdayTodayAttrs: [NSAttributedString.Key: Any] = [:]
    private var numberPrimaryAttrs: [NSAttributedString.Key: Any] = [:]
    private var numberTodayAttrs: [NSAttributedString.Key: Any] = [:]
    private var chipAttrs: [NSAttributedString.Key: Any] = [:]
    private var hasBuiltAttributes = false

    override var isFlipped: Bool { true }

    deinit {
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            resignKeyObserver = nil
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            resignKeyObserver = nil
        }
        if newWindow == nil {
            weatherPopover?.performClose(nil)
            weatherPopover = nil
            if let existing = trackingArea {
                removeTrackingArea(existing)
                trackingArea = nil
            }
            clearHoverAndCursor()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.clearHoverAndCursor()
            }
        }
    }

    override func updateTrackingAreas() {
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

    private func rebuildCachedAttributes() {
        let unifiedHeaderFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        weekdayMutedAttrs = [
            .font: unifiedHeaderFont,
            .foregroundColor: theme.textMuted.nsColor
        ]
        weekdayTodayAttrs = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
            .foregroundColor: theme.textPrimary.nsColor
        ]
        numberPrimaryAttrs = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular),
            .foregroundColor: theme.textMuted.nsColor
        ]
        numberTodayAttrs = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: theme.todayText.nsColor
        ]
        chipAttrs = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: theme.textSecondary.nsColor,
            .paragraphStyle: TimeGridRenderCache.truncatingTailStyle
        ]
        hasBuiltAttributes = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        theme.bgCanvas.nsColor.setFill()
        dirtyRect.fill()

        guard !days.isEmpty,
              bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0,
              panOffsetX.isFinite else { return }

        if !hasBuiltAttributes {
            rebuildCachedAttributes()
        }

        let colWidth = bounds.width / CGFloat(days.count)
        let cal = cachedCalendar
        let weekdayFmt = cachedWeekdayFormatter
        let now = Date()

        let rawScale = window?.backingScaleFactor ?? 2.0
        let scale = rawScale.isFinite && rawScale > 0 ? rawScale : 2.0
        let px = TaktMetrics.hairlineWidth(scale: scale)

        let drawDays = bufferedDays.isEmpty ? days : bufferedDays
        let offset = bufferedDays.isEmpty ? 0 : bufferDayOffset

        let weatherIconSize: CGFloat = 10
        let weatherGap: CGFloat = 4

        for (renderIdx, day) in drawDays.enumerated() {
            let visibleIdx = renderIdx - offset
            let x = CGFloat(visibleIdx) * colWidth - panOffsetX
            let colRect = NSRect(x: x, y: 0, width: colWidth, height: bounds.height)
            guard colRect.intersects(dirtyRect) else { continue }

            let isToday = cal.isDate(day, inSameDayAs: now)
            let isHovered = hoveredBufferedIndex == renderIdx

            // Subtle hover pill over day header.
            if isHovered {
                let hoverRect = NSRect(x: x + 6, y: 4, width: max(0, colWidth - 12), height: 26)
                theme.bgHover.nsColor.setFill()
                NSBezierPath(roundedRect: hoverRect, xRadius: 6, yRadius: 6).fill()
            }

            let weekdayText = weekdayFmt.string(from: day)
            let dayNumText = "\(cal.component(.day, from: day))"

            let weekdayAttrs = isToday ? weekdayTodayAttrs : weekdayMutedAttrs
            let numberAttrs = isToday ? numberTodayAttrs : numberPrimaryAttrs

            let weekdaySize = (weekdayText as NSString).size(withAttributes: weekdayAttrs)
            let numberSize = (dayNumText as NSString).size(withAttributes: numberAttrs)
            let pillWidth: CGFloat = isToday ? max(24, numberSize.width + 10) : numberSize.width
            let pillHeight: CGFloat = 20
            let gap: CGFloat = colWidth < 80 ? 3 : 5
            let weatherSummary = colWidth >= 56
                ? weatherByDayKey[DailyWeatherSummary.dayKey(for: day, timeZone: primaryTimeZone)]
                : nil
            let weatherWidth: CGFloat = weatherSummary != nil ? (weatherGap + weatherIconSize) : 0
            let totalWidth = weekdaySize.width + gap + pillWidth + weatherWidth
            let startX = x + (colWidth - totalWidth) / 2
            let rowCenterY: CGFloat = bounds.height >= 48 ? 15 : bounds.height / 2

            (weekdayText as NSString).draw(
                at: NSPoint(x: startX, y: rowCenterY - weekdaySize.height / 2),
                withAttributes: weekdayAttrs
            )

            let numX = startX + weekdaySize.width + gap
            if isToday {
                let pillRect = NSRect(x: numX, y: rowCenterY - pillHeight / 2, width: pillWidth, height: pillHeight)
                theme.todayPill.nsColor.setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5).fill()
                (dayNumText as NSString).draw(
                    at: NSPoint(x: pillRect.midX - numberSize.width / 2, y: pillRect.midY - numberSize.height / 2),
                    withAttributes: numberAttrs
                )
            } else {
                (dayNumText as NSString).draw(
                    at: NSPoint(x: numX, y: rowCenterY - numberSize.height / 2),
                    withAttributes: numberAttrs
                )
            }

            if let weather = weatherSummary {
                let iconX = numX + pillWidth + weatherGap
                let iconRect = NSRect(
                    x: iconX,
                    y: rowCenterY - weatherIconSize / 2,
                    width: weatherIconSize,
                    height: weatherIconSize
                )
                if let tinted = TimeGridRenderCache.tintedSymbol(
                    name: weather.symbolName,
                    pointSize: weatherIconSize,
                    color: theme.textMuted.nsColor
                ) {
                    tinted.draw(in: iconRect)
                }
            }

            // Working Location slim 18 pt pill in Day Column Header.
            if let workingLoc = workingLocationsByBufferedDay[renderIdx], bounds.height >= 48 {
                let chipMaxWidth = max(24, colWidth - 12)
                let chipRect = NSRect(x: x + 6, y: 30, width: chipMaxWidth, height: 18)
                theme.bgElevated.nsColor.setFill()
                NSBezierPath(roundedRect: chipRect, xRadius: 4, yRadius: 4).fill()

                let glyphSize: CGFloat = 10
                if let tinted = TimeGridRenderCache.tintedSymbol(
                    name: workingLoc.workingLocationSymbolName,
                    pointSize: glyphSize,
                    color: theme.textSecondary.nsColor
                ) {
                    tinted.draw(
                        in: NSRect(
                            x: chipRect.minX + 5,
                            y: chipRect.midY - glyphSize / 2,
                            width: glyphSize,
                            height: glyphSize
                        )
                    )
                }

                let labelRect = NSRect(
                    x: chipRect.minX + 19,
                    y: chipRect.minY + 2.5,
                    width: max(0, chipRect.width - 24),
                    height: 14
                )
                (workingLoc.title as NSString).draw(in: labelRect, withAttributes: chipAttrs)
            }

            // Vertical dividers omitted in the day header row (they begin cleanly in the all-day strip below).
        }

        // Bottom hairline divider.
        theme.borderSubtle.nsColor.setFill()
        let bottomY = floor((bounds.height - px) * scale) / scale
        NSRect(x: 0, y: bottomY, width: bounds.width, height: px).fill()
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let hit = bufferedIndex(at: point.x)
        if hit != hoveredBufferedIndex {
            hoveredBufferedIndex = hit
            needsDisplay = true
        }
        if hit != nil {
            NSCursor.pointingHand.set()
            didSetHandCursor = true
        } else if didSetHandCursor {
            NSCursor.arrow.set()
            didSetHandCursor = false
        }
    }

    override func mouseExited(with event: NSEvent) {
        clearHoverAndCursor()
    }

    private func clearHoverAndCursor() {
        if hoveredBufferedIndex != nil {
            hoveredBufferedIndex = nil
            needsDisplay = true
        }
        if didSetHandCursor {
            NSCursor.arrow.set()
            didSetHandCursor = false
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if onScrollWheel?(event) == true {
            return
        }
        super.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let idx = bufferedIndex(at: point.x) else { return }
        let drawDays = bufferedDays.isEmpty ? days : bufferedDays
        guard drawDays.indices.contains(idx) else { return }
        let day = drawDays[idx]

        if let hit = weatherIconHit(at: point, bufferedIndex: idx, day: day) {
            showWeatherPopover(for: hit.summary, relativeTo: hit.rect)
            return
        }

        if event.clickCount >= 2 {
            onDrillDownDay?(day)
        } else {
            onSelectDate?(day)
        }
    }

    private func weatherIconHit(
        at point: NSPoint,
        bufferedIndex: Int,
        day: Date
    ) -> (rect: NSRect, summary: DailyWeatherSummary)? {
        guard !days.isEmpty, bounds.width > 0 else { return nil }
        let colWidth = bounds.width / CGFloat(days.count)
        guard colWidth >= 56 else { return nil }
        let dayKey = DailyWeatherSummary.dayKey(for: day, timeZone: primaryTimeZone)
        guard let summary = weatherByDayKey[dayKey] else { return nil }

        if !hasBuiltAttributes {
            rebuildCachedAttributes()
        }
        let offset = bufferedDays.isEmpty ? 0 : bufferDayOffset
        let visibleIdx = bufferedIndex - offset
        let x = CGFloat(visibleIdx) * colWidth - panOffsetX
        let isToday = cachedCalendar.isDate(day, inSameDayAs: Date())
        let weekdayText = cachedWeekdayFormatter.string(from: day)
        let dayNumText = "\(cachedCalendar.component(.day, from: day))"
        let weekdaySize = (weekdayText as NSString).size(withAttributes: isToday ? weekdayTodayAttrs : weekdayMutedAttrs)
        let numberSize = (dayNumText as NSString).size(withAttributes: isToday ? numberTodayAttrs : numberPrimaryAttrs)
        let pillWidth: CGFloat = isToday ? max(24, numberSize.width + 10) : numberSize.width
        let gap: CGFloat = colWidth < 80 ? 3 : 5
        let weatherIconSize: CGFloat = 10
        let weatherGap: CGFloat = 4
        let totalWidth = weekdaySize.width + gap + pillWidth + weatherGap + weatherIconSize
        let startX = x + (colWidth - totalWidth) / 2
        let rowCenterY: CGFloat = bounds.height >= 48 ? 15 : bounds.height / 2
        let iconRect = NSRect(
            x: startX + weekdaySize.width + gap + pillWidth + weatherGap,
            y: rowCenterY - weatherIconSize / 2,
            width: weatherIconSize,
            height: weatherIconSize
        )
        guard iconRect.insetBy(dx: -4, dy: -4).contains(point) else { return nil }
        return (iconRect, summary)
    }

    private func showWeatherPopover(for summary: DailyWeatherSummary, relativeTo rect: NSRect) {
        weatherPopover?.performClose(nil)
        let controller = WeatherDetailPopoverViewController(
            theme: theme,
            summary: summary,
            useCelsius: weatherUseCelsius
        )
        let nextPopover = NSPopover()
        nextPopover.behavior = .transient
        nextPopover.animates = true
        nextPopover.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        nextPopover.contentViewController = controller
        weatherPopover = nextPopover
        nextPopover.show(relativeTo: rect, of: self, preferredEdge: .maxY)
    }

    private func bufferedIndex(at x: CGFloat) -> Int? {
        guard !days.isEmpty,
              x.isFinite, panOffsetX.isFinite,
              bounds.width.isFinite, bounds.width > 0 else { return nil }
        let colWidth = bounds.width / CGFloat(days.count)
        let ratio = Double((x + panOffsetX) / colWidth)
        guard ratio.isFinite, abs(ratio) < Double(Int.max / 2) else { return nil }
        let visibleIdx = Int(floor(ratio))
        let drawDays = bufferedDays.isEmpty ? days : bufferedDays
        let offset = bufferedDays.isEmpty ? 0 : bufferDayOffset
        let bufferedIdx = visibleIdx + offset
        return drawDays.indices.contains(bufferedIdx) ? bufferedIdx : nil
    }
}

@MainActor
private final class WeatherDetailPopoverViewController: NSViewController {
    private let theme: TaktTheme
    private let summary: DailyWeatherSummary
    private let useCelsius: Bool

    init(theme: TaktTheme, summary: DailyWeatherSummary, useCelsius: Bool) {
        self.theme = theme
        self.summary = summary
        self.useCelsius = useCelsius
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 170, height: 74))
        root.wantsLayer = true
        root.layer?.backgroundColor = theme.bgElevated.cgColor
        view = root

        let content = NSStackView()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 4

        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 6

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSImage(
            systemSymbolName: summary.symbolName,
            accessibilityDescription: summary.conditionDescription
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        iconView.contentTintColor = theme.textPrimary.nsColor
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16)
        ])

        let conditionLabel = NSTextField(labelWithString: summary.conditionDescription)
        conditionLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        conditionLabel.textColor = theme.textPrimary.nsColor

        headerRow.addArrangedSubview(iconView)
        headerRow.addArrangedSubview(conditionLabel)
        content.addArrangedSubview(headerRow)

        let tempLabel = NSTextField(labelWithString: summary.formattedHighLow(useCelsius: useCelsius))
        tempLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        tempLabel.textColor = theme.textSecondary.nsColor
        content.addArrangedSubview(tempLabel)

        if let precip = summary.precipitationProbability {
            let precipRow = NSStackView()
            precipRow.orientation = .horizontal
            precipRow.alignment = .centerY
            precipRow.spacing = 4

            let dropView = NSImageView()
            dropView.translatesAutoresizingMaskIntoConstraints = false
            dropView.image = NSImage(systemSymbolName: "drop", accessibilityDescription: "Precipitation")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.5, weight: .medium))
            dropView.contentTintColor = theme.textMuted.nsColor
            NSLayoutConstraint.activate([
                dropView.widthAnchor.constraint(equalToConstant: 11),
                dropView.heightAnchor.constraint(equalToConstant: 11)
            ])

            let precipLabel = NSTextField(labelWithString: "\(precip)% precipitation")
            precipLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            precipLabel.textColor = theme.textMuted.nsColor

            precipRow.addArrangedSubview(dropView)
            precipRow.addArrangedSubview(precipLabel)
            content.addArrangedSubview(precipRow)
        }

        root.addSubview(content)
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: 150),
            content.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10)
        ])
    }
}
