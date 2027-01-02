import AppKit
import CalendarCore
import SwiftUI

/// Full-month calendar canvas (`VISUAL_SPEC.md` §7.2) featuring theme-aware cell borders,
/// weekday headers matching `weekStartsOn`, continuous week-wrapped multi-day spanning bars,
/// compact timed event rows, dynamic `+N more` day overflow popover, today circle pill,
/// single-click date selection, double-click drill-down to Day view, and `state.presentEvent(id:)`.
public struct TaktMonthView: View {
    public let state: CalendarAppState
    public let actionDelegate: (any CalendarUIActionDelegate)?
    public let primaryTimeZone: TimeZone
    public let attendeesByEventID: [UUID: [EventAttendee]]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var overflowPopoverDate: Date?
    @State private var hoveredEventID: String?
    @State private var hoveredDay: Date?
    @State private var hoveredOverflowDay: Date?
    @State private var selectedOccurrenceID: String?
    @State private var lastMonthShiftDirection: Int = 1

    public init(
        state: CalendarAppState,
        actionDelegate: (any CalendarUIActionDelegate)? = nil,
        primaryTimeZone: TimeZone = .current,
        attendeesByEventID: [UUID: [EventAttendee]] = [:]
    ) {
        self.state = state
        self.actionDelegate = actionDelegate
        self.primaryTimeZone = primaryTimeZone
        self.attendeesByEventID = attendeesByEventID
    }

    private var theme: TaktTheme { state.resolvedTheme }

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = primaryTimeZone
        cal.firstWeekday = state.preferences.weekStartsOn.firstWeekday
        return cal
    }

    public var body: some View {
        let weeks = TaktMonthLayoutEngine.monthWeeks(
            for: state.selectedDate,
            weekStartsOn: state.preferences.weekStartsOn,
            calendar: calendar
        )
        let gridItems = state.visibleOccurrences.map {
            TaktGridEventItem.from(occurrence: $0, state: state, attendeesByEventID: attendeesByEventID)
        }
        let weekLayouts = TaktMonthLayoutEngine.layoutMonth(
            events: gridItems,
            weeks: weeks,
            showDeclinedEvents: state.preferences.showDeclinedEvents,
            calendar: calendar
        )
        let headers = TaktMonthLayoutEngine.weekdayHeaders(weekStartsOn: state.preferences.weekStartsOn)
        let anchorYear = calendar.component(.year, from: state.selectedDate)
        let anchorMonth = calendar.component(.month, from: state.selectedDate)
        let monthTransitionID = "\(anchorYear)-\(anchorMonth)"
        let today = Date()
        let now = today

        VStack(spacing: 0) {
            weekdayStrip(headers: headers, today: today)

            GeometryReader { proxy in
                let rowCount = max(1, weekLayouts.count)
                let rowHeight = proxy.size.height / CGFloat(rowCount)
                let colWidth = proxy.size.width / 7.0
                let maxSlots = TaktMonthLayoutEngine.maxVisibleSlots(forRowHeight: rowHeight)

                VStack(spacing: 0) {
                    ForEach(weekLayouts) { week in
                        monthWeekRow(
                            week: week,
                            rowHeight: rowHeight,
                            colWidth: colWidth,
                            maxSlots: maxSlots,
                            anchorMonth: anchorMonth,
                            today: today,
                            now: now
                        )
                        .frame(height: rowHeight)
                    }
                }
                .id(monthTransitionID)
                .transition(monthTransition)
            }
            .clipped()
            .overlay {
                MonthScrollWheelOverlay { delta in
                    shiftMonth(by: delta)
                }
                .allowsHitTesting(false)
            }
        }
        .background(theme.bgCanvas.color)
    }

    private var monthTransition: AnyTransition {
        if reduceMotion {
            return .identity
        }
        let forward = lastMonthShiftDirection >= 0
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: forward ? 18 : -18, y: 0)),
            removal: .opacity.combined(with: .offset(x: forward ? -18 : 18, y: 0))
        )
    }

    private func shiftMonth(by delta: Int) {
        guard delta != 0 else { return }
        lastMonthShiftDirection = delta > 0 ? 1 : -1
        if reduceMotion {
            state.stepPeriod(by: delta, calendar: calendar)
        } else {
            withAnimation(.easeOut(duration: 0.22)) {
                state.stepPeriod(by: delta, calendar: calendar)
            }
        }
    }

    // MARK: - Weekday Strip

    private func isWeekendColumn(_ column: Int) -> Bool {
        let firstWeekday = state.preferences.weekStartsOn.firstWeekday
        let weekday = ((firstWeekday - 1 + column) % 7) + 1
        return weekday == 1 || weekday == 7
    }

    private func isTodayWeekdayColumn(_ column: Int, today: Date) -> Bool {
        let firstWeekday = state.preferences.weekStartsOn.firstWeekday
        let weekday = ((firstWeekday - 1 + column) % 7) + 1
        return calendar.component(.weekday, from: today) == weekday
    }

    private func weekdayStrip(headers: [String], today: Date) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(headers.enumerated()), id: \.offset) { col, label in
                let isWeekend = isWeekendColumn(col)
                let isTodayWeekday = isTodayWeekdayColumn(col, today: today)
                let fgColor: Color = isTodayWeekday
                    ? theme.accentPrimary.color
                    : (isWeekend ? theme.textMuted.withOpacity(0.58).color : theme.textMuted.color)

                Text(label)
                    .font(.system(size: 11, weight: isTodayWeekday ? .semibold : .medium))
                    .foregroundStyle(fgColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 8)
            }
        }
        .frame(height: TaktMetrics.monthWeekdayStripHeight)
        .background(theme.bgCanvas.color)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.borderSubtle.withOpacity(0.55).color)
                .frame(height: TaktMetrics.hairlineWidth())
        }
    }

    // MARK: - Week Row

    private func monthWeekRow(
        week: MonthWeekRowLayout,
        rowHeight: CGFloat,
        colWidth: CGFloat,
        maxSlots: Int,
        anchorMonth: Int,
        today: Date,
        now: Date
    ) -> some View {
        let hairline = TaktMetrics.hairlineWidth()
        let barHeight = TaktMetrics.monthMultiDayBarHeight
        let barPitch = barHeight + 2
        let dayHeaderH = TaktMetrics.monthDayHeaderHeight

        // Compute per-column overflow & allowed spanning rows.
        let columnMeta = (0..<min(7, week.days.count)).map { col in
            TaktMonthLayoutEngine.columnOverflow(
                visibleSpanRows: week.spanRowCountByColumn[col],
                timedEvents: week.timedEventsByColumn[col],
                maxSlots: maxSlots
            )
        }
        let maxVisibleSpanRow = columnMeta.map(\.visibleSpansLimit).max() ?? 0

        return ZStack(alignment: .topLeading) {
            // 1. Background cells (weekend shading, dividers, day numbers, click handlers).
            HStack(spacing: 0) {
                ForEach(Array(week.days.enumerated()), id: \.offset) { col, day in
                    let isWeekend = TaktGridFormatting.isWeekend(day, calendar: calendar)
                    let isToday = calendar.isDate(day, inSameDayAs: today)
                    let isCurrentMonth = calendar.component(.month, from: day) == anchorMonth
                    let isHovered = hoveredDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false

                    let baseCellFill: Color = {
                        if isToday {
                            return theme.accentPrimary.withOpacity(0.055).color
                        } else if isWeekend {
                            return theme.bgOffHours.withOpacity(0.55).color
                        } else {
                            return Color.clear
                        }
                    }()

                    ZStack(alignment: .topTrailing) {
                        Rectangle()
                            .fill(baseCellFill)

                        if isHovered {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(
                                    isToday
                                        ? theme.accentPrimary.withOpacity(0.05).color
                                        : theme.bgHover.withOpacity(0.6).color
                                )
                                .padding(2)
                        }

                        dayNumberBadge(
                            day: day,
                            isToday: isToday,
                            isCurrentMonth: isCurrentMonth
                        )
                        .padding(.top, 3)
                        .padding(.trailing, 6)
                    }
                    .frame(width: colWidth, height: rowHeight)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                            if hovering {
                                hoveredDay = day
                            } else if hoveredDay.map({ calendar.isDate($0, inSameDayAs: day) }) == true {
                                hoveredDay = nil
                            }
                        }
                    }
                    .onTapGesture(count: 2) {
                        state.selectedDate = day
                        state.selectViewMode(.day, calendar: calendar)
                    }
                    .onTapGesture(count: 1) {
                        state.selectedDate = day
                    }
                    .overlay(alignment: .trailing) {
                        if col < 6 {
                            Rectangle()
                                .fill(theme.borderSubtle.withOpacity(0.55).color)
                                .frame(width: hairline)
                        }
                    }
                }
            }

            // 2. Multi-day / all-day spanning ribbons.
            ForEach(week.spanningSegments.filter { $0.rowIndex < maxVisibleSpanRow }) { segment in
                let x = CGFloat(segment.startColumn) * colWidth + (segment.clipsStart ? 0 : 3)
                let width = CGFloat(segment.columnSpan) * colWidth
                    - (segment.clipsStart ? 0 : 3)
                    - (segment.clipsEnd ? 0 : 3)
                let y = dayHeaderH + CGFloat(segment.rowIndex) * barPitch
                let isAdjacentMonth = (segment.startColumn..<min(segment.endColumn, week.days.count)).allSatisfy { col in
                    calendar.component(.month, from: week.days[col]) != anchorMonth
                }

                spanningBar(segment: segment, now: now, isAdjacentMonth: isAdjacentMonth)
                    .frame(width: max(8, width), height: barHeight)
                    .offset(x: x, y: y)
            }

            // 3. Timed single-day event rows & `+N more` overflow triggers.
            ForEach(Array(week.days.enumerated()), id: \.offset) { col, day in
                let meta = columnMeta[col]
                let topY = dayHeaderH + CGFloat(meta.visibleSpansLimit) * barPitch
                let allEventsForDay = week.allEventsByColumn[col]
                let isCurrentMonth = calendar.component(.month, from: day) == anchorMonth

                VStack(alignment: .leading, spacing: 1) {
                    ForEach(meta.visibleTimed) { item in
                        timedEventRow(item: item, now: now, isCurrentMonth: isCurrentMonth)
                            .frame(height: TaktMetrics.monthTimedRowHeight)
                    }

                    if meta.overflowCount > 0 {
                        overflowPill(count: meta.overflowCount, day: day, allEvents: allEventsForDay, now: now)
                            .frame(height: 16)
                    }
                }
                .padding(.horizontal, 4)
                .frame(width: colWidth, alignment: .leading)
                .offset(x: CGFloat(col) * colWidth, y: topY)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.borderSubtle.withOpacity(0.55).color)
                .frame(height: hairline)
        }
    }

    // MARK: - Cell Components

    private func dayNumberBadge(
        day: Date,
        isToday: Bool,
        isCurrentMonth: Bool
    ) -> some View {
        let dayNum = calendar.component(.day, from: day)
        let label: String
        if dayNum == 1 {
            label = TaktGridFormatting.formattedDate(day, format: "MMM d", timeZone: primaryTimeZone)
        } else {
            label = "\(dayNum)"
        }

        let fgColor: Color
        if isToday {
            fgColor = theme.todayText.color
        } else if dayNum == 1 && isCurrentMonth {
            fgColor = theme.textPrimary.color
        } else if dayNum == 1 {
            fgColor = theme.textSecondary.withOpacity(0.72).color
        } else if isCurrentMonth {
            fgColor = theme.textSecondary.color
        } else {
            fgColor = theme.textMuted.withOpacity(0.38).color
        }

        let badgeFont: Font
        if isToday {
            badgeFont = .system(size: 11, weight: .semibold).monospacedDigit()
        } else if dayNum == 1 {
            badgeFont = .system(size: 11, weight: .medium).monospacedDigit()
        } else {
            badgeFont = .system(size: 11, weight: .regular).monospacedDigit()
        }

        return Text(label)
            .font(badgeFont)
            .foregroundStyle(fgColor)
            .padding(.horizontal, dayNum == 1 ? 5 : 4)
            .frame(minWidth: 22, minHeight: 18)
            .background {
                if isToday {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(theme.todayPill.color)
                }
            }
    }

    private func isEventSelected(_ item: TaktGridEventItem) -> Bool {
        guard state.selectedEventID == item.masterEventID else { return false }
        if let selectedOccurrenceID,
           selectedOccurrenceID != item.id,
           state.visibleOccurrences.contains(where: {
               $0.id == selectedOccurrenceID && $0.masterEvent.id == item.masterEventID
           }) {
            return false
        }
        return true
    }

    private func spanningBar(segment: MonthSpanSegment, now: Date, isAdjacentMonth: Bool) -> some View {
        let item = segment.event
        let tokens = theme.eventCardTokens(forBaseColor: item.color)
        let isSelected = isEventSelected(item)
        let isHovered = hoveredEventID == item.id
        let isPast = item.endDate <= now
        let baseOpacity: Double = item.isDeclined
            ? TaktMetrics.declinedEventOpacity
            : (isPast ? TaktMetrics.pastEventOpacity : 1.0)
        let opacity = isAdjacentMonth ? baseOpacity * 0.58 : baseOpacity

        let leftRadius: CGFloat = segment.clipsStart ? 0 : 4
        let rightRadius: CGFloat = segment.clipsEnd ? 0 : 4
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: leftRadius,
            bottomLeadingRadius: leftRadius,
            bottomTrailingRadius: rightRadius,
            topTrailingRadius: rightRadius,
            style: .continuous
        )

        return HStack(spacing: 0) {
            if segment.clipsStart {
                Text("←")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(tokens.textMeta.color.opacity(0.85))
                    .padding(.leading, 4)
                    .accessibilityHidden(true)
            } else if !item.isDeclined {
                Rectangle()
                    .fill(item.isOutOfOffice ? tokens.outOfOfficeBar.color : tokens.bar.color)
                    .frame(width: TaktMetrics.eventAccentBarWidth)
            } else {
                Color.clear
                    .frame(width: TaktMetrics.eventAccentBarWidth)
            }

            if item.isFocusTime {
                Image(systemName: "headphones")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(tokens.textMeta.color)
                    .padding(.leading, 4)
                    .accessibilityHidden(true)
            } else if item.isOutOfOffice {
                Image(systemName: "nosign")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(theme.textMuted.color)
                    .padding(.leading, 4)
                    .accessibilityHidden(true)
            }

            Text(item.title)
                .font(.system(size: 11, weight: .medium))
                .strikethrough(item.isDeclined)
                .foregroundStyle(item.isOutOfOffice ? theme.textSecondary.color : tokens.textTitle.color)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 5)

            Spacer(minLength: 0)

            if segment.clipsEnd {
                Text("→")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(tokens.textMeta.color.opacity(0.85))
                    .padding(.trailing, 4)
                    .accessibilityHidden(true)
            }
        }
        .background {
            if item.isDeclined {
                shape.fill(Color.clear)
            } else if isSelected {
                shape.fill(tokens.fillSelected.color)
            } else if isHovered {
                shape.fill(tokens.fillHover.color)
            } else {
                shape.fill(item.isOutOfOffice ? tokens.outOfOfficeFill.color : tokens.fillDefault.color)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                isSelected ? tokens.borderSelected.color : tokens.borderDefault.color,
                lineWidth: isSelected ? 1.5 : TaktMetrics.hairlineWidth()
            )
        }
        .opacity(opacity)
        .contentShape(shape)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                hoveredEventID = hovering ? item.id : (hoveredEventID == item.id ? nil : hoveredEventID)
            }
        }
        .onTapGesture {
            selectedOccurrenceID = item.id
            state.presentEvent(id: item.masterEventID)
        }
        .contextMenu {
            eventContextMenu(for: item)
        }
    }

    private func timedEventRow(item: TaktGridEventItem, now: Date, isCurrentMonth: Bool) -> some View {
        let tokens = theme.eventCardTokens(forBaseColor: item.color)
        let isSelected = isEventSelected(item)
        let isHovered = hoveredEventID == item.id
        let isPast = item.endDate <= now
        let baseOpacity: Double = item.isDeclined
            ? TaktMetrics.declinedEventOpacity
            : (isPast ? TaktMetrics.pastEventOpacity : 1.0)
        let opacity = isCurrentMonth ? baseOpacity : baseOpacity * 0.58
        let timeText = TaktGridFormatting.compactStartTime(
            date: item.startDate,
            use24HourTime: state.effectiveUses24HourTime,
            timeZone: primaryTimeZone
        )

        return HStack(spacing: 4) {
            Circle()
                .fill(item.isOutOfOffice ? tokens.outOfOfficeBar.color : item.color.color)
                .frame(width: 6, height: 6)

            Text(timeText)
                .font(.system(size: 11, weight: .regular).monospacedDigit())
                .foregroundStyle(theme.textMuted.color)
                .lineLimit(1)

            Text(item.title)
                .font(.system(size: 11, weight: .medium))
                .strikethrough(item.isDeclined)
                .foregroundStyle(theme.textPrimary.color)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .background {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    isSelected
                        ? tokens.fillSelected.color
                        : (isHovered ? theme.bgHover.color : Color.clear)
                )
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(tokens.borderSelected.color, lineWidth: TaktMetrics.hairlineWidth())
            }
        }
        .opacity(opacity)
        .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                hoveredEventID = hovering ? item.id : (hoveredEventID == item.id ? nil : hoveredEventID)
            }
        }
        .onTapGesture {
            selectedOccurrenceID = item.id
            state.presentEvent(id: item.masterEventID)
        }
        .contextMenu {
            eventContextMenu(for: item)
        }
    }

    private func overflowPill(
        count: Int,
        day: Date,
        allEvents: [TaktGridEventItem],
        now: Date
    ) -> some View {
        let isHovered = hoveredOverflowDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
        let isPresented = Binding<Bool>(
            get: { overflowPopoverDate.map { calendar.isDate($0, inSameDayAs: day) } ?? false },
            set: { presented in
                overflowPopoverDate = presented ? day : nil
            }
        )

        return Button {
            overflowPopoverDate = day
        } label: {
            Text("+\(count) more")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(theme.textSecondary.color)
                .padding(.horizontal, 5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isHovered ? theme.bgHover.color : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                if hovering {
                    hoveredOverflowDay = day
                } else if hoveredOverflowDay.map({ calendar.isDate($0, inSameDayAs: day) }) == true {
                    hoveredOverflowDay = nil
                }
            }
        }
        .popover(isPresented: isPresented, arrowEdge: .bottom) {
            dayOverflowPopover(day: day, events: allEvents, now: now)
        }
    }

    private func dayOverflowPopover(
        day: Date,
        events: [TaktGridEventItem],
        now: Date
    ) -> some View {
        let headerTitle = TaktGridFormatting.formattedDate(day, format: "EEEE, MMM d", timeZone: primaryTimeZone)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(headerTitle)
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.textPrimary.color)
                Spacer()
                Button {
                    overflowPopoverDate = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.textMuted.color)
                }
                .buttonStyle(.plain)
            }

            Rectangle()
                .fill(theme.borderSubtle.withOpacity(0.55).color)
                .frame(height: TaktMetrics.hairlineWidth())

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(events) { item in
                        Button {
                            overflowPopoverDate = nil
                            selectedOccurrenceID = item.id
                            state.presentEvent(id: item.masterEventID)
                        } label: {
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(item.color.color)
                                    .frame(width: 3, height: 22)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .strikethrough(item.isDeclined)
                                        .foregroundStyle(theme.textPrimary.color)
                                        .lineLimit(1)
                                    Text(
                                        item.isAllDay
                                            ? "All-day"
                                            : TaktGridFormatting.timeRange(
                                                start: item.startDate,
                                                end: item.endDate,
                                                use24HourTime: state.effectiveUses24HourTime,
                                                timeZone: primaryTimeZone
                                            )
                                    )
                                    .font(.system(size: 11, weight: .regular).monospacedDigit())
                                    .foregroundStyle(theme.textMuted.color)
                                }

                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isEventSelected(item) ? theme.bgSelection.color : Color.clear)
                            )
                            .opacity(
                                item.isDeclined
                                    ? TaktMetrics.declinedEventOpacity
                                    : (item.endDate <= now ? TaktMetrics.pastEventOpacity : 1.0)
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            eventContextMenu(for: item)
                        }
                    }
                }
            }
            .frame(maxHeight: 280)

            Rectangle()
                .fill(theme.borderSubtle.withOpacity(0.55).color)
                .frame(height: TaktMetrics.hairlineWidth())

            Button {
                overflowPopoverDate = nil
                createNewDraft(for: day)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Add event")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(theme.accentPrimary.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: TaktMetrics.monthOverflowPopoverWidth)
        .background(theme.bgSidebar.color)
    }

    private func createNewDraft(for day: Date) {
        guard let draft = EventEditorLogic.makeNewDraft(
            selectedDate: day,
            calendars: state.calendars,
            accounts: state.accounts,
            visibleCalendarIDs: state.visibleCalendarIDs,
            defaultDurationMinutes: state.preferences.defaultEventDurationMinutes,
            defaultReminderMinutes: state.preferences.defaultReminderMinutes,
            calendar: calendar
        ) else {
            return
        }
        state.selectedDate = day
        state.activeDraft = draft
        state.editorPresentation = state.isInspectorVisible ? .inspector(eventID: nil) : .popover(eventID: nil)
    }

    // MARK: - Context Menu

    @ViewBuilder
    private func eventContextMenu(for item: TaktGridEventItem) -> some View {
        if let meetingURL = item.meetingURL {
            if item.status != .cancelled {
                Button {
                    actionDelegate?.openMeetingURL(meetingURL)
                } label: {
                    Label("Join Meeting", systemImage: "video.fill")
                }
            }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(meetingURL.absoluteString, forType: .string)
            } label: {
                Label("Copy Meeting Link", systemImage: "doc.on.doc")
            }
            Divider()
        } else if let htmlLink = item.htmlLink {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(htmlLink.absoluteString, forType: .string)
            } label: {
                Label("Copy Event Link", systemImage: "link")
            }
            Divider()
        }

        if item.isSelfAttendee && !item.isReadOnly && item.status != .cancelled {
            Menu {
                rsvpMenuItem("Yes", status: .accepted, item: item)
                rsvpMenuItem("Maybe", status: .tentative, item: item)
                rsvpMenuItem("No", status: .declined, item: item)
            } label: {
                Label("RSVP", systemImage: "envelope")
            }
        }

        Button {
            actionDelegate?.duplicateEvent(eventID: item.masterEventID, startDate: nil, endDate: nil)
        } label: {
            Label("Duplicate", systemImage: "plus.square.on.square")
        }

        let targets = state.calendars.filter { !$0.isReadOnly && !$0.accessRole.isReadOnly && $0.id != item.calendarID }
        if !targets.isEmpty {
            Menu {
                ForEach(targets) { cal in
                    Button(cal.title) {
                        actionDelegate?.moveEventToCalendar(eventID: item.masterEventID, targetCalendarID: cal.id)
                    }
                }
            } label: {
                Label(item.isReadOnly ? "Copy to Calendar" : "Move to Calendar", systemImage: "calendar")
            }
        }

        if item.isWritableGoogleEvent && !item.isReadOnly && item.status != .cancelled {
            let trimmedColorID = item.colorID?.trimmingCharacters(in: .whitespacesAndNewlines)
            let isDefaultColor = trimmedColorID == nil || trimmedColorID?.isEmpty == true
            Menu {
                Button {
                    actionDelegate?.setEventColor(eventID: item.masterEventID, colorID: nil)
                } label: {
                    if isDefaultColor {
                        Label("Calendar default", systemImage: "checkmark")
                    } else {
                        Text("Calendar default")
                    }
                }
                Divider()
                ForEach(TaktColorSlot.allCases) { slot in
                    Button {
                        actionDelegate?.setEventColor(eventID: item.masterEventID, colorID: slot.googleEventColorID)
                    } label: {
                        if trimmedColorID == slot.googleEventColorID {
                            Label(slot.displayName, systemImage: "checkmark")
                        } else {
                            Text(slot.displayName)
                        }
                    }
                }
            } label: {
                Label("Color", systemImage: "paintpalette")
            }
        }

        Button {
            actionDelegate?.exportEventICS(eventID: item.masterEventID)
        } label: {
            Label("Export .ics…", systemImage: "square.and.arrow.up")
        }

        if !item.isReadOnly {
            Divider()
            Button(role: .destructive) {
                actionDelegate?.deleteEvent(eventID: item.masterEventID, recurrenceScope: .this, sendUpdates: .none)
            } label: {
                Label(item.isSelfAttendee && !item.isOrganizer ? "Decline & Remove" : "Delete", systemImage: "trash")
            }
        }
    }

    private func rsvpMenuItem(_ title: String, status: AttendeeResponseStatus, item: TaktGridEventItem) -> some View {
        Button {
            actionDelegate?.updateEventRSVP(eventID: item.masterEventID, status: status)
        } label: {
            if item.responseStatus == status {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

/// Lightweight AppKit scroll-wheel monitor overlay that converts vertical and horizontal
/// trackpad/wheel gestures inside the month grid into single-month navigation steps.
private struct MonthScrollWheelOverlay: NSViewRepresentable {
    let onShiftMonth: @MainActor (Int) -> Void

    func makeNSView(context: Context) -> MonthScrollWheelMonitorView {
        let view = MonthScrollWheelMonitorView()
        view.onShiftMonth = onShiftMonth
        return view
    }

    func updateNSView(_ nsView: MonthScrollWheelMonitorView, context: Context) {
        nsView.onShiftMonth = onShiftMonth
    }
}

private final class MonthScrollWheelMonitorView: NSView {
    var onShiftMonth: (@MainActor (Int) -> Void)?

    nonisolated(unsafe) private var eventMonitor: Any?
    private var accumulatedDeltaX: CGFloat = 0
    private var accumulatedDeltaY: CGFloat = 0
    private var lastShiftTimestamp: TimeInterval = 0
    private var didShiftInCurrentGesture = false

    private let cooldownSeconds: TimeInterval = 0.28
    private let trackpadThreshold: CGFloat = 24
    private let wheelThreshold: CGFloat = 0.5

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installMonitorIfNeeded()
        } else {
            removeMonitor()
        }
    }

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func installMonitorIfNeeded() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            return self.handleScrollWheel(event) ? nil : event
        }
    }

    private func removeMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        resetGestureState()
    }

    private func resetGestureState() {
        accumulatedDeltaX = 0
        accumulatedDeltaY = 0
        didShiftInCurrentGesture = false
    }

    private func handleScrollWheel(_ event: NSEvent) -> Bool {
        guard let window, event.window === window else { return false }
        let localPoint = convert(event.locationInWindow, from: nil)
        guard bounds.contains(localPoint) else { return false }

        // Ignore deceleration momentum so one flick never skips multiple months.
        if !event.momentumPhase.isEmpty {
            return false
        }

        if event.phase == .began {
            resetGestureState()
        }

        if event.phase == .ended || event.phase == .cancelled {
            resetGestureState()
            return false
        }

        if didShiftInCurrentGesture {
            return true
        }

        let now = ProcessInfo.processInfo.systemUptime
        if now - lastShiftTimestamp < cooldownSeconds {
            return true
        }

        let threshold = event.hasPreciseScrollingDeltas ? trackpadThreshold : wheelThreshold
        accumulatedDeltaX += event.scrollingDeltaX
        accumulatedDeltaY += event.scrollingDeltaY

        let absX = abs(accumulatedDeltaX)
        let absY = abs(accumulatedDeltaY)
        let dominantDelta: CGFloat
        if absX > absY {
            guard absX >= threshold else { return true }
            dominantDelta = accumulatedDeltaX
        } else {
            guard absY >= threshold else { return true }
            dominantDelta = accumulatedDeltaY
        }

        // Scroll down / swipe left (negative delta) → next month (+1).
        // Scroll up / swipe right (positive delta) → previous month (-1).
        let direction = dominantDelta < 0 ? 1 : -1
        accumulatedDeltaX = 0
        accumulatedDeltaY = 0
        lastShiftTimestamp = now
        if !event.phase.isEmpty {
            didShiftInCurrentGesture = true
        }
        onShiftMonth?(direction)
        return true
    }
}
