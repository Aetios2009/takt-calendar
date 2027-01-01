import AppKit
import CalendarCore

/// Left-hand primary (and optional secondary) timezone rail synchronized vertically
/// with the time grid's scroll view and themed via `TaktTheme`.
@MainActor
public final class TimeGutterView: NSView {
    public static let primaryRailWidth: CGFloat = TaktMetrics.timeGutterWidth
    public static let secondaryRailWidth: CGFloat = 48

    public var theme: TaktTheme = .taktDark { didSet { needsDisplay = true } }
    public var primaryTimeZone: TimeZone = .current { didSet { needsDisplay = true } }
    public var secondaryTimeZone: TimeZone? {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    public var anchorDate: Date = Date() { didSet { needsDisplay = true } }
    public var hourHeight: CGFloat = GridDensity.default.hourHeight { didSet { needsDisplay = true } }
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

        // Fill solid canvas backdrop so horizontally panned day columns never bleed behind the gutter.
        theme.bgCanvas.nsColor.setFill()
        dirtyRect.fill()

        var primaryCal = Calendar(identifier: .gregorian)
        primaryCal.timeZone = primaryTimeZone
        let dayStart = primaryCal.startOfDay(for: anchorDate)

        let scale = window?.backingScaleFactor ?? 2.0
        let px = TaktMetrics.hairlineWidth(scale: scale)

        let labelFont = TaktTypography.timeGutterHourNSFont
        let secondaryFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        let primaryColor = theme.textMuted.nsColor
        let secondaryColor = theme.textMuted.withOpacity(0.75).nsColor

        let primaryOriginX: CGFloat = secondaryTimeZone == nil ? 0 : Self.secondaryRailWidth

        // Subtle vertical divider between secondary and primary rails.
        if secondaryTimeZone != nil {
            theme.borderGridVertical.nsColor.setFill()
            let dividerX = floor(Self.secondaryRailWidth * scale) / scale
            NSRect(x: dividerX, y: dirtyRect.minY, width: px, height: dirtyRect.height).fill()
        }

        // Right edge hairline separating gutter from day columns.
        theme.borderGridVertical.nsColor.setFill()
        let edgeX = floor((bounds.width - px) * scale) / scale
        NSRect(x: edgeX, y: dirtyRect.minY, width: px, height: dirtyRect.height).fill()

        for hour in 1..<24 {
            let y = CGFloat(hour) * hourHeight - scrollOffsetY
            if y < dirtyRect.minY - 16 || y > dirtyRect.maxY + 16 { continue }

            // Suppress hour label when it would collide with the current-time pill.
            if let nowY = currentTimeY {
                let pillY = nowY - scrollOffsetY
                if abs(y - pillY) < 12 { continue }
            }

            guard let tickDate = primaryCal.date(byAdding: .hour, value: hour, to: dayStart) else { continue }

            let primaryText = TaktGridFormatting.hourLabel(
                date: tickDate,
                use24HourTime: use24HourTime,
                timeZone: primaryTimeZone
            )
            drawRightAligned(
                primaryText,
                font: labelFont,
                color: primaryColor,
                in: NSRect(x: primaryOriginX + 2, y: y - 7, width: Self.primaryRailWidth - 10, height: 14)
            )

            if let secTZ = secondaryTimeZone {
                let secondaryText = TaktGridFormatting.hourLabel(
                    date: tickDate,
                    use24HourTime: use24HourTime,
                    timeZone: secTZ
                )
                drawRightAligned(
                    secondaryText,
                    font: secondaryFont,
                    color: secondaryColor,
                    in: NSRect(x: 2, y: y - 7, width: Self.secondaryRailWidth - 8, height: 14)
                )
            }
        }

        // Current-time pill badge in primary rail (42 × 16 pt, cornerRadius 4 pt).
        if let nowY = currentTimeY {
            let pillY = nowY - scrollOffsetY
            if pillY >= dirtyRect.minY - 14 && pillY <= dirtyRect.maxY + 14 {
                let nowText = TaktGridFormatting.nowBadgeLabel(
                    date: currentDate,
                    use24HourTime: use24HourTime,
                    timeZone: primaryTimeZone
                )

                let pillWidth = TaktMetrics.nowBadgeWidth
                let pillHeight = TaktMetrics.nowBadgeHeight
                let pillX = primaryOriginX + (Self.primaryRailWidth - pillWidth) / 2
                let pillRect = NSRect(x: pillX, y: pillY - pillHeight / 2, width: pillWidth, height: pillHeight)
                theme.nowLine.nsColor.setFill()
                NSBezierPath(
                    roundedRect: pillRect,
                    xRadius: TaktMetrics.nowBadgeCornerRadius,
                    yRadius: TaktMetrics.nowBadgeCornerRadius
                ).fill()

                drawCentered(
                    nowText,
                    font: TaktTypography.nowBadgeNSFont,
                    color: NSColor.white,
                    in: pillRect
                )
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
