import CalendarCore
import SwiftUI

/// Minimal Notion-style Command Menu overlay triggered by `⌘K` (or `E` then `C` for event color).
struct TaktCommandMenuView: View {
    struct GoogleEventColorOption: Identifiable, Sendable {
        let id: String
        let name: String
    }

    static let googleEventColors: [GoogleEventColorOption] = [
        .init(id: "1", name: "Lavender"),
        .init(id: "2", name: "Sage"),
        .init(id: "3", name: "Grape"),
        .init(id: "4", name: "Flamingo"),
        .init(id: "5", name: "Banana"),
        .init(id: "6", name: "Tangerine"),
        .init(id: "7", name: "Peacock"),
        .init(id: "8", name: "Graphite"),
        .init(id: "9", name: "Blueberry"),
        .init(id: "10", name: "Basil"),
        .init(id: "11", name: "Tomato")
    ]

    struct CommandItem: Identifiable {
        let id: String
        let group: String
        let title: String
        let subtitle: String?
        let keywords: String
        let shortcut: String?
        let systemImage: String?
        let swatchColor: Color?
        let action: () -> Void

        init(
            id: String,
            group: String,
            title: String,
            subtitle: String? = nil,
            keywords: String,
            shortcut: String?,
            systemImage: String?,
            swatchColor: Color?,
            action: @escaping () -> Void
        ) {
            self.id = id
            self.group = group
            self.title = title
            self.subtitle = subtitle
            self.keywords = keywords
            self.shortcut = shortcut
            self.systemImage = systemImage
            self.swatchColor = swatchColor
            self.action = action
        }
    }

    private static func formatOccurrenceSubtitle(_ occ: EventOccurrence) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = .autoupdatingCurrent
        dateFormatter.timeZone = .autoupdatingCurrent
        dateFormatter.setLocalizedDateFormatFromTemplate("EMMMd")
        let datePart = dateFormatter.string(from: occ.occurrenceStart)
        if occ.masterEvent.isAllDay {
            return "\(datePart) · All day"
        }
        let timeFormatter = DateFormatter()
        timeFormatter.locale = .autoupdatingCurrent
        timeFormatter.timeZone = .autoupdatingCurrent
        timeFormatter.timeStyle = .short
        timeFormatter.dateStyle = .none
        let timePart = timeFormatter.string(from: occ.occurrenceStart)
        return "\(datePart) · \(timePart)"
    }

    let theme: TaktTheme
    let initialQuery: String
    let hasSelectedEvent: Bool
    let selectedEventTitle: String?
    let occurrences: [EventOccurrence]
    let calendarColorProvider: ((UUID) -> Color)?
    let onSelectOccurrence: ((EventOccurrence) -> Void)?
    let onDismiss: () -> Void
    let onJumpToToday: () -> Void
    let onSelectView: (CalendarViewMode) -> Void
    let onCreateEvent: () -> Void
    let onToggleSidebar: () -> Void
    let onToggleInspector: () -> Void
    let onZoomIn: () -> Void
    let onZoomOut: () -> Void
    let onResetZoom: () -> Void
    let onSyncNow: () -> Void
    let onOpenSettings: () -> Void
    let onSetEventColor: (String?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var query: String
    @State private var selectedIndex: Int = 0
    @FocusState private var isSearchFocused: Bool

    init(
        theme: TaktTheme,
        initialQuery: String = "",
        hasSelectedEvent: Bool,
        selectedEventTitle: String? = nil,
        occurrences: [EventOccurrence] = [],
        calendarColorProvider: ((UUID) -> Color)? = nil,
        onSelectOccurrence: ((EventOccurrence) -> Void)? = nil,
        onDismiss: @escaping () -> Void,
        onJumpToToday: @escaping () -> Void,
        onSelectView: @escaping (CalendarViewMode) -> Void,
        onCreateEvent: @escaping () -> Void,
        onToggleSidebar: @escaping () -> Void,
        onToggleInspector: @escaping () -> Void,
        onZoomIn: @escaping () -> Void = {},
        onZoomOut: @escaping () -> Void = {},
        onResetZoom: @escaping () -> Void = {},
        onSyncNow: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onSetEventColor: @escaping (String?) -> Void
    ) {
        self.theme = theme
        self.initialQuery = initialQuery
        self.hasSelectedEvent = hasSelectedEvent
        self.selectedEventTitle = selectedEventTitle
        self.occurrences = occurrences
        self.calendarColorProvider = calendarColorProvider
        self.onSelectOccurrence = onSelectOccurrence
        self.onDismiss = onDismiss
        self.onJumpToToday = onJumpToToday
        self.onSelectView = onSelectView
        self.onCreateEvent = onCreateEvent
        self.onToggleSidebar = onToggleSidebar
        self.onToggleInspector = onToggleInspector
        self.onZoomIn = onZoomIn
        self.onZoomOut = onZoomOut
        self.onResetZoom = onResetZoom
        self.onSyncNow = onSyncNow
        self.onOpenSettings = onOpenSettings
        self.onSetEventColor = onSetEventColor
        self._query = State(initialValue: initialQuery)
    }

    private var allItems: [CommandItem] {
        var items: [CommandItem] = [
            CommandItem(
                id: "nav-today",
                group: "Navigation",
                title: "Jump to Today",
                keywords: "today jump now date",
                shortcut: "T",
                systemImage: "calendar.badge.clock",
                swatchColor: nil,
                action: onJumpToToday
            ),
            CommandItem(
                id: "view-day",
                group: "Switch View",
                title: "Day View",
                keywords: "switch view day 1",
                shortcut: "D",
                systemImage: "rectangle",
                swatchColor: nil,
                action: { onSelectView(.day) }
            ),
            CommandItem(
                id: "view-week",
                group: "Switch View",
                title: "Week View",
                keywords: "switch view week",
                shortcut: "W",
                systemImage: "rectangle.split.3x1",
                swatchColor: nil,
                action: { onSelectView(.week) }
            ),
            CommandItem(
                id: "view-month",
                group: "Switch View",
                title: "Month View",
                keywords: "switch view month",
                shortcut: "M",
                systemImage: "calendar",
                swatchColor: nil,
                action: { onSelectView(.month) }
            ),
            CommandItem(
                id: "view-agenda",
                group: "Switch View",
                title: "Agenda View",
                keywords: "switch view agenda list",
                shortcut: "A",
                systemImage: "list.bullet",
                swatchColor: nil,
                action: { onSelectView(.agenda) }
            ),
            CommandItem(
                id: "action-create",
                group: "Actions",
                title: "Create Event",
                keywords: "new event create add draft",
                shortcut: "C",
                systemImage: "plus",
                swatchColor: nil,
                action: onCreateEvent
            ),
            CommandItem(
                id: "action-sidebar",
                group: "Actions",
                title: "Toggle Sidebar",
                keywords: "sidebar left panel toggle",
                shortcut: "[",
                systemImage: "sidebar.left",
                swatchColor: nil,
                action: onToggleSidebar
            ),
            CommandItem(
                id: "action-inspector",
                group: "Actions",
                title: "Toggle Inspector",
                keywords: "inspector right panel toggle details",
                shortcut: "]",
                systemImage: "sidebar.right",
                swatchColor: nil,
                action: onToggleInspector
            ),
            CommandItem(
                id: "action-zoom-in",
                group: "Actions",
                title: "Zoom In",
                keywords: "zoom in larger taller hour height grid",
                shortcut: "⌘+",
                systemImage: "plus.magnifyingglass",
                swatchColor: nil,
                action: onZoomIn
            ),
            CommandItem(
                id: "action-zoom-out",
                group: "Actions",
                title: "Zoom Out",
                keywords: "zoom out smaller shorter hour height grid",
                shortcut: "⌘-",
                systemImage: "minus.magnifyingglass",
                swatchColor: nil,
                action: onZoomOut
            ),
            CommandItem(
                id: "action-zoom-reset",
                group: "Actions",
                title: "Reset Zoom",
                keywords: "zoom reset default hour height grid 100%",
                shortcut: "⌘0",
                systemImage: "1.magnifyingglass",
                swatchColor: nil,
                action: onResetZoom
            ),
            CommandItem(
                id: "action-sync",
                group: "Actions",
                title: "Sync Now",
                keywords: "sync refresh reload google",
                shortcut: "⌘R",
                systemImage: "arrow.triangle.2.circlepath",
                swatchColor: nil,
                action: onSyncNow
            ),
            CommandItem(
                id: "action-settings",
                group: "Actions",
                title: "Open Settings",
                keywords: "settings preferences options",
                shortcut: "⌘,",
                systemImage: "gearshape",
                swatchColor: nil,
                action: onOpenSettings
            )
        ]

        if hasSelectedEvent {
            let groupTitle = selectedEventTitle.map { "Event Color — \($0)" } ?? "Event Color"
            items.append(
                CommandItem(
                    id: "color-reset",
                    group: groupTitle,
                    title: "Reset to calendar default",
                    keywords: "color event reset default calendar",
                    shortcut: nil,
                    systemImage: "arrow.uturn.backward",
                    swatchColor: nil,
                    action: { onSetEventColor(nil) }
                )
            )
            for option in Self.googleEventColors {
                let swatch = theme.resolveColor(googleColorID: option.id, isEvent: true).color
                items.append(
                    CommandItem(
                        id: "color-\(option.id)",
                        group: groupTitle,
                        title: "\(option.name) (\(option.id))",
                        keywords: "color event google \(option.name.lowercased()) \(option.id)",
                        shortcut: nil,
                        systemImage: nil,
                        swatchColor: swatch,
                        action: { onSetEventColor(option.id) }
                    )
                )
            }
        }

        return items
    }

    private func matchingEventItems(for trimmedLowerQuery: String) -> [CommandItem] {
        guard !occurrences.isEmpty else { return [] }
        let now = Date()
        var bestByEventID: [UUID: EventOccurrence] = [:]
        var matchOrder: [UUID] = []

        for occ in occurrences {
            let title = occ.masterEvent.title.lowercased()
            let location = (occ.masterEvent.location ?? "").lowercased()
            let notes = (occ.masterEvent.notes ?? "").lowercased()
            guard title.contains(trimmedLowerQuery)
                || location.contains(trimmedLowerQuery)
                || notes.contains(trimmedLowerQuery) else {
                continue
            }

            let eventID = occ.masterEvent.id
            if let existing = bestByEventID[eventID] {
                let existingIsUpcoming = existing.occurrenceStart >= now
                let candidateIsUpcoming = occ.occurrenceStart >= now
                if candidateIsUpcoming && (!existingIsUpcoming || occ.occurrenceStart < existing.occurrenceStart) {
                    bestByEventID[eventID] = occ
                }
            } else {
                bestByEventID[eventID] = occ
                matchOrder.append(eventID)
            }
        }

        let sorted = matchOrder
            .compactMap { bestByEventID[$0] }
            .sorted { lhs, rhs in
                let lhsUpcoming = lhs.occurrenceStart >= now
                let rhsUpcoming = rhs.occurrenceStart >= now
                if lhsUpcoming != rhsUpcoming { return lhsUpcoming }
                return lhs.occurrenceStart < rhs.occurrenceStart
            }

        return sorted.prefix(8).map { occ in
            let subtitle = Self.formatOccurrenceSubtitle(occ)
            let eventTitle = occ.masterEvent.title.isEmpty ? "Untitled Event" : occ.masterEvent.title
            let swatch = calendarColorProvider?(occ.masterEvent.id) ?? theme.accent.color
            return CommandItem(
                id: "event-\(occ.id)",
                group: "Events",
                title: eventTitle,
                subtitle: subtitle,
                keywords: "",
                shortcut: nil,
                systemImage: nil,
                swatchColor: swatch,
                action: { onSelectOccurrence?(occ) }
            )
        }
    }

    private var filteredItems: [CommandItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return allItems }
        let eventItems = matchingEventItems(for: trimmed)
        let commandItems = allItems.filter { item in
            item.title.lowercased().contains(trimmed)
                || item.group.lowercased().contains(trimmed)
                || item.keywords.contains(trimmed)
        }
        return eventItems + commandItems
    }

    private var groupedItems: [(group: String, items: [(index: Int, item: CommandItem)])] {
        var result: [(group: String, items: [(index: Int, item: CommandItem)])] = []
        for (idx, item) in filteredItems.enumerated() {
            if let lastIndex = result.indices.last, result[lastIndex].group == item.group {
                result[lastIndex].items.append((idx, item))
            } else {
                result.append((group: item.group, items: [(idx, item)]))
            }
        }
        return result
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture {
                    onDismiss()
                }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.textMuted.color)

                    TextField("Type a command or search...", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.textPrimary.color)
                        .focused($isSearchFocused)
                        .onSubmit {
                            executeSelected()
                        }

                    Text("esc")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(theme.textMuted.color)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(theme.bgHover.color)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .padding(.horizontal, 14)
                .frame(height: 44)

                Rectangle()
                    .fill(theme.borderSubtle.color)
                    .frame(height: TaktMetrics.hairlineWidth(scale: displayScale))

                if filteredItems.isEmpty {
                    Text("No matching commands")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textMuted.color)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(groupedItems, id: \.group) { section in
                                    if section.group != groupedItems.first?.group {
                                        Rectangle()
                                            .fill(theme.borderSubtle.color)
                                            .frame(height: TaktMetrics.hairlineWidth(scale: displayScale))
                                            .padding(.horizontal, 10)
                                            .padding(.top, 6)
                                    }

                                    Text(section.group.uppercased())
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(theme.textMuted.color)
                                        .tracking(0.4)
                                        .lineLimit(1)
                                        .padding(.horizontal, 12)
                                        .padding(.top, 8)
                                        .padding(.bottom, 4)

                                    ForEach(section.items, id: \.item.id) { entry in
                                        commandRow(entry.item, isSelected: entry.index == selectedIndex)
                                            .id(entry.item.id)
                                            .onHover { if $0 { selectedIndex = entry.index } }
                                            .onTapGesture {
                                                selectedIndex = entry.index
                                                execute(entry.item)
                                            }
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 6)
                        }
                        .frame(maxHeight: 340)
                        .onChange(of: selectedIndex) { _, newIndex in
                            let items = filteredItems
                            if items.indices.contains(newIndex) {
                                if reduceMotion {
                                    proxy.scrollTo(items[newIndex].id, anchor: .center)
                                } else {
                                    withAnimation(.easeOut(duration: 0.08)) {
                                        proxy.scrollTo(items[newIndex].id, anchor: .center)
                                    }
                                }
                            }
                        }
                    }

                    Rectangle()
                        .fill(theme.borderSubtle.color)
                        .frame(height: TaktMetrics.hairlineWidth(scale: displayScale))

                    HStack(spacing: 12) {
                        footerHint(keys: "↑↓", label: "Navigate")
                        footerHint(keys: "↵", label: "Run")
                        Spacer(minLength: 0)
                        footerHint(keys: "?", label: "Shortcuts")
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(theme.bgCanvas.color.opacity(0.45))
                }
            }
            .frame(width: 500)
            .background(theme.bgElevated.color)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(theme.borderSubtle.color, lineWidth: TaktMetrics.hairlineWidth(scale: displayScale))
            )
            .shadow(color: Color.black.opacity(0.28), radius: 24, x: 0, y: 12)
            .padding(.top, 96)
        }
        .onAppear {
            selectedIndex = 0
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .onKeyPress(.downArrow) {
            moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.return) {
            executeSelected()
            return .handled
        }
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
    }

    private func commandRow(_ item: CommandItem, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            if let swatchColor = item.swatchColor {
                Circle()
                    .fill(swatchColor)
                    .frame(width: 10, height: 10)
                    .frame(width: 16, height: 16)
            } else if let systemImage = item.systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? theme.textPrimary.color : theme.textSecondary.color)
                    .frame(width: 16, height: 16)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textPrimary.color)
                    .lineLimit(1)

                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted.color)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if let shortcut = item.shortcut {
                Text(shortcut)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.textMuted.color)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(theme.bgCanvas.color.opacity(0.7))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: item.subtitle == nil ? 32 : 40)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? theme.bgHover.color : Color.clear)
        )
        .contentShape(Rectangle())
    }

    private func footerHint(keys: String, label: String) -> some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.textMuted.color)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(theme.bgHover.color.opacity(0.75))
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.textMuted.color)
        }
    }

    private func moveSelection(by delta: Int) {
        let count = filteredItems.count
        guard count > 0 else { return }
        selectedIndex = (selectedIndex + delta + count) % count
    }

    private func executeSelected() {
        let items = filteredItems
        guard items.indices.contains(selectedIndex) else { return }
        execute(items[selectedIndex])
    }

    private func execute(_ item: CommandItem) {
        item.action()
        onDismiss()
    }
}
