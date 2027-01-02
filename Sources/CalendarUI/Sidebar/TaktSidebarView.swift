import AppKit
import CalendarCore
import SwiftUI

/// Collapsible, resizable Left Sidebar (`VISUAL_SPEC.md` §5).
/// Contains only MVP surfaces: Mini-Month Navigator, Accounts & Calendars tree,
/// and `+ Add calendar account` action.
public struct TaktSidebarView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Bindable private var state: CalendarAppState
    private let actionDelegate: any CalendarUIActionDelegate
    private let onShowShortcuts: (() -> Void)?

    @State private var renamingCalendar: CalendarSource?
    @State private var renameDraft = ""
    @State private var deletingCalendar: CalendarSource?
    @State private var isShowingNewLocalCalendarPrompt = false
    @State private var newLocalCalendarName = ""
    @State private var collapsedAccountIDs: Set<UUID> = []

    public init(
        state: CalendarAppState,
        actionDelegate: any CalendarUIActionDelegate,
        onShowShortcuts: (() -> Void)? = nil
    ) {
        self.state = state
        self.actionDelegate = actionDelegate
        self.onShowShortcuts = onShowShortcuts
    }

    private var theme: TaktTheme { state.resolvedTheme }

    private var eventDates: Set<DateComponents> {
        MiniMonthGridBuilder.eventDates(for: state.visibleOccurrences, calendar: .current)
    }

    private var groupedAccounts: [(header: String, accounts: [Account])] {
        let google = state.accounts.filter { $0.provider == .google }
        let local = state.accounts.filter { $0.provider == .local }
        let others = state.accounts.filter { $0.provider != .google && $0.provider != .local }

        var groups: [(String, [Account])] = []
        if !google.isEmpty {
            groups.append(("GOOGLE", google))
        }
        if !local.isEmpty {
            groups.append(("LOCAL", local))
        }
        if !others.isEmpty {
            groups.append(("OTHER", others))
        }
        return groups
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MiniMonthView(
                selectedDate: state.selectedDate,
                weekStartsOn: state.preferences.weekStartsOn,
                eventDates: eventDates,
                visibleDateRange: state.visibleDateRange,
                showWeekNumbers: state.preferences.showWeekNumbers,
                onSelectDate: { date in
                    state.selectedDate = date
                    state.recomputeVisibleDateRange()
                }
            )
            .padding(.top, TaktMetrics.sidebarTopClearance)
            .padding(.horizontal, 12)

            ZStack(alignment: .bottom) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(groupedAccounts, id: \.header) { group in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.header)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .tracking(0.8)
                                    .foregroundStyle(theme.textMuted.color.opacity(0.75))
                                    .padding(.horizontal, 12)
                                    .padding(.bottom, 2)

                                ForEach(group.accounts) { account in
                                    accountSection(account)
                                }
                            }
                        }

                        // Orphaned local calendars (defensive fallback if calendars exist without matching account)
                        let accountIDs = Set(state.accounts.map(\.id))
                        let orphanCalendars = state.calendars.filter { !accountIDs.contains($0.accountID) }
                        if !orphanCalendars.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("LOCAL")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .tracking(0.8)
                                    .foregroundStyle(theme.textMuted.color.opacity(0.75))
                                    .padding(.horizontal, 12)
                                    .padding(.bottom, 2)
                                ForEach(orphanCalendars) { calendar in
                                    calendarRow(calendar, isLocal: true)
                                }
                            }
                        }
                    }
                    .padding(.top, 16)
                    .padding(.bottom, 16)
                }

                // Soft bottom fade above the pinned footer
                LinearGradient(
                    colors: [theme.bgSidebar.color.opacity(0), theme.bgSidebar.color],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 16)
                .allowsHitTesting(false)
            }

            Rectangle()
                .fill(theme.borderSubtle.color.opacity(0.5))
                .frame(height: TaktMetrics.hairlineWidth(scale: displayScale))
                .padding(.horizontal, 12)

            // Bottom pinned "?" shortcuts button + "+ Add calendar account"
            HStack(spacing: 4) {
                SidebarShortcutsButton {
                    onShowShortcuts?()
                }
                addAccountButton
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bgSidebar.color)
        .alert("Rename Local Calendar", isPresented: Binding(
            get: { renamingCalendar != nil },
            set: { if !$0 { renamingCalendar = nil } }
        )) {
            TextField("Calendar name", text: $renameDraft)
            Button("Cancel", role: .cancel) {
                renamingCalendar = nil
            }
            Button("Rename") {
                if let target = renamingCalendar,
                   state.calendars.contains(where: { $0.id == target.id }) {
                    let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        actionDelegate.renameLocalCalendar(calendarID: target.id, title: trimmed)
                    }
                }
                renamingCalendar = nil
            }
        }
        .alert("New Local Calendar", isPresented: $isShowingNewLocalCalendarPrompt) {
            TextField("Calendar name", text: $newLocalCalendarName)
            Button("Cancel", role: .cancel) {
                newLocalCalendarName = ""
            }
            Button("Create") {
                let trimmed = newLocalCalendarName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    actionDelegate.createLocalCalendar(title: trimmed)
                }
                newLocalCalendarName = ""
            }
        }
        .alert("Delete Calendar?", isPresented: Binding(
            get: { deletingCalendar != nil },
            set: { if !$0 { deletingCalendar = nil } }
        )) {
            Button("Cancel", role: .cancel) {
                deletingCalendar = nil
            }
            Button("Delete", role: .destructive) {
                if let target = deletingCalendar,
                   state.calendars.contains(where: { $0.id == target.id }) {
                    actionDelegate.deleteLocalCalendar(calendarID: target.id)
                }
                deletingCalendar = nil
            }
        } message: {
            Text("This removes \"\(deletingCalendar?.title ?? "")\" and its local events from Takt.")
        }
    }

    private func accountSection(_ account: Account) -> some View {
        let syncSummary = state.accountSyncSummaries[account.id]
        let needsReauth = syncSummary?.needsReauth == true
        let errorSummary = syncSummary?.lastErrorSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasError = !(errorSummary ?? "").isEmpty
        let accountCalendars = state.calendars.filter { $0.accountID == account.id }
        let isCollapsed = collapsedAccountIDs.contains(account.id)

        return VStack(alignment: .leading, spacing: 2) {
            SidebarAccountHeaderRow(
                account: account,
                isCollapsed: isCollapsed,
                needsReauth: needsReauth,
                hasError: hasError,
                errorSummary: errorSummary,
                onToggleCollapse: {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        if isCollapsed {
                            collapsedAccountIDs.remove(account.id)
                        } else {
                            collapsedAccountIDs.insert(account.id)
                        }
                    }
                },
                onReconnect: {
                    actionDelegate.reconnectAccount(accountID: account.id)
                }
            )
            .padding(.horizontal, 8)

            if !isCollapsed {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(accountCalendars) { calendar in
                        calendarRow(calendar, isLocal: account.provider == .local)
                    }
                }
                .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
                .clipped()
            }
        }
    }

    private func calendarRow(_ calendar: CalendarSource, isLocal: Bool) -> some View {
        let isVisible = state.visibleCalendarIDs.contains(calendar.id)
        let isIsolated = state.isolatedCalendarID == calendar.id
        let swatchColor = state.color(for: calendar).color

        return SidebarCalendarRowView(
            calendar: calendar,
            swatchColor: swatchColor,
            isVisible: isVisible,
            isIsolated: isIsolated,
            isLocal: isLocal,
            onToggleVisibility: {
                let nextVisible = !isVisible
                state.setCalendarVisibility(id: calendar.id, isVisible: nextVisible)
                actionDelegate.setCalendarVisibility(calendarID: calendar.id, isVisible: nextVisible)
            },
            onIsolate: {
                state.isolateCalendar(id: calendar.id)
                for cal in state.calendars {
                    actionDelegate.setCalendarVisibility(
                        calendarID: cal.id,
                        isVisible: state.visibleCalendarIDs.contains(cal.id)
                    )
                }
            },
            onExportICS: {
                actionDelegate.exportCalendarICS(calendarID: calendar.id)
            },
            onCopyID: {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(calendar.remoteID, forType: .string)
            },
            onRename: {
                renameDraft = calendar.title
                renamingCalendar = calendar
            },
            onDelete: {
                deletingCalendar = calendar
            }
        )
        .padding(.horizontal, 8)
    }

    private var addAccountButton: some View {
        SidebarAddAccountMenu(
            onConnectGoogle: { actionDelegate.connectGoogleAccount() },
            onImportICS: { actionDelegate.importICS() },
            onNewLocalCalendar: {
                newLocalCalendarName = ""
                isShowingNewLocalCalendarPrompt = true
            }
        )
    }
}

private struct SidebarAccountHeaderRow: View {
    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let account: Account
    let isCollapsed: Bool
    let needsReauth: Bool
    let hasError: Bool
    let errorSummary: String?
    let onToggleCollapse: () -> Void
    let onReconnect: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onToggleCollapse) {
                HStack(spacing: 6) {
                    AccountInitialsAvatar(
                        name: account.displayName,
                        email: account.emailOrHandle
                    )

                    Text(account.emailOrHandle ?? account.displayName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isHovered ? theme.textPrimary.color : theme.textSecondary.color)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if needsReauth || hasError {
                        Circle()
                            .fill(needsReauth ? theme.rsvpTentative.color : theme.rsvpDeclined.color)
                            .frame(width: 5.5, height: 5.5)
                            .help(errorSummary ?? "Account needs reconnection")
                    }

                    Spacer(minLength: 2)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(theme.textMuted.color)
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .opacity(isHovered || isCollapsed ? 0.85 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isCollapsed)
                }
                .padding(.horizontal, 6)
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isCollapsed ? "Expand \(account.displayName)" : "Collapse \(account.displayName)")

            if needsReauth {
                Button(action: onReconnect) {
                    Text("Reconnect")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.rsvpTentative.color)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(theme.rsvpTentative.withOpacity(0.14).color)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 4)
                .help("Reconnect \(account.displayName)")
            }
        }
        .background(isHovered ? theme.bgHover.color : .clear)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
        .help(account.emailOrHandle ?? account.displayName)
    }
}

private struct SidebarAddAccountMenu: View {
    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onConnectGoogle: () -> Void
    let onImportICS: () -> Void
    let onNewLocalCalendar: () -> Void
    @State private var isHovered = false

    var body: some View {
        Menu {
            Button("Connect Google Calendar", action: onConnectGoogle)
            Button("Import .ics File…", action: onImportICS)
            Divider()
            Button("New Local Calendar…", action: onNewLocalCalendar)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .medium))
                Text("Add calendar account")
                    .font(.system(size: 12, weight: .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(isHovered ? theme.textPrimary.color : theme.textMuted.color)
            .padding(.horizontal, 6)
            .frame(height: 26)
            .background(isHovered ? theme.bgHover.color : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
    }
}

private struct SidebarShortcutsButton: View {
    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(isHovered ? theme.textPrimary.color : theme.textMuted.color)
                .frame(width: 26, height: 26)
                .background(isHovered ? theme.bgHover.color : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Keyboard Shortcuts")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
    }
}

private struct AccountInitialsAvatar: View {
    @Environment(\.taktTheme) private var theme
    let name: String
    let email: String?

    private var initials: String {
        let source = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !source.isEmpty {
            let parts = source.split(separator: " ")
            if parts.count >= 2 {
                return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
            }
            return String(source.prefix(1)).uppercased()
        }
        if let email, let first = email.first {
            return String(first).uppercased()
        }
        return "?"
    }

    var body: some View {
        Text(initials)
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(theme.textSecondary.color)
            .frame(width: 16, height: 16)
            .background(theme.textPrimary.withOpacity(0.08).color)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

private struct SidebarCalendarRowView: View {
    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let calendar: CalendarSource
    let swatchColor: Color
    let isVisible: Bool
    let isIsolated: Bool
    let isLocal: Bool
    let onToggleVisibility: () -> Void
    let onIsolate: () -> Void
    let onExportICS: () -> Void
    let onCopyID: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        ZStack {
            HStack(spacing: 2) {
                Button {
                    if NSEvent.modifierFlags.contains(.option) {
                        onIsolate()
                    } else {
                        onToggleVisibility()
                    }
                } label: {
                    HStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .fill(isVisible ? swatchColor : Color.clear)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                        .strokeBorder(swatchColor.opacity(isVisible ? 0 : 0.65), lineWidth: 1.5)
                                )
                            Image(systemName: "checkmark")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(Color.white)
                                .scaleEffect(isVisible ? 1 : 0.5)
                                .opacity(isVisible ? 1 : 0)
                        }
                        .frame(width: 12, height: 12)
                        .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.78), value: isVisible)

                        Text(calendar.title)
                            .font(.system(size: 12, weight: .regular))
                            .tracking(-0.08)
                            .foregroundStyle(isHovered ? theme.textPrimary.color : theme.textSecondary.color)
                            .opacity(isVisible ? 1.0 : 0.45)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 4)

                        if calendar.isReadOnly && !isHovered {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(theme.textMuted.color)
                                .opacity(0.45)
                                .help("Read-only calendar")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAction(named: isIsolated ? "Show All Calendars" : "Show Only This Calendar", onIsolate)
                .accessibilityAction(named: isVisible ? "Hide Calendar" : "Show Calendar", onToggleVisibility)
                .accessibilityAction(named: "Export .ics…", onExportICS)
                .accessibilityAction(named: "Copy Calendar ID", onCopyID)
                .conditionalAccessibilityAction(isLocal, named: "Rename…", action: onRename)
                .conditionalAccessibilityAction(isLocal, named: "Delete Calendar…", action: onDelete)

                Menu {
                    Button(isIsolated ? "Show All Calendars" : "Show Only This Calendar", action: onIsolate)
                    Button(isVisible ? "Hide Calendar" : "Show Calendar", action: onToggleVisibility)
                    Divider()
                    Button("Export .ics…", action: onExportICS)
                    Button("Copy Calendar ID", action: onCopyID)
                    if isLocal {
                        Divider()
                        Button("Rename…", action: onRename)
                        Button("Delete Calendar…", role: .destructive, action: onDelete)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(theme.textSecondary.color)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 18, height: 18)
                .opacity(isHovered ? 1 : 0)
                .allowsHitTesting(isHovered)
                .help("Calendar actions")
            }
            .padding(.horizontal, 6)
            .frame(height: 24)
            .background(isHovered ? theme.bgHover.color : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            // Native AppKit NSMenu right-click overlay
            RightClickNSMenuOverlay(buildMenu: buildContextMenu)
                .allowsHitTesting(true)
        }
        .frame(height: 24)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        let isolateItem = NSMenuItem(
            title: isIsolated ? "Show All Calendars" : "Show Only This Calendar",
            action: #selector(MenuActionTarget.invoke(_:)),
            keyEquivalent: ""
        )
        isolateItem.representedObject = MenuClosure(onIsolate)
        isolateItem.target = MenuActionTarget.shared
        menu.addItem(isolateItem)

        let toggleItem = NSMenuItem(
            title: isVisible ? "Hide Calendar" : "Show Calendar",
            action: #selector(MenuActionTarget.invoke(_:)),
            keyEquivalent: ""
        )
        toggleItem.representedObject = MenuClosure(onToggleVisibility)
        toggleItem.target = MenuActionTarget.shared
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        let exportItem = NSMenuItem(
            title: "Export .ics…",
            action: #selector(MenuActionTarget.invoke(_:)),
            keyEquivalent: ""
        )
        exportItem.representedObject = MenuClosure(onExportICS)
        exportItem.target = MenuActionTarget.shared
        menu.addItem(exportItem)

        let copyIDItem = NSMenuItem(
            title: "Copy Calendar ID",
            action: #selector(MenuActionTarget.invoke(_:)),
            keyEquivalent: ""
        )
        copyIDItem.representedObject = MenuClosure(onCopyID)
        copyIDItem.target = MenuActionTarget.shared
        menu.addItem(copyIDItem)

        if isLocal {
            menu.addItem(.separator())

            let renameItem = NSMenuItem(
                title: "Rename…",
                action: #selector(MenuActionTarget.invoke(_:)),
                keyEquivalent: ""
            )
            renameItem.representedObject = MenuClosure(onRename)
            renameItem.target = MenuActionTarget.shared
            menu.addItem(renameItem)

            let deleteItem = NSMenuItem(
                title: "Delete Calendar…",
                action: #selector(MenuActionTarget.invoke(_:)),
                keyEquivalent: ""
            )
            deleteItem.representedObject = MenuClosure(onDelete)
            deleteItem.target = MenuActionTarget.shared
            menu.addItem(deleteItem)
        }

        return menu
    }
}

private extension View {
    @ViewBuilder
    func conditionalAccessibilityAction(
        _ condition: Bool,
        named name: String,
        action: @escaping () -> Void
    ) -> some View {
        if condition {
            self.accessibilityAction(named: name, action)
        } else {
            self
        }
    }
}

private final class MenuClosure {
    let block: () -> Void
    init(_ block: @escaping () -> Void) { self.block = block }
}

@MainActor
private final class MenuActionTarget: NSObject {
    static let shared = MenuActionTarget()

    @objc func invoke(_ sender: NSMenuItem) {
        (sender.representedObject as? MenuClosure)?.block()
    }
}

/// Transparent AppKit helper that forwards right-clicks to a genuine `NSMenu`
/// while letting normal left-clicks pass straight through to SwiftUI buttons.
private struct RightClickNSMenuOverlay: NSViewRepresentable {
    let buildMenu: () -> NSMenu

    func makeNSView(context: Context) -> RightClickCatcherView {
        let view = RightClickCatcherView()
        view.buildMenu = buildMenu
        return view
    }

    func updateNSView(_ nsView: RightClickCatcherView, context: Context) {
        nsView.buildMenu = buildMenu
    }
}

private final class RightClickCatcherView: NSView {
    var buildMenu: (() -> NSMenu)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp?.currentEvent else { return nil }
        switch event.type {
        case .rightMouseDown, .rightMouseUp:
            return super.hitTest(point)
        case .leftMouseDown where event.modifierFlags.contains(.control):
            return super.hitTest(point)
        default:
            return nil
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = buildMenu?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let menu = buildMenu?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        } else {
            super.mouseDown(with: event)
        }
    }
}
