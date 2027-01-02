import AppKit
import CalendarCore
import SwiftUI

private struct TodayHeaderFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = nextValue() ?? value
    }
}

private enum JumpDirection {
    case up
    case down
}

private struct PreparedAgendaSection: Identifiable {
    let section: AgendaDaySection
    let allDayRows: [AgendaEventRow]
    let timedRows: [AgendaEventRow]
    let earlierRows: [AgendaEventRow]
    let upcomingRows: [AgendaEventRow]
    let gapsByPrev: [String: AgendaFreeGap]

    var id: String { section.id }
}

/// Clean chronological Agenda / List view (`VISUAL_SPEC.md` §7.3) with sticky editorial day headers,
/// `Today` / `Tomorrow` / formatted dates, colored vertical bar, time or grouped `All-day` pills,
/// live red `"Now · HH:mm"` divider, collapsible earlier-today toggle, filter chips, free-time gap pills,
/// hover `Join` & header actions, `Day N of M` multi-day badges, and richer empty state.
public struct TaktAgendaView: View {
    public let state: CalendarAppState
    public let actionDelegate: (any CalendarUIActionDelegate)?
    public let primaryTimeZone: TimeZone
    public let attendeesByEventID: [UUID: [EventAttendee]]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredRowID: String?
    @State private var hoveredSectionID: String?
    @State private var copiedSectionID: String?
    @State private var isScrolledAwayFromToday = false
    @State private var todayJumpDirection: JumpDirection = .down
    @State private var selectedOccurrenceID: String?
    @State private var activeFilter: AgendaFilterChip = .all
    @State private var showEarlierToday = false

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
        let today = Date()
        let gridItems = state.visibleOccurrences
            .map { TaktGridEventItem.from(occurrence: $0, state: state, attendeesByEventID: attendeesByEventID) }
            .filter { activeFilter.matches($0) }
        let includeDeclined = activeFilter == .declined ? true : state.preferences.showDeclinedEvents
        let sections = TaktAgendaLayoutEngine.buildSections(
            events: gridItems,
            in: state.visibleDateRange,
            today: today,
            showDeclinedEvents: includeDeclined,
            calendar: calendar
        )
        let preparedSections = sections.map { section -> PreparedAgendaSection in
            let allDayRows = section.rows.filter(\.event.isAllDay)
            let timedRows = section.rows.filter { !$0.event.isAllDay }
            let earlierRows = section.isToday ? timedRows.filter(\.isPast) : []
            let upcomingRows = section.isToday ? timedRows.filter { !$0.isPast } : timedRows
            let gapsByPrev = TaktAgendaLayoutEngine.freeGapsByPrecedingRowID(in: timedRows)
            return PreparedAgendaSection(
                section: section,
                allDayRows: allDayRows,
                timedRows: timedRows,
                earlierRows: earlierRows,
                upcomingRows: upcomingRows,
                gapsByPrev: gapsByPrev
            )
        }
        let selectedEventHasMatchingOccurrence: Bool = {
            guard let selectedOccurrenceID, let selectedEventID = state.selectedEventID else { return false }
            return state.visibleOccurrences.contains {
                $0.id == selectedOccurrenceID && $0.masterEvent.id == selectedEventID
            }
        }()
        let hasTodaySection = sections.contains(where: \.isToday)
        let allEmpty = sections.allSatisfy { $0.rows.isEmpty }
        let showJumpPill = isScrolledAwayFromToday || !hasTodaySection

        VStack(spacing: 0) {
            filterChipBar

            GeometryReader { viewportProxy in
                let viewportHeight = viewportProxy.size.height

                ScrollViewReader { proxy in
                    ZStack(alignment: .top) {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                                Color.clear
                                    .frame(height: 1)
                                    .id("agenda-top")

                                if sections.isEmpty || (allEmpty && !hasTodaySection) {
                                    overallEmptyState
                                        .frame(maxWidth: .infinity)
                                        .padding(.top, 56)
                                } else {
                                    ForEach(preparedSections) { prepared in
                                        let section = prepared.section
                                        Section {
                                            sectionBody(
                                                prepared,
                                                now: today,
                                                hasMatchingOccurrence: selectedEventHasMatchingOccurrence
                                            )
                                        } header: {
                                            sectionHeader(section)
                                                .background {
                                                    if section.isToday {
                                                        GeometryReader { geo in
                                                            Color.clear.preference(
                                                                key: TodayHeaderFramePreferenceKey.self,
                                                                value: geo.frame(in: .named("agenda-scroll"))
                                                            )
                                                        }
                                                    }
                                                }
                                        }
                                        .id(section.isToday ? "agenda-today" : section.dayKey)
                                    }
                                }
                            }
                            .frame(maxWidth: TaktMetrics.agendaMaxWidth, alignment: .leading)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 16)
                            .frame(maxWidth: .infinity)
                        }
                        .coordinateSpace(name: "agenda-scroll")
                        .onPreferenceChange(TodayHeaderFramePreferenceKey.self) { todayFrame in
                            let offScreen: Bool
                            let direction: JumpDirection
                            if let todayFrame {
                                if todayFrame.maxY <= 4 {
                                    offScreen = true
                                    direction = .up
                                } else if todayFrame.minY >= viewportHeight {
                                    offScreen = true
                                    direction = .down
                                } else {
                                    offScreen = false
                                    direction = todayJumpDirection
                                }
                            } else {
                                offScreen = !hasTodaySection
                                direction = state.selectedDate > today ? .up : .down
                            }
                            if isScrolledAwayFromToday != offScreen || todayJumpDirection != direction {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                                    isScrolledAwayFromToday = offScreen
                                    todayJumpDirection = direction
                                }
                            }
                        }

                        if showJumpPill {
                            HStack {
                                Spacer()
                                jumpToTodayPill(today: today, proxy: proxy)
                            }
                            .padding(.horizontal, 24)
                            .padding(.top, 10)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .move(edge: .top).combined(with: .opacity)
                            )
                        }
                    }
                    .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: showJumpPill)
                    .onChange(of: state.selectedDate) { _, newValue in
                        let away = !calendar.isDate(newValue, inSameDayAs: today)
                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                            isScrolledAwayFromToday = away
                            todayJumpDirection = newValue > today ? .up : .down
                        }
                    }
                }
            }
        }
        .background(theme.bgCanvas.color)
    }

    // MARK: - Filter Bar & Jump Pill

    private var filterChipBar: some View {
        HStack(spacing: 6) {
            ForEach(AgendaFilterChip.allCases) { chip in
                let isSelected = activeFilter == chip
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        activeFilter = chip
                    }
                } label: {
                    Text(chip.rawValue)
                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? theme.accentPrimary.color : theme.textSecondary.color)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? theme.accentPrimary.withOpacity(0.14).color : theme.bgElevated.withOpacity(0.75).color)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    isSelected ? theme.accentPrimary.withOpacity(0.35).color : theme.borderSubtle.withOpacity(0.55).color,
                                    lineWidth: TaktMetrics.hairlineWidth()
                                )
                        )
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: TaktMetrics.agendaMaxWidth, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(theme.bgCanvas.color)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.borderSubtle.withOpacity(0.55).color)
                .frame(height: TaktMetrics.hairlineWidth())
        }
    }

    private func jumpToTodayPill(today: Date, proxy: ScrollViewProxy) -> some View {
        Button {
            state.jumpToToday(now: today, calendar: calendar)
            withAnimation(
                reduceMotion ? nil : .easeOut(duration: TaktMetrics.paneAnimationDuration)
            ) {
                proxy.scrollTo("agenda-today", anchor: .top)
            }
            isScrolledAwayFromToday = false
        } label: {
            HStack(spacing: 4) {
                Image(systemName: todayJumpDirection == .up ? "arrow.up" : "arrow.down")
                    .font(.system(size: 10, weight: .semibold))
                Text("Jump to Today")
                    .font(TaktTypography.topBarControlFont)
            }
            .foregroundStyle(theme.textPrimary.color)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(theme.borderSubtle.withOpacity(0.55).color, lineWidth: TaktMetrics.hairlineWidth())
            )
            .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Section Header & Body

    private func sectionHeader(_ section: AgendaDaySection) -> some View {
        let dayNum = TaktGridFormatting.formattedDate(section.date, format: "d", timeZone: primaryTimeZone)
        let weekday = TaktGridFormatting.formattedDate(section.date, format: "EEEE", timeZone: primaryTimeZone)
        let monthYear = TaktGridFormatting.formattedDate(section.date, format: "MMMM yyyy", timeZone: primaryTimeZone)
        let isHovered = hoveredSectionID == section.dayKey
        let isCopied = copiedSectionID == section.dayKey

        return HStack(spacing: 10) {
            Text(dayNum)
                .font(.system(size: 22, weight: .bold).monospacedDigit())
                .foregroundStyle(section.isToday ? theme.accentPrimary.color : theme.textPrimary.color)
                .frame(minWidth: 28, alignment: .leading)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    if let primary = section.primaryLabel {
                        Text(primary.uppercased())
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.4)
                            .foregroundStyle(section.isToday ? theme.accentPrimary.color : theme.textSecondary.color)
                        Text("·")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.textMuted.color)
                    }
                    Text(weekday)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.textPrimary.color)
                }
                Text(monthYear)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(theme.textMuted.color)
            }

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                Button {
                    let md = TaktAgendaLayoutEngine.markdownSummary(
                        for: section,
                        use24HourTime: state.effectiveUses24HourTime,
                        timeZone: primaryTimeZone
                    )
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(md, forType: .string)
                    copiedSectionID = section.dayKey
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        if copiedSectionID == section.dayKey {
                            copiedSectionID = nil
                        }
                    }
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isCopied ? theme.accentPrimary.color : theme.textMuted.color)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(theme.bgHover.withOpacity(isHovered || isCopied ? 0.8 : 0).color)
                        )
                }
                .buttonStyle(.plain)
                .help("Copy day agenda as Markdown")

                Button {
                    createNewDraft(for: section.date)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.textMuted.color)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(theme.bgHover.withOpacity(isHovered ? 0.8 : 0).color)
                        )
                }
                .buttonStyle(.plain)
                .help("New event on this day")
            }
            .opacity(isHovered || isCopied ? 1 : 0)
            .allowsHitTesting(isHovered || isCopied)
        }
        .padding(.vertical, 6)
        .frame(minHeight: TaktMetrics.agendaHeaderHeight + 6)
        .background(theme.bgCanvas.color.opacity(0.96))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.borderSubtle.withOpacity(0.55).color)
                .frame(height: TaktMetrics.hairlineWidth())
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                hoveredSectionID = hovering ? section.dayKey : (hoveredSectionID == section.dayKey ? nil : hoveredSectionID)
            }
        }
    }

    @ViewBuilder
    private func sectionBody(
        _ prepared: PreparedAgendaSection,
        now: Date,
        hasMatchingOccurrence: Bool
    ) -> some View {
        let section = prepared.section
        if section.rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if section.isToday {
                    nowDivider(now: now)
                }
                emptyTodayRow
            }
            .padding(.vertical, 6)
        } else {
            let allDayRows = prepared.allDayRows
            let timedRows = prepared.timedRows
            let gapsByPrev = prepared.gapsByPrev

            VStack(alignment: .leading, spacing: 4) {
                if !allDayRows.isEmpty {
                    allDayBannerStrip(allDayRows, hasMatchingOccurrence: hasMatchingOccurrence)
                }

                if section.isToday {
                    let earlierRows = prepared.earlierRows
                    let upcomingRows = prepared.upcomingRows

                    if !earlierRows.isEmpty {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                showEarlierToday.toggle()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: showEarlierToday ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("\(earlierRows.count) earlier today")
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                            }
                            .foregroundStyle(theme.textMuted.color)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if showEarlierToday {
                            ForEach(earlierRows) { row in
                                agendaRow(row, now: now, hasMatchingOccurrence: hasMatchingOccurrence)
                                if let gap = gapsByPrev[row.id] {
                                    freeGapPill(gap)
                                }
                            }
                        }
                    }

                    nowDivider(now: now)

                    ForEach(upcomingRows) { row in
                        agendaRow(row, now: now, hasMatchingOccurrence: hasMatchingOccurrence)
                        if let gap = gapsByPrev[row.id] {
                            freeGapPill(gap)
                        }
                    }
                } else {
                    ForEach(timedRows) { row in
                        agendaRow(row, now: now, hasMatchingOccurrence: hasMatchingOccurrence)
                        if let gap = gapsByPrev[row.id] {
                            freeGapPill(gap)
                        }
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func allDayBannerStrip(_ rows: [AgendaEventRow], hasMatchingOccurrence: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(rows) { row in
                    let item = row.event
                    let tokens = theme.eventCardTokens(forBaseColor: item.color)
                    let isSelected = isEventSelected(item, hasMatchingOccurrence: hasMatchingOccurrence)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(item.isDeclined ? theme.borderSubtle.color : item.color.color)
                            .frame(width: 6, height: 6)
                        Text(item.title)
                            .font(.system(size: 11, weight: .medium))
                            .strikethrough(item.isDeclined)
                            .foregroundStyle(item.isOutOfOffice ? theme.textSecondary.color : tokens.textTitle.color)
                            .lineLimit(1)
                        if let badge = row.multiDayBadge {
                            Text(badge)
                                .font(.system(size: 11, weight: .regular).monospacedDigit())
                                .foregroundStyle(theme.textMuted.color)
                        }
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isSelected ? tokens.fillSelected.color : tokens.fillDefault.color)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(
                                isSelected ? tokens.borderSelected.color : tokens.borderDefault.color,
                                lineWidth: TaktMetrics.hairlineWidth()
                            )
                    )
                    .opacity(item.isDeclined ? TaktMetrics.declinedEventOpacity : 1.0)
                    .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .onTapGesture {
                        selectedOccurrenceID = item.id
                        state.presentEvent(id: item.masterEventID)
                    }
                    .contextMenu {
                        eventContextMenu(for: item)
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 2)
        }
    }

    private func nowDivider(now: Date) -> some View {
        let rawTime = TaktGridFormatting.formattedDate(
            now,
            format: state.effectiveUses24HourTime ? "HH:mm" : "h:mm a",
            timeZone: primaryTimeZone
        )
        let timeStr = state.effectiveUses24HourTime ? rawTime : rawTime.uppercased()
        let red = theme.todayPill.color

        return HStack(spacing: 6) {
            Text("Now · \(timeStr)")
                .font(.system(size: 10, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule(style: .continuous).fill(red))

            Circle()
                .fill(red)
                .frame(width: 5, height: 5)

            Rectangle()
                .fill(red.opacity(0.85))
                .frame(height: 1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
    }

    private func freeGapPill(_ gap: AgendaFreeGap) -> some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(theme.borderSubtle.withOpacity(0.55).color)
                .frame(width: 104, height: 0.5)

            Button {
                createNewDraft(startDate: gap.start, endDate: gap.end)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 9, weight: .semibold))
                    Text(gap.formattedLabel)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                }
                .foregroundStyle(theme.textMuted.color)
                .padding(.horizontal, 8)
                .frame(height: 19)
                .background(
                    Capsule(style: .continuous)
                        .fill(theme.bgElevated.withOpacity(0.6).color)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(theme.borderSubtle.withOpacity(0.55).color, lineWidth: TaktMetrics.hairlineWidth())
                )
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 1)
    }

    // MARK: - Event Row

    private func isEventSelected(_ item: TaktGridEventItem, hasMatchingOccurrence: Bool) -> Bool {
        guard state.selectedEventID == item.masterEventID else { return false }
        if hasMatchingOccurrence, let selectedOccurrenceID, selectedOccurrenceID != item.id {
            return false
        }
        return true
    }

    private func agendaRow(_ row: AgendaEventRow, now: Date, hasMatchingOccurrence: Bool) -> some View {
        let item = row.event
        let tokens = theme.eventCardTokens(forBaseColor: item.color)
        let isSelected = isEventSelected(item, hasMatchingOccurrence: hasMatchingOccurrence)
        let isHovered = hoveredRowID == row.id
        let isLiveOrSoon = item.status != .cancelled
            && item.startDate <= now.addingTimeInterval(15 * 60)
            && item.endDate > now
        let showJoinCTA = item.meetingURL != nil && item.status != .cancelled && (isHovered || isLiveOrSoon)
        let opacity: Double = item.isDeclined
            ? TaktMetrics.declinedEventOpacity
            : (row.isPast ? TaktMetrics.pastEventOpacity : 1.0)

        let timeText: String
        if item.isAllDay {
            timeText = "All-day"
        } else {
            let rawRange = TaktGridFormatting.timeRange(
                start: item.startDate,
                end: item.endDate,
                use24HourTime: state.effectiveUses24HourTime,
                timeZone: primaryTimeZone
            )
            timeText = state.effectiveUses24HourTime ? rawRange : rawRange.uppercased()
        }

        let barColor: Color = item.isOutOfOffice
            ? tokens.outOfOfficeBar.color
            : item.color.color

        return HStack(spacing: 0) {
            // Fixed 104 pt time column.
            Text(timeText)
                .font(.system(size: 11, weight: .regular).monospacedDigit())
                .foregroundStyle(theme.textSecondary.color)
                .frame(width: 104, alignment: .leading)
                .lineLimit(1)

            // 3 × 26 pt vertical pill color bar.
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(item.isDeclined ? theme.borderSubtle.color : barColor)
                .frame(width: 3, height: 26)
                .padding(.trailing, 10)

            // Details stack.
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if item.isFocusTime {
                        Image(systemName: "headphones")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.textMuted.color)
                            .accessibilityHidden(true)
                    } else if item.isOutOfOffice {
                        Image(systemName: "nosign")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.textMuted.color)
                            .accessibilityHidden(true)
                    }

                    Text(item.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .strikethrough(item.isDeclined)
                        .foregroundStyle(item.isOutOfOffice ? theme.textSecondary.color : theme.textPrimary.color)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let multiDayBadge = row.multiDayBadge {
                        Text(multiDayBadge)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(theme.textMuted.color)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(theme.bgElevated.color)
                            )
                    }

                    if item.isPrivate {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(theme.textMuted.color)
                            .accessibilityHidden(true)
                    }

                    Spacer(minLength: 0)
                }

                if hasSubtitle(item) {
                    HStack(spacing: 8) {
                        if let meetingURL = item.meetingURL {
                            Button {
                                actionDelegate?.openMeetingURL(meetingURL)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "video.fill")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .accessibilityHidden(true)
                                    Text(videoProviderLabel(for: meetingURL))
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(theme.accentPrimary.color)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(theme.accentPrimary.withOpacity(0.12).color)
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        if let location = item.location, !location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Label(location, systemImage: "mappin")
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(theme.textMuted.color)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }

                        if !item.calendarTitle.isEmpty {
                            Text(item.calendarTitle)
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(theme.textMuted.withOpacity(0.8).color)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)
                    }
                }
            }

            if showJoinCTA, let meetingURL = item.meetingURL {
                Button {
                    actionDelegate?.openMeetingURL(meetingURL)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "video.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Join")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(isLiveOrSoon ? .white : theme.accentPrimary.color)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isLiveOrSoon ? theme.accentPrimary.color : theme.accentPrimary.withOpacity(0.14).color)
                    )
                }
                .buttonStyle(.plain)
                .padding(.leading, 8)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minHeight: TaktMetrics.agendaRowMinHeight)
        .background {
            RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous)
                .fill(
                    isSelected
                        ? tokens.fillSelected.color
                        : (isHovered ? theme.bgHover.color : Color.clear)
                )
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous)
                    .strokeBorder(tokens.borderSelected.color, lineWidth: TaktMetrics.hairlineWidth())
            }
        }
        .opacity(opacity)
        .contentShape(RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous))
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                hoveredRowID = hovering ? row.id : (hoveredRowID == row.id ? nil : hoveredRowID)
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

    // MARK: - Empty States

    private var emptyTodayRow: some View {
        Text("No events")
            .font(TaktTypography.inspectorFieldFont)
            .foregroundStyle(theme.textMuted.color)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .padding(.horizontal, 8)
    }

    private var overallEmptyState: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(theme.accentPrimary.withOpacity(0.10).color)
                    .frame(width: 48, height: 48)
                Image(systemName: activeFilter == .all ? "calendar" : "line.3.horizontal.decrease.circle")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(theme.accentPrimary.color)
                    .accessibilityHidden(true)
            }

            Text(activeFilter == .all ? "No upcoming events" : "No matching events")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.textPrimary.color)

            Text(
                activeFilter == .all
                    ? "Your schedule is clear. Create an event to get started."
                    : "Try switching filters or creating a new event."
            )
            .font(.system(size: 11, weight: .regular))
            .foregroundStyle(theme.textMuted.color)
            .multilineTextAlignment(.center)

            Button {
                if activeFilter != .all {
                    activeFilter = .all
                } else {
                    createNewDraft(for: state.selectedDate)
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: activeFilter == .all ? "plus" : "xmark")
                        .font(.system(size: 11, weight: .semibold))
                    Text(activeFilter == .all ? "New Event" : "Clear Filter")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous)
                        .fill(theme.accentPrimary.color)
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(maxWidth: 320)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.bgElevated.withOpacity(0.65).color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.borderSubtle.withOpacity(0.55).color, lineWidth: TaktMetrics.hairlineWidth())
        )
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

    private func createNewDraft(startDate: Date, endDate: Date) {
        guard let targetCalendar = CalendarAppState.preferredNewEventCalendar(
            calendars: state.calendars,
            accounts: state.accounts,
            visibleCalendarIDs: state.visibleCalendarIDs
        ) else {
            return
        }
        state.selectedDate = startDate
        state.activeDraft = EventDraft(
            calendarID: targetCalendar.id,
            title: "",
            startDate: startDate,
            endDate: max(startDate.addingTimeInterval(15 * 60), endDate),
            timeZoneID: calendar.timeZone.identifier,
            isAllDay: false,
            reminderMinutes: state.preferences.defaultReminderMinutes
        )
        state.editorPresentation = state.isInspectorVisible ? .inspector(eventID: nil) : .popover(eventID: nil)
    }

    // MARK: - Helpers

    private func hasSubtitle(_ item: TaktGridEventItem) -> Bool {
        if item.meetingURL != nil { return true }
        if let loc = item.location, !loc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return !item.calendarTitle.isEmpty
    }

    private func videoProviderLabel(for url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        if host.contains("zoom") { return "Zoom" }
        if host.contains("meet.google") { return "Google Meet" }
        if host.contains("teams") { return "Teams" }
        if host.contains("webex") { return "Webex" }
        return "Join"
    }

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
