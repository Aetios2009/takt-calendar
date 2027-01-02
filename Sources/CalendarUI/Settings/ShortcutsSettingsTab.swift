import SwiftUI

/// Read-only `Settings → Shortcuts` tab showing MVP-active shortcuts only (`VISUAL_SPEC.md` §11.3).
struct ShortcutsSettingsTab: View {
    @Environment(\.taktTheme) private var theme

    private struct ShortcutItem: Identifiable {
        let id: String
        let keys: [String]
        let separator: String
        let action: String

        init(_ keys: [String], separator: String = "", _ action: String) {
            self.id = "\(action)|\(keys.joined(separator: ","))"
            self.keys = keys
            self.separator = separator
            self.action = action
        }
    }

    private let navigationShortcuts: [ShortcutItem] = [
        ShortcutItem(["T"], "Today"),
        ShortcutItem(["1–9"], "Day / N-Day / 9-Day"),
        ShortcutItem(["D", "W"], separator: "/", "Day / Week"),
        ShortcutItem(["M", "A"], separator: "/", "Month / Agenda"),
        ShortcutItem(["←", "→"], separator: "/", "Prev / Next period"),
        ShortcutItem(["Shift+←", "→"], separator: "/", "Slide ±1 day"),
        ShortcutItem(["[", "⌘\\"], separator: "/", "Toggle sidebar"),
        ShortcutItem(["]"], "Toggle inspector")
    ]

    private let eventAndAppShortcuts: [ShortcutItem] = [
        ShortcutItem(["C", "⌘N"], separator: "/", "New event"),
        ShortcutItem(["⌘K"], "Command menu"),
        ShortcutItem(["Return"], "Edit selected"),
        ShortcutItem(["Space"], "Quick-Look popover"),
        ShortcutItem(["Delete"], "Delete selected"),
        ShortcutItem(["Esc"], "Dismiss / Cancel"),
        ShortcutItem(["⌘R"], "Sync now"),
        ShortcutItem(["?"], "Shortcuts help"),
        ShortcutItem(["⌘,"], "Settings")
    ]

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    shortcutColumn(title: "Navigation", items: navigationShortcuts)
                    shortcutColumn(title: "Events & App", items: eventAndAppShortcuts)
                }

                Text("Custom shortcut editing, inline search (Cmd+F), and Go to Date (Cmd+G) are planned for a future release.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted.color)
                    .padding(.horizontal, 2)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollContentBackground(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.bgCanvas.color)
    }

    private func shortcutColumn(title: String, items: [ShortcutItem]) -> some View {
        SettingsSectionCard(title: title) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        SettingsRowDivider()
                    }
                    HStack(spacing: 8) {
                        Text(item.action)
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textPrimary.color)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        HStack(spacing: 3) {
                            ForEach(Array(item.keys.enumerated()), id: \.offset) { keyIndex, key in
                                if keyIndex > 0 && !item.separator.isEmpty {
                                    Text(item.separator)
                                        .font(.system(size: 10))
                                        .foregroundStyle(theme.textMuted.color)
                                }
                                KeycapBadge(label: key)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct KeycapBadge: View {
    let label: String
    @Environment(\.taktTheme) private var theme

    var body: some View {
        Text(label)
            .font(TaktTypography.keycapFont)
            .foregroundStyle(theme.textPrimary.color)
            .padding(.horizontal, 5)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(theme.bgCanvas.color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(theme.borderStrong.color, lineWidth: 1)
            )
            .fixedSize()
    }
}
