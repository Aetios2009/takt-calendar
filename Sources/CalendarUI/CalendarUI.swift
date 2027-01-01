import SwiftUI
import CalendarCore
import CalendarStorage

/// Root placeholder view for Milestone 0 scaffold.
public struct CalendarRootView: View {
    public init() {}

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "calendar")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("Calendar")
                .font(.title2.weight(.semibold))
            Text("Milestone 0 Scaffold")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(32)
    }
}
