import CalendarCore
import SwiftUI

/// Seamless two-row Top Chrome matching Notion Calendar (`Row 1`: toolbar icons + pfp + outlined pills; `Row 2`: bold Month Year + plain Week N).
public struct TaktTopBarView: View {
    private static let toolbarRowHeight: CGFloat = 38
    private static let titleRowHeight: CGFloat = 34

    @Bindable private var state: CalendarAppState
    private let actionDelegate: any CalendarUIActionDelegate
    private let onCreateEvent: () -> Void
    private let onOpenCommandMenu: (() -> Void)?

    public init(
        state: CalendarAppState,
        actionDelegate: any CalendarUIActionDelegate,
        onCreateEvent: @escaping () -> Void,
        onOpenCommandMenu: (() -> Void)? = nil
    ) {
        self.state = state
        self.actionDelegate = actionDelegate
        self.onCreateEvent = onCreateEvent
        self.onOpenCommandMenu = onOpenCommandMenu
    }

    private var theme: TaktTheme { state.resolvedTheme }

    public var body: some View {
        let inactiveOpacity: Double = controlActiveState == .inactive ? 0.62 : 1.0

        VStack(alignment: .leading, spacing: 0) {
            // Row 1: thin toolbar icons on left; pfp avatar, outlined pills, nav arrows, right sidebar on right.
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    TopBarIconButton(
                        systemImage: "sidebar.left",
                        symbolSize: 13.5,
                        helpText: "Toggle Sidebar ([ or ⌘⌥S)",
                        isActive: state.isSidebarVisible
                    ) {
                        withAnimation(paneAnimation) {
                            state.toggleSidebar()
                        }
                    }

                    TopBarSearchButton {
                        onOpenCommandMenu?()
                    }

                    TopBarIconButton(
                        systemImage: "square.and.pencil",
                        symbolSize: 13.5,
                        helpText: "New Event (C or ⌘N)",
                        isActive: false
                    ) {
                        onCreateEvent()
                    }
                }
                .padding(.leading, state.isSidebarVisible ? 12 : TaktMetrics.trafficLightCollapsedClearance)
                .opacity(inactiveOpacity)

                Spacer(minLength: 8)

                // Restrained sync status indicator (hidden when idle/healthy)
                statusChip
                    .opacity(inactiveOpacity)

                // Right cluster
                HStack(spacing: 6) {
                    profileAvatarButton

                    viewSwitcherMenu

                    TopBarTextButton(title: "Today", helpText: "Jump to Today (T)") {
                        state.jumpToToday()
                    }

                    HStack(spacing: 2) {
                        TopBarIconButton(
                            systemImage: "chevron.left",
                            symbolSize: 12,
                            helpText: "Previous Period (←)",
                            isActive: false
                        ) {
                            state.stepPeriod(by: -1)
                        }

                        TopBarIconButton(
                            systemImage: "chevron.right",
                            symbolSize: 12,
                            helpText: "Next Period (→)",
                            isActive: false
                        ) {
                            state.stepPeriod(by: 1)
                        }
                    }
                    .padding(.leading, 2)

                    TopBarIconButton(
                        systemImage: "sidebar.right",
                        symbolSize: 13.5,
                        helpText: "Toggle Inspector (] or ⌘⌥I)",
                        isActive: state.isInspectorVisible
                    ) {
                        withAnimation(paneAnimation) {
                            state.toggleInspector()
                        }
                    }
                }
                .padding(.trailing, 12)
                .opacity(inactiveOpacity)
            }
            .frame(height: Self.toolbarRowHeight)

            // Row 2: bold Month Year + plain unboxed "Week N" text (seamless into day header row).
            HStack(spacing: 0) {
                dateHeader
                    .padding(.leading, 14)
                    .opacity(inactiveOpacity)
                Spacer(minLength: 8)
            }
            .frame(height: Self.titleRowHeight)
        }
        .frame(maxWidth: .infinity)
        .background(theme.bgCanvas.color)
    }

    private var primaryAccount: Account? {
        state.accounts.first(where: { $0.provider == .google }) ?? state.accounts.first
    }

    private var profileAvatarButton: some View {
        TopBarAvatarButton(
            url: primaryAccount?.avatarURL,
            displayName: primaryAccount?.displayName ?? primaryAccount?.emailOrHandle ?? "Settings",
            helpText: "Settings (⌘,)"
        ) {
            actionDelegate.openSettings(tab: .general)
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.displayScale) private var displayScale

    private var paneAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.88)
    }

    private var dateHeader: some View {
        let header = Self.headerLabels(for: state.selectedDate)
        let shortMonth = Self.shortMonthLabel(for: state.selectedDate)
        let weekNumber = Int(header.weekBadge.dropFirst()) ?? 1
        let weekTooltip = Self.isoWeekTooltip(for: state.selectedDate)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(header.month)
                        .font(.system(size: 20.5, weight: .bold))
                        .tracking(-0.45)
                        .foregroundStyle(theme.textPrimary.color)
                        .lineLimit(1)

                    Text(header.year)
                        .font(.system(size: 20.5, weight: .bold).monospacedDigit())
                        .tracking(-0.45)
                        .foregroundStyle(theme.textPrimary.color)
                        .lineLimit(1)
                }

                if state.preferences.showWeekNumbers {
                    Text("Week \(weekNumber)")
                        .font(.system(size: 11.5, weight: .regular).monospacedDigit())
                        .foregroundStyle(theme.textMuted.color)
                        .lineLimit(1)
                        .help(weekTooltip)
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(shortMonth)
                    .font(TaktTypography.topBarMonthFont)
                    .tracking(-0.5)
                    .foregroundStyle(theme.textPrimary.color)
                    .lineLimit(1)

                Text(header.year)
                    .font(TaktTypography.topBarMonthFont)
                    .tracking(-0.5)
                    .foregroundStyle(theme.textPrimary.color.opacity(0.86))
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)

            Text(shortMonth)
                .font(TaktTypography.topBarMonthFont)
                .tracking(-0.5)
                .foregroundStyle(theme.textPrimary.color)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .layoutPriority(-1)
    }

    @ViewBuilder
    private var statusChip: some View {
        let hasReauth = state.accountSyncSummaries.values.contains(where: \.needsReauth)
            || state.syncStatus == .needsReauth

        if !state.isOnline || state.syncStatus == .offline {
            StatusBadgeChip(
                dotColor: theme.textMuted.color,
                label: state.pendingMutationCount > 0
                    ? "Offline · \(state.pendingMutationCount)"
                    : "Offline",
                tint: theme.textMuted.color
            ) {
                actionDelegate.syncAllNow()
            }
        } else if hasReauth {
            StatusBadgeChip(
                dotColor: theme.rsvpTentative.color,
                label: "Reconnect",
                tint: theme.rsvpTentative.color,
                helpText: "Reconnect needed"
            ) {
                if let accountID = state.accountSyncSummaries.values.first(where: \.needsReauth)?.accountID {
                    actionDelegate.reconnectAccount(accountID: accountID)
                } else {
                    actionDelegate.openSettings(tab: .accounts)
                }
            }
        } else if case let .error(message) = state.syncStatus {
            StatusBadgeChip(
                dotColor: theme.nowLine.color,
                label: "Sync error",
                tint: theme.nowLine.color,
                helpText: message
            ) {
                actionDelegate.syncAllNow()
            }
        } else if case .syncing = state.syncStatus {
            SyncPulseDot(color: theme.accent.color, reduceMotion: reduceMotion)
                .padding(.horizontal, 6)
                .help("Syncing calendars...")
        }
    }

    private var viewSwitcherMenu: some View {
        Menu {
            viewModeMenuItem(title: "Day", mode: .day)
            viewModeMenuItem(title: "Week", mode: .week)
            viewModeMenuItem(title: "Month", mode: .month)
            viewModeMenuItem(title: "Agenda", mode: .agenda)

            Divider()

            Menu("Number of days") {
                ForEach(2...9, id: \.self) { count in
                    let mode = CalendarViewMode.customDays(count)
                    Button {
                        state.selectViewMode(mode)
                    } label: {
                        if state.viewMode == mode {
                            Label("\(count) days", systemImage: "checkmark")
                        } else {
                            Text("\(count) days")
                        }
                    }
                }

                Divider()

                ForEach([10, 14, 21, 30, 31], id: \.self) { count in
                    let mode = CalendarViewMode.customDays(count)
                    Button {
                        state.selectViewMode(mode)
                    } label: {
                        if state.viewMode == mode {
                            Label("\(count) days", systemImage: "checkmark")
                        } else {
                            Text("\(count) days")
                        }
                    }
                }

                Divider()

                Menu("More days (10–31)") {
                    ForEach(10...31, id: \.self) { count in
                        let mode = CalendarViewMode.customDays(count)
                        Button {
                            state.selectViewMode(mode)
                        } label: {
                            if state.viewMode == mode {
                                Label("\(count) days", systemImage: "checkmark")
                            } else {
                                Text("\(count) days")
                            }
                        }
                    }
                }
            }
        } label: {
            let labelText: String = {
                if case let .customDays(count) = state.viewMode {
                    return "\(min(max(count, 2), 31)) days"
                }
                return state.viewMode.dropdownTitle
            }()
            HStack(spacing: 6) {
                Text(labelText)
                    .font(TaktTypography.topBarControlFont.monospacedDigit())
                    .foregroundStyle(theme.textPrimary.color)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .regular))
                    .foregroundStyle(theme.textSecondary.color)
            }
            .padding(.horizontal, 10)
            .frame(height: TaktMetrics.controlHeight)
            .background(theme.isDark ? theme.bgElevated.color : theme.bgCanvas.color)
            .overlay(
                RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous)
                    .strokeBorder(
                        theme.borderStrong.color.opacity(theme.isDark ? 0.55 : 0.85),
                        lineWidth: 0.75
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Switch Calendar View (D, W, 2–31, M, A)")
    }

    @ViewBuilder
    private func viewModeMenuItem(title: String, mode: CalendarViewMode) -> some View {
        Button {
            state.selectViewMode(mode)
        } label: {
            if state.viewMode == mode {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private nonisolated static func shortMonthLabel(
        for date: Date,
        calendar baseCalendar: Calendar = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.calendar = baseCalendar
        if let locale = baseCalendar.locale, !locale.identifier.isEmpty {
            formatter.locale = locale
        }
        formatter.timeZone = baseCalendar.timeZone
        formatter.dateFormat = "MMM"
        return formatter.string(from: date)
    }

    /// Formats the Month, Year, and ISO week pill (`W53`) for a given date.
    public nonisolated static func headerLabels(
        for date: Date,
        calendar baseCalendar: Calendar = .current
    ) -> (month: String, year: String, weekBadge: String) {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = baseCalendar.timeZone
        let monthFormatter = DateFormatter()
        monthFormatter.calendar = baseCalendar
        if let locale = baseCalendar.locale, !locale.identifier.isEmpty {
            monthFormatter.locale = locale
        }
        monthFormatter.timeZone = baseCalendar.timeZone
        monthFormatter.dateFormat = "MMMM"

        let year = baseCalendar.component(.year, from: date)
        let week = iso.component(.weekOfYear, from: date)
        return (
            month: monthFormatter.string(from: date),
            year: String(year),
            weekBadge: String(format: "W%02d", week)
        )
    }

    private nonisolated static func isoWeekTooltip(
        for date: Date,
        calendar baseCalendar: Calendar = .current
    ) -> String {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = baseCalendar.timeZone
        let week = iso.component(.weekOfYear, from: date)
        let isoYear = iso.component(.yearForWeekOfYear, from: date)
        let calendarYear = baseCalendar.component(.year, from: date)
        if isoYear != calendarYear {
            return "ISO Week \(week) of \(isoYear) — ISO weeks start Monday (e.g. Jan 1, 2027 is in ISO Week 53 of 2026)."
        }
        return "ISO Week \(week) of \(isoYear) — ISO weeks start Monday; Week 1 holds the year's first Thursday (e.g. Jan 1, 2027 is in ISO Week 53 of 2026)."
    }
}

private struct TopBarPressScaleStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct TopBarIconButton: View {
    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let systemImage: String
    var symbolSize: CGFloat = 13
    let helpText: String
    let isActive: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: symbolSize, weight: .light))
                .foregroundStyle(isActive ? theme.textPrimary.color : theme.textSecondary.color.opacity(0.85))
                .frame(width: 26, height: 26)
                .background(backgroundColor)
                .clipShape(RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous))
        }
        .buttonStyle(TopBarPressScaleStyle(reduceMotion: reduceMotion))
        .help(helpText)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
    }

    private var backgroundColor: Color {
        if isActive {
            return theme.bgSegmentActive.color
        }
        return isHovered ? theme.bgHover.color : .clear
    }
}

private struct TopBarSearchButton: View {
    let action: () -> Void

    var body: some View {
        TopBarIconButton(
            systemImage: "magnifyingglass",
            helpText: "Search events (⌘K)",
            isActive: false,
            action: action
        )
    }
}

private struct TopBarTextButton: View {
    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let helpText: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(TaktTypography.topBarControlFont)
                .foregroundStyle(theme.textPrimary.color)
                .padding(.horizontal, 11)
                .frame(height: TaktMetrics.controlHeight)
                .background(
                    isHovered
                        ? theme.bgHover.color
                        : (theme.isDark ? theme.bgElevated.color : theme.bgCanvas.color)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous)
                        .strokeBorder(
                            theme.borderStrong.color.opacity(theme.isDark ? 0.55 : 0.85),
                            lineWidth: 0.75
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous))
        }
        .buttonStyle(TopBarPressScaleStyle(reduceMotion: reduceMotion))
        .help(helpText)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
    }
}

private struct TopBarAvatarButton: View {
    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let url: URL?
    let displayName: String
    let helpText: String
    let action: () -> Void
    @State private var isHovered = false

    private var initial: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.first.map { String($0).uppercased() } ?? "S"
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let url {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        default:
                            fallbackAvatar
                        }
                    }
                } else {
                    fallbackAvatar
                }
            }
            .frame(width: 24, height: 24)
            .clipShape(Circle())
            .overlay(
                Circle()
                    .strokeBorder(
                        isHovered ? theme.borderStrong.color : theme.borderSubtle.color.opacity(0.6),
                        lineWidth: isHovered ? 1.5 : 0.5
                    )
            )
            .padding(2)
        }
        .buttonStyle(TopBarPressScaleStyle(reduceMotion: reduceMotion))
        .help(helpText)
        .accessibilityLabel("Open Settings")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
    }

    private var fallbackAvatar: some View {
        ZStack {
            Circle()
                .fill(theme.accent.withOpacity(0.18).color)
            Text(initial)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.accent.color)
        }
    }
}

private struct SyncPulseDot: View {
    let color: Color
    let reduceMotion: Bool
    @State private var isPulsing = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
            .opacity(isPulsing ? 0.35 : 0.95)
            .scaleEffect(isPulsing ? 0.85 : 1.0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    isPulsing = true
                }
            }
    }
}

private struct StatusBadgeChip: View {
    @Environment(\.taktTheme) private var theme
    let dotColor: Color
    let label: String
    let tint: Color
    var helpText: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(theme.bgElevated.color.opacity(0.9))
            .overlay(
                RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous)
                    .strokeBorder(theme.borderSubtle.color.opacity(0.55), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(helpText ?? label)
    }
}
