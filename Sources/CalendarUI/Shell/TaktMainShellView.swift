import CalendarCore
import SwiftUI

/// Primary 3-pane Main Window Shell for Takt (`APP_STRUCTURE.md` §4, `VISUAL_SPEC.md` §3).
/// Stage 2 plugs Worktree 1's `TimeGrid` / `Month` / `Agenda` canvas directly into `centerCanvas`
/// with zero edits to this module.
public struct TaktMainShellView<Canvas: View>: View {
    @Bindable private var state: CalendarAppState
    private let actionDelegate: any CalendarUIActionDelegate
    private let onRequestFocusGrid: (() -> Void)?
    private let centerCanvas: () -> Canvas

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var isCommandMenuVisible = false
    @State private var isShortcutsHelpVisible = false
    @State private var commandMenuInitialQuery = ""
    @State private var recentCommandIDs: [String] = []
    @State private var originalThemePreset: ThemePreset?
    @State private var lastEKeyTimestamp: Date?
    @State private var copiedEventID: UUID?
    @State private var lastUndoAction: (() -> Void)?

    public init(
        state: CalendarAppState,
        actionDelegate: any CalendarUIActionDelegate,
        onRequestFocusGrid: (() -> Void)? = nil,
        @ViewBuilder centerCanvas: @escaping () -> Canvas
    ) {
        self.state = state
        self.actionDelegate = actionDelegate
        self.onRequestFocusGrid = onRequestFocusGrid
        self.centerCanvas = centerCanvas
    }

    private var theme: TaktTheme { state.resolvedTheme }

    private var paneAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.88)
    }

    private var popoverAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.86)
    }

    private var modalTransition: AnyTransition {
        reduceMotion ? .identity : .scale(scale: 0.97).combined(with: .opacity)
    }

    public var body: some View {
        ZStack {
            shellContent

            if isCommandMenuVisible {
                commandMenuOverlay
                    .transition(modalTransition)
            }

            if isShortcutsHelpVisible {
                TaktShortcutsOverlayView(
                    theme: theme,
                    onDismiss: { isShortcutsHelpVisible = false }
                )
                .transition(modalTransition)
            }
        }
        .frame(minWidth: TaktMetrics.mainMinWidth, minHeight: TaktMetrics.mainMinHeight)
        .background(theme.bgCanvas.color)
        .background(
            TaktKeyboardMonitorView(
                isTextInputFocused: { false },
                handleEvent: handleKeyEvent
            )
        )
        .animation(paneAnimation, value: state.isSidebarVisible)
        .animation(paneAnimation, value: state.isInspectorVisible)
        .animation(popoverAnimation, value: state.editorPresentation)
        .animation(popoverAnimation, value: isCommandMenuVisible)
        .animation(popoverAnimation, value: isShortcutsHelpVisible)
        .ignoresSafeArea(.container, edges: .top)
        .background(TaktWindowChromeConfigurator(theme: theme))
        .taktTheme(theme)
        .preferredColorScheme(theme.colorScheme)
    }

    private var shellContent: some View {
        HStack(spacing: 0) {
            // Left collapsible 220 pt Sidebar
            if state.isSidebarVisible {
                TaktSidebarView(
                    state: state,
                    actionDelegate: actionDelegate,
                    onShowShortcuts: { isShortcutsHelpVisible.toggle() }
                )
                    .transition(.move(edge: .leading).combined(with: .opacity))

                verticalHairline
            }

            // Center Canvas + 48 pt Top Bar + optional 412 conflict strip + floating Popover
            VStack(spacing: 0) {
                TaktTopBarView(
                    state: state,
                    actionDelegate: actionDelegate,
                    onCreateEvent: createNewDraft,
                    onOpenCommandMenu: { openCommandMenu() }
                )

                if !state.conflicts.isEmpty {
                    conflictResolutionStrip
                        .transition(reduceMotion ? .identity : .move(edge: .top).combined(with: .opacity))
                }

                ZStack(alignment: .topTrailing) {
                    centerCanvas()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.bgCanvas.color)

                    if state.editorPresentation.isFloating {
                        floatingPopoverOverlay
                            .transition(.scale(scale: 0.98, anchor: .topTrailing).combined(with: .opacity))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Right collapsible 280 pt Docked Inspector
            if state.isInspectorVisible {
                verticalHairline

                TaktEventEditorView(
                    state: state,
                    actionDelegate: actionDelegate,
                    layoutMode: .dockedInspector,
                    onClose: {
                        withAnimation(paneAnimation) {
                            state.dismissEditor()
                            state.isInspectorVisible = false
                        }
                    }
                )
                .frame(width: TaktMetrics.inspectorWidth)
                .frame(maxHeight: .infinity)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    private var commandMenuOverlay: some View {
        let selectedEvent = state.selectedEventID.flatMap { eventID in
            state.occurrences.first(where: { $0.masterEvent.id == eventID })?.masterEvent
        }
        let selectedLink = selectedEvent?.meetingURL

        return TaktCommandMenuView(
            theme: theme,
            initialQuery: commandMenuInitialQuery,
            hasSelectedEvent: state.selectedEventID != nil,
            selectedEventTitle: selectedEvent?.title,
            selectedEventLink: selectedLink,
            selectedEventMeetingURL: selectedEvent?.meetingURL,
            calendars: state.calendars,
            visibleCalendarIDs: state.visibleCalendarIDs,
            currentThemePreset: originalThemePreset ?? state.preferences.themePreset,
            recentItemIDs: recentCommandIDs,
            occurrences: state.occurrences,
            calendarColorProvider: { eventID in
                if let event = state.occurrences.first(where: { $0.masterEvent.id == eventID })?.masterEvent {
                    return state.color(for: event).color
                }
                if let calendar = state.calendar(forID: eventID) {
                    return state.color(for: calendar).color
                }
                return theme.accent.color
            },
            onSelectOccurrence: { occ in
                state.selectedDate = occ.occurrenceStart
                state.recomputeVisibleDateRange()
                state.selectedOccurrenceID = occ.id
                state.presentEvent(id: occ.masterEvent.id)
            },
            onJumpToOccurrence: { occ in
                state.selectedDate = occ.occurrenceStart
                state.recomputeVisibleDateRange()
                state.selectedOccurrenceID = occ.id
                state.selectedEventID = occ.masterEvent.id
            },
            onJoinMeeting: { url in
                actionDelegate.openMeetingURL(url)
            },
            onToggleCalendar: { calendarID in
                let currentlyVisible = state.visibleCalendarIDs.contains(calendarID)
                state.setCalendarVisibility(id: calendarID, isVisible: !currentlyVisible)
                actionDelegate.setCalendarVisibility(calendarID: calendarID, isVisible: !currentlyVisible)
            },
            onPreviewTheme: { preset in
                if let preset {
                    if originalThemePreset == nil {
                        originalThemePreset = state.preferences.themePreset
                    }
                    state.preferences.themePreset = preset
                } else if let original = originalThemePreset {
                    state.preferences.themePreset = original
                    originalThemePreset = nil
                }
            },
            onSelectTheme: { preset in
                originalThemePreset = nil
                var updated = state.preferences
                updated.themePreset = preset
                if preset.isDark {
                    updated.lastDarkThemePreset = preset
                }
                state.preferences = updated
                actionDelegate.updatePreferences(updated)
            },
            onRecordRecent: { itemID in
                recentCommandIDs.removeAll { $0 == itemID }
                recentCommandIDs.insert(itemID, at: 0)
                if recentCommandIDs.count > 4 {
                    recentCommandIDs = Array(recentCommandIDs.prefix(4))
                }
            },
            onDuplicateSelectedEvent: {
                guard let eventID = state.selectedEventID else { return }
                if let occurrence = state.occurrences.first(where: { $0.masterEvent.id == eventID }) {
                    actionDelegate.duplicateEvent(
                        eventID: eventID,
                        startDate: occurrence.occurrenceStart.addingTimeInterval(3600),
                        endDate: occurrence.occurrenceEnd.addingTimeInterval(3600)
                    )
                } else {
                    actionDelegate.duplicateEvent(eventID: eventID, startDate: nil, endDate: nil)
                }
            },
            onCopySelectedEventLink: {
                guard let link = selectedLink else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link.absoluteString, forType: .string)
            },
            onDeleteSelectedEvent: {
                guard let eventID = state.selectedEventID,
                      let occurrence = state.occurrences.first(where: { $0.masterEvent.id == eventID }) else {
                    return
                }
                let calendar = state.calendar(forID: occurrence.masterEvent.calendarID)
                guard occurrence.masterEvent.status != .cancelled,
                      !EventEditorLogic.isReadOnly(calendar: calendar, event: occurrence.masterEvent) else {
                    return
                }
                let isRecurring = occurrence.masterEvent.rrule != nil || occurrence.masterEvent.recurringMasterID != nil
                if isRecurring {
                    state.presentEvent(id: eventID, quickLook: false)
                } else {
                    actionDelegate.deleteEvent(
                        eventID: eventID,
                        recurrenceScope: .all,
                        sendUpdates: state.preferences.defaultSendUpdates
                    )
                    state.selectedEventID = nil
                    state.dismissEditor()
                }
            },
            onDismiss: dismissCommandMenu,
            onJumpToToday: { state.jumpToToday() },
            onSelectView: { state.selectViewMode($0) },
            onCreateEvent: createNewDraft,
            onToggleSidebar: {
                withAnimation(paneAnimation) {
                    state.toggleSidebar()
                }
            },
            onToggleInspector: {
                withAnimation(paneAnimation) {
                    state.toggleInspector()
                }
            },
            onZoomIn: { state.zoomGrid(by: 1.15) },
            onZoomOut: { state.zoomGrid(by: 1.0 / 1.15) },
            onResetZoom: { state.resetGridZoom() },
            onSyncNow: { actionDelegate.syncAllNow() },
            onOpenSettings: { actionDelegate.openSettings(tab: state.activeSettingsTab) },
            onSetEventColor: { colorID in
                guard let eventID = state.selectedEventID else { return }
                let previousColorID = selectedEvent?.colorID
                actionDelegate.setEventColor(eventID: eventID, colorID: colorID)
                lastUndoAction = { [actionDelegate] in
                    actionDelegate.setEventColor(eventID: eventID, colorID: previousColorID)
                }
            }
        )
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(theme.borderSubtle.color.opacity(0.65))
            .frame(width: TaktMetrics.hairlineWidth(scale: displayScale))
            .frame(maxHeight: .infinity)
    }

    private var floatingPopoverOverlay: some View {
        let isQuickLook: Bool = {
            if case .quickLook = state.editorPresentation { return true }
            return false
        }()

        return TaktEventPopoverView(
            state: state,
            actionDelegate: actionDelegate,
            isQuickLook: isQuickLook,
            onClose: {
                withAnimation(popoverAnimation) {
                    state.dismissEditor()
                }
            },
            onDockToInspector: {
                withAnimation(paneAnimation) {
                    state.dockPopoverToInspector()
                }
            }
        )
        .padding(.top, 12)
        .padding(.trailing, 16)
    }

    @ViewBuilder
    private var conflictResolutionStrip: some View {
        if let conflict = state.conflicts.first {
            let extraCount = max(0, state.conflicts.count - 1)

            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.rsvpTentative.color)

                Text(
                    extraCount > 0
                        ? "Sync conflict on \"\(conflict.eventTitle)\" (+\(extraCount) more)"
                        : "Sync conflict on \"\(conflict.eventTitle)\""
                )
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.textPrimary.color)
                .lineLimit(1)
                .truncationMode(.tail)

                Spacer(minLength: 8)

                Button("Re-apply mine") {
                    actionDelegate.reapplyConflict(conflictID: conflict.id)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.accent.color)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(theme.bgElevated.color)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .fixedSize(horizontal: true, vertical: false)

                Button("Dismiss") {
                    actionDelegate.dismissConflict(conflictID: conflict.id)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.textSecondary.color)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(theme.bgHover.color)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(theme.bgElevated.color)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.rsvpTentative.withOpacity(0.32).color, lineWidth: TaktMetrics.hairlineWidth(scale: displayScale))
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: Color.black.opacity(0.14), radius: 8, x: 0, y: 3)
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
    }

    // MARK: - Actions & Keyboard Handling

    private func createNewDraft() {
        guard let draft = EventEditorLogic.makeNewDraft(
            selectedDate: state.selectedDate,
            calendars: state.calendars,
            accounts: state.accounts,
            visibleCalendarIDs: state.visibleCalendarIDs,
            defaultDurationMinutes: state.preferences.defaultEventDurationMinutes,
            defaultReminderMinutes: state.preferences.defaultReminderMinutes
        ) else {
            return
        }
        state.activeDraft = draft
        if state.isInspectorVisible {
            state.editorPresentation = .inspector(eventID: nil)
        } else {
            state.editorPresentation = .popover(eventID: nil)
        }
    }

    private func openCommandMenu(initialQuery: String = "") {
        commandMenuInitialQuery = initialQuery
        isCommandMenuVisible = true
    }

    private func dismissCommandMenu() {
        if let original = originalThemePreset {
            state.preferences.themePreset = original
            originalThemePreset = nil
        }
        isCommandMenuVisible = false
        commandMenuInitialQuery = ""
        if !state.editorPresentation.isFloating && state.activeDraft == nil {
            onRequestFocusGrid?()
        }
    }

    private func applyRSVP(_ status: AttendeeResponseStatus) -> Bool {
        guard let eventID = state.selectedEventID,
              state.attendeesByEventID[eventID]?.contains(where: \.isSelf) == true else {
            return false
        }
        actionDelegate.updateEventRSVP(eventID: eventID, status: status)
        return true
    }

    private func copyAvailabilitySnippet() {
        let timeZone = TimeZone.current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let now = Date()
        let dayStart = calendar.startOfDay(for: state.selectedDate)
        let workStart = calendar.date(byAdding: .hour, value: 9, to: dayStart) ?? dayStart
        let workEnd = calendar.date(byAdding: .hour, value: 18, to: dayStart) ?? workStart
        let windowStart = calendar.isDate(state.selectedDate, inSameDayAs: now)
            ? max(workStart, now)
            : workStart
        guard windowStart < workEnd else { return }

        let busy = state.visibleOccurrences
            .filter { !$0.masterEvent.isAllDay && $0.occurrenceEnd > windowStart && $0.occurrenceStart < workEnd }
            .sorted { $0.occurrenceStart < $1.occurrenceStart }

        var freeSlots: [(Date, Date)] = []
        var cursor = windowStart
        for occurrence in busy {
            if occurrence.occurrenceStart > cursor {
                freeSlots.append((cursor, min(occurrence.occurrenceStart, workEnd)))
            }
            if occurrence.occurrenceEnd > cursor {
                cursor = min(occurrence.occurrenceEnd, workEnd)
            }
        }
        if cursor < workEnd {
            freeSlots.append((cursor, workEnd))
        }
        guard !freeSlots.isEmpty else { return }

        let text = freeSlots
            .map { AvailabilityFormatter.format(startDate: $0.0, endDate: $0.1, timeZone: timeZone) }
            .joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func handleKeyEvent(_ keyEvent: TaktKeyEvent) -> Bool {
        let isTextFocused = TaktKeyboardMonitorView.Coordinator.isFirstResponderTextInput(in: NSApp?.keyWindow)
        let lower = keyEvent.key.lowercased()

        if isShortcutsHelpVisible || isCommandMenuVisible {
            lastEKeyTimestamp = nil
            guard let action = TaktKeyboardRouter.resolve(
                event: keyEvent,
                isTextInputFocused: isTextFocused,
                isInspectorVisible: state.isInspectorVisible,
                hasSelectedEvent: state.selectedEventID != nil
            ) else {
                return false
            }
            switch action {
            case .escape:
                if isShortcutsHelpVisible {
                    isShortcutsHelpVisible = false
                } else {
                    dismissCommandMenu()
                }
                return true
            case .openCommandMenu:
                guard keyEvent.command && lower == "k" else { return false }
                isShortcutsHelpVisible = false
                if isCommandMenuVisible {
                    dismissCommandMenu()
                } else {
                    openCommandMenu()
                }
                return true
            case .toggleShortcutsHelp:
                if isCommandMenuVisible {
                    dismissCommandMenu()
                }
                isShortcutsHelpVisible.toggle()
                return true
            default:
                return false
            }
        }

        // Chord shortcut: `E` then `C` (within ~1.0s) opens Command Menu filtered to "color".
        if !isTextFocused,
           !isCommandMenuVisible,
           keyEvent.hasNoModifiersExceptShift,
           !keyEvent.shift,
           !keyEvent.isRepeat,
           state.selectedEventID != nil {
            if lower == "e" {
                lastEKeyTimestamp = Date()
                return true
            }
            if lower == "c", let lastE = lastEKeyTimestamp, Date().timeIntervalSince(lastE) <= 1.0 {
                lastEKeyTimestamp = nil
                openCommandMenu(initialQuery: "color")
                return true
            }
        }
        if !keyEvent.isRepeat {
            lastEKeyTimestamp = nil
        }

        guard let action = TaktKeyboardRouter.resolve(
            event: keyEvent,
            isTextInputFocused: isTextFocused,
            isInspectorVisible: state.isInspectorVisible,
            hasSelectedEvent: state.selectedEventID != nil
        ) else {
            return false
        }

        switch action {
        case .openCommandMenu:
            isShortcutsHelpVisible = false
            if isCommandMenuVisible {
                dismissCommandMenu()
            } else {
                openCommandMenu()
            }
        case .toggleShortcutsHelp:
            if isCommandMenuVisible {
                dismissCommandMenu()
            }
            isShortcutsHelpVisible.toggle()
        case .copySelectedEvent:
            guard let eventID = state.selectedEventID else { return false }
            copiedEventID = eventID
        case .pasteEvent:
            guard let copiedID = copiedEventID else { return false }
            if let occurrence = state.occurrences.first(where: { $0.masterEvent.id == copiedID }) {
                let shiftedStart = occurrence.occurrenceStart.addingTimeInterval(3600)
                let shiftedEnd = occurrence.occurrenceEnd.addingTimeInterval(3600)
                actionDelegate.duplicateEvent(
                    eventID: copiedID,
                    startDate: shiftedStart,
                    endDate: shiftedEnd
                )
            } else {
                actionDelegate.duplicateEvent(eventID: copiedID, startDate: nil, endDate: nil)
            }
        case .undo:
            if let undo = lastUndoAction {
                lastUndoAction = nil
                undo()
            }
        case let .selectView(mode):
            state.selectViewMode(mode)
        case .jumpToToday:
            state.jumpToToday()
        case let .stepPeriod(delta):
            state.stepPeriod(by: delta)
        case let .slideDays(delta):
            state.slideDays(by: delta)
        case let .selectNextEvent(delta):
            var orderedIDs: [UUID] = []
            var seen: Set<UUID> = []
            let sorted = state.visibleOccurrences.sorted { $0.occurrenceStart < $1.occurrenceStart }
            for occurrence in sorted where seen.insert(occurrence.masterEvent.id).inserted {
                orderedIDs.append(occurrence.masterEvent.id)
            }
            guard !orderedIDs.isEmpty else { return false }
            let nextIndex: Int
            if let currentID = state.selectedEventID, let currentIndex = orderedIDs.firstIndex(of: currentID) {
                let count = orderedIDs.count
                nextIndex = (currentIndex + delta + count) % count
            } else {
                nextIndex = delta >= 0 ? 0 : orderedIDs.count - 1
            }
            state.presentEvent(id: orderedIDs[nextIndex])
        case .createEvent:
            createNewDraft()
        case .editSelectedEvent:
            if let eventID = state.selectedEventID {
                state.presentEvent(id: eventID, quickLook: false)
            }
        case .toggleQuickLook:
            if case .quickLook = state.editorPresentation {
                state.dismissEditor()
            } else if let eventID = state.selectedEventID, !state.isInspectorVisible {
                state.presentEvent(id: eventID, quickLook: true)
            }
        case .rsvpYes:
            return applyRSVP(.accepted)
        case .rsvpNo:
            return applyRSVP(.declined)
        case .rsvpMaybe:
            return applyRSVP(.tentative)
        case .copyAvailability:
            copyAvailabilitySnippet()
        case .openTimeZoneMenu:
            openCommandMenu(initialQuery: "time")
        case .deleteSelectedEvent:
            guard let eventID = state.selectedEventID,
                  let occurrence = state.occurrences.first(where: { $0.masterEvent.id == eventID }) else {
                return false
            }
            let calendar = state.calendar(forID: occurrence.masterEvent.calendarID)
            guard occurrence.masterEvent.status != .cancelled,
                  !EventEditorLogic.isReadOnly(calendar: calendar, event: occurrence.masterEvent) else {
                return true
            }
            let isRecurring = occurrence.masterEvent.rrule != nil || occurrence.masterEvent.recurringMasterID != nil
            if isRecurring {
                // Open editor so user can confirm recurrence scope safely.
                state.presentEvent(id: eventID, quickLook: false)
            } else {
                actionDelegate.deleteEvent(
                    eventID: eventID,
                    recurrenceScope: .all,
                    sendUpdates: state.preferences.defaultSendUpdates
                )
                state.selectedEventID = nil
                state.dismissEditor()
            }
        case .toggleSidebar:
            withAnimation(paneAnimation) {
                state.toggleSidebar()
            }
        case .toggleInspector:
            withAnimation(paneAnimation) {
                state.toggleInspector()
            }
        case .zoomIn:
            state.zoomGrid(by: 1.15)
        case .zoomOut:
            state.zoomGrid(by: 1.0 / 1.15)
        case .resetZoom:
            state.resetGridZoom()
        case .syncNow:
            actionDelegate.syncAllNow()
        case .openSettings:
            actionDelegate.openSettings(tab: state.activeSettingsTab)
        case .escape:
            if isShortcutsHelpVisible {
                isShortcutsHelpVisible = false
                return true
            }
            if isCommandMenuVisible {
                dismissCommandMenu()
                return true
            }
            let outcome = TaktKeyboardRouter.resolveEscape(
                hasActiveDragOrInlineEdit: false,
                hasFloatingEditorOrDraft: state.editorPresentation.isFloating || state.activeDraft != nil,
                hasSelectedEvent: state.selectedEventID != nil
            )
            switch outcome {
            case .cancelDragOrInlineEdit:
                onRequestFocusGrid?()
            case .dismissEditorOrDraft:
                withAnimation(popoverAnimation) {
                    state.dismissEditor()
                }
            case .deselectEvent:
                state.selectedEventID = nil
                if case .inspector = state.editorPresentation {
                    state.editorPresentation = .inspector(eventID: nil)
                }
            case .focusGrid:
                onRequestFocusGrid?()
            }
        }
        return true
    }
}

/// Configures the hosting `NSWindow` for seamless full-size content under a transparent
/// hidden titlebar so macOS does not paint a solid gray titlebar strip above `TaktTopBarView`.
public struct TaktWindowChromeConfigurator: NSViewRepresentable {
    public let theme: TaktTheme

    public init(theme: TaktTheme) {
        self.theme = theme
    }

    public func makeNSView(context: Context) -> ChromeConfiguratorView {
        let view = ChromeConfiguratorView()
        view.theme = theme
        return view
    }

    public func updateNSView(_ nsView: ChromeConfiguratorView, context: Context) {
        nsView.theme = theme
        nsView.applyWindowChrome()
    }

    @MainActor
    public final class ChromeConfiguratorView: NSView {
        var theme: TaktTheme = .taktDark
        private weak var configuredWindow: NSWindow?
        private var configuredTheme: TaktTheme?

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyWindowChrome()
        }

        func applyWindowChrome() {
            guard let window else {
                configuredWindow = nil
                configuredTheme = nil
                return
            }
            guard configuredWindow !== window || configuredTheme != theme else {
                return
            }
            if !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            window.toolbar = nil
            window.isMovableByWindowBackground = false
            window.backgroundColor = theme.bgCanvas.nsColor
            window.appearance = theme.nsAppearance
            configuredWindow = window
            configuredTheme = theme
        }
    }
}
