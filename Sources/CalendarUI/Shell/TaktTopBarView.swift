import CalendarCore
import SwiftUI

/// 48 pt Top Bar matching `VISUAL_SPEC.md` §6.
public struct TaktTopBarView: View {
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
        HStack(spacing: 8) {
            // Left cluster
            HStack(spacing: 4) {
                TopBarIconButton(
                    systemImage: "sidebar.left",
                    helpText: "Toggle Sidebar ([ or ⌘⌥S)",
                    isActive: state.isSidebarVisible
                ) {
                    withAnimation(paneAnimation) {
                        state.toggleSidebar()
                    }
                }

                TopBarIconButton(
                    systemImage: "magnifyingglass",
                    helpText: "Search & Commands (⌘K)",
                    isActive: false
                ) {
                    onOpenCommandMenu?()
                }

                TopBarIconButton(
                    systemImage: "square.and.pencil",
                    helpText: "New Event (C or ⌘N)",
                    isActive: false
                ) {
                    onCreateEvent()
                }

                dateHeader
                    .padding(.leading, 8)
            }
            .padding(.leading, state.isSidebarVisible ? 12 : TaktMetrics.trafficLightCollapsedClearance)

            Spacer(minLength: 8)

            // Subtle status chip only when offline / error / needsReauth / syncing
            statusChip

            // Right cluster
            HStack(spacing: 4) {
                viewSwitcherMenu

                TopBarTextButton(title: "Today", helpText: "Jump to Today (T)") {
                    state.jumpToToday()
                }

                HStack(spacing: 1) {
                    TopBarIconButton(
                        systemImage: "chevron.left",
                        symbolSize: 11,
                        helpText: "Previous Period (←)",
                        isActive: false
                    ) {
                        state.stepPeriod(by: -1)
                    }

                    TopBarIconButton(
                        systemImage: "chevron.right",
                        symbolSize: 11,
                        helpText: "Next Period (→)",
                        isActive: false
                    ) {
                        state.stepPeriod(by: 1)
                    }
                }

                TopBarIconButton(
                    systemImage: "sidebar.right",
                    helpText: "Toggle Inspector (] or ⌘⌥I)",
                    isActive: state.isInspectorVisible
                ) {
                    withAnimation(paneAnimation) {
                        state.toggleInspector()
                    }
                }
            }
            .padding(.trailing, 14)
        }
        .frame(height: TaktMetrics.topBarHeight)
        .frame(maxWidth: .infinity)
        .background(theme.bgCanvas.color)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.borderSubtle.color)
                .frame(height: TaktMetrics.hairlineWidth(scale: displayScale))
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    private var paneAnimation: Animation? {
        reduceMotion ? nil : .timingCurve(0.2, 0.0, 0.0, 1.0, duration: TaktMetrics.paneAnimationDuration)
    }

    private var dateHeader: some View {
        let header = Self.headerLabels(for: state.selectedDate)
        let shortMonth = Self.shortMonthLabel(for: state.selectedDate)
        let weekNumber = Int(header.weekBadge.dropFirst()) ?? 1
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(header.month)
                    .font(TaktTypography.topBarMonthFont)
                    .tracking(-0.4)
                    .foregroundStyle(theme.textPrimary.color)
                    .lineLimit(1)

                Text(header.year)
                    .font(TaktTypography.topBarMonthFont)
                    .tracking(-0.4)
                    .foregroundStyle(theme.textPrimary.color.opacity(0.92))
                    .lineLimit(1)

                Text("Week \(weekNumber)")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.textMuted.color)
                    .padding(.leading, 2)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(shortMonth)
                    .font(TaktTypography.topBarMonthFont)
                    .tracking(-0.4)
                    .foregroundStyle(theme.textPrimary.color)
                    .lineLimit(1)

                Text(header.year)
                    .font(TaktTypography.topBarMonthFont)
                    .tracking(-0.4)
                    .foregroundStyle(theme.textPrimary.color.opacity(0.92))
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)

            Text(shortMonth)
                .font(TaktTypography.topBarMonthFont)
                .tracking(-0.4)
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
                icon: "wifi.slash",
                label: state.pendingMutationCount > 0
                    ? "Offline · \(state.pendingMutationCount) queued"
                    : "Offline",
                tint: theme.textMuted.color
            ) {
                actionDelegate.syncAllNow()
            }
        } else if hasReauth {
            StatusBadgeChip(
                icon: "exclamationmark.triangle.fill",
                label: "Reconnect needed",
                tint: theme.rsvpTentative.color
            ) {
                if let accountID = state.accountSyncSummaries.values.first(where: \.needsReauth)?.accountID {
                    actionDelegate.reconnectAccount(accountID: accountID)
                } else {
                    actionDelegate.openSettings(tab: .accounts)
                }
            }
        } else if case let .error(message) = state.syncStatus {
            StatusBadgeChip(
                icon: "arrow.triangle.2.circlepath.circle",
                label: "Sync error",
                tint: theme.nowLine.color,
                helpText: message
            ) {
                actionDelegate.syncAllNow()
            }
        } else if case .syncing = state.syncStatus {
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.mini)
                Text("Syncing")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.textMuted.color)
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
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
            }
        } label: {
            HStack(spacing: 5) {
                Text(state.viewMode.dropdownTitle)
                    .font(TaktTypography.topBarControlFont)
                    .foregroundStyle(theme.textPrimary.color)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(theme.textMuted.color)
            }
            .padding(.horizontal, 10)
            .frame(height: TaktMetrics.controlHeight)
            .background(theme.bgElevated.color)
            .clipShape(RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Switch Calendar View (D, W, 2–9, M, A)")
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
}

private struct TopBarIconButton: View {
    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let systemImage: String
    var symbolSize: CGFloat = 12.5
    let helpText: String
    let isActive: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: symbolSize, weight: .medium))
                .foregroundStyle(isActive ? theme.textPrimary.color : theme.textSecondary.color)
                .frame(width: TaktMetrics.controlHeight, height: TaktMetrics.controlHeight)
                .background(backgroundColor)
                .clipShape(RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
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
                .background(isHovered ? theme.bgSegmentActive.color : theme.bgElevated.color)
                .clipShape(RoundedRectangle(cornerRadius: TaktMetrics.controlCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(helpText)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
    }
}

private struct StatusBadgeChip: View {
    @Environment(\.taktTheme) private var theme
    let icon: String
    let label: String
    let tint: Color
    var helpText: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(label)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(theme.bgElevated.color)
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(theme.borderSubtle.color, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(helpText ?? label)
    }
}
