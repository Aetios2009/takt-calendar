import AppKit
import CalendarCore

/// Collapsible top strip above the hourly grid for all-day and multi-day spanning events.
/// Strictly excludes `Working Location` events (those render in the Day Column Header).
@MainActor
public final class AllDayStripView: NSView {
    public var theme: TaktTheme = .taktDark {
        didSet {
            guard oldValue != theme else { return }
            rebuildCachedAttributes()
            needsDisplay = true
        }
    }
    public var dayCount: Int = 1 {
        didSet {
            guard oldValue != dayCount else { return }
            recomputeOverflowCache()
            needsDisplay = true
        }
    }
    public var panOffsetX: CGFloat = 0 {
        didSet {
            if !panOffsetX.isFinite {
                panOffsetX = 0
                return
            }
            guard abs(oldValue - panOffsetX) > 0.01 else { return }
            needsDisplay = true
        }
    }
    public var bufferDayOffset: Int = 0 {
        didSet {
            guard oldValue != bufferDayOffset else { return }
            recomputeOverflowCache()
            needsDisplay = true
        }
    }

    public var taktPlacedEvents: [TaktPlacedAllDayEvent] = [] {
        didSet {
            guard oldValue != taktPlacedEvents else { return }
            recomputeHeightCache()
            recomputeOverflowCache()
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var isExpanded: Bool = false {
        didSet {
            guard oldValue != isExpanded else { return }
            recomputeHeightCache()
            invalidateIntrinsicContentSize()
            needsDisplay = true
            onExpandedChanged?(requiredHeight)
        }
    }
    public var isCollapsed: Bool = false {
        didSet {
            guard oldValue != isCollapsed else { return }
            recomputeHeightCache()
            invalidateIntrinsicContentSize()
            needsDisplay = true
            onExpandedChanged?(requiredHeight)
        }
    }
    public var onExpandedChanged: ((CGFloat) -> Void)?
    var onScrollWheel: ((NSEvent) -> Bool)?

    /// Legacy compatibility property for `TimeGridRepresentable`.
    public var placedEvents: [PlacedAllDayEvent] = [] {
        didSet {
            taktPlacedEvents = placedEvents.map {
                TaktPlacedAllDayEvent(
                    event: .from(legacy: $0.event),
                    startDayIndex: $0.startDayIndex,
                    endDayIndex: $0.endDayIndex,
                    rowIndex: $0.rowIndex
                )
            }
        }
    }

    public var selectedEventID: String? {
        didSet {
            guard oldValue != selectedEventID else { return }
            needsDisplay = true
        }
    }
    public var availableCalendars: [CalendarSource] = []
    public var menuHandlers = TaktEventContextMenuHandlers()
    public var onSelectEvent: ((TimeGridEvent) -> Void)?
    public var onSelectTaktEvent: ((TaktGridEventItem) -> Void)?

    private let pillHeight: CGFloat = 19
    private let rowHeight: CGFloat = 22
    private let verticalPadding: CGFloat = 3
    private let maxVisibleRows = TaktMetrics.allDayMaxVisibleRows

    private var hoveredEventID: String?
    private var hoveredOverflowDay: Int?
    private var hoveredShowLess = false
    private var didSetHandCursor = false
    private var trackingArea: NSTrackingArea?
    nonisolated(unsafe) private var resignKeyObserver: NSObjectProtocol?

    private var cachedMaxRowCount: Int = 0
    private var cachedRequiredHeight: CGFloat = 0
    private var cachedOverflowByDay: [Int: Int] = [:]
    private var pillAttrs: [NSAttributedString.Key: Any] = [:]
    private var overflowAttrs: [NSAttributedString.Key: Any] = [:]
    private var hasBuiltAttributes = false

    public override var isFlipped: Bool { true }

    public var requiredHeight: CGFloat {
        cachedRequiredHeight
    }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: requiredHeight)
    }

    deinit {
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            resignKeyObserver = nil
        }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            resignKeyObserver = nil
        }
        if newWindow == nil {
            if let existing = trackingArea {
                removeTrackingArea(existing)
                trackingArea = nil
            }
            clearHoverAndCursor()
        }
    }

    public override func viewDidMoveToWindow() {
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

    private func rebuildCachedAttributes() {
        pillAttrs = [
            .font: TaktTypography.allDayPillNSFont,
            .paragraphStyle: TimeGridRenderCache.truncatingTailStyle
        ]
        overflowAttrs = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: theme.textMuted.nsColor,
            .paragraphStyle: TimeGridRenderCache.truncatingTailStyle
        ]
        hasBuiltAttributes = true
    }

    private func recomputeHeightCache() {
        guard !taktPlacedEvents.isEmpty else {
            cachedMaxRowCount = 0
            cachedRequiredHeight = 0
            return
        }
        let maxRow = (taktPlacedEvents.map(\.rowIndex).max() ?? 0) + 1
        cachedMaxRowCount = maxRow
        if isCollapsed {
            cachedRequiredHeight = 20
            return
        }
        let hasOverflow = maxRow > maxVisibleRows
        let visibleRowCount: Int
        if isExpanded && hasOverflow {
            visibleRowCount = maxRow + 1
        } else if hasOverflow {
            visibleRowCount = maxVisibleRows + 1
        } else {
            visibleRowCount = min(maxVisibleRows, maxRow)
        }
        cachedRequiredHeight = CGFloat(visibleRowCount) * rowHeight + verticalPadding * 2
    }

    private func recomputeOverflowCache() {
        var counts: [Int: Int] = [:]
        for item in taktPlacedEvents where item.rowIndex >= maxVisibleRows {
            let start = max(0, item.startDayIndex - bufferDayOffset)
            let end = min(dayCount, item.endDayIndex - bufferDayOffset)
            guard start < end else { continue }
            for day in start..<end {
                counts[day, default: 0] += 1
            }
        }
        cachedOverflowByDay = counts
    }

    internal static func clippedCornerFlags(
        barRect: NSRect,
        viewportWidth: CGFloat,
        startDayIndex: Int,
        endDayIndex: Int,
        bufferDayOffset: Int,
        dayCount: Int
    ) -> (flatLeft: Bool, flatRight: Bool) {
        let flatLeft = (startDayIndex - bufferDayOffset < 0) || (barRect.minX < 0)
        let flatRight = (endDayIndex - bufferDayOffset > dayCount) || (barRect.maxX > viewportWidth)
        return (flatLeft, flatRight)
    }

    /// Builds a bar path (flipped Y coordinates: `minY` top, `maxY` bottom) with flat corners
    /// on edges that span outside the visible viewport.
    internal static func barPath(
        rect: NSRect,
        radius: CGFloat,
        flatLeft: Bool,
        flatRight: Bool
    ) -> NSBezierPath {
        if flatLeft && flatRight {
            return NSBezierPath(rect: rect)
        }
        let r = max(0, min(radius, min(rect.width / 2, rect.height / 2)))
        if !flatLeft && !flatRight {
            return NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
        }
        let tl = flatLeft ? 0 : r
        let bl = flatLeft ? 0 : r
        let tr = flatRight ? 0 : r
        let br = flatRight ? 0 : r

        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX + tl, y: rect.minY))
        path.line(to: NSPoint(x: rect.maxX - tr, y: rect.minY))
        if tr > 0 {
            path.appendArc(
                withCenter: NSPoint(x: rect.maxX - tr, y: rect.minY + tr),
                radius: tr,
                startAngle: 270,
                endAngle: 0,
                clockwise: false
            )
        }
        path.line(to: NSPoint(x: rect.maxX, y: rect.maxY - br))
        if br > 0 {
            path.appendArc(
                withCenter: NSPoint(x: rect.maxX - br, y: rect.maxY - br),
                radius: br,
                startAngle: 0,
                endAngle: 90,
                clockwise: false
            )
        }
        path.line(to: NSPoint(x: rect.minX + bl, y: rect.maxY))
        if bl > 0 {
            path.appendArc(
                withCenter: NSPoint(x: rect.minX + bl, y: rect.maxY - bl),
                radius: bl,
                startAngle: 90,
                endAngle: 180,
                clockwise: false
            )
        }
        path.line(to: NSPoint(x: rect.minX, y: rect.minY + tl))
        if tl > 0 {
            path.appendArc(
                withCenter: NSPoint(x: rect.minX + tl, y: rect.minY + tl),
                radius: tl,
                startAngle: 180,
                endAngle: 270,
                clockwise: false
            )
        }
        path.close()
        return path
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        theme.bgCanvas.nsColor.setFill()
        dirtyRect.fill()

        guard dayCount > 0, !taktPlacedEvents.isEmpty,
              bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0,
              panOffsetX.isFinite else { return }

        if !hasBuiltAttributes {
            rebuildCachedAttributes()
        }

        let colWidth = bounds.width / CGFloat(dayCount)
        let rawScale = window?.backingScaleFactor ?? 2.0
        let scale = rawScale.isFinite && rawScale > 0 ? rawScale : 2.0
        let px = TaktMetrics.hairlineWidth(scale: scale)

        // Vertical day separators aligned with panned grid.
        let vAlpha: CGFloat = theme.isDark ? theme.borderGridVertical.alpha * 0.45 : theme.borderGridVertical.alpha
        theme.borderGridVertical.nsColor.withAlphaComponent(vAlpha).setFill()
        let firstVisibleRatio = Double((panOffsetX - 2) / colWidth)
        let lastVisibleRatio = Double((panOffsetX + bounds.width + 2) / colWidth)
        if firstVisibleRatio.isFinite, lastVisibleRatio.isFinite,
           abs(firstVisibleRatio) < Double(Int.max / 4), abs(lastVisibleRatio) < Double(Int.max / 4) {
            let firstCol = Int(floor(firstVisibleRatio))
            let lastCol = Int(ceil(lastVisibleRatio))
            if firstCol <= lastCol {
                for col in firstCol...lastCol where col > 0 || panOffsetX != 0 {
                    let x = floor((CGFloat(col) * colWidth - panOffsetX) * scale) / scale
                    if x >= -2 && x <= bounds.width + 2 {
                        NSRect(x: x, y: 0, width: px, height: max(0, bounds.height - px)).fill()
                    }
                }
            }
        }

        if isCollapsed {
            // Subtle collapsed summary label; clicking anywhere expands all-day rows again.
            let count = taktPlacedEvents.count
            let label = count == 1 ? "1 all-day event" : "\(count) all-day events"
            (label as NSString).draw(
                in: NSRect(x: 8, y: 3, width: max(0, bounds.width - 16), height: 14),
                withAttributes: overflowAttrs
            )
            theme.borderSubtle.nsColor.setFill()
            let bottomY = floor((bounds.height - px) * scale) / scale
            NSRect(x: 0, y: bottomY, width: bounds.width, height: px).fill()
            return
        }

        for item in taktPlacedEvents where isExpanded || item.rowIndex < maxVisibleRows {
            let rect = tileRect(for: item, colWidth: colWidth)
            guard rect.intersects(dirtyRect) else { continue }

            let event = item.event
            let tokens = theme.eventCardTokens(forBaseColor: event.color)
            let isSelected = event.id == selectedEventID
            let isHovered = event.id == hoveredEventID

            let fillColor: NSColor
            let borderColor: NSColor
            let borderWidth: CGFloat
            if event.isDeclined {
                fillColor = .clear
                borderColor = tokens.borderDefault.nsColor.withAlphaComponent(tokens.borderDefault.alpha * 0.55)
                borderWidth = px
            } else if isSelected {
                fillColor = tokens.fillSelected.nsColor
                borderColor = tokens.bar.nsColor.withAlphaComponent(0.85)
                borderWidth = 1.25
            } else if isHovered {
                fillColor = tokens.fillHover.nsColor.withAlphaComponent(tokens.fillHover.alpha * 0.90)
                borderColor = tokens.borderHover.nsColor.withAlphaComponent(tokens.borderHover.alpha * 0.70)
                borderWidth = px
            } else {
                fillColor = tokens.fillDefault.nsColor.withAlphaComponent(tokens.fillDefault.alpha * 0.82)
                borderColor = tokens.borderDefault.nsColor.withAlphaComponent(tokens.borderDefault.alpha * 0.50)
                borderWidth = px
            }

            let clipped = Self.clippedCornerFlags(
                barRect: rect,
                viewportWidth: bounds.width,
                startDayIndex: item.startDayIndex,
                endDayIndex: item.endDayIndex,
                bufferDayOffset: bufferDayOffset,
                dayCount: dayCount
            )
            let alpha: CGFloat = event.isDeclined ? CGFloat(TaktMetrics.declinedEventOpacity) : 1.0
            let path = Self.barPath(rect: rect, radius: 4, flatLeft: clipped.flatLeft, flatRight: clipped.flatRight)
            fillColor.withAlphaComponent(fillColor.alphaComponent * alpha).setFill()
            path.fill()

            // Left 3 pt accent bar clipped to left corners (softened in light mode to match Notion Calendar).
            if !clipped.flatLeft {
                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                let accentBarToken = event.hasEventColorOverride
                    ? theme.eventCardTokens(forBaseColor: event.calendarColor).bar
                    : tokens.bar
                let renderedBar = theme.isDark
                    ? accentBarToken
                    : accentBarToken.mixed(with: .white, amount: 0.42)
                renderedBar.nsColor.withAlphaComponent(alpha).setFill()
                NSRect(x: rect.minX, y: rect.minY, width: TaktMetrics.eventAccentBarWidth, height: rect.height).fill()
                NSGraphicsContext.restoreGraphicsState()
            }

            borderColor.withAlphaComponent(borderColor.alphaComponent * alpha).setStroke()
            let strokePath = Self.barPath(
                rect: rect.insetBy(dx: borderWidth / 2, dy: borderWidth / 2),
                radius: 4,
                flatLeft: clipped.flatLeft,
                flatRight: clipped.flatRight
            )
            strokePath.lineWidth = borderWidth
            strokePath.stroke()

            pillAttrs[.foregroundColor] = tokens.textTitle.nsColor.withAlphaComponent(alpha)
            pillAttrs[.strikethroughStyle] = event.isDeclined ? NSUnderlineStyle.single.rawValue : 0
            let baseTextX = clipped.flatLeft
                ? max(6, rect.minX + 6)
                : rect.minX + TaktMetrics.eventAccentBarWidth + 5
            let maxTextRight = min(rect.maxX - 5, bounds.width - 5)
            let availableTextWidth = max(0, maxTextRight - baseTextX)
            let textRect = NSRect(
                x: baseTextX,
                y: rect.minY + 2,
                width: availableTextWidth,
                height: rect.height - 3
            )
            let titleText = NSAttributedString(string: event.title, attributes: pillAttrs)
            titleText.draw(in: textRect)
        }

        // `+N more` / `Show less` inline toggle row when rows exceed `maxVisibleRows`.
        let hasOverflow = cachedMaxRowCount > maxVisibleRows
        if isExpanded && hasOverflow {
            let rect = showLessRect()
            var attrs = overflowAttrs
            if hoveredShowLess {
                let pillRect = rect.insetBy(dx: -3, dy: -1)
                theme.bgHover.nsColor.setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: 4, yRadius: 4).fill()
                attrs[.foregroundColor] = theme.textPrimary.nsColor
            }
            ("Show less" as NSString).draw(in: rect, withAttributes: attrs)
        } else if !cachedOverflowByDay.isEmpty {
            for (dayIdx, count) in cachedOverflowByDay {
                let rect = overflowBadgeRect(forDay: dayIdx, colWidth: colWidth)
                var attrs = overflowAttrs
                if hoveredOverflowDay == dayIdx {
                    let pillRect = rect.insetBy(dx: -3, dy: -1)
                    theme.bgHover.nsColor.setFill()
                    NSBezierPath(roundedRect: pillRect, xRadius: 4, yRadius: 4).fill()
                    attrs[.foregroundColor] = theme.textPrimary.nsColor
                }
                ("+\(count) more" as NSString).draw(in: rect, withAttributes: attrs)
            }
        }

        // Bottom hairline divider.
        theme.borderSubtle.nsColor.setFill()
        let bottomY = floor((bounds.height - px) * scale) / scale
        NSRect(x: 0, y: bottomY, width: bounds.width, height: px).fill()
    }

    public override func scrollWheel(with event: NSEvent) {
        if onScrollWheel?(event) == true {
            return
        }
        super.scrollWheel(with: event)
    }

    public override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let hitEventID = hitEvent(at: point)?.event.id
        let hitOverflow = (hitEventID == nil && !isExpanded) ? hitOverflowDay(at: point) : nil
        let hitLess = (hitEventID == nil && isExpanded && cachedMaxRowCount > maxVisibleRows)
            && showLessRect().contains(point)
        if hitEventID != hoveredEventID || hitOverflow != hoveredOverflowDay || hitLess != hoveredShowLess {
            hoveredEventID = hitEventID
            hoveredOverflowDay = hitOverflow
            hoveredShowLess = hitLess
            needsDisplay = true
        }
        if hitEventID != nil || hitOverflow != nil || hitLess {
            NSCursor.pointingHand.set()
            didSetHandCursor = true
        } else if didSetHandCursor {
            NSCursor.arrow.set()
            didSetHandCursor = false
        }
    }

    public override func mouseExited(with event: NSEvent) {
        clearHoverAndCursor()
    }

    private func clearHoverAndCursor() {
        if hoveredEventID != nil || hoveredOverflowDay != nil || hoveredShowLess {
            hoveredEventID = nil
            hoveredOverflowDay = nil
            hoveredShowLess = false
            needsDisplay = true
        }
        if didSetHandCursor {
            NSCursor.arrow.set()
            didSetHandCursor = false
        }
    }

    public override func mouseDown(with event: NSEvent) {
        if isCollapsed {
            isCollapsed = false
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if let item = hitEvent(at: point) {
            onSelectTaktEvent?(item.event)
            onSelectEvent?(item.event.asTimeGridEvent)
        } else if isExpanded && cachedMaxRowCount > maxVisibleRows && showLessRect().contains(point) {
            hoveredShowLess = false
            isExpanded = false
        } else if !isExpanded && hitOverflowDay(at: point) != nil {
            hoveredOverflowDay = nil
            isExpanded = true
        }
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let item = hitEvent(at: point) else { return nil }
        return TaktEventContextMenuBuilder.buildMenu(
            for: item.event,
            availableCalendars: availableCalendars,
            theme: theme,
            handlers: menuHandlers
        )
    }

    private func hitEvent(at point: NSPoint) -> TaktPlacedAllDayEvent? {
        guard dayCount > 0,
              point.x.isFinite, point.y.isFinite,
              bounds.width.isFinite, bounds.width > 0,
              panOffsetX.isFinite else { return nil }
        let colWidth = bounds.width / CGFloat(dayCount)
        for item in taktPlacedEvents.reversed() where isExpanded || item.rowIndex < maxVisibleRows {
            if tileRect(for: item, colWidth: colWidth).contains(point) {
                return item
            }
        }
        return nil
    }

    private func overflowBadgeRect(forDay dayIdx: Int, colWidth: CGFloat) -> NSRect {
        let x = CGFloat(dayIdx) * colWidth - panOffsetX + 6
        let y = verticalPadding + CGFloat(maxVisibleRows) * rowHeight + 2
        return NSRect(x: x, y: y, width: max(0, colWidth - 12), height: 16)
    }

    private func showLessRect() -> NSRect {
        let y = verticalPadding + CGFloat(cachedMaxRowCount) * rowHeight + 2
        return NSRect(x: 6, y: y, width: max(0, bounds.width - 12), height: 16)
    }

    private func hitOverflowDay(at point: NSPoint) -> Int? {
        guard dayCount > 0, !cachedOverflowByDay.isEmpty,
              point.x.isFinite, point.y.isFinite,
              bounds.width.isFinite, bounds.width > 0,
              panOffsetX.isFinite else { return nil }
        let colWidth = bounds.width / CGFloat(dayCount)
        for dayIdx in cachedOverflowByDay.keys {
            if overflowBadgeRect(forDay: dayIdx, colWidth: colWidth).contains(point) {
                return dayIdx
            }
        }
        return nil
    }

    private func tileRect(for item: TaktPlacedAllDayEvent, colWidth: CGFloat) -> NSRect {
        let x = CGFloat(item.startDayIndex - bufferDayOffset) * colWidth - panOffsetX + 2
        let width = max(8, CGFloat(item.endDayIndex - item.startDayIndex) * colWidth - 4)
        let y = verticalPadding + CGFloat(item.rowIndex) * rowHeight + (rowHeight - pillHeight) / 2
        return NSRect(x: x, y: y, width: width, height: pillHeight)
    }
}
