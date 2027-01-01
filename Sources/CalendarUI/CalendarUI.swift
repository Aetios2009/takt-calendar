import CalendarCore
import CalendarStorage
import SwiftUI

/// Root placeholder view for `CalendarUI`.
/// Stage 1 parallel worktree threads populate:
/// - `Grid/` (alongside existing `TimeGrid*.swift` and `AllDayStripView.swift`)
/// - `Month/`, `Agenda/`
/// - `Shell/`, `Sidebar/`, `Inspector/`, `Welcome/`
/// - `MenuBar/`, `Settings/`
/// Shared tokens live in `Theme/` and shared state contracts live in `State/`.
public struct CalendarRootView: View {
    @Environment(\.taktTheme) private var theme

    public init() {}

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "calendar")
                .font(.system(size: 40))
                .foregroundStyle(theme.textSecondary.color)
            Text("Takt")
                .font(TaktTypography.topBarMonthFont)
                .foregroundStyle(theme.textPrimary.color)
            Text("Milestone 1 Stage 0 Foundation")
                .font(TaktTypography.eventTimeFont)
                .foregroundStyle(theme.textMeta.color)
        }
        .padding(32)
        .background(theme.bgCanvas.color)
    }
}
