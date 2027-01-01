import AppKit
import CalendarCore

/// Composite AppKit container hosting the sticky day header, collapsible all-day strip,
/// synchronized dual-timezone left gutter, and scrollable `TimeGridCanvasView`.
@MainActor
public final class TimeGridContainerView: NSView {
    private let dayHeaderView = DayHeaderRowView()
    private let allDayStripView = AllDayStripView()
    private let gutterView = TimeGutterView()
    private let scrollView = NSScrollView()
    private let canvasView = TimeGridCanvasView()

    private var gutterWidthConstraint: NSLayoutConstraint?
    private var allDayHeightConstraint: NSLayoutConstraint?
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

        dayHeaderView.translatesAutoresizingMaskIntoConstraints = false
        allDayStripView.translatesAutoresizingMaskIntoConstraints = false
        gutterView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.documentView = canvasView
        scrollView.contentView.postsBoundsChangedNotifications = true

        addSubview(dayHeaderView)
        addSubview(allDayStripView)
        addSubview(gutterView)
        addSubview(scrollView)

        let gutterWidth = gutterView.widthAnchor.constraint(equalToConstant: gutterView.requiredWidth)
        let allDayHeight = allDayStripView.heightAnchor.constraint(equalToConstant: 0)
        gutterWidthConstraint = gutterWidth
        allDayHeightConstraint = allDayHeight

        NSLayoutConstraint.activate([
            dayHeaderView.topAnchor.constraint(equalTo: topAnchor),
            dayHeaderView.leadingAnchor.constraint(equalTo: gutterView.trailingAnchor),
            dayHeaderView.trailingAnchor.constraint(equalTo: trailingAnchor),
            dayHeaderView.heightAnchor.constraint(equalToConstant: 32),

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
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            startMinuteTimer()
        } else {
            minuteTimer?.invalidate()
            minuteTimer = nil
        }
    }

    public func apply(
        days: [Date],
        events: [TimeGridEvent],
        selectedEventID: String?,
        density: TimeGridDensity,
        primaryTimeZone: TimeZone,
        secondaryTimeZone: TimeZone?,
        isAvailabilityMode: Bool,
        use24HourTime: Bool,
        callbacks: TimeGridCallbacks
    ) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = primaryTimeZone

        dayHeaderView.days = days
        dayHeaderView.primaryTimeZone = primaryTimeZone

        allDayStripView.dayCount = max(1, days.count)
        allDayStripView.placedEvents = OverlapLayoutEngine.layoutAllDayEvents(events, days: days, calendar: cal)
        allDayStripView.selectedEventID = selectedEventID
        allDayStripView.onSelectEvent = { event in
            callbacks.onSelectEvent?(event)
        }
        allDayHeightConstraint?.constant = allDayStripView.requiredHeight

        gutterView.primaryTimeZone = primaryTimeZone
        gutterView.secondaryTimeZone = secondaryTimeZone
        gutterView.anchorDate = days.first ?? Date()
        gutterView.hourHeight = density.hourHeight
        gutterView.use24HourTime = use24HourTime
        gutterWidthConstraint?.constant = gutterView.requiredWidth

        canvasView.primaryTimeZone = primaryTimeZone
        canvasView.hourHeight = density.hourHeight
        canvasView.days = days
        canvasView.events = events
        canvasView.selectedEventID = selectedEventID
        canvasView.isAvailabilityMode = isAvailabilityMode
        canvasView.use24HourTime = use24HourTime
        canvasView.callbacks = callbacks

        refreshCurrentTime()
        needsLayout = true
    }

    private func syncGutterScroll() {
        gutterView.scrollOffsetY = scrollView.contentView.bounds.origin.y
    }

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

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = canvasView.primaryTimeZone
        let anchorStart = cal.startOfDay(for: canvasView.days.first ?? now)
        let nowInAnchor = now.timeIntervalSince(anchorStart)
        if nowInAnchor >= 0 && nowInAnchor <= 86400 {
            gutterView.currentTimeY = CGFloat(nowInAnchor / 3600.0) * canvasView.hourHeight
        } else {
            gutterView.currentTimeY = nil
        }
    }
}

/// Sticky day column header row (`Mon 30`, `Tue 31`, ...).
@MainActor
private final class DayHeaderRowView: NSView {
    var days: [Date] = [] { didSet { needsDisplay = true } }
    var primaryTimeZone: TimeZone = .current { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !days.isEmpty else { return }

        let colWidth = bounds.width / CGFloat(days.count)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = primaryTimeZone
        let now = Date()

        let formatter = DateFormatter()
        formatter.timeZone = primaryTimeZone
        formatter.dateFormat = "EEE d"

        let style = NSMutableParagraphStyle()
        style.alignment = .center

        let scale = window?.backingScaleFactor ?? 2.0
        let px = 1.0 / scale

        for (idx, day) in days.enumerated() {
            let isToday = cal.isDate(day, inSameDayAs: now)
            let font = NSFont.systemFont(ofSize: 12, weight: isToday ? .semibold : .medium)
            let color: NSColor = isToday ? .systemRed : .secondaryLabelColor
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: style
            ]
            let rect = NSRect(x: CGFloat(idx) * colWidth, y: 7, width: colWidth, height: 18)
            NSAttributedString(string: formatter.string(from: day), attributes: attrs).draw(in: rect)
        }

        NSColor.separatorColor.withAlphaComponent(0.25).setFill()
        NSRect(x: 0, y: bounds.height - px, width: bounds.width, height: px).fill()
    }
}
