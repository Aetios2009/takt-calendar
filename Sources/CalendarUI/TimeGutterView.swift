import AppKit
import CalendarCore

/// Left-hand dual-timezone rail synchronized vertically with the time grid's scroll view.
@MainActor
public final class TimeGutterView: NSView {
    public static let primaryRailWidth: CGFloat = 54
    public static let secondaryRailWidth: CGFloat = 48

    public var primaryTimeZone: TimeZone = .current { didSet { needsDisplay = true } }
    public var secondaryTimeZone: TimeZone? {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    public var anchorDate: Date = Date() { didSet { needsDisplay = true } }
    public var hourHeight: CGFloat = TimeGridDensity.default.hourHeight { didSet { needsDisplay = true } }
    public var scrollOffsetY: CGFloat = 0 { didSet { needsDisplay = true } }
    public var use24HourTime: Bool = false { didSet { needsDisplay = true } }
    public var currentTimeY: CGFloat? { didSet { needsDisplay = true } }
    public var currentDate: Date = Date() { didSet { needsDisplay = true } }

    public var requiredWidth: CGFloat {
        secondaryTimeZone == nil
            ? Self.primaryRailWidth
            : Self.primaryRailWidth + Self.secondaryRailWidth
    }

    public override var isFlipped: Bool { true }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: requiredWidth, height: NSView.noIntrinsicMetric)
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        var primaryCal = Calendar(identifier: .gregorian)
        primaryCal.timeZone = primaryTimeZone
        let dayStart = primaryCal.startOfDay(for: anchorDate)

        let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        let secondaryFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        let primaryColor = NSColor.secondaryLabelColor
        let secondaryColor = NSColor.tertiaryLabelColor

        let primaryFormatter = DateFormatter()
        primaryFormatter.timeZone = primaryTimeZone
        primaryFormatter.dateFormat = use24HourTime ? "HH:mm" : "h a"

        let secondaryFormatter: DateFormatter? = secondaryTimeZone.map { tz in
            let f = DateFormatter()
            f.timeZone = tz
            f.dateFormat = use24HourTime ? "HH:mm" : "h:mm a"
            return f
        }

        let primaryOriginX: CGFloat = secondaryTimeZone == nil ? 0 : Self.secondaryRailWidth

        // Draw subtle vertical divider between secondary and primary rails.
        if secondaryTimeZone != nil {
            NSColor.separatorColor.withAlphaComponent(0.25).setFill()
            let scale = window?.backingScaleFactor ?? 2.0
            let dividerX = floor(Self.secondaryRailWidth * scale) / scale
            NSRect(x: dividerX, y: dirtyRect.minY, width: 1.0 / scale, height: dirtyRect.height).fill()
        }

        for hour in 1..<24 {
            let y = CGFloat(hour) * hourHeight - scrollOffsetY
            if y < dirtyRect.minY - 16 || y > dirtyRect.maxY + 16 { continue }

            // Suppress hour label if it would collide with the current-time pill.
            if let nowY = currentTimeY {
                let pillY = nowY - scrollOffsetY
                if abs(y - pillY) < 12 { continue }
            }

            guard let tickDate = primaryCal.date(byAdding: .hour, value: hour, to: dayStart) else { continue }

            let primaryText = primaryFormatter.string(from: tickDate)
            drawRightAligned(
                primaryText,
                font: labelFont,
                color: primaryColor,
                in: NSRect(x: primaryOriginX + 2, y: y - 7, width: Self.primaryRailWidth - 10, height: 14)
            )

            if let secTZ = secondaryTimeZone, let secFmt = secondaryFormatter {
                var secCal = Calendar(identifier: .gregorian)
                secCal.timeZone = secTZ
                let secComps = secCal.dateComponents([.minute], from: tickDate)
                let label: String
                if (secComps.minute ?? 0) == 0 && !use24HourTime {
                    secFmt.dateFormat = "h a"
                    label = secFmt.string(from: tickDate)
                } else {
                    secFmt.dateFormat = use24HourTime ? "HH:mm" : "h:mm"
                    label = secFmt.string(from: tickDate)
                }

                drawRightAligned(
                    label,
                    font: secondaryFont,
                    color: secondaryColor,
                    in: NSRect(x: 2, y: y - 7, width: Self.secondaryRailWidth - 8, height: 14)
                )
            }
        }

        // Current-time pill badge in primary rail.
        if let nowY = currentTimeY {
            let pillY = nowY - scrollOffsetY
            if pillY >= dirtyRect.minY - 14 && pillY <= dirtyRect.maxY + 14 {
                let nowFormatter = DateFormatter()
                nowFormatter.timeZone = primaryTimeZone
                nowFormatter.dateFormat = use24HourTime ? "HH:mm" : "h:mm"
                let nowText = nowFormatter.string(from: currentDate)

                let pillRect = NSRect(x: primaryOriginX + 6, y: pillY - 8, width: Self.primaryRailWidth - 12, height: 16)
                NSColor.systemRed.setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: 4, yRadius: 4).fill()

                let pillFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
                drawCentered(nowText, font: pillFont, color: .white, in: pillRect)
            }
        }
    }

    private func drawRightAligned(_ text: String, font: NSFont, color: NSColor, in rect: NSRect) {
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: style
        ]
        NSAttributedString(string: text, attributes: attrs).draw(in: rect)
    }

    private func drawCentered(_ text: String, font: NSFont, color: NSColor, in rect: NSRect) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: style
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        let drawRect = NSRect(
            x: rect.minX,
            y: rect.midY - size.height / 2,
            width: rect.width,
            height: size.height
        )
        str.draw(in: drawRect)
    }
}
