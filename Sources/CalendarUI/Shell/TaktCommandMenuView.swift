import CalendarCore
import SwiftUI

/// Minimal Notion-style Command Menu overlay triggered by `⌘K` (or `E` then `C` for event color).
struct TaktCommandMenuView: View {
    struct GoogleEventColorOption: Identifiable, Sendable {
        let id: String
        let name: String
    }

    enum ScopePrefix: Equatable {
        case all
        case commands
        case calendars
        case views
        case themes

        var badgeLabel: String? {
            switch self {
            case .all: return nil
            case .commands: return "Commands"
            case .calendars: return "Calendars"
            case .views: return "Views"
            case .themes: return "Themes"
            }
        }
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
        let themePreset: ThemePreset?
        let occurrence: EventOccurrence?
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
            themePreset: ThemePreset? = nil,
            occurrence: EventOccurrence? = nil,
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
            self.themePreset = themePreset
            self.occurrence = occurrence
            self.action = action
        }
    }

    private struct RankedItem {
        let item: CommandItem
        let score: Int
        let matchedIndices: Set<Int>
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

    /// Parses leading scope prefixes: `>` commands, `@` calendars, `/` views, `#` themes.
    static func parseScope(_ rawQuery: String) -> (scope: ScopePrefix, term: String) {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return (.all, "") }
        let rest = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
        switch first {
        case ">": return (.commands, rest)
        case "@": return (.calendars, rest)
        case "/": return (.views, rest)
        case "#": return (.themes, rest)
        default: return (.all, trimmed)
        }
    }

    /// Fuzzy subsequence matcher returning relevance score and character indices into `target`.
    static func fuzzyMatch(query: String, target: String) -> (score: Int, indices: Set<Int>)? {
        let qChars = Array(query.lowercased())
        guard !qChars.isEmpty else { return (0, []) }
        let tChars = Array(target.lowercased())
        guard !tChars.isEmpty, qChars.count <= tChars.count else { return nil }

        var qIdx = 0
        var score = 0
        var indices: Set<Int> = []
        var lastMatch = -2

        for tIdx in tChars.indices {
            if tChars[tIdx] == qChars[qIdx] {
                indices.insert(tIdx)
                if tIdx == 0 {
                    score += 20
                } else {
                    let prev = tChars[tIdx - 1]
                    if prev == " " || prev == "-" || prev == "_" || prev == "—" {
                        score += 14
                    }
                }
                if tIdx == lastMatch + 1 {
                    score += 10
                } else {
                    score += 2
                }
                lastMatch = tIdx
                qIdx += 1
                if qIdx == qChars.count {
                    break
                }
            }
        }

        guard qIdx == qChars.count else { return nil }
        if target.lowercased().hasPrefix(query.lowercased()) {
            score += 30
        }
        // Slightly prefer shorter targets on tie.
        score -= max(0, tChars.count - qChars.count) / 4
        return (score, indices)
    }

    let theme: TaktTheme
    let initialQuery: String
    let hasSelectedEvent: Bool
    let selectedEventTitle: String?
    let selectedEventLink: URL?
    let selectedEventMeetingURL: URL?
    let calendars: [CalendarSource]
    let visibleCalendarIDs: Set<UUID>
    let currentThemePreset: ThemePreset
    let recentItemIDs: [String]
    let occurrences: [EventOccurrence]
    let calendarColorProvider: ((UUID) -> Color)?
    let onSelectOccurrence: ((EventOccurrence) -> Void)?
    let onJumpToOccurrence: ((EventOccurrence) -> Void)?
    let onJoinMeeting: ((URL) -> Void)?
    let onToggleCalendar: ((UUID) -> Void)?
    let onPreviewTheme: ((ThemePreset?) -> Void)?
    let onSelectTheme: ((ThemePreset) -> Void)?
    let onRecordRecent: ((String) -> Void)?
    let onDuplicateSelectedEvent: (() -> Void)?
    let onCopySelectedEventLink: (() -> Void)?
    let onDeleteSelectedEvent: (() -> Void)?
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
        selectedEventLink: URL? = nil,
        selectedEventMeetingURL: URL? = nil,
        calendars: [CalendarSource] = [],
        visibleCalendarIDs: Set<UUID> = [],
        currentThemePreset: ThemePreset = .taktDark,
        recentItemIDs: [String] = [],
        occurrences: [EventOccurrence] = [],
        calendarColorProvider: ((UUID) -> Color)? = nil,
        onSelectOccurrence: ((EventOccurrence) -> Void)? = nil,
        onJumpToOccurrence: ((EventOccurrence) -> Void)? = nil,
        onJoinMeeting: ((URL) -> Void)? = nil,
        onToggleCalendar: ((UUID) -> Void)? = nil,
        onPreviewTheme: ((ThemePreset?) -> Void)? = nil,
        onSelectTheme: ((ThemePreset) -> Void)? = nil,
        onRecordRecent: ((String) -> Void)? = nil,
        onDuplicateSelectedEvent: (() -> Void)? = nil,
        onCopySelectedEventLink: (() -> Void)? = nil,
        onDeleteSelectedEvent: (() -> Void)? = nil,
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
        self.selectedEventLink = selectedEventLink
        self.selectedEventMeetingURL = selectedEventMeetingURL
        self.calendars = calendars
        self.visibleCalendarIDs = visibleCalendarIDs
        self.currentThemePreset = currentThemePreset
        self.recentItemIDs = recentItemIDs
        self.occurrences = occurrences
        self.calendarColorProvider = calendarColorProvider
        self.onSelectOccurrence = onSelectOccurrence
        self.onJumpToOccurrence = onJumpToOccurrence
        self.onJoinMeeting = onJoinMeeting
        self.onToggleCalendar = onToggleCalendar
        self.onPreviewTheme = onPreviewTheme
        self.onSelectTheme = onSelectTheme
        self.onRecordRecent = onRecordRecent
        self.onDuplicateSelectedEvent = onDuplicateSelectedEvent
        self.onCopySelectedEventLink = onCopySelectedEventLink
        self.onDeleteSelectedEvent = onDeleteSelectedEvent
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

    private var parsedQuery: (scope: ScopePrefix, term: String) {
        Self.parseScope(query)
    }

    private var viewItems: [CommandItem] {
        [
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
            )
        ]
    }

    private var calendarItems: [CommandItem] {
        calendars.map { calendar in
            let isVisible = visibleCalendarIDs.contains(calendar.id)
            return CommandItem(
                id: "cal-\(calendar.id.uuidString)",
                group: "Calendars",
                title: calendar.title,
                subtitle: isVisible ? "Visible · Return to hide" : "Hidden · Return to show",
                keywords: "calendar toggle \(calendar.title.lowercased())",
                shortcut: nil,
                systemImage: nil,
                swatchColor: calendarColorProvider?(calendar.id) ?? theme.accent.color,
                action: { onToggleCalendar?(calendar.id) }
            )
        }
    }

    private var themeItems: [CommandItem] {
        ThemePreset.allCases.map { preset in
            let isCurrent = preset == currentThemePreset
            return CommandItem(
                id: "theme-\(preset.rawValue)",
                group: "Themes",
                title: preset.displayName,
                subtitle: isCurrent ? "Active theme" : "Preview on hover/select",
                keywords: "theme appearance color \(preset.displayName.lowercased())",
                shortcut: isCurrent ? "✓" : nil,
                systemImage: nil,
                swatchColor: preset.theme.accent.color,
                themePreset: preset,
                action: { onSelectTheme?(preset) }
            )
        }
    }

    private var contextualEventItems: [CommandItem] {
        guard hasSelectedEvent else { return [] }
        let titleSuffix = selectedEventTitle.map { " — \($0)" } ?? ""
        let group = "Selected Event\(titleSuffix)"
        var items: [CommandItem] = []

        if let meetingURL = selectedEventMeetingURL {
            items.append(
                CommandItem(
                    id: "ctx-join",
                    group: group,
                    title: "Join Meeting",
                    keywords: "join call video meet zoom",
                    shortcut: "⌘↩",
                    systemImage: "video",
                    swatchColor: nil,
                    action: { onJoinMeeting?(meetingURL) }
                )
            )
        }

        items.append(
            CommandItem(
                id: "ctx-duplicate",
                group: group,
                title: "Duplicate Event",
                keywords: "duplicate copy clone event",
                shortcut: nil,
                systemImage: "plus.square.on.square",
                swatchColor: nil,
                action: { onDuplicateSelectedEvent?() }
            )
        )

        if selectedEventLink != nil {
            items.append(
                CommandItem(
                    id: "ctx-copy-link",
                    group: group,
                    title: "Copy Link",
                    keywords: "copy link url share event",
                    shortcut: nil,
                    systemImage: "link",
                    swatchColor: nil,
                    action: { onCopySelectedEventLink?() }
                )
            )
        }

        items.append(
            CommandItem(
                id: "ctx-color",
                group: group,
                title: "Change Color...",
                keywords: "color event tint label",
                shortcut: "E C",
                systemImage: "paintpalette",
                swatchColor: nil,
                action: { query = "color" }
            )
        )

        items.append(
            CommandItem(
                id: "ctx-delete",
                group: group,
                title: "Delete Event",
                keywords: "delete remove trash event",
                shortcut: "⌫",
                systemImage: "trash",
                swatchColor: nil,
                action: { onDeleteSelectedEvent?() }
            )
        )

        return items
    }

    private var colorItems: [CommandItem] {
        guard hasSelectedEvent else { return [] }
        let groupTitle = selectedEventTitle.map { "Event Color — \($0)" } ?? "Event Color"
        var items: [CommandItem] = [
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
        ]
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
        return items
    }

    private var baseCommandItems: [CommandItem] {
        [
            CommandItem(
                id: "nav-today",
                group: "Navigation",
                title: "Jump to Today",
                keywords: "today jump now date",
                shortcut: "T",
                systemImage: "calendar.badge.clock",
                swatchColor: nil,
                action: onJumpToToday
            )
        ] + viewItems + [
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
    }

    private var allItemsLookup: [String: CommandItem] {
        var map: [String: CommandItem] = [:]
        let pools = [contextualEventItems, baseCommandItems, calendarItems, themeItems, colorItems]
        for pool in pools {
            for item in pool {
                map[item.id] = item
            }
        }
        return map
    }

    private func matchingEventRankedItems(for term: String) -> [RankedItem] {
        guard !occurrences.isEmpty, !term.isEmpty else { return [] }
        let now = Date()
        var bestByEventID: [UUID: (occ: EventOccurrence, score: Int, indices: Set<Int>)] = [:]

        for occ in occurrences {
            let title = occ.masterEvent.title.isEmpty ? "Untitled Event" : occ.masterEvent.title
            let location = occ.masterEvent.location ?? ""
            let notes = occ.masterEvent.notes ?? ""

            let titleMatch = Self.fuzzyMatch(query: term, target: title)
            let locationMatch = titleMatch == nil ? Self.fuzzyMatch(query: term, target: location) : nil
            let notesMatch = (titleMatch == nil && locationMatch == nil)
                ? (notes.lowercased().contains(term.lowercased()) ? (score: 5, indices: Set<Int>()) : nil)
                : nil

            guard let matched = titleMatch ?? locationMatch ?? notesMatch else { continue }
            let indices = titleMatch?.indices ?? []
            let eventID = occ.masterEvent.id

            if let existing = bestByEventID[eventID] {
                let existingUpcoming = existing.occ.occurrenceStart >= now
                let candidateUpcoming = occ.occurrenceStart >= now
                if matched.score > existing.score
                    || (matched.score == existing.score && candidateUpcoming && !existingUpcoming)
                    || (candidateUpcoming && existingUpcoming && occ.occurrenceStart < existing.occ.occurrenceStart) {
                    bestByEventID[eventID] = (occ, matched.score, indices)
                }
            } else {
                bestByEventID[eventID] = (occ, matched.score, indices)
            }
        }

        return bestByEventID.values
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                let lhsUpcoming = lhs.occ.occurrenceStart >= now
                let rhsUpcoming = rhs.occ.occurrenceStart >= now
                if lhsUpcoming != rhsUpcoming { return lhsUpcoming }
                return lhs.occ.occurrenceStart < rhs.occ.occurrenceStart
            }
            .prefix(8)
            .map { entry in
                let occ = entry.occ
                let subtitle = Self.formatOccurrenceSubtitle(occ)
                let eventTitle = occ.masterEvent.title.isEmpty ? "Untitled Event" : occ.masterEvent.title
                let swatch = calendarColorProvider?(occ.masterEvent.id) ?? theme.accent.color
                let item = CommandItem(
                    id: "event-\(occ.id)",
                    group: "Events",
                    title: eventTitle,
                    subtitle: subtitle,
                    keywords: "",
                    shortcut: occ.masterEvent.meetingURL != nil ? "⌘↩" : nil,
                    systemImage: nil,
                    swatchColor: swatch,
                    occurrence: occ,
                    action: { onSelectOccurrence?(occ) }
                )
                return RankedItem(item: item, score: entry.score, matchedIndices: entry.indices)
            }
    }

    private func rankPool(_ items: [CommandItem], term: String) -> [RankedItem] {
        guard !term.isEmpty else {
            return items.map { RankedItem(item: $0, score: 0, matchedIndices: []) }
        }
        var ranked: [RankedItem] = []
        for item in items {
            if let titleMatch = Self.fuzzyMatch(query: term, target: item.title) {
                ranked.append(RankedItem(item: item, score: titleMatch.score + 20, matchedIndices: titleMatch.indices))
            } else if Self.fuzzyMatch(query: term, target: item.keywords) != nil
                || item.group.lowercased().contains(term.lowercased()) {
                ranked.append(RankedItem(item: item, score: 8, matchedIndices: []))
            }
        }
        return ranked.sorted { $0.score > $1.score }
    }

    private var rankedItems: [RankedItem] {
        let parsed = parsedQuery
        let term = parsed.term

        switch parsed.scope {
        case .commands:
            return rankPool(contextualEventItems + baseCommandItems + colorItems, term: term)
        case .calendars:
            return rankPool(calendarItems, term: term)
        case .views:
            return rankPool(viewItems, term: term)
        case .themes:
            return rankPool(themeItems, term: term)
        case .all:
            if term.isEmpty {
                var result: [RankedItem] = []
                let lookup = allItemsLookup
                let recents = recentItemIDs.compactMap { lookup[$0] }.prefix(4)
                var seenIDs: Set<String> = []
                for recent in recents {
                    seenIDs.insert(recent.id)
                    let item = CommandItem(
                        id: recent.id,
                        group: "Recent",
                        title: recent.title,
                        subtitle: recent.subtitle,
                        keywords: recent.keywords,
                        shortcut: recent.shortcut,
                        systemImage: recent.systemImage,
                        swatchColor: recent.swatchColor,
                        themePreset: recent.themePreset,
                        occurrence: recent.occurrence,
                        action: recent.action
                    )
                    result.append(RankedItem(item: item, score: 100, matchedIndices: []))
                }

                let defaultPool = contextualEventItems + baseCommandItems + themeItems + colorItems
                for item in defaultPool where !seenIDs.contains(item.id) {
                    result.append(RankedItem(item: item, score: 0, matchedIndices: []))
                }
                return result
            }

            let eventMatches = matchingEventRankedItems(for: term)
            let commandMatches = rankPool(
                contextualEventItems + baseCommandItems + calendarItems + themeItems + colorItems,
                term: term
            )
            return eventMatches + commandMatches
        }
    }

    private var groupedItems: [(group: String, items: [(index: Int, ranked: RankedItem)])] {
        var result: [(group: String, items: [(index: Int, ranked: RankedItem)])] = []
        for (idx, ranked) in rankedItems.enumerated() {
            if let lastIndex = result.indices.last, result[lastIndex].group == ranked.item.group {
                result[lastIndex].items.append((idx, ranked))
            } else {
                result.append((group: ranked.item.group, items: [(idx, ranked)]))
            }
        }
        return result
    }

    var body: some View {
        let items = rankedItems
        let activeScope = parsedQuery.scope

        ZStack(alignment: .top) {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture {
                    onPreviewTheme?(nil)
                    onDismiss()
                }

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.textMuted.color)

                    if let badge = activeScope.badgeLabel {
                        Text(badge)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(theme.accent.color)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(theme.accent.color.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }

                    TextField("Command, > cmd, @ cal, / view, # theme...", text: $query)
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
                    .fill(theme.borderSubtle.color.opacity(0.75))
                    .frame(height: TaktMetrics.hairlineWidth(scale: displayScale))

                if items.isEmpty {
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
                                            .fill(theme.borderSubtle.color.opacity(0.65))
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

                                    ForEach(section.items, id: \.ranked.item.id) { entry in
                                        let rowID = "\(section.group)-\(entry.ranked.item.id)"
                                        commandRow(
                                            entry.ranked.item,
                                            matchedIndices: entry.ranked.matchedIndices,
                                            isSelected: entry.index == selectedIndex
                                        )
                                        .id(rowID)
                                        .onHover { hovering in
                                            if hovering {
                                                selectedIndex = entry.index
                                            }
                                        }
                                        .onTapGesture {
                                            selectedIndex = entry.index
                                            execute(entry.ranked.item)
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 6)
                        }
                        .frame(maxHeight: 340)
                        .onChange(of: selectedIndex) { _, newIndex in
                            let currentItems = rankedItems
                            if currentItems.indices.contains(newIndex) {
                                let target = currentItems[newIndex].item
                                onPreviewTheme?(target.themePreset)
                                let rowID = "\(target.group)-\(target.id)"
                                if reduceMotion {
                                    proxy.scrollTo(rowID, anchor: .center)
                                } else {
                                    withAnimation(.easeOut(duration: 0.08)) {
                                        proxy.scrollTo(rowID, anchor: .center)
                                    }
                                }
                            } else {
                                onPreviewTheme?(nil)
                            }
                        }
                    }

                    Rectangle()
                        .fill(theme.borderSubtle.color.opacity(0.75))
                        .frame(height: TaktMetrics.hairlineWidth(scale: displayScale))

                    HStack(spacing: 10) {
                        footerHint(keys: "↩", label: "Run")
                        footerSeparator
                        footerHint(keys: "⌘↩", label: "Join")
                        footerSeparator
                        footerHint(keys: "⌥↩", label: "Jump")
                        Spacer(minLength: 0)
                        footerHint(keys: "Esc", label: "Close")
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(theme.bgCanvas.color.opacity(0.45))
                }
            }
            .frame(width: 510)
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
            if rankedItems.indices.contains(0) {
                onPreviewTheme?(rankedItems[0].item.themePreset)
            }
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
        .onDisappear {
            onPreviewTheme?(nil)
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
            let current = rankedItems
            onPreviewTheme?(current.first?.item.themePreset)
        }
        .onKeyPress(.downArrow) {
            moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.return, phases: .down) { press in
            if press.modifiers.contains(.command) {
                if handleCommandReturn() { return .handled }
            }
            if press.modifiers.contains(.option) {
                if handleOptionReturn() { return .handled }
            }
            executeSelected()
            return .handled
        }
        .onKeyPress(.escape) {
            onPreviewTheme?(nil)
            onDismiss()
            return .handled
        }
    }

    private var footerSeparator: some View {
        Text("·")
            .font(.system(size: 10.5))
            .foregroundStyle(theme.textMuted.color.opacity(0.6))
    }

    private func commandRow(
        _ item: CommandItem,
        matchedIndices: Set<Int>,
        isSelected: Bool
    ) -> some View {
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
                highlightedTitle(item.title, indices: matchedIndices)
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

    private func highlightedTitle(_ title: String, indices: Set<Int>) -> Text {
        guard !indices.isEmpty else {
            return Text(title)
                .font(.system(size: 13))
                .foregroundColor(theme.textPrimary.color)
        }
        var attr = AttributedString()
        let chars = Array(title)
        for (idx, ch) in chars.enumerated() {
            var segment = AttributedString(String(ch))
            if indices.contains(idx) {
                segment.font = .system(size: 13, weight: .semibold)
                segment.foregroundColor = theme.textPrimary.color
            } else {
                segment.font = .system(size: 13, weight: .regular)
                segment.foregroundColor = theme.textPrimary.color.opacity(0.84)
            }
            attr.append(segment)
        }
        return Text(attr)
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
        let count = rankedItems.count
        guard count > 0 else { return }
        selectedIndex = (selectedIndex + delta + count) % count
    }

    private func handleCommandReturn() -> Bool {
        let items = rankedItems
        guard items.indices.contains(selectedIndex) else { return false }
        let item = items[selectedIndex].item
        if let url = item.occurrence?.masterEvent.meetingURL {
            onRecordRecent?(item.id)
            onJoinMeeting?(url)
            onDismiss()
            return true
        }
        if let url = selectedEventMeetingURL {
            onJoinMeeting?(url)
            onDismiss()
            return true
        }
        return false
    }

    private func handleOptionReturn() -> Bool {
        let items = rankedItems
        guard items.indices.contains(selectedIndex) else { return false }
        let item = items[selectedIndex].item
        guard let occ = item.occurrence else { return false }
        onRecordRecent?(item.id)
        onJumpToOccurrence?(occ)
        onDismiss()
        return true
    }

    private func executeSelected() {
        let items = rankedItems
        guard items.indices.contains(selectedIndex) else { return }
        execute(items[selectedIndex].item)
    }

    private func execute(_ item: CommandItem) {
        if item.id == "ctx-color" {
            item.action()
            return
        }
        if item.themePreset != nil {
            item.action()
            onRecordRecent?(item.id)
            onDismiss()
            return
        }
        onPreviewTheme?(nil)
        onRecordRecent?(item.id)
        item.action()
        onDismiss()
    }
}
