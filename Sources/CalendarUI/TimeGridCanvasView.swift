import AppKit
import CalendarCore

/// 60Hz battery-friendly AppKit canvas for the Day/Week time grid.
/// Uses on-demand `draw(_:)` for gridlines and events, plus lightweight `CALayer` overlays
/// for the current-time indicator and live drag previews.
@MainActor
public final class TimeGridCanvasView: NSView {
    private enum InteractionState {
        case idle
        case creating(anchorDay: Int, anchorMinute: Int, currentDay: Int, currentMinute: Int)
        case moving(
            event: TimeGridEvent,
            grabOffsetMinutes: Int,
            durationMinutes: Int,
            currentDay: Int,
            currentStartMinute: Int,
            isDuplicate: Bool
        )
        case resizingTop(event: TimeGridEvent, dayIndex: Int, fixedEndMinute: Int, currentStartMinute: Int)
        case resizingBottom(event: TimeGridEvent, dayIndex: Int, fixedStartMinute: Int, currentEndMinute: Int)
        case selectingAvailability(dayIndex: Int, anchorMinute: Int, currentMinute: Int)
    }

    public var days: [Date] = [] {
        didSet { recomputeLayout() }
    }
    public var events: [TimeGridEvent] = [] {
        didSet { recomputeLayout() }
    }
    public var selectedEventID: String? {
        didSet { needsDisplay = true }
    }
    public var hourHeight: CGFloat = TimeGridDensity.default.hourHeight {
        didSet {
            invalidateIntrinsicContentSize()
            recomputeLayout()
        }
    }
    public var primaryTimeZone: TimeZone = .current {
        didSet { recomputeLayout() }
    }
    public var isAvailabilityMode: Bool = false
    public var use24HourTime: Bool = false {
        didSet { needsDisplay = true }
    }
    public var callbacks = TimeGridCallbacks()
    public var currentDate: Date = Date() {
        didSet { updateCurrentTimeLayer() }
    }

    private var placedByDay: [[PlacedTimedEvent]] = []
    private var interaction: InteractionState = .idle
    private var trackingArea: NSTrackingArea?

    private let dragPreviewLayer = CALayer()
    private let dragLabelLayer = CATextLayer()
    private let currentTimeLayer = CALayer()
    private let currentTimeDotLayer = CALayer()

    private lazy var timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayers()
    }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: hourHeight * 24)
    }

    private func setupLayers() {
        wantsLayer = true

        dragPreviewLayer.isHidden = true
        dragPreviewLayer.cornerRadius = 4
        dragPreviewLayer.borderWidth = 1.5

        dragLabelLayer.fontSize = 10.5
        dragLabelLayer.contentsScale = window?.backingScaleFactor ?? 2.0
        dragLabelLayer.alignmentMode = .left
        dragLabelLayer.foregroundColor = NSColor.white.cgColor
        dragPreviewLayer.addSublayer(dragLabelLayer)

        currentTimeLayer.backgroundColor = NSColor.systemRed.cgColor
        currentTimeDotLayer.backgroundColor = NSColor.systemRed.cgColor
        currentTimeDotLayer.cornerRadius = 3

        layer?.addSublayer(dragPreviewLayer)
        layer?.addSublayer(currentTimeLayer)
        layer?.addSublayer(currentTimeDotLayer)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        dragLabelLayer.contentsScale = window?.backingScaleFactor ?? 2.0
        updateCurrentTimeLayer()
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
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    private var primaryCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = primaryTimeZone
        return cal
    }

    private var currentGeometry: TimeGridGeometry {
        let colWidth = days.isEmpty ? bounds.width : bounds.width / CGFloat(days.count)
        return TimeGridGeometry(
            days: days,
            calendar: primaryCalendar,
            dayColumnWidth: max(1, colWidth),
            hourHeight: hourHeight
        )
    }

    private func recomputeLayout() {
        guard !days.isEmpty, bounds.width > 0 else {
            placedByDay = []
            needsDisplay = true
            return
        }

        let cal = primaryCalendar
        let colWidth = bounds.width / CGFloat(days.count)
        var newPlaced: [[PlacedTimedEvent]] = []
        newPlaced.reserveCapacity(days.count)

        for (idx, dayStart) in days.enumerated() {
            let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86400)
            let dayPlaced = OverlapLayoutEngine.layoutDayEvents(
                events,
                dayStart: dayStart,
                dayEnd: dayEnd,
                dayIndex: idx,
                dayOriginX: CGFloat(idx) * colWidth,
                dayWidth: colWidth,
                hourHeight: hourHeight
            )
            newPlaced.append(dayPlaced)
        }

        placedByDay = newPlaced
        updateCurrentTimeLayer()
        updateAccessibilityChildren()
        needsDisplay = true
    }

    // MARK: - Current-Time Overlay

    public func updateCurrentTimeLayer() {
        guard !days.isEmpty, bounds.width > 0 else {
            currentTimeLayer.isHidden = true
            currentTimeDotLayer.isHidden = true
            return
        }

        let geom = currentGeometry
        let now = currentDate
        var matchedDay: Int?
        var matchedY: CGFloat?

        for idx in days.indices {
            if let y = geom.yPosition(forDate: now, dayIndex: idx) {
                matchedDay = idx
                matchedY = y
                break
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let dayIdx = matchedDay, let y = matchedY {
            let x = CGFloat(dayIdx) * geom.dayColumnWidth
            currentTimeLayer.isHidden = false
            currentTimeDotLayer.isHidden = false
            currentTimeLayer.frame = CGRect(x: x, y: y - 0.75, width: geom.dayColumnWidth, height: 1.5)
            currentTimeDotLayer.frame = CGRect(x: x - 3, y: y - 3, width: 6, height: 6)
        } else {
            currentTimeLayer.isHidden = true
            currentTimeDotLayer.isHidden = true
        }
        CATransaction.commit()
    }

    // MARK: - Drawing (60Hz On-Demand)

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !days.isEmpty else { return }

        let scale = window?.backingScaleFactor ?? 2.0
        let px = 1.0 / scale
        let colWidth = bounds.width / CGFloat(days.count)
        let cal = primaryCalendar
        let now = currentDate

        // 1. Past-time dimming.
        NSColor.black.withAlphaComponent(0.06).setFill()
        for (idx, dayStart) in days.enumerated() {
            let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86400)
            let x = CGFloat(idx) * colWidth
            if dayEnd <= now {
                NSRect(x: x, y: 0, width: colWidth, height: bounds.height).intersection(dirtyRect).fill()
            } else if dayStart < now {
                let elapsedY = CGFloat(now.timeIntervalSince(dayStart) / 3600.0) * hourHeight
                NSRect(x: x, y: 0, width: colWidth, height: elapsedY).intersection(dirtyRect).fill()
            }
        }

        // 2. Hour & half-hour hairlines.
        for hour in 0..<24 {
            let y = floor(CGFloat(hour) * hourHeight * scale) / scale
            if y >= dirtyRect.minY - 2 && y <= dirtyRect.maxY + 2 {
                NSColor.separatorColor.withAlphaComponent(0.22).setFill()
                NSRect(x: dirtyRect.minX, y: y, width: dirtyRect.width, height: px).fill()
            }

            let halfY = floor((CGFloat(hour) + 0.5) * hourHeight * scale) / scale
            if halfY >= dirtyRect.minY - 2 && halfY <= dirtyRect.maxY + 2 {
                NSColor.separatorColor.withAlphaComponent(0.09).setFill()
                NSRect(x: dirtyRect.minX, y: halfY, width: dirtyRect.width, height: px).fill()
            }
        }

        // 3. Vertical day column dividers.
        NSColor.separatorColor.withAlphaComponent(0.22).setFill()
        for col in 1..<days.count {
            let x = floor(CGFloat(col) * colWidth * scale) / scale
            if x >= dirtyRect.minX - 2 && x <= dirtyRect.maxX + 2 {
                NSRect(x: x, y: dirtyRect.minY, width: px, height: dirtyRect.height).fill()
            }
        }

        // 4. Event blocks.
        let titleFont = NSFont.systemFont(ofSize: 12, weight: .medium)
        let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        let titleStyle = NSMutableParagraphStyle()
        titleStyle.lineBreakMode = .byTruncatingTail

        timeFormatter.timeZone = primaryTimeZone
        timeFormatter.dateFormat = use24HourTime ? "HH:mm" : "h:mm a"

        for dayEvents in placedByDay {
            for placed in dayEvents {
                let rect = placed.frame
                guard rect.intersects(dirtyRect) else { continue }

                let event = placed.event
                let isPast = event.endDate <= now
                let isSelected = event.id == selectedEventID
                let baseColor = NSColor.fromHex(event.colorHex)
                let contentAlpha: CGFloat = isPast ? 0.55 : 1.0
                let fillAlpha: CGFloat = isSelected ? 0.34 : 0.20

                baseColor.withAlphaComponent(fillAlpha * contentAlpha).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()

                // Left 2.5px accent bar.
                baseColor.withAlphaComponent(contentAlpha).setFill()
                let barRect = NSRect(x: rect.minX, y: rect.minY, width: 2.5, height: rect.height)
                NSBezierPath(roundedRect: barRect, xRadius: 1.25, yRadius: 1.25).fill()

                if isSelected {
                    baseColor.setStroke()
                    let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), xRadius: 4, yRadius: 4)
                    border.lineWidth = 1.5
                    border.stroke()
                } else if event.status == .tentative {
                    baseColor.withAlphaComponent(0.6 * contentAlpha).setStroke()
                    let dashed = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
                    dashed.setLineDash([4, 3], count: 2, phase: 0)
                    dashed.lineWidth = 1
                    dashed.stroke()
                }

                // Title & time text.
                let textX = rect.minX + 7
                let textWidth = max(0, rect.width - 11)
                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: titleFont,
                    .foregroundColor: NSColor.labelColor.withAlphaComponent(contentAlpha),
                    .paragraphStyle: titleStyle,
                    .strikethroughStyle: event.status == .cancelled ? NSUnderlineStyle.single.rawValue : 0
                ]

                let titleRect = NSRect(x: textX, y: rect.minY + 3, width: textWidth, height: 16)
                NSAttributedString(string: event.title, attributes: titleAttrs).draw(in: titleRect)

                if rect.height >= 34 {
                    let timeStr = "\(timeFormatter.string(from: event.startDate)) – \(timeFormatter.string(from: event.endDate))"
                    let timeAttrs: [NSAttributedString.Key: Any] = [
                        .font: timeFont,
                        .foregroundColor: NSColor.secondaryLabelColor.withAlphaComponent(contentAlpha),
                        .paragraphStyle: titleStyle
                    ]
                    let timeRect = NSRect(x: textX, y: rect.minY + 19, width: textWidth, height: 14)
                    NSAttributedString(string: timeStr, attributes: timeAttrs).draw(in: timeRect)
                }
            }
        }
    }

    // MARK: - Pointer & Direct Manipulation

    public override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch currentGeometry.hitTestEvent(at: point, placedEventsByDay: placedByDay) {
        case .event(_, .topEdge), .event(_, .bottomEdge):
            NSCursor.resizeUpDown.set()
        case .event:
            NSCursor.openHand.set()
        case .none:
            if isAvailabilityMode || event.modifierFlags.contains(.shift) {
                NSCursor.crosshair.set()
            } else {
                NSCursor.arrow.set()
            }
        }
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let geom = currentGeometry
        let snap = snapGranularity(for: event.modifierFlags)

        switch geom.hitTestEvent(at: point, placedEventsByDay: placedByDay) {
        case .event(let placed, let zone):
            callbacks.onSelectEvent?(placed.event)
            guard !placed.event.isReadOnly else { return }

            switch zone {
            case .topEdge:
                interaction = .resizingTop(
                    event: placed.event,
                    dayIndex: placed.dayIndex,
                    fixedEndMinute: placed.endMinute,
                    currentStartMinute: placed.startMinute
                )
            case .bottomEdge:
                interaction = .resizingBottom(
                    event: placed.event,
                    dayIndex: placed.dayIndex,
                    fixedStartMinute: placed.startMinute,
                    currentEndMinute: placed.endMinute
                )
            case .interior:
                let pointerMinute = geom.minuteOffset(forY: point.y, dayIndex: placed.dayIndex, snap: .fiveMinutes)
                let grabOffset = max(0, pointerMinute - placed.startMinute)
                let duration = max(snap.rawValue, placed.endMinute - placed.startMinute)
                interaction = .moving(
                    event: placed.event,
                    grabOffsetMinutes: grabOffset,
                    durationMinutes: duration,
                    currentDay: placed.dayIndex,
                    currentStartMinute: placed.startMinute,
                    isDuplicate: event.modifierFlags.contains(.option)
                )
                NSCursor.closedHand.set()
            }

        case .none:
            callbacks.onSelectEvent?(nil)
            let dayIdx = geom.dayIndex(forX: point.x)
            let minute = geom.minuteOffset(forY: point.y, dayIndex: dayIdx, snap: snap)
            if isAvailabilityMode || event.modifierFlags.contains(.shift) {
                interaction = .selectingAvailability(dayIndex: dayIdx, anchorMinute: minute, currentMinute: minute + snap.rawValue)
            } else {
                interaction = .creating(anchorDay: dayIdx, anchorMinute: minute, currentDay: dayIdx, currentMinute: minute + snap.rawValue)
            }
        }

        updateDragPreviewLayer(snap: snap)
    }

    public override func mouseDragged(with event: NSEvent) {
        autoscroll(with: event)
        let point = convert(event.locationInWindow, from: nil)
        applyDragUpdate(at: point, modifiers: event.modifierFlags)
    }

    public override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard case .idle = interaction else {
            if let windowPoint = window?.mouseLocationOutsideOfEventStream {
                let point = convert(windowPoint, from: nil)
                applyDragUpdate(at: point, modifiers: event.modifierFlags)
            }
            return
        }
    }

    public override func mouseUp(with event: NSEvent) {
        defer {
            interaction = .idle
            hideDragPreviewLayer()
            NSCursor.arrow.set()
        }

        let geom = currentGeometry
        let snap = snapGranularity(for: event.modifierFlags)

        switch interaction {
        case .idle:
            break

        case .creating(let anchorDay, let anchorMin, _, let currentMin):
            let startMin = min(anchorMin, currentMin)
            let endMin = max(startMin + snap.rawValue, max(anchorMin, currentMin))
            let startDate = geom.date(forDayIndex: anchorDay, minuteOffset: startMin)
            let endDate = geom.date(forDayIndex: anchorDay, minuteOffset: endMin)
            callbacks.onCreateEvent?(startDate, endDate)

        case .moving(let movedEvent, _, let durationMin, let currentDay, let currentStartMin, let isDuplicate):
            let startDate = geom.date(forDayIndex: currentDay, minuteOffset: currentStartMin)
            let endDate = geom.date(forDayIndex: currentDay, minuteOffset: currentStartMin + durationMin)
            if isDuplicate {
                callbacks.onDuplicateEvent?(movedEvent, startDate, endDate)
            } else if startDate != movedEvent.startDate || endDate != movedEvent.endDate {
                callbacks.onMoveEvent?(movedEvent, startDate, endDate)
            }

        case .resizingTop(let resizedEvent, let dayIdx, let fixedEndMin, let currentStartMin):
            let startDate = geom.date(forDayIndex: dayIdx, minuteOffset: currentStartMin)
            let endDate = geom.date(forDayIndex: dayIdx, minuteOffset: fixedEndMin)
            if startDate != resizedEvent.startDate {
                callbacks.onResizeEvent?(resizedEvent, startDate, endDate)
            }

        case .resizingBottom(let resizedEvent, let dayIdx, let fixedStartMin, let currentEndMin):
            let startDate = geom.date(forDayIndex: dayIdx, minuteOffset: fixedStartMin)
            let endDate = geom.date(forDayIndex: dayIdx, minuteOffset: currentEndMin)
            if endDate != resizedEvent.endDate {
                callbacks.onResizeEvent?(resizedEvent, startDate, endDate)
            }

        case .selectingAvailability(let dayIdx, let anchorMin, let currentMin):
            let startMin = min(anchorMin, currentMin)
            let endMin = max(startMin + snap.rawValue, max(anchorMin, currentMin))
            let startDate = geom.date(forDayIndex: dayIdx, minuteOffset: startMin)
            let endDate = geom.date(forDayIndex: dayIdx, minuteOffset: endMin)
            let formatted = AvailabilityFormatter.format(startDate: startDate, endDate: endDate, timeZone: primaryTimeZone)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(formatted, forType: .string)
            callbacks.onCopyAvailability?(formatted, startDate, endDate)
        }
    }

    private func applyDragUpdate(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let geom = currentGeometry
        let snap = snapGranularity(for: modifiers)
        let dayIdx = geom.dayIndex(forX: point.x)
        let minute = geom.minuteOffset(forY: point.y, dayIndex: dayIdx, snap: snap)

        switch interaction {
        case .idle:
            return
        case .creating(let anchorDay, let anchorMin, _, _):
            interaction = .creating(anchorDay: anchorDay, anchorMinute: anchorMin, currentDay: dayIdx, currentMinute: minute)
        case .moving(let ev, let grabOffset, let duration, _, _, _):
            let maxStart = max(0, geom.dayDurationMinutes(forDayIndex: dayIdx) - duration)
            let snappedStart = max(0, min(maxStart, geom.minuteOffset(forY: point.y - (CGFloat(grabOffset) / 60.0) * hourHeight, dayIndex: dayIdx, snap: snap)))
            interaction = .moving(
                event: ev,
                grabOffsetMinutes: grabOffset,
                durationMinutes: duration,
                currentDay: dayIdx,
                currentStartMinute: snappedStart,
                isDuplicate: modifiers.contains(.option)
            )
        case .resizingTop(let ev, let fixedDay, let fixedEndMin, _):
            let clampedStart = min(fixedEndMin - snap.rawValue, minute)
            interaction = .resizingTop(event: ev, dayIndex: fixedDay, fixedEndMinute: fixedEndMin, currentStartMinute: max(0, clampedStart))
        case .resizingBottom(let ev, let fixedDay, let fixedStartMin, _):
            let maxMin = geom.dayDurationMinutes(forDayIndex: fixedDay)
            let clampedEnd = max(fixedStartMin + snap.rawValue, minute)
            interaction = .resizingBottom(event: ev, dayIndex: fixedDay, fixedStartMinute: fixedStartMin, currentEndMinute: min(maxMin, clampedEnd))
        case .selectingAvailability(let fixedDay, let anchorMin, _):
            let minInFixedDay = geom.minuteOffset(forY: point.y, dayIndex: fixedDay, snap: snap)
            interaction = .selectingAvailability(dayIndex: fixedDay, anchorMinute: anchorMin, currentMinute: minInFixedDay)
        }

        updateDragPreviewLayer(snap: snap)
    }

    private func snapGranularity(for modifiers: NSEvent.ModifierFlags) -> SnapGranularity {
        modifiers.contains(.option) ? .fiveMinutes : .fifteenMinutes
    }

    private func updateDragPreviewLayer(snap: SnapGranularity) {
        let geom = currentGeometry
        let previewSpec: (dayIndex: Int, startMin: Int, endMin: Int, color: NSColor, prefix: String)?

        switch interaction {
        case .idle:
            previewSpec = nil
        case .creating(let day, let anchor, _, let current):
            let s = min(anchor, current)
            let e = max(s + snap.rawValue, max(anchor, current))
            previewSpec = (day, s, e, .systemBlue, "New Event")
        case .moving(let ev, _, let dur, let day, let startMin, let isDup):
            previewSpec = (day, startMin, startMin + dur, NSColor.fromHex(ev.colorHex), isDup ? "Copy: \(ev.title)" : ev.title)
        case .resizingTop(let ev, let day, let fixedEnd, let startMin):
            previewSpec = (day, startMin, fixedEnd, NSColor.fromHex(ev.colorHex), ev.title)
        case .resizingBottom(let ev, let day, let fixedStart, let endMin):
            previewSpec = (day, fixedStart, endMin, NSColor.fromHex(ev.colorHex), ev.title)
        case .selectingAvailability(let day, let anchor, let current):
            let s = min(anchor, current)
            let e = max(s + snap.rawValue, max(anchor, current))
            previewSpec = (day, s, e, .systemTeal, "Copy Free Slot")
        }

        guard let spec = previewSpec else {
            hideDragPreviewLayer()
            return
        }

        let x = CGFloat(spec.dayIndex) * geom.dayColumnWidth + 2
        let width = max(12, geom.dayColumnWidth - 4)
        let y = (CGFloat(spec.startMin) / 60.0) * hourHeight
        let height = max(16, (CGFloat(spec.endMin - spec.startMin) / 60.0) * hourHeight)

        let sDate = geom.date(forDayIndex: spec.dayIndex, minuteOffset: spec.startMin)
        let eDate = geom.date(forDayIndex: spec.dayIndex, minuteOffset: spec.endMin)
        timeFormatter.timeZone = primaryTimeZone
        timeFormatter.dateFormat = use24HourTime ? "HH:mm" : "h:mm a"
        let rangeText = "\(spec.prefix) • \(timeFormatter.string(from: sDate)) – \(timeFormatter.string(from: eDate))"

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dragPreviewLayer.isHidden = false
        dragPreviewLayer.frame = CGRect(x: x, y: y, width: width, height: height)
        dragPreviewLayer.backgroundColor = spec.color.withAlphaComponent(0.30).cgColor
        dragPreviewLayer.borderColor = spec.color.cgColor
        dragLabelLayer.string = rangeText
        dragLabelLayer.frame = CGRect(x: 6, y: 3, width: max(0, width - 12), height: 16)
        CATransaction.commit()
    }

    private func hideDragPreviewLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dragPreviewLayer.isHidden = true
        CATransaction.commit()
    }

    // MARK: - Accessibility

    private func updateAccessibilityChildren() {
        let elements: [NSAccessibilityElement] = placedByDay.flatMap { dayEvents in
            dayEvents.map { placed in
                let element = NSAccessibilityElement()
                element.setAccessibilityParent(self)
                element.setAccessibilityRole(.button)
                element.setAccessibilityLabel(placed.event.title)
                let frameInScreen = window?.convertToScreen(convert(placed.frame, to: nil)) ?? placed.frame
                element.setAccessibilityFrame(frameInScreen)
                return element
            }
        }
        setAccessibilityChildren(elements)
    }
}
