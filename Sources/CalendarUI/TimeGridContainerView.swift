import AppKit
import CalendarCore

/// Composite AppKit container hosting:
/// - Pinned top-left timezone acronym header (`PST`)
/// - Day Column Header row (`34 pt` standard, `52 pt` with `Working Location` pills, hover pill,
///   single-click select date, double-click drill-down to Day view)
/// - Collapsible All-Day / Multi-Day strip (`0 pt` when empty, max 3 rows + `+N more`)
/// - Pinned left timezone gutter (`54 pt`, live red current-time badge)
/// - Scrollable `TimeGridCanvasView` with continuous 1:1 horizontal trackpad panning,
///   vertical axis-lock, snap-to-day deceleration, and launch scroll anchoring (`now - 2h`, clamped `07:00–15:00`).
@MainActor
public final class TimeGridContainerView: NSView {
    private enum ScrollAxisLock {
        case none
        case horizontal
        case vertical
    }

    private let timezoneHeaderView = TimezoneGutterHeaderView()
    private let dayHeaderView = DayHeaderRowView()
    private let allDayStripView = AllDayStripView()
    private let gutterView = TimeGutterView()
    private let scrollView = HorizontalPanInterceptingScrollView()
    private let canvasView = TimeGridCanvasView()

    private var gutterWidthConstraint: NSLayoutConstraint?
    private var dayHeaderHeightConstraint: NSLayoutConstraint?
    private var allDayHeightConstraint: NSLayoutConstraint?
    private var didPerformInitialScroll = false

    // Horizontal trackpad pan state
    private let bufferDayCount = 3
    private var panOffsetX: CGFloat = 0
    private var axisLock: ScrollAxisLock = .none
    private var panSnapTimer: Timer?
    private var panSnapStartOffset: CGFloat = 0
    private var panSnapTargetOffset: CGFloat = 0
    private var panSnapTargetShift: Int = 0
    private var panSnapStartTime: CFTimeInterval = 0
    private let panSnapDuration: TimeInterval = 0.16

    private var currentDays: [Date] = []
    private var currentCallbacks = TimeGridCallbacks()
    private var currentTimeZone: TimeZone = .current
    private var currentLaunchAnchorHour: Int = 9

    nonisolated(unsafe) private var minuteTimer: Timer?
    nonisolated(unsafe) private var scrollObserver: NSObjectProtocol?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupHierarchy()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupHierarchy()
    }

    deinit {
        minuteTimer?.invalidate()
        if let observer = scrollObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func setupHierarchy() {
        wantsLayer = true
        clipsToBounds = true
        layer?.masksToBounds = true

        timezoneHeaderView.translatesAutoresizingMaskIntoConstraints = false
        dayHeaderView.translatesAutoresizingMaskIntoConstraints = false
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
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
        scrollView.documentView = canvasView
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.onScrollWheel = { [weak self] event in
            self?.handleScrollWheel(event) ?? false
        }

        addSubview(timezoneHeaderView)
        addSubview(dayHeaderView)
        addSubview(allDayStripView)
        addSubview(gutterView)
        addSubview(scrollView)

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
            Task { @MainActor [weak self] in
                self?.syncGutterScroll()
            }
        }
    }

    public override func layout() {
        super.layout()
        let contentWidth = max(1, scrollView.contentSize.width)
        let contentHeight = canvasView.hourHeight * 24
        if abs(canvasView.frame.width - contentWidth) > 0.5 || abs(canvasView.frame.height - contentHeight) > 0.5 {
            canvasView.frame = NSRect(x: 0, y: 0, width: contentWidth, height: contentHeight)
        }
        syncGutterScroll()

        if !didPerformInitialScroll && scrollView.contentSize.height > 10 {
            didPerformInitialScroll = true
            scrollToHour(currentLaunchAnchorHour, animated: false)
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            startMinuteTimer()
        } else {
            minuteTimer?.invalidate()
            minuteTimer = nil
            panSnapTimer?.invalidate()
            panSnapTimer = nil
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
        menuHandlers: TaktEventContextMenuHandlers = TaktEventContextMenuHandlers(),
        callbacks: TimeGridCallbacks = TimeGridCallbacks()
    ) {
        let filteredEvents = TaktGridLayoutEngine.filterEvents(events, showDeclinedEvents: preferences.showDeclinedEvents)
        let density = preferences.gridDensity
        let use24HourTime = preferences.timeFormat.uses24HourTime()
        currentLaunchAnchorHour = preferences.launchScrollAnchorHour()

        applyInternal(
            days: days,
            taktEvents: filteredEvents,
            selectedDate: selectedDate,
            selectedEventID: selectedEventID,
            draftEvent: draftEvent,
            hourHeight: density.hourHeight,
            primaryTimeZone: primaryTimeZone,
            secondaryTimeZone: secondaryTimeZone,
            workingHoursStart: preferences.workingHoursStart,
            workingHoursEnd: preferences.workingHoursEnd,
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

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = primaryTimeZone

        let bufferedDays: [Date]
        if let firstDay = days.first {
            bufferedDays = ((-bufferDayCount)..<(days.count + bufferDayCount)).map { offset in
                cal.date(byAdding: .day, value: offset, to: firstDay) ?? firstDay.addingTimeInterval(Double(offset) * 86_400)
            }
        } else {
            bufferedDays = []
        }

        let workingLocations = TaktGridLayoutEngine.workingLocationsByDay(
            events: taktEvents,
            days: bufferedDays,
            calendar: cal
        )
        let visibleHasWorkingLocation = workingLocations.keys.contains { idx in
            idx >= bufferDayCount && idx < bufferDayCount + days.count
        }
        let headerHeight = TaktGridLayoutEngine.dayHeaderHeight(hasWorkingLocation: visibleHasWorkingLocation)
        dayHeaderHeightConstraint?.constant = headerHeight

        layer?.backgroundColor = theme.bgCanvas.cgColor

        timezoneHeaderView.theme = theme
        timezoneHeaderView.primaryTimeZone = primaryTimeZone
        timezoneHeaderView.anchorDate = days.first ?? Date()

        dayHeaderView.theme = theme
        dayHeaderView.days = days
        dayHeaderView.bufferedDays = bufferedDays
        dayHeaderView.bufferDayOffset = bufferDayCount
        dayHeaderView.panOffsetX = panOffsetX
        dayHeaderView.selectedDate = selectedDate
        dayHeaderView.primaryTimeZone = primaryTimeZone
        dayHeaderView.workingLocationsByBufferedDay = workingLocations
        dayHeaderView.onSelectDate = callbacks.onSelectDate
        dayHeaderView.onDrillDownDay = callbacks.onDrillDownDay

        allDayStripView.theme = theme
        allDayStripView.dayCount = max(1, days.count)
        allDayStripView.bufferDayOffset = bufferDayCount
        allDayStripView.panOffsetX = panOffsetX
        allDayStripView.taktPlacedEvents = TaktGridLayoutEngine.layoutAllDayEvents(
            taktEvents,
            days: bufferedDays,
            calendar: cal
        )
        allDayStripView.selectedEventID = selectedEventID
        allDayStripView.availableCalendars = availableCalendars
        allDayStripView.menuHandlers = menuHandlers
        allDayStripView.onSelectTaktEvent = { item in
            callbacks.onSelectTaktEvent?(item)
        }
        allDayStripView.onSelectEvent = { event in
            callbacks.onSelectEvent?(event)
        }
        allDayHeightConstraint?.constant = allDayStripView.requiredHeight

        gutterView.theme = theme
        gutterView.primaryTimeZone = primaryTimeZone
        gutterView.secondaryTimeZone = secondaryTimeZone
        gutterView.anchorDate = days.first ?? Date()
        gutterView.hourHeight = hourHeight
        gutterView.use24HourTime = use24HourTime
        gutterWidthConstraint?.constant = gutterView.requiredWidth

        canvasView.theme = theme
        canvasView.primaryTimeZone = primaryTimeZone
        canvasView.bufferDayCount = bufferDayCount
        canvasView.panOffsetX = panOffsetX
        canvasView.hourHeight = hourHeight
        canvasView.workingHoursStart = workingHoursStart
        canvasView.workingHoursEnd = workingHoursEnd
        canvasView.days = days
        canvasView.taktEvents = taktEvents
        canvasView.selectedEventID = selectedEventID
        canvasView.draftEvent = draftEvent
        canvasView.isAvailabilityMode = isAvailabilityMode
        canvasView.use24HourTime = use24HourTime
        canvasView.availableCalendars = availableCalendars
        canvasView.menuHandlers = menuHandlers
        canvasView.callbacks = callbacks

        refreshCurrentTime()
        needsLayout = true
    }

    // MARK: - Scrolling Helpers

    public func scrollToHour(_ hour: Int, animated: Bool = false) {
        let clampedHour = max(0, min(23, hour))
        let maxScrollY = max(0, canvasView.frame.height - scrollView.contentSize.height)
        let targetY = min(maxScrollY, max(0, CGFloat(clampedHour) * canvasView.hourHeight))
        let targetOrigin = NSPoint(x: 0, y: targetY)
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = TaktMetrics.paneAnimationDuration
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
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = currentTimeZone
        return cal
    }

    private func syncGutterScroll() {
        gutterView.scrollOffsetY = scrollView.contentView.bounds.origin.y
    }

    // MARK: - Continuous 1:1 Horizontal Trackpad Panning

    private func handleScrollWheel(_ event: NSEvent) -> Bool {
        guard !currentDays.isEmpty, scrollView.contentSize.width > 10 else { return false }

        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY

        // Discrete scroll wheels (e.g. Shift + mouse wheel) step by ±1 day cleanly.
        if !event.hasPreciseScrollingDeltas {
            guard abs(dx) > abs(dy) && abs(dx) > 0.1,
                  let anchor = currentDays.first else {
                return false
            }
            let step = dx < 0 ? 1 : -1
            if let shifted = currentCalendar.date(byAdding: .day, value: step, to: anchor) {
                let cal = currentCalendar
                let nextDays = currentDays.compactMap { cal.date(byAdding: .day, value: step, to: $0) }
                if nextDays.count == currentDays.count {
                    applyLocalDayShift(nextDays)
                }
                currentCallbacks.onPanAnchorChanged?(shifted)
            }
            return true
        }

        // Reset axis lock on a new trackpad gesture.
        if event.phase == .mayBegin || event.phase == .began {
            cancelPanSnapAnimation()
            axisLock = .none
        }

        if axisLock == .none {
            if abs(dx) > 2.5 && abs(dx) > abs(dy) * 1.15 {
                axisLock = .horizontal
            } else if abs(dy) > 2.5 && abs(dy) >= abs(dx) * 1.15 {
                axisLock = .vertical
            } else if abs(dx) > abs(dy) && abs(dx) > 0.5 {
                return true
            } else {
                return false
            }
        }

        if axisLock == .vertical {
            if event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended || event.momentumPhase == .cancelled {
                axisLock = .none
            }
            return false
        }

        let colWidth = max(1, scrollView.contentSize.width / CGFloat(currentDays.count))
        let maxPan = colWidth * CGFloat(bufferDayCount)

        if event.phase == .ended || event.phase == .cancelled {
            if event.momentumPhase == [] {
                beginSnapToNearestDay(colWidth: colWidth)
            }
            return true
        }

        if event.momentumPhase == .ended || event.momentumPhase == .cancelled {
            beginSnapToNearestDay(colWidth: colWidth)
            return true
        }

        // Track 1:1 with finger delta without triggering SwiftUI re-renders mid-gesture.
        // Swiping left (negative deltaX) increases panOffsetX to reveal later days.
        panOffsetX = max(-maxPan, min(maxPan, panOffsetX - dx))
        applyPanOffsetX(panOffsetX)

        // Synthetic/phase-less horizontal trackpad events snap immediately.
        if event.phase == [] && event.momentumPhase == [] {
            beginSnapToNearestDay(colWidth: colWidth)
        }
        return true
    }

    private func beginSnapToNearestDay(colWidth: CGFloat) {
        let targetShift = Int((panOffsetX / colWidth).rounded())
        let targetOffset = CGFloat(targetShift) * colWidth
        axisLock = .none

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || abs(targetOffset - panOffsetX) < 0.5 {
            commitPanSnap(targetShift: targetShift)
            return
        }

        cancelPanSnapAnimation()
        panSnapStartOffset = panOffsetX
        panSnapTargetOffset = targetOffset
        panSnapTargetShift = targetShift
        panSnapStartTime = CACurrentMediaTime()

        panSnapTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stepPanSnapAnimation()
            }
        }
    }

    private func stepPanSnapAnimation() {
        let elapsed = CACurrentMediaTime() - panSnapStartTime
        let progress = min(1.0, elapsed / panSnapDuration)
        // Ease-out cubic deceleration.
        let eased = 1.0 - pow(1.0 - progress, 3.0)
        panOffsetX = panSnapStartOffset + (panSnapTargetOffset - panSnapStartOffset) * CGFloat(eased)
        applyPanOffsetX(panOffsetX)

        if progress >= 1.0 {
            cancelPanSnapAnimation()
            commitPanSnap(targetShift: panSnapTargetShift)
        }
    }

    private func commitPanSnap(targetShift: Int) {
        if targetShift != 0,
           let anchor = currentDays.first,
           let shifted = currentCalendar.date(byAdding: .day, value: targetShift, to: anchor) {
            let cal = currentCalendar
            let nextDays = currentDays.compactMap { cal.date(byAdding: .day, value: targetShift, to: $0) }
            panOffsetX = 0
            if nextDays.count == currentDays.count {
                applyLocalDayShift(nextDays)
            } else {
                applyPanOffsetX(0)
            }
            currentCallbacks.onPanAnchorChanged?(shifted)
        } else {
            panOffsetX = 0
            applyPanOffsetX(0)
        }
    }

    private func applyLocalDayShift(_ nextDays: [Date]) {
        currentDays = nextDays
        let cal = currentCalendar
        let bufferedDays: [Date]
        if let firstDay = nextDays.first {
            bufferedDays = ((-bufferDayCount)..<(nextDays.count + bufferDayCount)).map { offset in
                cal.date(byAdding: .day, value: offset, to: firstDay)
                    ?? firstDay.addingTimeInterval(Double(offset) * 86_400)
            }
        } else {
            bufferedDays = []
        }
        dayHeaderView.days = nextDays
        dayHeaderView.bufferedDays = bufferedDays
        dayHeaderView.panOffsetX = 0
        allDayStripView.panOffsetX = 0
        canvasView.days = nextDays
        canvasView.panOffsetX = 0
    }

    private func applyPanOffsetX(_ offset: CGFloat) {
        dayHeaderView.panOffsetX = offset
        allDayStripView.panOffsetX = offset
        canvasView.panOffsetX = offset
    }

    private func cancelPanSnapAnimation() {
        panSnapTimer?.invalidate()
        panSnapTimer = nil
    }

    // MARK: - Current Time Timer

    private func startMinuteTimer() {
        minuteTimer?.invalidate()
        minuteTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.window?.isVisible == true else { return }
                self.refreshCurrentTime()
            }
        }
    }

    private func refreshCurrentTime() {
        let now = Date()
        canvasView.currentDate = now
        gutterView.currentDate = now

        let cal = currentCalendar
        let todayStart = cal.startOfDay(for: now)
        let elapsed = now.timeIntervalSince(todayStart)
        if elapsed >= 0 && elapsed <= 86_400 {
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

/// Pinned top-left cell above `TimeGutterView` showing the primary timezone acronym (`PST`).
@MainActor
private final class TimezoneGutterHeaderView: NSView {
    var theme: TaktTheme = .taktDark { didSet { needsDisplay = true } }
    var primaryTimeZone: TimeZone = .current { didSet { needsDisplay = true } }
    var anchorDate: Date = Date() { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        theme.bgCanvas.nsColor.setFill()
        dirtyRect.fill()

        let scale = window?.backingScaleFactor ?? 2.0
        let px = TaktMetrics.hairlineWidth(scale: scale)

        let acronym = TaktGridFormatting.timezoneAcronym(for: primaryTimeZone, at: anchorDate)
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        let attrs: [NSAttributedString.Key: Any] = [
            .font: TaktTypography.timezoneAcronymNSFont,
            .foregroundColor: theme.textMuted.nsColor,
            .paragraphStyle: style
        ]
        NSAttributedString(string: acronym, attributes: attrs)
            .draw(in: NSRect(x: 4, y: 11, width: max(0, bounds.width - 12), height: 14))

        // Right & bottom hairlines.
        theme.borderGridVertical.nsColor.setFill()
        NSRect(x: bounds.width - px, y: 0, width: px, height: bounds.height).fill()
        theme.borderSubtle.nsColor.setFill()
        NSRect(x: 0, y: bounds.height - px, width: bounds.width, height: px).fill()
    }
}

/// Sticky day column header row (`34 pt` standard, `52 pt` with `Working Location` pills).
/// Supports subtle `bg.hover` pill, single-click select date, and double-click drill-down to Day view.
@MainActor
private final class DayHeaderRowView: NSView {
    var theme: TaktTheme = .taktDark { didSet { needsDisplay = true } }
    var days: [Date] = [] { didSet { needsDisplay = true } }
    var bufferedDays: [Date] = [] { didSet { needsDisplay = true } }
    var bufferDayOffset: Int = 0 { didSet { needsDisplay = true } }
    var panOffsetX: CGFloat = 0 { didSet { needsDisplay = true } }
    var selectedDate: Date = Date() { didSet { needsDisplay = true } }
    var primaryTimeZone: TimeZone = .current { didSet { needsDisplay = true } }
    var workingLocationsByBufferedDay: [Int: TaktGridEventItem] = [:] { didSet { needsDisplay = true } }
    var onSelectDate: ((Date) -> Void)?
    var onDrillDownDay: ((Date) -> Void)?

    private var hoveredBufferedIndex: Int?
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }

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

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        theme.bgCanvas.nsColor.setFill()
        dirtyRect.fill()

        guard !days.isEmpty else { return }

        let colWidth = bounds.width / CGFloat(days.count)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = primaryTimeZone
        let now = Date()

        let weekdayFmt = DateFormatter()
        weekdayFmt.locale = Locale(identifier: "en_US_POSIX")
        weekdayFmt.timeZone = primaryTimeZone
        weekdayFmt.dateFormat = "EEE"

        let scale = window?.backingScaleFactor ?? 2.0
        let px = TaktMetrics.hairlineWidth(scale: scale)

        let drawDays = bufferedDays.isEmpty ? days : bufferedDays
        let offset = bufferedDays.isEmpty ? 0 : bufferDayOffset

        for (renderIdx, day) in drawDays.enumerated() {
            let visibleIdx = renderIdx - offset
            let x = CGFloat(visibleIdx) * colWidth - panOffsetX
            let colRect = NSRect(x: x, y: 0, width: colWidth, height: bounds.height)
            guard colRect.intersects(dirtyRect) else { continue }

            let isToday = cal.isDate(day, inSameDayAs: now)
            let isSelected = cal.isDate(day, inSameDayAs: selectedDate)
            let isHovered = hoveredBufferedIndex == renderIdx

            // Subtle hover pill over day header.
            if isHovered {
                let hoverRect = NSRect(x: x + 6, y: 4, width: max(0, colWidth - 12), height: 26)
                theme.bgHover.nsColor.setFill()
                NSBezierPath(roundedRect: hoverRect, xRadius: 6, yRadius: 6).fill()
            }

            let weekdayText = weekdayFmt.string(from: day)
            let dayNumText = "\(cal.component(.day, from: day))"

            let weekdayAttrs: [NSAttributedString.Key: Any] = [
                .font: TaktTypography.dayHeaderWeekdayNSFont,
                .foregroundColor: (isToday ? theme.textPrimary : theme.textMuted).nsColor
            ]
            let numberAttrs: [NSAttributedString.Key: Any] = [
                .font: TaktTypography.dayHeaderNumberNSFont,
                .foregroundColor: (isToday ? theme.todayText : theme.textPrimary).nsColor
            ]

            let weekdaySize = (weekdayText as NSString).size(withAttributes: weekdayAttrs)
            let numberSize = (dayNumText as NSString).size(withAttributes: numberAttrs)
            let pillWidth: CGFloat = isToday ? max(26, numberSize.width + 10) : numberSize.width
            let pillHeight: CGFloat = 22
            let gap: CGFloat = colWidth < 80 ? 3 : 5
            let totalWidth = weekdaySize.width + gap + pillWidth
            let startX = x + (colWidth - totalWidth) / 2
            let rowCenterY: CGFloat = 17

            NSAttributedString(string: weekdayText, attributes: weekdayAttrs)
                .draw(at: NSPoint(x: startX, y: rowCenterY - weekdaySize.height / 2))

            let numX = startX + weekdaySize.width + gap
            if isToday {
                let pillRect = NSRect(x: numX, y: rowCenterY - pillHeight / 2, width: pillWidth, height: pillHeight)
                theme.todayPill.nsColor.setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: 6, yRadius: 6).fill()
                NSAttributedString(string: dayNumText, attributes: numberAttrs)
                    .draw(at: NSPoint(x: pillRect.midX - numberSize.width / 2, y: pillRect.midY - numberSize.height / 2))
            } else {
                if isSelected {
                    let ringRect = NSRect(
                        x: numX - 5,
                        y: rowCenterY - pillHeight / 2,
                        width: numberSize.width + 10,
                        height: pillHeight
                    )
                    theme.textMuted.withOpacity(0.45).nsColor.setStroke()
                    let ring = NSBezierPath(roundedRect: ringRect, xRadius: 6, yRadius: 6)
                    ring.lineWidth = px
                    ring.stroke()
                }
                NSAttributedString(string: dayNumText, attributes: numberAttrs)
                    .draw(at: NSPoint(x: numX, y: rowCenterY - numberSize.height / 2))
            }

            // Working Location slim 18 pt pill in Day Column Header.
            if let workingLoc = workingLocationsByBufferedDay[renderIdx], bounds.height >= 48 {
                let chipMaxWidth = max(24, colWidth - 12)
                let chipRect = NSRect(x: x + 6, y: 30, width: chipMaxWidth, height: 18)
                theme.bgElevated.nsColor.setFill()
                NSBezierPath(roundedRect: chipRect, xRadius: 4, yRadius: 4).fill()

                let glyphSize: CGFloat = 10
                if let symbol = NSImage(systemSymbolName: workingLoc.workingLocationSymbolName, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: glyphSize, weight: .medium)) {
                    let glyphColor = theme.textSecondary.nsColor
                    let tinted = NSImage(size: NSSize(width: glyphSize, height: glyphSize), flipped: false) { rect in
                        symbol.draw(in: rect)
                        glyphColor.set()
                        rect.fill(using: .sourceAtop)
                        return true
                    }
                    tinted.draw(in: NSRect(x: chipRect.minX + 5, y: chipRect.midY - glyphSize / 2, width: glyphSize, height: glyphSize))
                }

                let chipStyle = NSMutableParagraphStyle()
                chipStyle.lineBreakMode = .byTruncatingTail
                let chipAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                    .foregroundColor: theme.textSecondary.nsColor,
                    .paragraphStyle: chipStyle
                ]
                let labelRect = NSRect(
                    x: chipRect.minX + 19,
                    y: chipRect.minY + 2.5,
                    width: max(0, chipRect.width - 24),
                    height: 14
                )
                NSAttributedString(string: workingLoc.title, attributes: chipAttrs).draw(in: labelRect)
            }

            // Vertical column separator.
            if visibleIdx > 0 || panOffsetX != 0 {
                theme.borderGridVertical.nsColor.setFill()
                let dividerX = floor(x * scale) / scale
                NSRect(x: dividerX, y: 0, width: px, height: bounds.height).fill()
            }
        }

        // Bottom hairline divider.
        theme.borderSubtle.nsColor.setFill()
        NSRect(x: 0, y: bounds.height - px, width: bounds.width, height: px).fill()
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
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredBufferedIndex != nil {
            hoveredBufferedIndex = nil
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let idx = bufferedIndex(at: point.x) else { return }
        let drawDays = bufferedDays.isEmpty ? days : bufferedDays
        guard drawDays.indices.contains(idx) else { return }
        let day = drawDays[idx]

        if event.clickCount >= 2 {
            onDrillDownDay?(day)
        } else {
            onSelectDate?(day)
        }
    }

    private func bufferedIndex(at x: CGFloat) -> Int? {
        guard !days.isEmpty else { return nil }
        let colWidth = bounds.width / CGFloat(days.count)
        let visibleIdx = Int(floor((x + panOffsetX) / colWidth))
        let drawDays = bufferedDays.isEmpty ? days : bufferedDays
        let offset = bufferedDays.isEmpty ? 0 : bufferDayOffset
        let bufferedIdx = visibleIdx + offset
        return drawDays.indices.contains(bufferedIdx) ? bufferedIdx : nil
    }
}
