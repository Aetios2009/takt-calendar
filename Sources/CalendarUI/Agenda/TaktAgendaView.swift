import AppKit
import CalendarCore
import SwiftUI

private struct TodayHeaderFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = nextValue() ?? value
    }
}

/// Clean chronological Agenda / List view (`VISUAL_SPEC.md` §7.3) with sticky day headers,
/// `Today` / `Tomorrow` / formatted dates, colored vertical bar, time or `All-day` badge,
/// `Day N of M` multi-day badges, location/video pill, declined treatment, and empty state.
public struct TaktAgendaView: View {
    public let state: CalendarAppState
    public let actionDelegate: (any CalendarUIActionDelegate)?
    public let primaryTimeZone: TimeZone
    public let attendeesByEventID: [UUID: [EventAttendee]]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredRowID: String?
    @State private var isScrolledAwayFromToday = false
    @State private var selectedOccurrenceID: String?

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
        let gridItems = state.visibleOccurrences.map {
            TaktGridEventItem.from(occurrence: $0, state: state, attendeesByEventID: attendeesByEventID)
        }
        let sections = TaktAgendaLayoutEngine.buildSections(
            events: gridItems,
            in: state.visibleDateRange,
            today: today,
            showDeclinedEvents: state.preferences.showDeclinedEvents,
            calendar: calendar
        )
        let hasTodaySection = sections.contains(where: \.isToday)
        let allEmpty = sections.allSatisfy { $0.rows.isEmpty }

        GeometryReader { viewportProxy in
            let viewportHeight = viewportProxy.size.height

            ScrollViewReader { proxy in
                ZStack(alignment: .top) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                            // Top anchor for Jump to Today tracking.
                            Color.clear
                                .frame(height: 1)
                                .id("agenda-top")

                            if sections.isEmpty || (allEmpty && !hasTodaySection) {
                                overallEmptyState
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 64)
                            } else {
                                ForEach(sections) { section in
                                    Section {
                                        if section.rows.isEmpty {
                                            emptyTodayRow
                                        } else {
                                            VStack(spacing: 2) {
                                                ForEach(section.rows) { row in
                                                    agendaRow(row)
                                                }
                                            }
                                            .padding(.vertical, 6)
                                        }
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
                        if let todayFrame {
                            offScreen = todayFrame.maxY <= 4 || todayFrame.minY >= viewportHeight
                        } else {
                            offScreen = !hasTodaySection
                        }
                        if isScrolledAwayFromToday != offScreen {
                            isScrolledAwayFromToday = offScreen
                        }
                    }

                    // Minimal top strip with right-aligned Jump to Today pill when away from Today.
                    if isScrolledAwayFromToday || !hasTodaySection {
                        HStack {
                            Spacer()
                            Button {
                                state.jumpToToday(now: today, calendar: calendar)
                                withAnimation(
                                    reduceMotion
                                        ? nil
                                        : .easeOut(duration: TaktMetrics.paneAnimationDuration)
                                ) {
                                    proxy.scrollTo("agenda-today", anchor: .top)
                                }
                                isScrolledAwayFromToday = false
                            } label: {
                                Text("Jump to Today")
                                    .font(TaktTypography.topBarControlFont)
                                    .foregroundStyle(theme.textPrimary.color)
                                    .padding(.horizontal, 10)
                                    .frame(height: 24)
                                    .background(
                                        RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous)
                                            .fill(theme.bgElevated.color)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous)
                                            .strokeBorder(theme.borderSubtle.color, lineWidth: TaktMetrics.hairlineWidth())
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                        .frame(height: 32)
                    }
                }
                .onChange(of: state.selectedDate) { _, newValue in
                    isScrolledAwayFromToday = !calendar.isDate(newValue, inSameDayAs: today)
                }
            }
        }
        .background(theme.bgCanvas.color)
    }

    // MARK: - Section Header

    private func sectionHeader(_ section: AgendaDaySection) -> some View {
        HStack(spacing: 6) {
            if let primary = section.primaryLabel {
                Text(primary)
                    .font(TaktTypography.agendaDayHeaderFont)
                    .foregroundStyle(section.isToday ? theme.accentPrimary.color : theme.textPrimary.color)

                Text(section.formattedDateLabel)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(theme.textMuted.color)
            } else {
                Text(section.formattedDateLabel)
                    .font(TaktTypography.agendaDayHeaderFont)
                    .foregroundStyle(theme.textPrimary.color)
            }

            Spacer(minLength: 0)
        }
        .frame(height: TaktMetrics.agendaHeaderHeight)
        .background(theme.bgCanvas.color)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.borderSubtle.color)
                .frame(height: TaktMetrics.hairlineWidth())
        }
    }

    // MARK: - Event Row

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

    private func agendaRow(_ row: AgendaEventRow) -> some View {
        let item = row.event
        let tokens = theme.eventCardTokens(forBaseColor: item.color)
        let isSelected = isEventSelected(item)
        let isHovered = hoveredRowID == row.id
        let opacity: Double = item.isDeclined
            ? TaktMetrics.declinedEventOpacity
            : (row.isPast ? TaktMetrics.pastEventOpacity : 1.0)

        let timeText: String
        if item.isAllDay {
            timeText = "All-day"
        } else {
            timeText = TaktGridFormatting.timeRange(
                start: item.startDate,
                end: item.endDate,
                use24HourTime: state.effectiveUses24HourTime,
                timeZone: primaryTimeZone
            )
        }

        let barColor: Color = item.isOutOfOffice
            ? tokens.outOfOfficeBar.color
            : item.color.color

        return HStack(spacing: 0) {
            // Fixed 104 pt time column.
            Text(timeText)
                .font(.system(size: 12, weight: .regular).monospacedDigit())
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
                        .font(.system(size: 13, weight: .semibold))
                        .strikethrough(item.isDeclined)
                        .foregroundStyle(item.isOutOfOffice ? theme.textSecondary.color : theme.textPrimary.color)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let multiDayBadge = row.multiDayBadge {
                        Text(multiDayBadge)
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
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
                                        .font(.system(size: 11.5, weight: .medium))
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
                                .font(.system(size: 11.5, weight: .regular))
                                .foregroundStyle(theme.textMuted.color)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }

                        if !item.calendarTitle.isEmpty {
                            Text(item.calendarTitle)
                                .font(.system(size: 11.5, weight: .regular))
                                .foregroundStyle(theme.textMuted.withOpacity(0.8).color)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)
                    }
                }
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
        VStack(spacing: 8) {
            Image(systemName: "calendar")
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(theme.textMuted.color)
                .accessibilityHidden(true)
            Text("No upcoming events")
                .font(TaktTypography.agendaDayHeaderFont)
                .foregroundStyle(theme.textSecondary.color)
            Text("Events in the selected calendars will appear here chronologically.")
                .font(TaktTypography.inspectorFieldFont)
                .foregroundStyle(theme.textMuted.color)
        }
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
