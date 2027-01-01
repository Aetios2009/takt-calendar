import AppKit
import CalendarCore

/// Collapsible top strip above the hourly grid for all-day and multi-day spanning events.
/// Strictly excludes `Working Location` events (those render in the Day Column Header).
@MainActor
public final class AllDayStripView: NSView {
    public var theme: TaktTheme = .taktDark { didSet { needsDisplay = true } }
    public var dayCount: Int = 1 { didSet { needsDisplay = true } }
    public var panOffsetX: CGFloat = 0 { didSet { needsDisplay = true } }
    public var bufferDayOffset: Int = 0 { didSet { needsDisplay = true } }

    public var taktPlacedEvents: [TaktPlacedAllDayEvent] = [] {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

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

    public var selectedEventID: String? { didSet { needsDisplay = true } }
    public var availableCalendars: [CalendarSource] = []
    public var menuHandlers = TaktEventContextMenuHandlers()
    public var onSelectEvent: ((TimeGridEvent) -> Void)?
    public var onSelectTaktEvent: ((TaktGridEventItem) -> Void)?

    private let pillHeight: CGFloat = 20
    private let rowHeight: CGFloat = TaktMetrics.allDayRowHeight
    private let verticalPadding: CGFloat = 4
    private let maxVisibleRows = TaktMetrics.allDayMaxVisibleRows

    private var hoveredEventID: String?
    private var trackingArea: NSTrackingArea?

    public override var isFlipped: Bool { true }

    public var requiredHeight: CGFloat {
        guard !taktPlacedEvents.isEmpty else { return 0 }
        let maxRow = (taktPlacedEvents.map(\.rowIndex).max() ?? 0) + 1
        let hasOverflow = maxRow > maxVisibleRows
        let visibleRowCount = hasOverflow ? maxVisibleRows + 1 : min(maxVisibleRows, maxRow)
        return CGFloat(visibleRowCount) * rowHeight + verticalPadding * 2
    }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: requiredHeight)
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

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        theme.bgCanvas.nsColor.setFill()
        dirtyRect.fill()

        guard dayCount > 0, !taktPlacedEvents.isEmpty else { return }

        let colWidth = bounds.width / CGFloat(dayCount)
        let scale = window?.backingScaleFactor ?? 2.0
        let px = TaktMetrics.hairlineWidth(scale: scale)

        // Vertical day separators aligned with panned grid.
        theme.borderGridVertical.nsColor.setFill()
        let firstCol = -bufferDayOffset - 1
        let lastCol = dayCount + bufferDayOffset + 1
        for col in firstCol...lastCol {
            let x = floor((CGFloat(col) * colWidth - panOffsetX) * scale) / scale
            if x >= -2 && x <= bounds.width + 2 {
                NSRect(x: x, y: 0, width: px, height: bounds.height).fill()
            }
        }

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail

        for item in taktPlacedEvents where item.rowIndex < maxVisibleRows {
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
                borderColor = tokens.borderDefault.nsColor
                borderWidth = px
            } else if isSelected {
                fillColor = tokens.fillSelected.nsColor
                borderColor = tokens.borderSelected.nsColor
                borderWidth = 1.5
            } else if isHovered {
                fillColor = tokens.fillHover.nsColor
                borderColor = tokens.borderHover.nsColor
                borderWidth = px
            } else {
                fillColor = tokens.fillDefault.nsColor
                borderColor = tokens.borderDefault.nsColor
                borderWidth = px
            }

            let alpha: CGFloat = event.isDeclined ? CGFloat(TaktMetrics.declinedEventOpacity) : 1.0
            let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
            fillColor.withAlphaComponent(fillColor.alphaComponent * alpha).setFill()
            path.fill()

            // Left 3 pt accent bar clipped to left corners.
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            tokens.bar.nsColor.withAlphaComponent(alpha).setFill()
            NSRect(x: rect.minX, y: rect.minY, width: TaktMetrics.eventAccentBarWidth, height: rect.height).fill()
            NSGraphicsContext.restoreGraphicsState()

            borderColor.withAlphaComponent(borderColor.alphaComponent * alpha).setStroke()
            let strokePath = NSBezierPath(
                roundedRect: rect.insetBy(dx: borderWidth / 2, dy: borderWidth / 2),
                xRadius: 4,
                yRadius: 4
            )
            strokePath.lineWidth = borderWidth
            strokePath.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: TaktTypography.allDayPillNSFont,
                .foregroundColor: tokens.textTitle.nsColor.withAlphaComponent(alpha),
                .paragraphStyle: style,
                .strikethroughStyle: event.isDeclined ? NSUnderlineStyle.single.rawValue : 0
            ]
            let textRect = NSRect(
                x: rect.minX + TaktMetrics.eventAccentBarWidth + 5,
                y: rect.minY + 3,
                width: max(0, rect.width - TaktMetrics.eventAccentBarWidth - 9),
                height: rect.height - 4
            )
            NSAttributedString(string: event.title, attributes: attrs).draw(in: textRect)
        }

        // `+N more` overflow indicator per visible column when rows exceed `maxVisibleRows`.
        let overflowByDay = overflowCountsByVisibleDay()
        if !overflowByDay.isEmpty {
            let overflowFont = NSFont.systemFont(ofSize: 10.5, weight: .medium)
            let overflowAttrs: [NSAttributedString.Key: Any] = [
                .font: overflowFont,
                .foregroundColor: theme.textMuted.nsColor,
                .paragraphStyle: style
            ]
            let y = verticalPadding + CGFloat(maxVisibleRows) * rowHeight + 3
            for (dayIdx, count) in overflowByDay {
                let x = CGFloat(dayIdx) * colWidth - panOffsetX + 6
                let rect = NSRect(x: x, y: y, width: max(0, colWidth - 12), height: 16)
                NSAttributedString(string: "+\(count) more", attributes: overflowAttrs).draw(in: rect)
            }
        }

        // Bottom hairline divider.
        theme.borderSubtle.nsColor.setFill()
        NSRect(x: 0, y: bounds.height - px, width: bounds.width, height: px).fill()
    }

    public override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let hit = hitEvent(at: point)?.event.id
        if hit != hoveredEventID {
            hoveredEventID = hit
            needsDisplay = true
        }
        if hit != nil {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    public override func mouseExited(with event: NSEvent) {
        if hoveredEventID != nil {
            hoveredEventID = nil
            needsDisplay = true
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let item = hitEvent(at: point) {
            onSelectTaktEvent?(item.event)
            onSelectEvent?(item.event.asTimeGridEvent)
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
        guard dayCount > 0 else { return nil }
        let colWidth = bounds.width / CGFloat(dayCount)
        for item in taktPlacedEvents.reversed() where item.rowIndex < maxVisibleRows {
            if tileRect(for: item, colWidth: colWidth).contains(point) {
                return item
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

    private func overflowCountsByVisibleDay() -> [Int: Int] {
        var counts: [Int: Int] = [:]
        for item in taktPlacedEvents where item.rowIndex >= maxVisibleRows {
            let start = max(0, item.startDayIndex - bufferDayOffset)
            let end = min(dayCount, item.endDayIndex - bufferDayOffset)
            guard start < end else { continue }
            for day in start..<end {
                counts[day, default: 0] += 1
            }
        }
        return counts
    }
}
