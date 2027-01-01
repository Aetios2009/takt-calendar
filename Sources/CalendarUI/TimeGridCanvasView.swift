import AppKit
import CalendarCore

/// 60Hz battery-friendly AppKit canvas for the `1–9` Day Time Grid (`VISUAL_SPEC.md` §7.1 & §8).
/// Uses `TaktTheme` + `TaktMetrics` + `TaktTypography`, supports hybrid 2-event stagger overlaps,
/// Google special event types (`focusTime`, `outOfOffice`), continuous 1:1 horizontal pan offsets,
/// drag-to-create/move/resize, current-time indicator, and native `NSMenu` context menus.
@MainActor
public final class TimeGridCanvasView: NSView {
    private enum InteractionState {
        case idle
        case creating(anchorDay: Int, anchorMinute: Int, currentDay: Int, currentMinute: Int)
        case moving(
            event: TaktGridEventItem,
            originDay: Int,
            originStartMinute: Int,
            grabOffsetMinutes: Int,
            durationMinutes: Int,
            currentDay: Int,
            currentStartMinute: Int,
            isDuplicate: Bool
        )
        case resizingTop(event: TaktGridEventItem, dayIndex: Int, originalStartMinute: Int, fixedEndMinute: Int, currentStartMinute: Int)
        case resizingBottom(event: TaktGridEventItem, dayIndex: Int, fixedStartMinute: Int, originalEndMinute: Int, currentEndMinute: Int)
        case selectingAvailability(dayIndex: Int, anchorMinute: Int, currentMinute: Int)
    }

    public var theme: TaktTheme = .taktDark {
        didSet {
            layer?.backgroundColor = theme.bgCanvas.cgColor
            updateCurrentTimeLayer()
            needsDisplay = true
        }
    }
    public var days: [Date] = [] {
        didSet { recomputeLayout() }
    }
    public var bufferDayCount: Int = 2 {
        didSet { recomputeLayout() }
    }
    public var panOffsetX: CGFloat = 0 {
        didSet {
            if abs(oldValue - panOffsetX) > 0.1 {
                updateCurrentTimeLayer()
                needsDisplay = true
            }
        }
    }
    public var taktEvents: [TaktGridEventItem] = [] {
        didSet { recomputeLayout() }
    }
    /// Legacy compatibility setter forwarding into `taktEvents`.
    public var events: [TimeGridEvent] = [] {
        didSet {
            taktEvents = events.map(TaktGridEventItem.from(legacy:))
        }
    }
    public var selectedEventID: String? {
        didSet { needsDisplay = true }
    }
    /// Transient unsaved draft rendered on the grid while the user finishes editing it
    /// in the Inspector or floating popover after drag-to-create.
    public var draftEvent: TaktGridEventItem? {
        didSet {
            if oldValue != draftEvent {
                needsDisplay = true
            }
        }
    }
    public var hourHeight: CGFloat = GridDensity.default.hourHeight {
        didSet {
            invalidateIntrinsicContentSize()
            recomputeLayout()
        }
    }
    public var primaryTimeZone: TimeZone = .current {
        didSet { recomputeLayout() }
    }
    public var workingHoursStart: Int = 9 {
        didSet { needsDisplay = true }
    }
    public var workingHoursEnd: Int = 18 {
        didSet { needsDisplay = true }
    }
    public var isAvailabilityMode: Bool = false
    public var use24HourTime: Bool = false {
        didSet { needsDisplay = true }
    }
    public var availableCalendars: [CalendarSource] = []
    public var menuHandlers = TaktEventContextMenuHandlers()
    public var callbacks = TimeGridCallbacks()
    public var currentDate: Date = Date() {
        didSet { updateCurrentTimeLayer() }
    }

    /// Buffered day list covering `(-bufferDayCount)...(days.count - 1 + bufferDayCount)`.
    private var renderDays: [Date] = []
    private var placedByRenderDay: [[TaktPlacedTimedEvent]] = []
    private var interaction: InteractionState = .idle
    private var hoveredEventID: String?
    private var trackingArea: NSTrackingArea?
    private var tooltipTags: [NSView.ToolTipTag] = []

    private let dragPreviewLayer = CALayer()
    private let dragLabelLayer = CATextLayer()
    private let dragGhostLayer = CAShapeLayer()
    private let currentTimeLayer = CALayer()
    private let currentTimeDotLayer = CALayer()
    private var nonTodayNowLayers: [CALayer] = []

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
        layer?.backgroundColor = theme.bgCanvas.cgColor

        dragGhostLayer.isHidden = true
        dragGhostLayer.fillColor = NSColor.clear.cgColor
        dragGhostLayer.lineWidth = 1.5
        dragGhostLayer.lineDashPattern = [4, 3]

        dragPreviewLayer.isHidden = true
        dragPreviewLayer.cornerRadius = TaktMetrics.eventCornerRadius
        dragPreviewLayer.borderWidth = 1.5

        dragLabelLayer.fontSize = 10.5
        dragLabelLayer.contentsScale = window?.backingScaleFactor ?? 2.0
        dragLabelLayer.alignmentMode = .left
        dragPreviewLayer.addSublayer(dragLabelLayer)

        currentTimeLayer.backgroundColor = theme.nowLine.cgColor
        currentTimeDotLayer.backgroundColor = theme.nowLine.cgColor
        currentTimeDotLayer.cornerRadius = TaktMetrics.nowDotDiameter / 2

        layer?.addSublayer(dragGhostLayer)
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
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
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

    private var columnWidth: CGFloat {
        days.isEmpty ? max(1, bounds.width) : max(1, bounds.width / CGFloat(days.count))
    }

    private var currentGeometry: TimeGridGeometry {
        TimeGridGeometry(
            days: days,
            calendar: primaryCalendar,
            dayColumnWidth: columnWidth,
            hourHeight: hourHeight
        )
    }

    private func recomputeLayout() {
        guard !days.isEmpty, bounds.width > 0 else {
            renderDays = []
            placedByRenderDay = []
            clearTooltips()
            needsDisplay = true
            return
        }

        let cal = primaryCalendar
        let colWidth = columnWidth
        let firstDay = days[0]

        var buffered: [Date] = []
        buffered.reserveCapacity(days.count + bufferDayCount * 2)
        for offset in (-bufferDayCount)..<(days.count + bufferDayCount) {
            let day = cal.date(byAdding: .day, value: offset, to: firstDay) ?? firstDay.addingTimeInterval(Double(offset) * 86_400)
            buffered.append(day)
        }
        renderDays = buffered

        var newPlaced: [[TaktPlacedTimedEvent]] = []
        newPlaced.reserveCapacity(buffered.count)

        for (renderIdx, dayStart) in buffered.enumerated() {
            let visibleIdx = renderIdx - bufferDayCount
            let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
            let originX = CGFloat(visibleIdx) * colWidth
            let dayPlaced = TaktGridLayoutEngine.layoutDayEvents(
                taktEvents,
                dayStart: dayStart,
                dayEnd: dayEnd,
                dayIndex: visibleIdx,
                dayOriginX: originX,
                dayWidth: colWidth,
                hourHeight: hourHeight
            )
            newPlaced.append(dayPlaced)
        }

        placedByRenderDay = newPlaced
        updateCurrentTimeLayer()
        rebuildTooltips()
        updateAccessibilityChildren()
        needsDisplay = true
    }

    // MARK: - Current-Time Overlay

    public func updateCurrentTimeLayer() {
        guard !days.isEmpty, bounds.width > 0 else {
            currentTimeLayer.isHidden = true
            currentTimeDotLayer.isHidden = true
            nonTodayNowLayers.forEach { $0.isHidden = true }
            return
        }

        let cal = primaryCalendar
        let colWidth = columnWidth
        let now = currentDate

        var matchedRenderIdx: Int?
        var matchedY: CGFloat?

        for (idx, dayStart) in renderDays.enumerated() {
            guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { continue }
            if now >= dayStart && now < dayEnd {
                matchedRenderIdx = idx
                matchedY = CGFloat(now.timeIntervalSince(dayStart) / 3600.0) * hourHeight
                break
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        currentTimeLayer.backgroundColor = theme.nowLine.cgColor
        currentTimeDotLayer.backgroundColor = theme.nowLine.cgColor

        let dotSize = TaktMetrics.nowDotDiameter
        let scale = window?.backingScaleFactor ?? 2.0
        let px = TaktMetrics.hairlineWidth(scale: scale)

        if let renderIdx = matchedRenderIdx, let y = matchedY {
            let visibleIdx = renderIdx - bufferDayCount
            let todayX = CGFloat(visibleIdx) * colWidth - panOffsetX
            currentTimeLayer.isHidden = false
            currentTimeDotLayer.isHidden = false
            currentTimeLayer.frame = CGRect(x: todayX, y: y - 0.75, width: colWidth, height: 1.5)
            currentTimeDotLayer.frame = CGRect(x: todayX - dotSize / 2, y: y - dotSize / 2, width: dotSize, height: dotSize)

            // Non-today columns get a faint 1 px hairline at 0.22 opacity.
            ensureNonTodayNowLayers(count: 2)
            let leftWidth = max(0, todayX)
            nonTodayNowLayers[0].isHidden = leftWidth <= 0
            nonTodayNowLayers[0].backgroundColor = theme.nowLine.withOpacity(0.22).cgColor
            nonTodayNowLayers[0].frame = CGRect(x: 0, y: y - px / 2, width: leftWidth, height: px)

            let rightX = todayX + colWidth
            let rightWidth = max(0, bounds.width - rightX)
            nonTodayNowLayers[1].isHidden = rightWidth <= 0
            nonTodayNowLayers[1].backgroundColor = theme.nowLine.withOpacity(0.22).cgColor
            nonTodayNowLayers[1].frame = CGRect(x: rightX, y: y - px / 2, width: rightWidth, height: px)
        } else {
            currentTimeLayer.isHidden = true
            currentTimeDotLayer.isHidden = true
            nonTodayNowLayers.forEach { $0.isHidden = true }
        }
        CATransaction.commit()
    }

    private func ensureNonTodayNowLayers(count: Int) {
        while nonTodayNowLayers.count < count {
            let line = CALayer()
            line.isHidden = true
            layer?.insertSublayer(line, below: currentTimeLayer)
            nonTodayNowLayers.append(line)
        }
    }

    // MARK: - Drawing (60Hz On-Demand)

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        theme.bgCanvas.nsColor.setFill()
        dirtyRect.fill()
        guard !days.isEmpty, !renderDays.isEmpty else { return }

        let scale = window?.backingScaleFactor ?? 2.0
        let px = TaktMetrics.hairlineWidth(scale: scale)
        let colWidth = columnWidth
        let cal = primaryCalendar
        let now = currentDate
        let offHoursColor = theme.bgOffHours.nsColor

        // 1. Working hours & weekend shading (`bg.offHours`, no text labels).
        let clampedWorkStart = max(0, min(24, workingHoursStart))
        let clampedWorkEnd = max(clampedWorkStart, min(24, workingHoursEnd))

        for (renderIdx, dayStart) in renderDays.enumerated() {
            let visibleIdx = renderIdx - bufferDayCount
            let x = CGFloat(visibleIdx) * colWidth - panOffsetX
            let colRect = NSRect(x: x, y: 0, width: colWidth, height: bounds.height)
            guard colRect.intersects(dirtyRect) else { continue }

            offHoursColor.setFill()
            if TaktGridFormatting.isWeekend(dayStart, calendar: cal) {
                colRect.intersection(dirtyRect).fill()
            } else {
                if clampedWorkStart > 0 {
                    let topH = CGFloat(clampedWorkStart) * hourHeight
                    NSRect(x: x, y: 0, width: colWidth, height: topH).intersection(dirtyRect).fill()
                }
                if clampedWorkEnd < 24 {
                    let bottomY = CGFloat(clampedWorkEnd) * hourHeight
                    NSRect(x: x, y: bottomY, width: colWidth, height: max(0, bounds.height - bottomY))
                        .intersection(dirtyRect)
                        .fill()
                }
            }
        }

        // 2. Hour & half-hour hairlines.
        for hour in 0..<24 {
            let y = floor(CGFloat(hour) * hourHeight * scale) / scale
            if y >= dirtyRect.minY - 2 && y <= dirtyRect.maxY + 2 {
                theme.borderGridHour.nsColor.setFill()
                NSRect(x: dirtyRect.minX, y: y, width: dirtyRect.width, height: px).fill()
            }

            let halfY = floor((CGFloat(hour) + 0.5) * hourHeight * scale) / scale
            if halfY >= dirtyRect.minY - 2 && halfY <= dirtyRect.maxY + 2 {
                theme.borderGridHalfHour.nsColor.setFill()
                NSRect(x: dirtyRect.minX, y: halfY, width: dirtyRect.width, height: px).fill()
            }
        }

        // 3. Vertical day column dividers aligned with panOffsetX.
        theme.borderGridVertical.nsColor.setFill()
        for renderIdx in 0...renderDays.count {
            let visibleIdx = renderIdx - bufferDayCount
            let x = floor((CGFloat(visibleIdx) * colWidth - panOffsetX) * scale) / scale
            if x >= dirtyRect.minX - 2 && x <= dirtyRect.maxX + 2 {
                NSRect(x: x, y: dirtyRect.minY, width: px, height: dirtyRect.height).fill()
            }
        }

        // 4. Event cards.
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail

        for dayEvents in placedByRenderDay {
            for placed in dayEvents {
                let drawRect = placed.frame.offsetBy(dx: -panOffsetX, dy: 0)
                guard drawRect.insetBy(dx: -6, dy: -6).intersects(dirtyRect) else { continue }
                drawEventCard(placed: placed, rect: drawRect, now: now, px: px, style: style)
            }
        }

        // 5. Active unsaved draft preview (kept visible after mouse-up until saved or cancelled).
        if let draft = draftEvent, !draft.isAllDay {
            drawDraftPreview(draft, dirtyRect: dirtyRect, cal: cal, colWidth: colWidth, style: style)
        }
    }

    private func drawDraftPreview(
        _ draft: TaktGridEventItem,
        dirtyRect: NSRect,
        cal: Calendar,
        colWidth: CGFloat,
        style: NSParagraphStyle
    ) {
        let tokens = theme.eventCardTokens(forBaseColor: draft.color)
        for (renderIdx, dayStart) in renderDays.enumerated() {
            let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
            let clampedStart = max(draft.startDate, dayStart)
            let clampedEnd = min(draft.endDate, dayEnd)
            guard clampedStart < dayEnd, clampedEnd > clampedStart || draft.endDate <= draft.startDate else { continue }

            let visibleIdx = renderIdx - bufferDayCount
            let startMin = max(0, CGFloat(clampedStart.timeIntervalSince(dayStart) / 60.0))
            let rawEndMin = max(startMin + 15, CGFloat(clampedEnd.timeIntervalSince(dayStart) / 60.0))
            let endMin = min(1440, rawEndMin)

            let x = CGFloat(visibleIdx) * colWidth - panOffsetX + TaktMetrics.eventHorizontalInset
            let width = max(12, colWidth - TaktMetrics.eventHorizontalInset * 2)
            let y = (startMin / 60.0) * hourHeight
            let height = max(18, ((endMin - startMin) / 60.0) * hourHeight)
            let rect = NSRect(x: x, y: y, width: width, height: height)
            guard rect.insetBy(dx: -4, dy: -4).intersects(dirtyRect) else { continue }

            let radius = TaktMetrics.eventCornerRadius
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            tokens.fillSelected.nsColor.withAlphaComponent(0.88).setFill()
            path.fill()

            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            tokens.bar.nsColor.setFill()
            NSRect(x: rect.minX, y: rect.minY, width: TaktMetrics.eventAccentBarWidth, height: rect.height).fill()
            NSGraphicsContext.restoreGraphicsState()

            let borderPath = NSBezierPath(
                roundedRect: rect.insetBy(dx: 0.75, dy: 0.75),
                xRadius: radius,
                yRadius: radius
            )
            borderPath.lineWidth = 1.5
            borderPath.setLineDash([4, 3], count: 2, phase: 0)
            tokens.borderSelected.nsColor.setStroke()
            borderPath.stroke()

            let contentX = rect.minX + TaktMetrics.eventAccentBarWidth + 8
            let availableWidth = max(0, rect.maxX - 6 - contentX)
            let displayTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "New Event"
                : draft.title
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: TaktTypography.eventTitleNSFont,
                .foregroundColor: tokens.textTitle.nsColor,
                .paragraphStyle: style
            ]
            NSAttributedString(string: displayTitle, attributes: titleAttrs)
                .draw(in: NSRect(x: contentX, y: rect.minY + 4, width: availableWidth, height: 15))

            if rect.height >= 34 {
                let timeStr = TaktGridFormatting.timeRange(
                    start: draft.startDate,
                    end: draft.endDate,
                    use24HourTime: use24HourTime,
                    timeZone: primaryTimeZone
                )
                let timeAttrs: [NSAttributedString.Key: Any] = [
                    .font: TaktTypography.eventTimeNSFont,
                    .foregroundColor: tokens.textMeta.nsColor,
                    .paragraphStyle: style
                ]
                NSAttributedString(string: timeStr, attributes: timeAttrs)
                    .draw(in: NSRect(x: contentX, y: rect.minY + 20, width: availableWidth, height: 13))
            }
        }
    }

    private func drawEventCard(
        placed: TaktPlacedTimedEvent,
        rect: NSRect,
        now: Date,
        px: CGFloat,
        style: NSParagraphStyle
    ) {
        let event = placed.event
        let tokens = theme.eventCardTokens(forBaseColor: event.color)
        let isPast = event.endDate <= now
        let isSelected = event.id == selectedEventID
        let isHovered = event.id == hoveredEventID
        let durationMinutes = max(0, placed.endMinute - placed.startMinute)

        let presentation = TaktEventCardPresentation.compute(
            for: event,
            durationMinutes: durationMinutes,
            cardWidth: rect.width,
            isPast: isPast
        )

        let alpha = CGFloat(presentation.cardOpacity)
        let radius = TaktMetrics.eventCornerRadius

        // Cutout border for Notion hybrid stagger overlay card.
        if placed.isStaggeredOverlay {
            let cutoutRect = rect.insetBy(dx: -1.5, dy: -1.5)
            theme.bgCanvas.nsColor.setFill()
            NSBezierPath(roundedRect: cutoutRect, xRadius: radius + 1.5, yRadius: radius + 1.5).fill()
        }

        let cardPath = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        // Selection shadow (`0 2px 8px rgba(0,0,0,0.28)`).
        if isSelected && !event.isDeclined {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            shadow.shadowBlurRadius = 8
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
            shadow.set()
            tokens.fillSelected.nsColor.withAlphaComponent(alpha).setFill()
            cardPath.fill()
            NSGraphicsContext.restoreGraphicsState()
        } else if event.isDeclined {
            // Transparent fill for declined cards.
        } else if event.isOutOfOffice {
            tokens.outOfOfficeFill.nsColor.withAlphaComponent(alpha).setFill()
            cardPath.fill()
        } else if event.isFocusTime {
            tokens.focusFill.nsColor.withAlphaComponent(alpha).setFill()
            cardPath.fill()
        } else if isHovered {
            tokens.fillHover.nsColor.withAlphaComponent(alpha).setFill()
            cardPath.fill()
        } else {
            tokens.fillDefault.nsColor.withAlphaComponent(alpha).setFill()
            cardPath.fill()
        }

        // Clipped surface patterns & left accent bar.
        NSGraphicsContext.saveGraphicsState()
        cardPath.addClip()

        if presentation.useHatching {
            drawDiagonalStripes(
                in: rect,
                color: tokens.outOfOfficeHatch.nsColor.withAlphaComponent(tokens.outOfOfficeHatch.alpha * alpha),
                stripeWidth: 2,
                pitch: 8
            )
        } else if presentation.useTentativeStripes {
            drawDiagonalStripes(
                in: rect,
                color: tokens.tentativeStripe.nsColor.withAlphaComponent(tokens.tentativeStripe.alpha * alpha),
                stripeWidth: 2,
                pitch: 6
            )
        }

        // Left 3 pt accent bar.
        if !event.isDeclined {
            let barColor: NSColor
            if event.isOutOfOffice {
                barColor = tokens.outOfOfficeBar.nsColor.withAlphaComponent(alpha)
            } else if presentation.useTentativeStripes {
                barColor = tokens.bar.nsColor.withAlphaComponent(0.50 * alpha)
            } else {
                barColor = tokens.bar.nsColor.withAlphaComponent(alpha)
            }
            barColor.setFill()
            NSRect(x: rect.minX, y: rect.minY, width: TaktMetrics.eventAccentBarWidth, height: rect.height).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        // Border stroke.
        let borderWidth: CGFloat
        let borderColor: NSColor
        if isSelected {
            borderWidth = 1.5
            borderColor = tokens.borderSelected.nsColor.withAlphaComponent(alpha)
        } else if isHovered && !event.isDeclined {
            borderWidth = px
            borderColor = tokens.borderHover.nsColor.withAlphaComponent(alpha)
        } else {
            borderWidth = px
            borderColor = tokens.borderDefault.nsColor.withAlphaComponent(alpha)
        }

        let borderPath = NSBezierPath(
            roundedRect: rect.insetBy(dx: borderWidth / 2, dy: borderWidth / 2),
            xRadius: radius,
            yRadius: radius
        )
        borderPath.lineWidth = borderWidth
        if presentation.useDashedBorder && !isSelected {
            borderPath.setLineDash([4, 3], count: 2, phase: 0)
        }
        borderColor.setStroke()
        borderPath.stroke()

        // Title & metadata text colors.
        let titleColor: NSColor = event.isOutOfOffice
            ? theme.textSecondary.nsColor.withAlphaComponent(alpha)
            : tokens.textTitle.nsColor.withAlphaComponent(alpha)
        let metaColor: NSColor = event.isOutOfOffice
            ? theme.textMuted.nsColor.withAlphaComponent(alpha)
            : tokens.textMeta.nsColor.withAlphaComponent(alpha)

        let leftPadding: CGFloat = presentation.isCompact ? 6 : (TaktMetrics.eventAccentBarWidth + 8)
        let rightPadding: CGFloat = 6
        var contentX = rect.minX + leftPadding
        var availableWidth = max(0, rect.maxX - rightPadding - contentX)

        // Leading special-type glyph (`headphones` for Focus Time, `nosign` for Out of Office).
        if presentation.showFocusGlyph || presentation.showOutOfOfficeGlyph {
            let symbolName = presentation.showFocusGlyph ? "headphones" : "nosign"
            let glyphSize: CGFloat = 10.5
            if availableWidth >= glyphSize + 4 {
                let glyphY = presentation.isCompact ? rect.midY - glyphSize / 2 : rect.minY + 6
                drawTintedSymbol(
                    name: symbolName,
                    pointSize: glyphSize,
                    color: metaColor,
                    in: NSRect(x: contentX, y: glyphY, width: glyphSize, height: glyphSize)
                )
                contentX += glyphSize + 4
                availableWidth = max(0, rect.maxX - rightPadding - contentX)
            }
        }

        if presentation.isCompact {
            // Strictly single-line `Title` + `10.5 pt` start time; zero trailing icons.
            let startText = TaktGridFormatting.compactStartTime(
                date: event.startDate,
                use24HourTime: use24HourTime,
                timeZone: primaryTimeZone
            )
            let timeAttrs: [NSAttributedString.Key: Any] = [
                .font: TaktTypography.eventTimeNSFont,
                .foregroundColor: metaColor
            ]
            let timeSize = (startText as NSString).size(withAttributes: timeAttrs)
            let showInlineTime = availableWidth >= timeSize.width + 36
            let titleWidth = showInlineTime ? max(0, availableWidth - timeSize.width - 5) : availableWidth

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: TaktTypography.eventCompactTitleNSFont,
                .foregroundColor: titleColor,
                .paragraphStyle: style,
                .strikethroughStyle: presentation.useStrikethrough ? NSUnderlineStyle.single.rawValue : 0
            ]
            let titleHeight: CGFloat = 14
            let textY = rect.midY - titleHeight / 2
            NSAttributedString(string: event.title, attributes: titleAttrs)
                .draw(in: NSRect(x: contentX, y: textY, width: titleWidth, height: titleHeight))

            if showInlineTime {
                let timeRect = NSRect(
                    x: rect.maxX - rightPadding - timeSize.width,
                    y: rect.midY - timeSize.height / 2,
                    width: timeSize.width,
                    height: timeSize.height
                )
                NSAttributedString(string: startText, attributes: timeAttrs).draw(in: timeRect)
            }
        } else {
            // Standard card (`>= 45 min` or `31...44 min` without badges).
            var trailingWidth: CGFloat = 0
            var badges: [String] = []
            if presentation.showPrivateBadge { badges.append("lock.fill") }
            if presentation.showVideoBadge { badges.append("video.fill") }

            let badgeSize: CGFloat = 10
            let badgeGap: CGFloat = 3
            if !badges.isEmpty {
                trailingWidth = CGFloat(badges.count) * badgeSize + CGFloat(badges.count - 1) * badgeGap + 4
            }

            let titleWidth = max(0, availableWidth - trailingWidth)
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: TaktTypography.eventTitleNSFont,
                .foregroundColor: titleColor,
                .paragraphStyle: style,
                .strikethroughStyle: presentation.useStrikethrough ? NSUnderlineStyle.single.rawValue : 0
            ]
            let titleRect = NSRect(x: contentX, y: rect.minY + 5, width: titleWidth, height: 15)
            NSAttributedString(string: event.title, attributes: titleAttrs).draw(in: titleRect)

            // Trailing micro-badges (`video.fill`, `lock.fill`).
            var badgeX = rect.maxX - rightPadding - badgeSize
            for symbol in badges {
                drawTintedSymbol(
                    name: symbol,
                    pointSize: badgeSize,
                    color: metaColor,
                    in: NSRect(x: badgeX, y: rect.minY + 7, width: badgeSize, height: badgeSize)
                )
                badgeX -= badgeSize + badgeGap
            }

            if rect.height >= 34 {
                let timeStr = TaktGridFormatting.timeRange(
                    start: event.startDate,
                    end: event.endDate,
                    use24HourTime: use24HourTime,
                    timeZone: primaryTimeZone
                )
                let timeAttrs: [NSAttributedString.Key: Any] = [
                    .font: TaktTypography.eventTimeNSFont,
                    .foregroundColor: metaColor,
                    .paragraphStyle: style
                ]
                let timeRect = NSRect(x: contentX, y: rect.minY + 21, width: availableWidth, height: 13)
                NSAttributedString(string: timeStr, attributes: timeAttrs).draw(in: timeRect)
            }
        }
    }

    private func drawDiagonalStripes(in rect: NSRect, color: NSColor, stripeWidth: CGFloat, pitch: CGFloat) {
        let path = NSBezierPath()
        let span = rect.height + rect.width
        var offset: CGFloat = -rect.height
        while offset < span {
            path.move(to: NSPoint(x: rect.minX + offset, y: rect.maxY))
            path.line(to: NSPoint(x: rect.minX + offset + rect.height, y: rect.minY))
            offset += pitch
        }
        path.lineWidth = stripeWidth
        color.setStroke()
        path.stroke()
    }

    private func drawTintedSymbol(name: String, pointSize: CGFloat, color: NSColor, in rect: NSRect) {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }
        let tinted = NSImage(size: rect.size, flipped: false) { drawRect in
            symbol.draw(in: drawRect)
            color.set()
            drawRect.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: rect)
    }

    // MARK: - Pointer, Hover, Context Menu & Direct Manipulation

    private func hitTestPlaced(at point: NSPoint) -> (event: TaktPlacedTimedEvent, zone: EventHitZone)? {
        let canvasPoint = NSPoint(x: point.x + panOffsetX, y: point.y)
        let allPlaced = placedByRenderDay.flatMap { $0 }
        let sorted = allPlaced.sorted { lhs, rhs in
            if lhs.zIndex != rhs.zIndex { return lhs.zIndex < rhs.zIndex }
            return lhs.startMinute < rhs.startMinute
        }
        return TaktGridLayoutEngine.hitTest(at: canvasPoint, placedEvents: sorted)
    }

    public override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let hit = hitTestPlaced(at: point)
        let newHoverID = hit?.event.event.id
        if newHoverID != hoveredEventID {
            hoveredEventID = newHoverID
            needsDisplay = true
        }

        switch hit?.zone {
        case .topEdge, .bottomEdge:
            NSCursor.resizeUpDown.set()
        case .interior:
            NSCursor.pointingHand.set()
        case .none:
            if isAvailabilityMode || event.modifierFlags.contains(.shift) {
                NSCursor.crosshair.set()
            } else {
                NSCursor.arrow.set()
            }
        }
    }

    public override func mouseExited(with event: NSEvent) {
        if hoveredEventID != nil {
            hoveredEventID = nil
            needsDisplay = true
        }
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = hitTestPlaced(at: point) else { return nil }
        callbacks.onSelectTaktEvent?(hit.event.event)
        callbacks.onSelectEvent?(hit.event.event.asTimeGridEvent)
        return TaktEventContextMenuBuilder.buildMenu(
            for: hit.event.event,
            availableCalendars: availableCalendars,
            theme: theme,
            handlers: menuHandlers
        )
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let geom = currentGeometry
        let snap = snapGranularity(for: event.modifierFlags)

        if let hit = hitTestPlaced(at: point) {
            let placed = hit.event
            callbacks.onSelectTaktEvent?(placed.event)
            callbacks.onSelectEvent?(placed.event.asTimeGridEvent)
            guard !placed.event.isReadOnly else { return }

            switch hit.zone {
            case .topEdge:
                interaction = .resizingTop(
                    event: placed.event,
                    dayIndex: placed.dayIndex,
                    originalStartMinute: placed.startMinute,
                    fixedEndMinute: placed.endMinute,
                    currentStartMinute: placed.startMinute
                )
            case .bottomEdge:
                interaction = .resizingBottom(
                    event: placed.event,
                    dayIndex: placed.dayIndex,
                    fixedStartMinute: placed.startMinute,
                    originalEndMinute: placed.endMinute,
                    currentEndMinute: placed.endMinute
                )
            case .interior:
                let pointerMinute = geom.minuteOffset(forY: point.y, dayIndex: placed.dayIndex, snap: .fiveMinutes)
                let grabOffset = max(0, pointerMinute - placed.startMinute)
                let duration = max(snap.rawValue, placed.endMinute - placed.startMinute)
                interaction = .moving(
                    event: placed.event,
                    originDay: placed.dayIndex,
                    originStartMinute: placed.startMinute,
                    grabOffsetMinutes: grabOffset,
                    durationMinutes: duration,
                    currentDay: placed.dayIndex,
                    currentStartMinute: placed.startMinute,
                    isDuplicate: event.modifierFlags.contains(.option)
                )
                NSCursor.closedHand.set()
            }
        } else {
            callbacks.onSelectTaktEvent?(nil)
            callbacks.onSelectEvent?(nil)
            let dayIdx = geom.dayIndex(forX: point.x + panOffsetX)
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

        case .moving(let movedEvent, _, _, _, let durationMin, let currentDay, let currentStartMin, let isDuplicate):
            let startDate = geom.date(forDayIndex: currentDay, minuteOffset: currentStartMin)
            let endDate = geom.date(forDayIndex: currentDay, minuteOffset: currentStartMin + durationMin)
            if isDuplicate {
                callbacks.onDuplicateTaktEvent?(movedEvent, startDate, endDate)
                callbacks.onDuplicateEvent?(movedEvent.asTimeGridEvent, startDate, endDate)
            } else if startDate != movedEvent.startDate || endDate != movedEvent.endDate {
                callbacks.onMoveTaktEvent?(movedEvent, startDate, endDate)
                callbacks.onMoveEvent?(movedEvent.asTimeGridEvent, startDate, endDate)
            }

        case .resizingTop(let resizedEvent, let dayIdx, _, let fixedEndMin, let currentStartMin):
            let startDate = geom.date(forDayIndex: dayIdx, minuteOffset: currentStartMin)
            let endDate = geom.date(forDayIndex: dayIdx, minuteOffset: fixedEndMin)
            if startDate != resizedEvent.startDate {
                callbacks.onResizeTaktEvent?(resizedEvent, startDate, endDate)
                callbacks.onResizeEvent?(resizedEvent.asTimeGridEvent, startDate, endDate)
            }

        case .resizingBottom(let resizedEvent, let dayIdx, let fixedStartMin, _, let currentEndMin):
            let startDate = geom.date(forDayIndex: dayIdx, minuteOffset: fixedStartMin)
            let endDate = geom.date(forDayIndex: dayIdx, minuteOffset: currentEndMin)
            if endDate != resizedEvent.endDate {
                callbacks.onResizeTaktEvent?(resizedEvent, startDate, endDate)
                callbacks.onResizeEvent?(resizedEvent.asTimeGridEvent, startDate, endDate)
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

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape cancels active drag/resize.
            if case .idle = interaction {
                super.keyDown(with: event)
            } else {
                interaction = .idle
                hideDragPreviewLayer()
                NSCursor.arrow.set()
            }
            return
        }
        super.keyDown(with: event)
    }

    private func applyDragUpdate(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        let geom = currentGeometry
        let snap = snapGranularity(for: modifiers)
        let dayIdx = geom.dayIndex(forX: point.x + panOffsetX)
        let minute = geom.minuteOffset(forY: point.y, dayIndex: dayIdx, snap: snap)

        switch interaction {
        case .idle:
            return
        case .creating(let anchorDay, let anchorMin, _, _):
            interaction = .creating(anchorDay: anchorDay, anchorMinute: anchorMin, currentDay: dayIdx, currentMinute: minute)
        case .moving(let ev, let originDay, let originStart, let grabOffset, let duration, _, _, _):
            let maxStart = max(0, geom.dayDurationMinutes(forDayIndex: dayIdx) - duration)
            let snappedStart = max(
                0,
                min(maxStart, geom.minuteOffset(forY: point.y - (CGFloat(grabOffset) / 60.0) * hourHeight, dayIndex: dayIdx, snap: snap))
            )
            interaction = .moving(
                event: ev,
                originDay: originDay,
                originStartMinute: originStart,
                grabOffsetMinutes: grabOffset,
                durationMinutes: duration,
                currentDay: dayIdx,
                currentStartMinute: snappedStart,
                isDuplicate: modifiers.contains(.option)
            )
        case .resizingTop(let ev, let fixedDay, let origStart, let fixedEndMin, _):
            let clampedStart = min(fixedEndMin - snap.rawValue, minute)
            interaction = .resizingTop(
                event: ev,
                dayIndex: fixedDay,
                originalStartMinute: origStart,
                fixedEndMinute: fixedEndMin,
                currentStartMinute: max(0, clampedStart)
            )
        case .resizingBottom(let ev, let fixedDay, let fixedStartMin, let origEnd, _):
            let maxMin = geom.dayDurationMinutes(forDayIndex: fixedDay)
            let clampedEnd = max(fixedStartMin + snap.rawValue, minute)
            interaction = .resizingBottom(
                event: ev,
                dayIndex: fixedDay,
                fixedStartMinute: fixedStartMin,
                originalEndMinute: origEnd,
                currentEndMinute: min(maxMin, clampedEnd)
            )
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
        var ghostSpec: (dayIndex: Int, startMin: Int, endMin: Int, color: TaktColor)?
        let previewSpec: (dayIndex: Int, startMin: Int, endMin: Int, color: TaktColor, prefix: String)?

        switch interaction {
        case .idle:
            previewSpec = nil
        case .creating(let day, let anchor, _, let current):
            let s = min(anchor, current)
            let e = max(s + snap.rawValue, max(anchor, current))
            previewSpec = (day, s, e, theme.accent, "New Event")
        case .moving(let ev, let originDay, let originStart, _, let dur, let day, let startMin, let isDup):
            ghostSpec = (originDay, originStart, originStart + dur, ev.color)
            previewSpec = (day, startMin, startMin + dur, ev.color, isDup ? "Copy: \(ev.title)" : ev.title)
        case .resizingTop(let ev, let day, let origStart, let fixedEnd, let startMin):
            ghostSpec = (day, origStart, fixedEnd, ev.color)
            previewSpec = (day, startMin, fixedEnd, ev.color, ev.title)
        case .resizingBottom(let ev, let day, let fixedStart, let origEnd, let endMin):
            ghostSpec = (day, fixedStart, origEnd, ev.color)
            previewSpec = (day, fixedStart, endMin, ev.color, ev.title)
        case .selectingAvailability(let day, let anchor, let current):
            let s = min(anchor, current)
            let e = max(s + snap.rawValue, max(anchor, current))
            previewSpec = (day, s, e, theme.eventPalette.teal, "Copy Free Slot")
        }

        guard let spec = previewSpec else {
            hideDragPreviewLayer()
            return
        }

        let x = CGFloat(spec.dayIndex) * geom.dayColumnWidth - panOffsetX + TaktMetrics.eventHorizontalInset
        let width = max(12, geom.dayColumnWidth - TaktMetrics.eventHorizontalInset * 2)
        let y = (CGFloat(spec.startMin) / 60.0) * hourHeight
        let height = max(18, (CGFloat(spec.endMin - spec.startMin) / 60.0) * hourHeight)

        let sDate = geom.date(forDayIndex: spec.dayIndex, minuteOffset: spec.startMin)
        let eDate = geom.date(forDayIndex: spec.dayIndex, minuteOffset: spec.endMin)
        let rangeText = "\(spec.prefix) · \(TaktGridFormatting.timeRange(start: sDate, end: eDate, use24HourTime: use24HourTime, timeZone: primaryTimeZone))"

        let tokens = theme.eventCardTokens(forBaseColor: spec.color)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if let ghost = ghostSpec {
            let gx = CGFloat(ghost.dayIndex) * geom.dayColumnWidth - panOffsetX + TaktMetrics.eventHorizontalInset
            let gy = (CGFloat(ghost.startMin) / 60.0) * hourHeight
            let gh = max(18, (CGFloat(ghost.endMin - ghost.startMin) / 60.0) * hourHeight)
            let ghostRect = CGRect(x: gx, y: gy, width: width, height: gh)
            dragGhostLayer.isHidden = false
            dragGhostLayer.path = CGPath(
                roundedRect: ghostRect,
                cornerWidth: TaktMetrics.eventCornerRadius,
                cornerHeight: TaktMetrics.eventCornerRadius,
                transform: nil
            )
            dragGhostLayer.strokeColor = ghost.color.withOpacity(0.40).cgColor
        } else {
            dragGhostLayer.isHidden = true
        }

        dragPreviewLayer.isHidden = false
        dragPreviewLayer.opacity = 0.85
        dragPreviewLayer.frame = CGRect(x: x, y: y, width: width, height: height)
        dragPreviewLayer.backgroundColor = tokens.fillSelected.cgColor
        dragPreviewLayer.borderColor = tokens.borderSelected.cgColor
        dragLabelLayer.foregroundColor = tokens.textTitle.cgColor
        dragLabelLayer.string = rangeText
        dragLabelLayer.frame = CGRect(x: 7, y: 4, width: max(0, width - 14), height: 15)
        CATransaction.commit()
    }

    private func hideDragPreviewLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dragPreviewLayer.isHidden = true
        dragGhostLayer.isHidden = true
        CATransaction.commit()
    }

    // MARK: - Tooltips & Accessibility

    private func clearTooltips() {
        removeAllToolTips()
        tooltipTags.removeAll()
    }

    private func rebuildTooltips() {
        clearTooltips()
        for dayEvents in placedByRenderDay {
            for placed in dayEvents {
                let rect = placed.frame.offsetBy(dx: -panOffsetX, dy: 0)
                guard rect.intersects(bounds) else { continue }
                let timeStr = TaktGridFormatting.timeRange(
                    start: placed.event.startDate,
                    end: placed.event.endDate,
                    use24HourTime: use24HourTime,
                    timeZone: primaryTimeZone
                )
                let tip = "\(placed.event.title)\n\(timeStr)"
                let tag = addToolTip(rect, owner: tip as NSString, userData: nil)
                tooltipTags.append(tag)
            }
        }
    }

    private func updateAccessibilityChildren() {
        let elements: [NSAccessibilityElement] = placedByRenderDay.flatMap { dayEvents in
            dayEvents.map { placed in
                let element = NSAccessibilityElement()
                element.setAccessibilityParent(self)
                element.setAccessibilityRole(.button)
                let timeStr = TaktGridFormatting.timeRange(
                    start: placed.event.startDate,
                    end: placed.event.endDate,
                    use24HourTime: use24HourTime,
                    timeZone: primaryTimeZone
                )
                element.setAccessibilityLabel("\(placed.event.title), \(timeStr)")
                let localFrame = placed.frame.offsetBy(dx: -panOffsetX, dy: 0)
                let frameInScreen = window?.convertToScreen(convert(localFrame, to: nil)) ?? localFrame
                element.setAccessibilityFrame(frameInScreen)
                return element
            }
        }
        setAccessibilityChildren(elements)
    }
}
