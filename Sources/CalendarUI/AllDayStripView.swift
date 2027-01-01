import AppKit
import CalendarCore

/// Collapsible top strip above the hourly grid for all-day and multi-day spanning events.
@MainActor
public final class AllDayStripView: NSView {
    public var dayCount: Int = 1 { didSet { needsDisplay = true } }
    public var placedEvents: [PlacedAllDayEvent] = [] {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    public var selectedEventID: String? { didSet { needsDisplay = true } }
    public var onSelectEvent: ((TimeGridEvent) -> Void)?

    private let rowHeight: CGFloat = 20
    private let rowSpacing: CGFloat = 2
    private let verticalPadding: CGFloat = 4
    private let maxVisibleRows = 4

    public override var isFlipped: Bool { true }

    public var requiredHeight: CGFloat {
        guard !placedEvents.isEmpty else { return 0 }
        let rowCount = min(maxVisibleRows, (placedEvents.map(\.rowIndex).max() ?? 0) + 1)
        return CGFloat(rowCount) * (rowHeight + rowSpacing) + verticalPadding * 2
    }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: requiredHeight)
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard dayCount > 0, !placedEvents.isEmpty else { return }

        let colWidth = bounds.width / CGFloat(dayCount)

        // Vertical day separators.
        NSColor.separatorColor.withAlphaComponent(0.18).setFill()
        let scale = window?.backingScaleFactor ?? 2.0
        let px = 1.0 / scale
        for col in 1..<dayCount {
            let x = floor(CGFloat(col) * colWidth * scale) / scale
            NSRect(x: x, y: 0, width: px, height: bounds.height).fill()
        }

        let titleFont = NSFont.systemFont(ofSize: 11, weight: .medium)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail

        for item in placedEvents where item.rowIndex < maxVisibleRows {
            let rect = tileRect(for: item, colWidth: colWidth)
            guard rect.intersects(dirtyRect) else { continue }

            let baseColor = NSColor.fromHex(item.event.colorHex)
            let isSelected = item.event.id == selectedEventID
            let fillAlpha: CGFloat = isSelected ? 0.35 : 0.20

            baseColor.withAlphaComponent(fillAlpha).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()

            // Left 2.5px accent bar.
            baseColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: rect.minX, y: rect.minY, width: 2.5, height: rect.height), xRadius: 1.25, yRadius: 1.25).fill()

            if isSelected {
                baseColor.setStroke()
                let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
                border.lineWidth = 1.5
                border.stroke()
            }

            let attrs: [NSAttributedString.Key: Any] = [
                .font: titleFont,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: style
            ]
            let textRect = NSRect(x: rect.minX + 6, y: rect.minY + 2, width: max(0, rect.width - 10), height: rect.height - 4)
            NSAttributedString(string: item.event.title, attributes: attrs).draw(in: textRect)
        }

        // Bottom hairline divider.
        NSColor.separatorColor.withAlphaComponent(0.25).setFill()
        NSRect(x: 0, y: bounds.height - px, width: bounds.width, height: px).fill()
    }

    public override func mouseDown(with event: NSEvent) {
        guard dayCount > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        let colWidth = bounds.width / CGFloat(dayCount)

        for item in placedEvents where item.rowIndex < maxVisibleRows {
            if tileRect(for: item, colWidth: colWidth).contains(point) {
                onSelectEvent?(item.event)
                return
            }
        }
    }

    private func tileRect(for item: PlacedAllDayEvent, colWidth: CGFloat) -> NSRect {
        let x = CGFloat(item.startDayIndex) * colWidth + 2
        let width = max(8, CGFloat(item.endDayIndex - item.startDayIndex) * colWidth - 4)
        let y = verticalPadding + CGFloat(item.rowIndex) * (rowHeight + rowSpacing)
        return NSRect(x: x, y: y, width: width, height: rowHeight)
    }
}
