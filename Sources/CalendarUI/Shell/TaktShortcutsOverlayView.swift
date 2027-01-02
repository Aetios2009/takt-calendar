import SwiftUI

/// Compact Notion-style two-column keyboard shortcuts overlay triggered by `?`.
struct TaktShortcutsOverlayView: View {
    struct ShortcutItem: Identifiable {
        let id: String
        let label: String
        let keys: [String]
    }

    struct ShortcutSection: Identifiable {
        let id: String
        let title: String
        let items: [ShortcutItem]
    }

    @Environment(\.displayScale) private var displayScale
    let theme: TaktTheme
    let onDismiss: () -> Void

    private static let leftSections: [ShortcutSection] = [
        ShortcutSection(
            id: "navigation",
            title: "Navigation",
            items: [
                .init(id: "nav-today", label: "Jump to today", keys: ["T"]),
                .init(id: "nav-arrows", label: "Previous / next period", keys: ["←", "→"]),
                .init(id: "nav-tab", label: "Select next event", keys: ["Tab"])
            ]
        ),
        ShortcutSection(
            id: "views",
            title: "Views",
            items: [
                .init(id: "view-day", label: "Day view", keys: ["D"]),
                .init(id: "view-week", label: "Week view", keys: ["W"]),
                .init(id: "view-custom", label: "Multi-day view", keys: ["2–9"]),
                .init(id: "view-month", label: "Month view", keys: ["M"]),
                .init(id: "view-agenda", label: "Agenda view", keys: ["A"])
            ]
        )
    ]

    private static let rightSections: [ShortcutSection] = [
        ShortcutSection(
            id: "events",
            title: "Events",
            items: [
                .init(id: "evt-create", label: "Create event", keys: ["C"]),
                .init(id: "evt-edit", label: "Edit selected", keys: ["Enter"]),
                .init(id: "evt-quick", label: "Quick look", keys: ["Space"]),
                .init(id: "evt-delete", label: "Delete selected", keys: ["Delete"]),
                .init(id: "evt-color", label: "Event color", keys: ["E", "C"]),
                .init(id: "evt-copy", label: "Copy / paste", keys: ["⌘C", "⌘V"]),
                .init(id: "evt-undo", label: "Undo", keys: ["⌘Z"]),
                .init(id: "evt-rsvp", label: "RSVP yes / no / maybe", keys: ["Y", "N", "⇧M"])
            ]
        ),
        ShortcutSection(
            id: "shell",
            title: "Shell",
            items: [
                .init(id: "sh-cmd", label: "Command menu", keys: ["⌘K"]),
                .init(id: "sh-sidebar", label: "Toggle sidebar", keys: ["["]),
                .init(id: "sh-inspector", label: "Toggle inspector", keys: ["]"]),
                .init(id: "sh-avail", label: "Copy availability", keys: ["S"]),
                .init(id: "sh-tz", label: "Time zone menu", keys: ["Z"]),
                .init(id: "sh-sync", label: "Sync now", keys: ["⌘R"]),
                .init(id: "sh-help", label: "Show shortcuts", keys: ["?"]),
                .init(id: "sh-esc", label: "Dismiss / deselect", keys: ["Esc"])
            ]
        )
    ]

    var body: some View {
        ZStack(alignment: .center) {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture {
                    onDismiss()
                }

            VStack(spacing: 0) {
                header

                Rectangle()
                    .fill(theme.borderSubtle.color)
                    .frame(height: TaktMetrics.hairlineWidth(scale: displayScale))

                HStack(alignment: .top, spacing: 24) {
                    columnView(sections: Self.leftSections)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Rectangle()
                        .fill(theme.borderSubtle.color)
                        .frame(width: TaktMetrics.hairlineWidth(scale: displayScale))

                    columnView(sections: Self.rightSections)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }
            .frame(width: 540)
            .background(theme.bgElevated.color)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(theme.borderSubtle.color, lineWidth: TaktMetrics.hairlineWidth(scale: displayScale))
            )
            .shadow(color: Color.black.opacity(0.28), radius: 24, x: 0, y: 12)
        }
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "keyboard")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.textSecondary.color)

            Text("Keyboard Shortcuts")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(theme.textPrimary.color)

            Spacer(minLength: 8)

            keycapPill("Esc")

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(theme.textMuted.color)
                    .frame(width: 22, height: 22)
                    .background(theme.bgHover.color.opacity(0.7))
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close keyboard shortcuts")
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    private func columnView(sections: [ShortcutSection]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 6) {
                    Text(section.title.uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.textMuted.color)
                        .tracking(0.4)

                    VStack(spacing: 5) {
                        ForEach(section.items) { item in
                            shortcutRow(item)
                        }
                    }
                }
            }
        }
    }

    private func shortcutRow(_ item: ShortcutItem) -> some View {
        HStack(spacing: 8) {
            Text(item.label)
                .font(.system(size: 12))
                .foregroundStyle(theme.textSecondary.color)
                .lineLimit(1)

            Spacer(minLength: 6)

            HStack(spacing: 3) {
                ForEach(Array(item.keys.enumerated()), id: \.offset) { index, key in
                    if item.id == "evt-color", index > 0 {
                        Text("then")
                            .font(.system(size: 9.5))
                            .foregroundStyle(theme.textMuted.color)
                    } else if index > 0 {
                        Text("/")
                            .font(.system(size: 9.5))
                            .foregroundStyle(theme.textMuted.color)
                    }
                    keycapPill(key)
                }
            }
        }
        .frame(height: 20)
    }

    private func keycapPill(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(theme.textPrimary.color.opacity(0.85))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(theme.bgCanvas.color.opacity(0.75))
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(theme.borderSubtle.color, lineWidth: TaktMetrics.hairlineWidth(scale: displayScale))
            )
    }
}
