import AppKit
import CalendarCore

/// Left-hand primary (and optional secondary) timezone rail synchronized vertically
/// with the time grid's scroll view and themed via `TaktTheme`.
@MainActor
public final class TimeGutterView: NSView {
    public static let primaryRailWidth: CGFloat = TaktMetrics.timeGutterWidth
    public static let secondaryRailWidth: CGFloat = 48

    public var theme: TaktTheme = .taktDark {
        didSet {
            guard oldValue != theme else { return }
            rebuildCachedAttributes()
            needsDisplay = true
        }
    }
    public var primaryTimeZone: TimeZone = .current {
        didSet {
            guard oldValue != primaryTimeZone else { return }
            cachedCalendar = TimeGridRenderCache.gregorianCalendar(for: primaryTimeZone)
            rebuildHourLabelCache()
            needsDisplay = true
        }
    }
    public var secondaryTimeZone: TimeZone? {
        didSet {
            guard oldValue != secondaryTimeZone else { return }
            rebuildHourLabelCache()
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    public var anchorDate: Date = Date() {
        didSet {
            guard oldValue != anchorDate else { return }
            rebuildHourLabelCache()
            needsDisplay = true
        }
    }
    public var hourHeight: CGFloat = GridDensity.default.hourHeight {
        didSet {
            if !hourHeight.isFinite || hourHeight <= 0 {
                hourHeight = oldValue.isFinite && oldValue > 0 ? oldValue : GridDensity.default.hourHeight
                return
            }
            guard oldValue != hourHeight else { return }
            needsDisplay = true
        }
    }
    public var totalHours: Int = 24 {
        didSet {
            let clamped = max(1, min(48, totalHours))
            if totalHours != clamped {
                totalHours = clamped
                return
            }
            guard oldValue != totalHours else { return }
            rebuildHourLabelCache()
            needsDisplay = true
        }
    }
    public var scrollOffsetY: CGFloat = 0 {
        didSet {
            if !scrollOffsetY.isFinite {
                scrollOffsetY = 0
                return
            }
            guard abs(oldValue - scrollOffsetY) > 0.01 else { return }
            needsDisplay = true
        }
    }
    public var use24HourTime: Bool = false {
        didSet {
            guard oldValue != use24HourTime else { return }
            rebuildHourLabelCache()
            needsDisplay = true
        }
    }
    public var currentTimeY: CGFloat? {
        didSet {
            if let y = currentTimeY, !y.isFinite {
                currentTimeY = nil
                return
            }
            guard oldValue != currentTimeY else { return }
            needsDisplay = true
        }
    }
    public var currentDate: Date = Date() {
        didSet {
            guard oldValue != currentDate else { return }
            needsDisplay = true
        }
    }

    private struct HourTickEntry {
        let elapsedHours: CGFloat
        let primaryLabel: String
        let secondaryLabel: String?
    }

    private lazy var cachedCalendar: Calendar = TimeGridRenderCache.gregorianCalendar(for: primaryTimeZone)
    private var cachedHourTicks: [HourTickEntry] = []
    private var hasBuiltHourLabels = false

    internal var hourTickElapsedOffsets: [CGFloat] {
        if !hasBuiltHourLabels {
            rebuildHourLabelCache()
        }
        return cachedHourTicks.map(\.elapsedHours)
    }
    private var primaryAttrs: [NSAttributedString.Key: Any] = [:]
    private var secondaryAttrs: [NSAttributedString.Key: Any] = [:]
    private var nowBadgeAttrs: [NSAttributedString.Key: Any] = [:]
    private var hasBuiltAttributes = false

    public var requiredWidth: CGFloat {
        secondaryTimeZone == nil
            ? Self.primaryRailWidth
            : Self.primaryRailWidth + Self.secondaryRailWidth
    }

    public override var isFlipped: Bool { true }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: requiredWidth, height: NSView.noIntrinsicMetric)
    }

    private func rebuildCachedAttributes() {
        primaryAttrs = [
            .font: TaktTypography.timeGutterHourNSFont,
            .foregroundColor: theme.textMuted.nsColor,
            .paragraphStyle: TimeGridRenderCache.rightAlignedStyle
        ]
        secondaryAttrs = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: theme.textMuted.withOpacity(0.75).nsColor,
            .paragraphStyle: TimeGridRenderCache.rightAlignedStyle
        ]
        nowBadgeAttrs = [
            .font: TaktTypography.nowBadgeNSFont,
            .foregroundColor: NSColor.white,
            .paragraphStyle: TimeGridRenderCache.centerAlignedStyle
        ]
        hasBuiltAttributes = true
    }

    private static func formattedHourLabel(date: Date, use24HourTime: Bool, timeZone: TimeZone) -> String {
        if use24HourTime {
            return TimeGridRenderCache.hourLabel(date: date, use24HourTime: true, timeZone: timeZone)
        }
        let cal = TimeGridRenderCache.gregorianCalendar(for: timeZone)
        let hour24 = cal.component(.hour, from: date)
        let hour12 = (hour24 % 12 == 0) ? 12 : (hour24 % 12)
        return "\(hour12) \(hour24 >= 12 ? "PM" : "AM")"
    }

    private func rebuildHourLabelCache() {
        let cal = cachedCalendar
        let dayStart = cal.startOfDay(for: anchorDate)
        let count = max(1, totalHours)

        var entries: [HourTickEntry] = []
        entries.reserveCapacity(count)

        var prevPrimaryDSTOffset: TimeInterval?
        var prevPrimaryBaseLabel: String?
        var prevSecondaryDSTOffset: TimeInterval?
        var prevSecondaryBaseLabel: String?
        var prevTickDate: Date?

        for hour in 0..<count {
            guard let tickDate = cal.date(byAdding: .hour, value: hour, to: dayStart) else {
                entries.append(HourTickEntry(elapsedHours: CGFloat(hour), primaryLabel: "", secondaryLabel: nil))
                continue
            }
            let elapsedHours = CGFloat(tickDate.timeIntervalSince(dayStart) / 3600.0)
            let priDST = primaryTimeZone.daylightSavingTimeOffset(for: tickDate)
            let basePrimary = Self.formattedHourLabel(
                date: tickDate,
                use24HourTime: use24HourTime,
                timeZone: primaryTimeZone
            )
            var primary = basePrimary
            let primaryDSTChanged = prevPrimaryDSTOffset.map { $0 != priDST } ?? false
            let primaryCollides = basePrimary == prevPrimaryBaseLabel
            if primaryDSTChanged || primaryCollides {
                if !entries.isEmpty, let prevDate = prevTickDate, entries[entries.count - 1].primaryLabel == prevPrimaryBaseLabel,
                   let prevAbbr = primaryTimeZone.abbreviation(for: prevDate), !prevAbbr.isEmpty {
                    let prev = entries[entries.count - 1]
                    entries[entries.count - 1] = HourTickEntry(
                        elapsedHours: prev.elapsedHours,
                        primaryLabel: "\(prev.primaryLabel) \(prevAbbr)",
                        secondaryLabel: prev.secondaryLabel
                    )
                }
                if let abbr = primaryTimeZone.abbreviation(for: tickDate), !abbr.isEmpty {
                    primary = "\(basePrimary) \(abbr)"
                }
            }
            prevPrimaryDSTOffset = priDST
            prevPrimaryBaseLabel = basePrimary

            let secondary = secondaryTimeZone.map { secTZ -> String in
                let secDST = secTZ.daylightSavingTimeOffset(for: tickDate)
                let baseSecondary = Self.formattedHourLabel(
                    date: tickDate,
                    use24HourTime: use24HourTime,
                    timeZone: secTZ
                )
                var label = baseSecondary
                let secDSTChanged = prevSecondaryDSTOffset.map { $0 != secDST } ?? false
                let secCollides = baseSecondary == prevSecondaryBaseLabel
                if secDSTChanged || secCollides {
                    if !entries.isEmpty, let prevDate = prevTickDate,
                       entries[entries.count - 1].secondaryLabel == prevSecondaryBaseLabel,
                       let prevAbbr = secTZ.abbreviation(for: prevDate), !prevAbbr.isEmpty {
                        let prev = entries[entries.count - 1]
                        entries[entries.count - 1] = HourTickEntry(
                            elapsedHours: prev.elapsedHours,
                            primaryLabel: prev.primaryLabel,
                            secondaryLabel: "\(prev.secondaryLabel ?? "") \(prevAbbr)"
                        )
                    }
                    if let abbr = secTZ.abbreviation(for: tickDate), !abbr.isEmpty {
                        label = "\(baseSecondary) \(abbr)"
                    }
                }
                prevSecondaryDSTOffset = secDST
                prevSecondaryBaseLabel = baseSecondary
                return label
            }
            prevTickDate = tickDate
            entries.append(HourTickEntry(elapsedHours: elapsedHours, primaryLabel: primary, secondaryLabel: secondary))
        }

        cachedHourTicks = entries
        hasBuiltHourLabels = true
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // Fill solid canvas backdrop so horizontally panned day columns never bleed behind the gutter.
        theme.bgCanvas.nsColor.setFill()
        dirtyRect.fill()

        if !hasBuiltAttributes {
            rebuildCachedAttributes()
        }
        if !hasBuiltHourLabels {
            rebuildHourLabelCache()
        }

        guard bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0,
              hourHeight.isFinite, hourHeight > 0,
              scrollOffsetY.isFinite else { return }

        let rawScale = window?.backingScaleFactor ?? 2.0
        let scale = rawScale.isFinite && rawScale > 0 ? rawScale : 2.0
        let px = TaktMetrics.hairlineWidth(scale: scale)
        let primaryOriginX: CGFloat = secondaryTimeZone == nil ? 0 : Self.secondaryRailWidth

        // Subtle vertical divider between secondary and primary rails.
        let dividerAlpha: CGFloat = theme.isDark ? theme.borderGridVertical.alpha * 0.45 : theme.borderGridVertical.alpha
        let dividerColor = theme.borderGridVertical.nsColor.withAlphaComponent(dividerAlpha)
        if secondaryTimeZone != nil {
            dividerColor.setFill()
            let dividerX = floor(Self.secondaryRailWidth * scale) / scale
            NSRect(x: dividerX, y: dirtyRect.minY, width: px, height: dirtyRect.height).fill()
        }

        // Right edge hairline separating gutter from day columns.
        dividerColor.setFill()
        let edgeX = floor((bounds.width - px) * scale) / scale
        NSRect(x: edgeX, y: dirtyRect.minY, width: px, height: dirtyRect.height).fill()

        let drawHours = min(totalHours, cachedHourTicks.count)
        if drawHours > 1 {
            let labelStride = hourHeight < 30 ? 2 : 1
            for hour in 1..<drawHours where hour % labelStride == 0 {
                let entry = cachedHourTicks[hour]
                let y = entry.elapsedHours * hourHeight - scrollOffsetY
                guard y.isFinite else { continue }
                if y < dirtyRect.minY - 16 || y > dirtyRect.maxY + 16 { continue }

                // Suppress hour label when it would collide with the current-time pill.
                if let nowY = currentTimeY {
                    let pillY = nowY - scrollOffsetY
                    if pillY.isFinite && abs(y - pillY) < 12 { continue }
                }

                (entry.primaryLabel as NSString).draw(
                    in: NSRect(x: primaryOriginX + 2, y: y - 7, width: Self.primaryRailWidth - 10, height: 14),
                    withAttributes: primaryAttrs
                )

                if let secondaryLabel = entry.secondaryLabel {
                    (secondaryLabel as NSString).draw(
                        in: NSRect(x: 2, y: y - 7, width: Self.secondaryRailWidth - 8, height: 14),
                        withAttributes: secondaryAttrs
                    )
                }
            }
        }

        // Current-time pill badge in primary rail (42 × 16 pt, cornerRadius 4 pt).
        if let nowY = currentTimeY {
            let pillY = nowY - scrollOffsetY
            if pillY.isFinite && pillY >= dirtyRect.minY - 14 && pillY <= dirtyRect.maxY + 14 {
                let nowText = TimeGridRenderCache.nowBadgeLabel(
                    date: currentDate,
                    use24HourTime: use24HourTime,
                    timeZone: primaryTimeZone
                )

                let nsText = nowText as NSString
                let size = nsText.size(withAttributes: nowBadgeAttrs)
                let pillWidth = min(Self.primaryRailWidth - 4, max(TaktMetrics.nowBadgeWidth, ceil(size.width) + 6))
                let pillHeight = TaktMetrics.nowBadgeHeight
                let pillX = primaryOriginX + (Self.primaryRailWidth - pillWidth) / 2
                let pillRect = NSRect(x: pillX, y: pillY - pillHeight / 2, width: pillWidth, height: pillHeight)
                theme.nowLine.nsColor.setFill()
                NSBezierPath(
                    roundedRect: pillRect,
                    xRadius: TaktMetrics.nowBadgeCornerRadius,
                    yRadius: TaktMetrics.nowBadgeCornerRadius
                ).fill()

                let drawRect = NSRect(
                    x: pillRect.minX,
                    y: pillRect.midY - size.height / 2,
                    width: pillRect.width,
                    height: size.height
                )
                nsText.draw(in: drawRect, withAttributes: nowBadgeAttrs)
            }
        }

        // Pinned timezone abbreviation badges at top of ruler when a secondary timezone is active.
        if let secondaryTimeZone, dirtyRect.minY < 18 {
            let headerHeight: CGFloat = 16
            theme.bgCanvas.nsColor.setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: headerHeight).fill()

            let secAcronym = TimeGridRenderCache.timezoneAcronym(for: secondaryTimeZone, at: anchorDate)
            let priAcronym = TimeGridRenderCache.timezoneAcronym(for: primaryTimeZone, at: anchorDate)
            let priBadgeAttrs: [NSAttributedString.Key: Any] = [
                .font: TaktTypography.timezoneAcronymNSFont,
                .foregroundColor: theme.textMuted.nsColor,
                .paragraphStyle: TimeGridRenderCache.rightAlignedStyle
            ]
            let secBadgeAttrs: [NSAttributedString.Key: Any] = [
                .font: TaktTypography.timezoneAcronymNSFont,
                .foregroundColor: theme.textMuted.withOpacity(0.75).nsColor,
                .paragraphStyle: TimeGridRenderCache.rightAlignedStyle
            ]
            (secAcronym as NSString).draw(
                in: NSRect(x: 2, y: 2, width: Self.secondaryRailWidth - 8, height: 12),
                withAttributes: secBadgeAttrs
            )
            (priAcronym as NSString).draw(
                in: NSRect(x: primaryOriginX + 2, y: 2, width: Self.primaryRailWidth - 10, height: 12),
                withAttributes: priBadgeAttrs
            )

            dividerColor.setFill()
            let dividerX = floor(Self.secondaryRailWidth * scale) / scale
            NSRect(x: dividerX, y: 0, width: px, height: headerHeight).fill()
            NSRect(x: edgeX, y: 0, width: px, height: headerHeight).fill()
            theme.borderSubtle.nsColor.setFill()
            let headerBottomY = floor((headerHeight - px) * scale) / scale
            NSRect(x: 0, y: headerBottomY, width: bounds.width, height: px).fill()
        }
    }
}
