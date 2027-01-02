import AppKit
import SwiftUI

/// Read-only `Settings → Shortcuts` tab showing MVP-active shortcuts only (`VISUAL_SPEC.md` §11.3).
struct ShortcutsSettingsTab: View {
    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searchQuery = ""
    @State private var didCopyAll = false
    @State private var copyResetTask: Task<Void, Never>?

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

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredNavigationShortcuts: [ShortcutItem] {
        filterShortcuts(navigationShortcuts)
    }

    private var filteredEventAndAppShortcuts: [ShortcutItem] {
        filterShortcuts(eventAndAppShortcuts)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(taktSymbol: .search)
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textMuted.color)
                        TextField("Filter shortcuts…", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textPrimary.color)
                            .accessibilityIdentifier(TaktAccessibilityID.Settings.shortcutsSearch)
                        if !searchQuery.isEmpty {
                            Button {
                                searchQuery = ""
                            } label: {
                                Image(taktSymbol: .clearCircle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.textMuted.color)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear filter")
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(theme.bgElevated.color)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(theme.borderSubtle.color, lineWidth: 1)
                    )

                    Button(action: copyAllShortcuts) {
                        Label(
                            didCopyAll ? "Copied" : "Copy All",
                            systemImage: didCopyAll ? TaktSymbol.check.systemName : TaktSymbol.copy.systemName
                        )
                        .font(.system(size: 11.5, weight: .medium))
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier(TaktAccessibilityID.Settings.shortcutsCopyAll)
                }

                if filteredNavigationShortcuts.isEmpty && filteredEventAndAppShortcuts.isEmpty {
                    Text("No shortcuts match \"\(trimmedQuery)\".")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textMuted.color)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 28)
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        if !filteredNavigationShortcuts.isEmpty {
                            shortcutColumn(title: "Navigation", items: filteredNavigationShortcuts)
                        }
                        if !filteredEventAndAppShortcuts.isEmpty {
                            shortcutColumn(title: "Events & App", items: filteredEventAndAppShortcuts)
                        }
                    }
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
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    private func filterShortcuts(_ items: [ShortcutItem]) -> [ShortcutItem] {
        guard !trimmedQuery.isEmpty else { return items }
        return items.filter { item in
            item.action.localizedCaseInsensitiveContains(trimmedQuery)
                || item.keys.contains { $0.localizedCaseInsensitiveContains(trimmedQuery) }
        }
    }

    private func copyAllShortcuts() {
        let formatSection: (String, [ShortcutItem]) -> String = { title, items in
            let lines = items.map { item in
                let sep = item.separator.isEmpty ? " " : " \(item.separator) "
                return "- \(item.keys.joined(separator: sep)): \(item.action)"
            }
            return ([title] + lines).joined(separator: "\n")
        }
        let text = [
            "Takt Keyboard Shortcuts",
            "",
            formatSection("Navigation", navigationShortcuts),
            "",
            formatSection("Events & App", eventAndAppShortcuts)
        ].joined(separator: "\n")

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        copyResetTask?.cancel()
        MotionSpec.withMotion(MotionSpec.hoverFade, reduceMotion: reduceMotion) {
            didCopyAll = true
        }
        copyResetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            MotionSpec.withMotion(MotionSpec.hoverFade, reduceMotion: reduceMotion) {
                didCopyAll = false
            }
        }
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
