import AppKit
import CalendarCore
import SwiftUI

/// Presentation style for `TaktEventEditorView`.
public enum EventEditorLayoutMode: Equatable, Sendable {
    case dockedInspector
    case floatingPopover
    case quickLook
}

/// Hybrid Event Editor used inside both the docked `280 pt` Right Inspector
/// and the floating `300 pt` Event Popover / Quick-Look (`VISUAL_SPEC.md` §9).
public struct TaktEventEditorView: View {
    @Bindable private var state: CalendarAppState
    private let actionDelegate: any CalendarUIActionDelegate
    public let layoutMode: EventEditorLayoutMode
    public let onClose: () -> Void
    public let onDockToInspector: (() -> Void)?

    @State private var draft: EventDraft?
    @State private var originalDraft: EventDraft?
    @State private var newGuestEmail = ""
    @State private var isShowingDatePicker = false
    @State private var isShowingTimeZonePicker = false
    @State private var timeZoneSearch = ""
    @State private var isShowingCustomRRULE = false
    @State private var isShowingDurationChips = false
    @State private var isMoreOptionsExpanded = false
    @State private var validationMessage: String?
    @State private var copiedLink = false

    // Pending confirmation dialogs
    @State private var pendingAction: PendingEditorAction?
    @State private var selectedRecurrenceScope: RecurrenceEditScopeOption = .this
    @State private var selectedSendUpdates: SendUpdatesPreference = .none
    @State private var isShowingRecurringDialog = false
    @State private var isShowingSendUpdatesDialog = false
    @State private var isShowingDeleteConfirm = false

    @FocusState private var isTitleFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        state: CalendarAppState,
        actionDelegate: any CalendarUIActionDelegate,
        layoutMode: EventEditorLayoutMode = .dockedInspector,
        onClose: @escaping () -> Void,
        onDockToInspector: (() -> Void)? = nil
    ) {
        self.state = state
        self.actionDelegate = actionDelegate
        self.layoutMode = layoutMode
        self.onClose = onClose
        self.onDockToInspector = onDockToInspector
    }

    private enum PendingEditorAction {
        case save
        case delete
    }

    private var theme: TaktTheme { state.resolvedTheme }

    private var activeOccurrence: EventOccurrence? {
        guard let eventID = state.editorPresentation.eventID ?? state.selectedEventID else { return nil }
        if let originalStart = draft?.originalOccurrenceStart,
           draft?.existingEventID == eventID,
           let exactMatch = state.occurrences.first(where: {
               $0.masterEvent.id == eventID && abs($0.occurrenceStart.timeIntervalSince(originalStart)) < 1.0
           }) {
            return exactMatch
        }
        return state.occurrences.first { $0.masterEvent.id == eventID }
    }

    private var activeCalendar: CalendarSource? {
        guard let calID = draft?.calendarID ?? activeOccurrence?.masterEvent.calendarID else { return nil }
        return state.calendar(forID: calID)
    }

    private var isReadOnly: Bool {
        if layoutMode == .quickLook { return true }
        return EventEditorLogic.isReadOnly(calendar: activeCalendar, event: activeOccurrence?.masterEvent)
    }

    private var isRecurring: Bool {
        let rrule = activeOccurrence?.masterEvent.rrule ?? draft?.rrule
        return (rrule != nil && !(rrule?.isEmpty ?? true)) || activeOccurrence?.masterEvent.recurringMasterID != nil
    }

    private var isFirstOccurrence: Bool {
        guard let occ = activeOccurrence else { return true }
        return abs(occ.occurrenceStart.timeIntervalSince(occ.masterEvent.startDate)) < 1.0
    }

    private var didEditRRULE: Bool {
        draft?.rrule != originalDraft?.rrule
    }

    private var isDirty: Bool {
        guard let draft, let originalDraft else { return false }
        return EventEditorLogic.isDirty(draft: draft, original: originalDraft)
    }

    private var primaryCTAForeground: Color {
        theme.accent.contrastRatio(with: .white) >= 3.2
            ? TaktColor.white.color
            : theme.todayText.color
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let currentDraft = draft {
                let draftBinding = safeDraftBinding(fallback: currentDraft)
                topActionRow(draft: draftBinding)

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 11) {
                        // 1. Event Title
                        titleSection(draft: draftBinding)

                        // Inline event color swatch row (single-click override)
                        if !isReadOnly {
                            inlineColorSwatchRow(draft: draftBinding)
                        }

                        sectionDivider

                        // 2. Date & Time Block
                        dateTimeSection(draft: draftBinding)

                        sectionDivider

                        // 3. Conferencing / Video Link
                        conferencingSection(draft: draftBinding)

                        // 4. Location
                        locationSection(draft: draftBinding)

                        sectionDivider

                        // 5. Participants & RSVP
                        participantsSection(draft: draftBinding)

                        // 6. Links / Attachments (shown when URLs exist)
                        let links = EventEditorLogic.extractURLs(
                            location: draftBinding.wrappedValue.location,
                            notes: draftBinding.wrappedValue.notes
                        )
                        if !links.isEmpty {
                            sectionDivider
                            linksSection(links: links)
                        }

                        sectionDivider

                        // 7. Description / Notes
                        notesSection(draft: draftBinding)

                        sectionDivider

                        // 8. Metadata Footer (inline in Docked Inspector, behind disclosure in Popover)
                        metadataSection(draft: draftBinding)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .id(currentDraft.existingEventID?.uuidString ?? currentDraft.id.uuidString)
                    .transition(.opacity)
                }
                .animation(
                    reduceMotion ? nil : .easeInOut(duration: 0.16),
                    value: currentDraft.existingEventID?.uuidString ?? currentDraft.id.uuidString
                )

                if let validationMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 11))
                        Text(validationMessage)
                            .font(.system(size: 11, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(theme.nowLine.color)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(theme.nowLine.withOpacity(0.10).color)
                }

                // Bottom draft commit bar (zero phantom events until saved)
                if !isReadOnly && (draftBinding.wrappedValue.existingEventID == nil || isDirty) {
                    saveBar(draft: draftBinding.wrappedValue)
                }
            } else {
                emptyInspectorState
            }
        }
        .background(theme.bgSidebar.color)
        .onAppear {
            loadActiveDraft()
        }
        .onChange(of: state.editorPresentation) { _, _ in
            loadActiveDraft()
        }
        .onChange(of: state.activeDraft) { _, newDraft in
            if let newDraft,
               newDraft.id != draft?.id,
               newDraft.existingEventID == state.editorPresentation.eventID {
                clearTransientDialogs()
                draft = newDraft
                originalDraft = newDraft
                selectedSendUpdates = state.preferences.defaultSendUpdates
                validationMessage = nil
                isTitleFocused = newDraft.existingEventID == nil && layoutMode != .quickLook
            } else if newDraft == nil && draft?.existingEventID == nil && state.editorPresentation.eventID == nil {
                clearTransientDialogs()
                draft = nil
                originalDraft = nil
                validationMessage = nil
            }
        }
        .onChange(of: state.calendars) { _, newCalendars in
            guard let current = draft else { return }
            if !newCalendars.contains(where: { $0.id == current.calendarID }) {
                clearTransientDialogs()
                validationMessage = "This calendar is no longer available. Choose another calendar to save."
            }
        }
        .onChange(of: draft == nil) { _, isNil in
            if isNil {
                clearTransientDialogs()
            }
        }
        .onChange(of: state.attendeesByEventID) { _, newMap in
            guard let eventID = draft?.existingEventID,
                  let fetched = newMap[eventID],
                  draft?.attendees == originalDraft?.attendees,
                  fetched != originalDraft?.attendees else {
                return
            }
            draft?.attendees = fetched
            originalDraft?.attendees = fetched
        }
        .confirmationDialog(
            pendingAction == .delete ? "Delete Recurring Event" : "Save Recurring Event",
            isPresented: $isShowingRecurringDialog,
            titleVisibility: .visible
        ) {
            let options = EventEditorLogic.recurringScopeOptions(
                isRecurring: isRecurring,
                isFirstOccurrence: isFirstOccurrence,
                didEditRRULE: didEditRRULE,
                isDelete: pendingAction == .delete
            )
            ForEach(options, id: \.self) { option in
                Button(
                    pendingAction == .delete ? "Delete \(option.displayName.lowercased())" : option.displayName,
                    role: pendingAction == .delete ? .destructive : nil
                ) {
                    selectedRecurrenceScope = option
                    proceedAfterRecurringScope()
                }
            }
            Button("Cancel", role: .cancel) {
                pendingAction = nil
            }
        } message: {
            Text(
                pendingAction == .delete
                    ? "Choose which occurrences of this series to delete."
                    : "Choose which occurrences of this series to update."
            )
        }
        .confirmationDialog(
            pendingAction == .delete ? "Send cancellation emails?" : "Send update emails to guests?",
            isPresented: $isShowingSendUpdatesDialog,
            titleVisibility: .visible
        ) {
            Button("Send") {
                selectedSendUpdates = .all
                executePendingAction()
            }
            Button("Don't send") {
                selectedSendUpdates = .none
                executePendingAction()
            }
            Button("Cancel", role: .cancel) {
                pendingAction = nil
            }
        } message: {
            Text("Guests on this event will be notified according to your selection.")
        }
        .alert("Delete Event?", isPresented: $isShowingDeleteConfirm) {
            Button("Cancel", role: .cancel) {
                pendingAction = nil
            }
            Button("Delete", role: .destructive) {
                executePendingAction()
            }
        } message: {
            let trimmedTitle = draft?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Text("This removes \"\(trimmedTitle.isEmpty ? "this event" : trimmedTitle)\" from your calendar.")
        }
    }

    // MARK: - Top Action Row (32 pt)

    private func topActionRow(draft: Binding<EventDraft>) -> some View {
        HStack(spacing: 6) {
            calendarPickerPill(draft: draft)

            Spacer(minLength: 4)

            if layoutMode != .dockedInspector, let onDockToInspector {
                EditorHeaderIconButton(
                    systemImage: "rectangle.righthalf.inset.filled",
                    helpText: "Dock to Right Panel",
                    action: onDockToInspector
                )
            }

            if !isReadOnly, draft.wrappedValue.existingEventID != nil {
                EditorHeaderIconButton(
                    systemImage: "trash",
                    helpText: "Delete Event (Delete)",
                    tint: theme.textSecondary.color
                ) {
                    beginDelete()
                }
            }

            if layoutMode != .quickLook,
               let eventID = draft.wrappedValue.existingEventID {
                EditorHeaderIconButton(
                    systemImage: "square.and.arrow.up",
                    helpText: "Export .ics…"
                ) {
                    actionDelegate.exportEventICS(eventID: eventID)
                }
            }

            EditorHeaderIconButton(
                systemImage: "xmark",
                symbolSize: 10.5,
                helpText: "Close (Esc)",
                action: handleClose
            )
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(theme.bgSidebar.color)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.borderSubtle.color)
                .frame(height: TaktMetrics.hairlineWidth())
        }
    }

    private func calendarPickerPill(draft: Binding<EventDraft>) -> some View {
        let cal = activeCalendar
        let swatch = cal.map { state.color(for: $0).color } ?? theme.eventPalette.blue.color
        let writableCalendars = state.calendars.filter { !$0.isReadOnly && !$0.accessRole.isReadOnly }

        return Group {
            if isReadOnly || writableCalendars.count <= 1 {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(swatch)
                        .frame(width: 9, height: 9)
                    Text(cal?.title ?? "Calendar")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.textSecondary.color)
                        .lineLimit(1)
                    if isReadOnly {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(theme.textMuted.color)
                        Text("Read-only")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(theme.textMuted.color)
                    }
                }
                .padding(.horizontal, 7)
                .frame(height: 22)
                .background(theme.bgElevated.color)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            } else {
                Menu {
                    ForEach(writableCalendars) { candidate in
                        let candidateColor = state.color(for: candidate).color
                        Button {
                            draft.wrappedValue.calendarID = candidate.id
                        } label: {
                            HStack(spacing: 6) {
                                Image(nsImage: Self.calendarSwatchImage(color: NSColor(candidateColor)))
                                Text(candidate.title)
                                if candidate.id == draft.wrappedValue.calendarID {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(swatch)
                            .frame(width: 9, height: 9)
                        Text(cal?.title ?? "Calendar")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.textPrimary.color)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(theme.textMuted.color)
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background(theme.bgElevated.color)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
    }

    private static let googleEventColorOptions: [(id: String, name: String)] = [
        ("1", "Lavender"),
        ("2", "Sage"),
        ("3", "Grape"),
        ("4", "Flamingo"),
        ("5", "Banana"),
        ("6", "Tangerine"),
        ("7", "Peacock"),
        ("8", "Graphite"),
        ("9", "Blueberry"),
        ("10", "Basil"),
        ("11", "Tomato")
    ]

    private func inlineColorSwatchRow(draft: Binding<EventDraft>) -> some View {
        let calColor = activeCalendar.map { state.color(for: $0).color } ?? theme.eventPalette.blue.color
        let selectedID = draft.wrappedValue.colorID?.trimmingCharacters(in: .whitespacesAndNewlines)

        return HStack(spacing: 4) {
            colorSwatchDot(
                color: calColor,
                isSelected: selectedID == nil || selectedID?.isEmpty == true,
                helpText: "Calendar default"
            ) {
                draft.wrappedValue.colorID = nil
            }

            ForEach(Self.googleEventColorOptions, id: \.id) { option in
                let resolved = theme.resolveColor(
                    googleColorID: option.id,
                    isEvent: true,
                    originalHex: TaktColorSlot.googleEventHex(for: option.id),
                    useOriginalGoogleColors: state.preferences.useOriginalGoogleColors
                ).color
                colorSwatchDot(
                    color: resolved,
                    isSelected: selectedID == option.id,
                    helpText: option.name
                ) {
                    draft.wrappedValue.colorID = selectedID == option.id ? nil : option.id
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private static func calendarSwatchImage(color: NSColor) -> NSImage {
        let size = NSSize(width: 10, height: 10)
        let image = NSImage(size: size, flipped: false) { rect in
            color.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 2.5, yRadius: 2.5).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    private func colorSwatchDot(
        color: Color,
        isSelected: Bool,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .frame(width: 11, height: 11)
                .padding(2)
                .overlay {
                    if isSelected {
                        Circle()
                            .strokeBorder(theme.textPrimary.color.opacity(0.85), lineWidth: 1.5)
                    }
                }
                .scaleEffect(isSelected ? 1.15 : 1.0)
                .animation(
                    reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.72),
                    value: isSelected
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel(helpText)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - 1. Title

    private func titleSection(draft: Binding<EventDraft>) -> some View {
        HStack(spacing: 6) {
            if isReadOnly {
                Text(draft.wrappedValue.title.isEmpty ? "(No title)" : draft.wrappedValue.title)
                    .font(TaktTypography.inspectorTitleFont)
                    .tracking(-0.22)
                    .foregroundStyle(theme.textPrimary.color)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("New event", text: draft.title)
                    .textFieldStyle(.plain)
                    .font(TaktTypography.inspectorTitleFont)
                    .tracking(-0.22)
                    .foregroundStyle(theme.textPrimary.color)
                    .focused($isTitleFocused)
                    .onSubmit {
                        beginSave()
                    }
            }
        }
    }

    // MARK: - 2. Date & Time Block

    private func dateTimeSection(draft: Binding<EventDraft>) -> some View {
        let tz = TimeZone(identifier: draft.wrappedValue.timeZoneID) ?? .current
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz

        let startMinutes = minutesFromMidnight(for: draft.wrappedValue.startDate, calendar: cal)
        let endMinutes = minutesFromMidnight(for: draft.wrappedValue.endDate, calendar: cal)
        let durationMinutes = max(0, Int(draft.wrappedValue.endDate.timeIntervalSince(draft.wrappedValue.startDate) / 60))

        let startMinutesBinding = Binding<Int>(
            get: { startMinutes },
            set: { newStart in
                let oldDuration = max(900, draft.wrappedValue.endDate.timeIntervalSince(draft.wrappedValue.startDate))
                if let updatedStart = setTime(minutes: newStart, on: draft.wrappedValue.startDate, calendar: cal) {
                    draft.wrappedValue.startDate = updatedStart
                    draft.wrappedValue.endDate = updatedStart.addingTimeInterval(oldDuration)
                    isShowingDurationChips = true
                }
            }
        )

        let endMinutesBinding = Binding<Int>(
            get: { endMinutes },
            set: { newEnd in
                if let updatedEnd = setTime(minutes: newEnd, on: draft.wrappedValue.startDate, calendar: cal) {
                    if updatedEnd <= draft.wrappedValue.startDate {
                        draft.wrappedValue.endDate = cal.date(byAdding: .day, value: 1, to: updatedEnd)
                            ?? updatedEnd.addingTimeInterval(86_400)
                    } else {
                        draft.wrappedValue.endDate = updatedEnd
                    }
                    isShowingDurationChips = true
                }
            }
        )

        return VStack(alignment: .leading, spacing: 8) {
            // Row 1: Clock + Date + Start/End TimeComboBoxes + Duration
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "clock")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted.color)
                    .frame(width: 14)

                Button {
                    isShowingDatePicker.toggle()
                } label: {
                    Text(formatShortDate(draft.wrappedValue.startDate, timeZone: tz))
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.textPrimary.color)
                        .padding(.horizontal, 6)
                        .frame(height: 24)
                        .background(theme.bgElevated.color)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isReadOnly)
                .popover(isPresented: $isShowingDatePicker, arrowEdge: .bottom) {
                    DatePicker(
                        "Date",
                        selection: Binding(
                            get: { draft.wrappedValue.startDate },
                            set: { newDate in
                                if draft.wrappedValue.isAllDay {
                                    let oldStart = cal.startOfDay(for: draft.wrappedValue.startDate)
                                    let oldEnd = cal.startOfDay(for: draft.wrappedValue.endDate)
                                    let daySpan = max(1, cal.dateComponents([.day], from: oldStart, to: oldEnd).day ?? 1)
                                    let newStart = cal.startOfDay(for: newDate)
                                    draft.wrappedValue.startDate = newStart
                                    draft.wrappedValue.endDate = cal.date(byAdding: .day, value: daySpan, to: newStart)
                                        ?? newStart.addingTimeInterval(Double(daySpan) * 86_400)
                                } else {
                                    let duration = draft.wrappedValue.endDate.timeIntervalSince(draft.wrappedValue.startDate)
                                    draft.wrappedValue.startDate = newDate
                                    draft.wrappedValue.endDate = newDate.addingTimeInterval(duration)
                                }
                                isShowingDatePicker = false
                            }
                        ),
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .padding(10)
                    .background(theme.bgSidebar.color)
                    .taktTheme(theme)
                    .preferredColorScheme(theme.colorScheme)
                }

                Spacer(minLength: 0)

                if !draft.wrappedValue.isAllDay {
                    Text(TaktTimeParser.formatDuration(minutes: durationMinutes))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.textMuted.color)
                }
            }

            if !draft.wrappedValue.isAllDay {
                HStack(spacing: 5) {
                    Spacer().frame(width: 14)
                    TimeComboBox(
                        minutesFromMidnight: startMinutesBinding,
                        uses24Hour: state.effectiveUses24HourTime,
                        isEndTime: false,
                        isDisabled: isReadOnly,
                        timeZone: tz
                    )
                    Text("→")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted.color)
                    TimeComboBox(
                        minutesFromMidnight: endMinutesBinding,
                        uses24Hour: state.effectiveUses24HourTime,
                        isEndTime: true,
                        referenceStartMinutes: startMinutes,
                        isDisabled: isReadOnly,
                        timeZone: tz
                    )
                }

                if tz.secondsFromGMT(for: draft.wrappedValue.startDate)
                    != TimeZone.current.secondsFromGMT(for: draft.wrappedValue.startDate) {
                    let localTZ = TimeZone.current
                    let timeFmt = state.effectiveUses24HourTime ? "HH:mm" : "h:mm a"
                    let localStart = TaktGridFormatting.formattedDate(
                        draft.wrappedValue.startDate,
                        format: timeFmt,
                        timeZone: localTZ
                    )
                    let localEnd = TaktGridFormatting.formattedDate(
                        draft.wrappedValue.endDate,
                        format: timeFmt,
                        timeZone: localTZ
                    )
                    let abbr = localTZ.abbreviation(for: draft.wrappedValue.startDate) ?? ""
                    HStack(spacing: 4) {
                        Spacer().frame(width: 14)
                        Text("\(localStart) → \(localEnd) \(abbr) (your time)")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(theme.textMuted.color)
                            .lineLimit(1)
                    }
                }

                if isShowingDurationChips && !isReadOnly {
                    HStack(spacing: 4) {
                        Spacer().frame(width: 14)
                        ForEach([15, 30, 60, 120], id: \.self) { minutes in
                            Button(TaktTimeParser.formatDuration(minutes: minutes)) {
                                draft.wrappedValue.endDate = draft.wrappedValue.startDate
                                    .addingTimeInterval(TimeInterval(minutes * 60))
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(
                                durationMinutes == minutes ? theme.accent.color : theme.textSecondary.color
                            )
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(
                                durationMinutes == minutes ? theme.bgSelection.color : theme.bgElevated.color
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                    }
                }
            }

            // Row 2: All-day toggle + Timezone pill + Repeat selector
            HStack(spacing: 8) {
                Spacer().frame(width: 14)

                Toggle(
                    "All-day",
                    isOn: Binding(
                        get: { draft.wrappedValue.isAllDay },
                        set: { newValue in
                            draft.wrappedValue = EventEditorLogic.convertDraft(
                                draft.wrappedValue,
                                toAllDay: newValue,
                                defaultDurationMinutes: state.preferences.defaultEventDurationMinutes
                            )
                        }
                    )
                )
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textSecondary.color)
                    .disabled(isReadOnly)

                Spacer(minLength: 4)

                Button {
                    isShowingTimeZonePicker.toggle()
                } label: {
                    Text(tz.abbreviation(for: draft.wrappedValue.startDate) ?? "UTC")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(theme.textSecondary.color)
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                        .background(theme.bgElevated.color)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isReadOnly)
                .popover(isPresented: $isShowingTimeZonePicker, arrowEdge: .bottom) {
                    timeZonePickerPopover(draft: draft)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "repeat")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted.color)
                    .frame(width: 14)

                if isReadOnly {
                    Text(EventEditorLogic.describeRRULE(draft.wrappedValue.rrule))
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary.color)
                } else {
                    Menu {
                        ForEach(
                            EventEditorLogic.repeatPresets(
                                for: draft.wrappedValue.startDate,
                                timeZoneID: draft.wrappedValue.timeZoneID
                            ),
                            id: \.label
                        ) { preset in
                            Button(preset.label) {
                                draft.wrappedValue.rrule = preset.rrule
                            }
                        }
                        Divider()
                        Button("Custom…") {
                            isShowingCustomRRULE = true
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(EventEditorLogic.describeRRULE(draft.wrappedValue.rrule))
                                .font(.system(size: 12))
                                .foregroundStyle(theme.textSecondary.color)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(theme.textMuted.color)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .popover(isPresented: $isShowingCustomRRULE, arrowEdge: .bottom) {
                        CustomRRULEBuilderView(
                            startDate: draft.wrappedValue.startDate,
                            currentRRULE: draft.wrappedValue.rrule,
                            onApply: { newRRULE in
                                draft.wrappedValue.rrule = newRRULE
                                isShowingCustomRRULE = false
                            },
                            onCancel: {
                                isShowingCustomRRULE = false
                            }
                        )
                        .taktTheme(theme)
                        .preferredColorScheme(theme.colorScheme)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func timeZonePickerPopover(draft: Binding<EventDraft>) -> some View {
        let query = timeZoneSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let identifiers = TimeZone.knownTimeZoneIdentifiers.filter {
            query.isEmpty || $0.lowercased().contains(query)
        }
        return VStack(spacing: 6) {
            TextField("Search time zone", text: $timeZoneSearch)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(theme.bgElevated.color)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if identifiers.isEmpty {
                        Text("No matching time zones")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textMuted.color)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 20)
                    } else {
                        ForEach(identifiers, id: \.self) { tzID in
                            Button {
                                draft.wrappedValue.timeZoneID = tzID
                                isShowingTimeZonePicker = false
                            } label: {
                                HStack {
                                    Text(tzID)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(
                                            tzID == draft.wrappedValue.timeZoneID
                                                ? theme.accent.color
                                                : theme.textPrimary.color
                                        )
                                    Spacer()
                                }
                                .padding(.horizontal, 6)
                                .frame(height: 22)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(width: 240, height: 240)
        .background(theme.bgSidebar.color)
        .taktTheme(theme)
        .preferredColorScheme(theme.colorScheme)
    }

    // MARK: - 3. Conferencing / Video Link

    @ViewBuilder
    private func conferencingSection(draft: Binding<EventDraft>) -> some View {
        let detectedURL = draft.wrappedValue.meetingURL
            ?? MeetingLinkExtractor.extractURL(
                location: draft.wrappedValue.location,
                notes: draft.wrappedValue.notes
            )

        if let url = detectedURL {
            HStack(spacing: 6) {
                Button {
                    actionDelegate.openMeetingURL(url)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "video.fill")
                            .font(.system(size: 11))
                        Text(EventEditorLogic.meetingJoinLabel(for: url))
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(primaryCTAForeground)
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .background(theme.accent.color)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(url.absoluteString, forType: .string)
                    copiedLink = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        guard !Task.isCancelled else { return }
                        copiedLink = false
                    }
                } label: {
                    Image(systemName: copiedLink ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5))
                        .foregroundStyle(copiedLink ? theme.rsvpAccepted.color : theme.textSecondary.color)
                        .frame(width: 28, height: 28)
                        .background(theme.bgElevated.color)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Copy meeting link")
            }
        } else if !isReadOnly, isGoogleCalendar(activeCalendar) {
            Button {
                draft.wrappedValue.requestGoogleMeet.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: draft.wrappedValue.requestGoogleMeet ? "checkmark.circle.fill" : "video.badge.plus")
                        .font(.system(size: 11.5))
                        .foregroundStyle(draft.wrappedValue.requestGoogleMeet ? theme.accent.color : theme.textMuted.color)
                    Text(draft.wrappedValue.requestGoogleMeet ? "Google Meet will be added on save" : "Add Google Meet")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(draft.wrappedValue.requestGoogleMeet ? theme.textPrimary.color : theme.textSecondary.color)
                    Spacer()
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 4. Location

    private func locationSection(draft: Binding<EventDraft>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "mappin.and.ellipse")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.textMuted.color)
                .frame(width: 14)

            if isReadOnly {
                Text(draft.wrappedValue.location.isEmpty ? "No location" : draft.wrappedValue.location)
                    .font(TaktTypography.inspectorFieldFont)
                    .foregroundStyle(draft.wrappedValue.location.isEmpty ? theme.textMuted.color : theme.textPrimary.color)
                    .textSelection(.enabled)
            } else {
                TextField("Add location", text: draft.location)
                    .textFieldStyle(.plain)
                    .font(TaktTypography.inspectorFieldFont)
                    .foregroundStyle(theme.textPrimary.color)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - 5. Participants & RSVP

    private func participantsSection(draft: Binding<EventDraft>) -> some View {
        let selfAttendee = draft.wrappedValue.attendees.first(where: \.isSelf)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "person.2")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted.color)
                    .frame(width: 14)

                if isReadOnly {
                    Text(
                        draft.wrappedValue.attendees.isEmpty
                            ? "No guests"
                            : "\(draft.wrappedValue.attendees.count) guest(s)"
                    )
                    .font(TaktTypography.inspectorFieldFont)
                    .foregroundStyle(theme.textSecondary.color)
                } else {
                    TextField("Add guests", text: $newGuestEmail)
                        .textFieldStyle(.plain)
                        .font(TaktTypography.inspectorFieldFont)
                        .foregroundStyle(theme.textPrimary.color)
                        .onSubmit {
                            addGuest(to: draft)
                        }
                }
                Spacer(minLength: 0)
            }

            if !draft.wrappedValue.attendees.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(draft.wrappedValue.attendees) { attendee in
                        AttendeeChipRow(
                            attendee: attendee,
                            statusColor: rsvpDotColor(attendee.responseStatus),
                            canRemove: !isReadOnly && !attendee.isSelf,
                            onRemove: {
                                draft.wrappedValue.attendees.removeAll { $0.id == attendee.id }
                            }
                        )
                        .padding(.leading, 20)
                    }
                }
            }

            if let eventID = draft.wrappedValue.existingEventID, let selfAttendee {
                HStack(spacing: 4) {
                    ForEach(
                        [
                            ("Yes", AttendeeResponseStatus.accepted),
                            ("No", AttendeeResponseStatus.declined),
                            ("Maybe", AttendeeResponseStatus.tentative)
                        ],
                        id: \.0
                    ) { label, status in
                        let isSelected = selfAttendee.responseStatus == status
                        Button {
                            updateSelfRSVP(status: status, eventID: eventID, draft: draft)
                        } label: {
                            Text(label)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? theme.textPrimary.color : theme.textSecondary.color)
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(isSelected ? theme.bgSegmentActive.color : theme.bgElevated.color)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - 6. Links / Attachments

    private func linksSection(links: [URL]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "link")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted.color)
                    .frame(width: 14)
                Text("Links")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.textMuted.color)
            }
            ForEach(links, id: \.self) { url in
                Button {
                    actionDelegate.openMeetingURL(url)
                } label: {
                    Text(url.host ?? url.absoluteString)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.accent.color)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.leading, 20)
                }
                .buttonStyle(.plain)
                .help(url.absoluteString)
            }
        }
    }

    // MARK: - 7. Description / Notes

    private func notesSection(draft: Binding<EventDraft>) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "text.alignleft")
                .font(.system(size: 11))
                .foregroundStyle(theme.textMuted.color)
                .frame(width: 14)
                .padding(.top, 3)

            if isReadOnly {
                Text(draft.wrappedValue.notes.isEmpty ? "No description" : draft.wrappedValue.notes)
                    .font(TaktTypography.inspectorFieldFont)
                    .lineSpacing(3)
                    .foregroundStyle(draft.wrappedValue.notes.isEmpty ? theme.textMuted.color : theme.textSecondary.color)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ZStack(alignment: .topLeading) {
                    if draft.wrappedValue.notes.isEmpty {
                        Text("Add description")
                            .font(TaktTypography.inspectorFieldFont)
                            .foregroundStyle(theme.textMuted.color)
                            .padding(.top, 2)
                            .padding(.leading, 4)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: draft.notes)
                        .font(TaktTypography.inspectorFieldFont)
                        .foregroundStyle(theme.textSecondary.color)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 54, maxHeight: 220)
                }
            }
        }
    }

    // MARK: - 8. Metadata Footer

    @ViewBuilder
    private func metadataSection(draft: Binding<EventDraft>) -> some View {
        if layoutMode == .dockedInspector {
            metadataRows(draft: draft)
        } else {
            DisclosureGroup(isExpanded: $isMoreOptionsExpanded) {
                metadataRows(draft: draft)
                    .padding(.top, 6)
            } label: {
                Text("More options")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.textMuted.color)
            }
        }
    }

    private func metadataRows(draft: Binding<EventDraft>) -> some View {
        let availabilityLabel = draft.wrappedValue.transparency == .opaque ? "Busy" : "Free"
        let visibilityLabel: String = {
            switch draft.wrappedValue.visibility {
            case .default: return "Default"
            case .public: return "Public"
            case .private: return "Private"
            }
        }()
        let reminderLabel = formatReminderLabel(draft.wrappedValue.reminderMinutes)
        let reminderPresets = [5, 10, 15, 30, 60]

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Availability")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted.color)
                Spacer()
                Menu {
                    Button {
                        draft.wrappedValue.transparency = .opaque
                    } label: {
                        menuOptionLabel("Busy", isSelected: draft.wrappedValue.transparency == .opaque)
                    }
                    Button {
                        draft.wrappedValue.transparency = .transparent
                    } label: {
                        menuOptionLabel("Free", isSelected: draft.wrappedValue.transparency == .transparent)
                    }
                } label: {
                    inspectorMenuPill(text: availabilityLabel)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(isReadOnly)
            }

            HStack {
                Text("Visibility")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted.color)
                Spacer()
                Menu {
                    Button {
                        draft.wrappedValue.visibility = .default
                    } label: {
                        menuOptionLabel("Default", isSelected: draft.wrappedValue.visibility == .default)
                    }
                    Button {
                        draft.wrappedValue.visibility = .public
                    } label: {
                        menuOptionLabel("Public", isSelected: draft.wrappedValue.visibility == .public)
                    }
                    Button {
                        draft.wrappedValue.visibility = .private
                    } label: {
                        menuOptionLabel("Private", isSelected: draft.wrappedValue.visibility == .private)
                    }
                } label: {
                    inspectorMenuPill(text: visibilityLabel)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(isReadOnly)
            }

            HStack {
                Text("Reminder")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted.color)
                Spacer()
                Menu {
                    Button {
                        draft.wrappedValue.reminderMinutes = nil
                    } label: {
                        menuOptionLabel("None", isSelected: draft.wrappedValue.reminderMinutes == nil)
                    }
                    ForEach(reminderPresets, id: \.self) { minutes in
                        Button {
                            draft.wrappedValue.reminderMinutes = minutes
                        } label: {
                            menuOptionLabel(
                                formatReminderLabel(minutes),
                                isSelected: draft.wrappedValue.reminderMinutes == minutes
                            )
                        }
                    }
                    if let current = draft.wrappedValue.reminderMinutes,
                       !reminderPresets.contains(current) {
                        Button {
                            draft.wrappedValue.reminderMinutes = current
                        } label: {
                            menuOptionLabel(formatReminderLabel(current), isSelected: true)
                        }
                    }
                } label: {
                    inspectorMenuPill(text: reminderLabel)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(isReadOnly)
            }

            if !isReadOnly, draft.wrappedValue.attendees.contains(where: { !$0.isSelf }) {
                Toggle("Notify guests on save", isOn: Binding(
                    get: { selectedSendUpdates == .all },
                    set: { selectedSendUpdates = $0 ? .all : .none }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.textSecondary.color)
            }
        }
    }

    private func inspectorMenuPill(text: String, swatchColor: Color? = nil) -> some View {
        HStack(spacing: 5) {
            if let swatchColor {
                Circle()
                    .fill(swatchColor)
                    .frame(width: 8, height: 8)
            }
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.textPrimary.color)
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(theme.textMuted.color)
        }
        .padding(.horizontal, 8)
        .frame(height: 23)
        .background(theme.bgElevated.color)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(theme.borderSubtle.color, lineWidth: TaktMetrics.hairlineWidth())
        }
    }

    private func menuOptionLabel(_ title: String, isSelected: Bool) -> some View {
        HStack {
            Text(title)
            if isSelected {
                Image(systemName: "checkmark")
            }
        }
    }

    private func formatReminderLabel(_ minutes: Int?) -> String {
        guard let minutes else { return "None" }
        if minutes == 0 { return "At time of event" }
        if minutes == 60 { return "1 hour before" }
        return "\(minutes) min before"
    }

    // MARK: - Save Bar

    private func saveBar(draft: EventDraft) -> some View {
        HStack(spacing: 8) {
            Button("Cancel") {
                handleClose()
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(theme.textSecondary.color)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(theme.bgElevated.color)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            Spacer()

            Button(draft.existingEventID == nil ? "Create" : "Save") {
                beginSave()
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(primaryCTAForeground)
            .padding(.horizontal, 14)
            .frame(height: 26)
            .background(theme.accent.color)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(theme.bgSidebar.color)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(theme.borderSubtle.color)
                .frame(height: TaktMetrics.hairlineWidth())
        }
    }

    private var upcomingOccurrences: [EventOccurrence] {
        let now = Date()
        return Array(
            state.visibleOccurrences
                .filter { $0.masterEvent.status != .cancelled && $0.occurrenceEnd > now }
                .sorted { $0.occurrenceStart < $1.occurrenceStart }
                .prefix(5)
        )
    }

    private static let usefulShortcuts: [(label: String, keycap: String)] = [
        ("Command menu", "⌘K"),
        ("Toggle sidebar", "["),
        ("Go to today", "T"),
        ("Create event", "C"),
        ("All keyboard shortcuts", "?")
    ]

    private var emptyInspectorState: some View {
        let upcoming = upcomingOccurrences

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                usefulShortcutsSection

                sectionDivider
                    .padding(.vertical, 12)

                upNextSection(upcoming: upcoming)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var usefulShortcutsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if let newDraft = EventEditorLogic.makeNewDraft(
                    selectedDate: state.selectedDate,
                    calendars: state.calendars,
                    accounts: state.accounts,
                    visibleCalendarIDs: state.visibleCalendarIDs,
                    defaultDurationMinutes: state.preferences.defaultEventDurationMinutes,
                    defaultReminderMinutes: state.preferences.defaultReminderMinutes
                ) {
                    state.activeDraft = newDraft
                    state.presentEvent(id: nil)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("New event")
                        .font(.system(size: 12, weight: .medium))
                    Spacer(minLength: 4)
                    Text("C")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(theme.textMuted.color)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 17)
                        .background(theme.bgSidebar.color)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(theme.borderSubtle.color, lineWidth: TaktMetrics.hairlineWidth())
                        }
                }
                .foregroundStyle(theme.textPrimary.color)
                .padding(.horizontal, 9)
                .frame(height: 30)
                .background(theme.bgElevated.color)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(theme.borderSubtle.color, lineWidth: TaktMetrics.hairlineWidth())
                }
            }
            .buttonStyle(.plain)
            .padding(.bottom, 4)

            Text("Useful shortcuts")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.textMuted.color)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Self.usefulShortcuts, id: \.label) { shortcut in
                    HStack(spacing: 8) {
                        Text(shortcut.label)
                            .font(.system(size: 12))
                            .foregroundStyle(theme.textSecondary.color)
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        Text(shortcut.keycap)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(theme.textSecondary.color)
                            .padding(.horizontal, 5.5)
                            .frame(minWidth: 21, minHeight: 19)
                            .background(theme.bgElevated.color)
                            .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .strokeBorder(theme.borderStrong.color.opacity(0.65), lineWidth: TaktMetrics.hairlineWidth())
                            }
                            .shadow(color: Color.black.opacity(theme.isDark ? 0.25 : 0.06), radius: 0, x: 0, y: 1)
                    }
                }
            }
        }
    }

    private func upNextSection(upcoming: [EventOccurrence]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Up Next")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.textMuted.color)

            if upcoming.isEmpty {
                Text("No upcoming events")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.textMuted.color)
                    .padding(.vertical, 2)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(upcoming) { occ in
                        upNextRow(occurrence: occ)
                    }
                }
            }
        }
    }

    private func upNextRow(occurrence: EventOccurrence) -> some View {
        let event = occurrence.masterEvent
        let accent = state.color(for: event).color
        let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)

        return Button {
            state.presentEvent(id: event.id)
        } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(accent)
                    .frame(width: 3, height: 28)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title.isEmpty ? "(No title)" : title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.textPrimary.color)
                        .lineLimit(1)
                    Text(formatUpNextSubtitle(occurrence: occurrence))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.textMuted.color)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(theme.bgElevated.color.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func formatUpNextSubtitle(occurrence: EventOccurrence) -> String {
        let cal = Calendar.current
        let start = occurrence.occurrenceStart
        let dayLabel: String
        if cal.isDateInToday(start) {
            dayLabel = "Today"
        } else if cal.isDateInTomorrow(start) {
            dayLabel = "Tomorrow"
        } else {
            dayLabel = TaktGridFormatting.formattedDate(start, format: "EEE, MMM d", timeZone: .current)
        }
        if occurrence.masterEvent.isAllDay {
            return "\(dayLabel) · All-day"
        }
        let timeFormat = state.effectiveUses24HourTime ? "HH:mm" : "h:mm a"
        let timeText = TaktGridFormatting.formattedDate(start, format: timeFormat, timeZone: .current)
        return "\(dayLabel) · \(timeText)"
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(theme.borderSubtle.color.opacity(0.6))
            .frame(height: TaktMetrics.hairlineWidth())
    }

    // MARK: - Actions & Guards

    private func loadActiveDraft() {
        clearTransientDialogs()
        selectedSendUpdates = state.preferences.defaultSendUpdates
        validationMessage = nil
        isShowingDurationChips = false

        if let activeDraft = state.activeDraft,
           activeDraft.existingEventID == state.editorPresentation.eventID {
            draft = activeDraft
            originalDraft = activeDraft
            isTitleFocused = activeDraft.existingEventID == nil && layoutMode != .quickLook
            return
        }

        if let occurrence = activeOccurrence {
            let attendees = state.attendeesByEventID[occurrence.masterEvent.id] ?? []
            let loaded = EventEditorLogic.makeDraft(
                from: occurrence,
                attendees: attendees,
                defaultReminderMinutes: state.preferences.defaultReminderMinutes
            )
            draft = loaded
            originalDraft = loaded
            isTitleFocused = false
            return
        }

        draft = nil
        originalDraft = nil
    }

    private func clearTransientDialogs() {
        pendingAction = nil
        isShowingRecurringDialog = false
        isShowingSendUpdatesDialog = false
        isShowingDeleteConfirm = false
        isShowingDatePicker = false
        isShowingTimeZonePicker = false
        isShowingCustomRRULE = false
        isShowingDurationChips = false
        timeZoneSearch = ""
        newGuestEmail = ""
    }

    private func handleClose() {
        if let draft, EventEditorLogic.shouldDiscardEmptyNewDraft(draft: draft) {
            state.activeDraft = nil
        }
        onClose()
    }

    private func beginSave() {
        guard var current = draft else { return }
        if current.existingEventID == nil && current.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            current.title = "(No title)"
            draft = current
        } else if let original = originalDraft,
                  current.existingEventID != nil,
                  current.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            current.title = original.title
            draft = current
        }

        guard !isReadOnly else { return }
        if activeCalendar == nil && !state.calendars.isEmpty {
            validationMessage = "This calendar is no longer available. Choose another calendar to save."
            return
        }
        if let error = EventEditorLogic.validationError(for: current, calendar: activeCalendar) {
            validationMessage = error
            return
        }
        validationMessage = nil
        pendingAction = .save

        if isRecurring && current.existingEventID != nil {
            isShowingRecurringDialog = true
        } else if EventEditorLogic.requiresSendUpdatesPrompt(
            draft: current,
            original: originalDraft,
            isDelete: false,
            isReadOnly: isReadOnly
        ) {
            isShowingSendUpdatesDialog = true
        } else {
            selectedRecurrenceScope = .all
            executePendingAction()
        }
    }

    private func beginDelete() {
        guard !isReadOnly else { return }
        pendingAction = .delete
        if isRecurring {
            isShowingRecurringDialog = true
        } else if let current = draft,
                  EventEditorLogic.requiresSendUpdatesPrompt(
                    draft: current,
                    original: originalDraft,
                    isDelete: true,
                    isReadOnly: isReadOnly
                  ) {
            isShowingSendUpdatesDialog = true
        } else {
            isShowingDeleteConfirm = true
        }
    }

    private func proceedAfterRecurringScope() {
        guard let current = draft else { return }
        let isDelete = pendingAction == .delete
        if EventEditorLogic.requiresSendUpdatesPrompt(
            draft: current,
            original: originalDraft,
            isDelete: isDelete,
            isReadOnly: isReadOnly
        ) {
            isShowingSendUpdatesDialog = true
        } else {
            executePendingAction()
        }
    }

    private func executePendingAction() {
        guard let pendingAction, let current = draft else { return }
        switch pendingAction {
        case .save:
            actionDelegate.saveEvent(
                draft: current,
                recurrenceScope: selectedRecurrenceScope,
                sendUpdates: selectedSendUpdates
            )
            state.activeDraft = nil
            originalDraft = current
            if layoutMode == .floatingPopover {
                onClose()
            }
        case .delete:
            if let eventID = current.existingEventID {
                actionDelegate.deleteEvent(
                    eventID: eventID,
                    recurrenceScope: selectedRecurrenceScope,
                    sendUpdates: selectedSendUpdates
                )
            }
            state.activeDraft = nil
            onClose()
        }
        self.pendingAction = nil
    }

    private func addGuest(to draft: Binding<EventDraft>) {
        let trimmed = newGuestEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard trimmed.contains("@"), trimmed.contains(".") else {
            validationMessage = "Enter a valid email address"
            return
        }
        if validationMessage == "Enter a valid email address" {
            validationMessage = nil
        }
        let eventID = draft.wrappedValue.existingEventID ?? draft.wrappedValue.id
        if !draft.wrappedValue.attendees.contains(where: { $0.email.lowercased() == trimmed.lowercased() }) {
            draft.wrappedValue.attendees.append(EventAttendee(eventID: eventID, email: trimmed))
        }
        newGuestEmail = ""
    }

    private func updateSelfRSVP(status: AttendeeResponseStatus, eventID: UUID, draft: Binding<EventDraft>) {
        if let idx = draft.wrappedValue.attendees.firstIndex(where: \.isSelf) {
            draft.wrappedValue.attendees[idx].responseStatus = status
        }
        actionDelegate.updateEventRSVP(eventID: eventID, status: status)
    }

    private func rsvpDotColor(_ status: AttendeeResponseStatus) -> Color {
        switch status {
        case .accepted: return theme.rsvpAccepted.color
        case .tentative: return theme.rsvpTentative.color
        case .declined: return theme.rsvpDeclined.color
        case .needsAction: return theme.textMuted.color
        }
    }

    private func isGoogleCalendar(_ calendar: CalendarSource?) -> Bool {
        guard let calendar,
              let account = state.accounts.first(where: { $0.id == calendar.accountID }) else {
            return false
        }
        return account.provider == .google
    }

    private func minutesFromMidnight(for date: Date, calendar: Calendar) -> Int {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    private func setTime(minutes: Int, on day: Date, calendar: Calendar) -> Date? {
        var comps = calendar.dateComponents([.year, .month, .day], from: day)
        comps.hour = minutes / 60
        comps.minute = minutes % 60
        comps.second = 0
        return calendar.date(from: comps)
    }

    private func safeDraftBinding(fallback: EventDraft) -> Binding<EventDraft> {
        Binding(
            get: { draft ?? fallback },
            set: { updated in
                guard draft != nil else { return }
                draft = updated
            }
        )
    }

    private func formatShortDate(_ date: Date, timeZone: TimeZone) -> String {
        TaktGridFormatting.formattedDate(date, format: "EEE, MMM d", timeZone: timeZone)
    }
}

private struct AttendeeChipRow: View {
    @Environment(\.taktTheme) private var theme
    let attendee: EventAttendee
    let statusColor: Color
    let canRemove: Bool
    let onRemove: () -> Void
    @State private var isHovered = false

    private var initials: String {
        let source = (attendee.displayName ?? attendee.email)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = source.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "_" })
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        return String(source.prefix(2)).uppercased()
    }

    var body: some View {
        HStack(spacing: 7) {
            Text(initials)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(theme.textSecondary.color)
                .frame(width: 21, height: 21)
                .background(theme.bgElevated.color)
                .clipShape(Circle())
                .overlay {
                    Circle()
                        .strokeBorder(statusColor.opacity(0.85), lineWidth: 1.5)
                }
                .help(attendee.responseStatus.rawValue)

            Text(attendee.displayName ?? attendee.email)
                .font(.system(size: 12))
                .foregroundStyle(theme.textPrimary.color)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if canRemove && isHovered {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(theme.textMuted.color)
                        .frame(width: 18, height: 18)
                        .background(theme.bgHover.color)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Remove guest")
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

private struct EditorHeaderIconButton: View {
    @Environment(\.taktTheme) private var theme
    let systemImage: String
    var symbolSize: CGFloat = 11.5
    let helpText: String
    var tint: Color?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: symbolSize, weight: .medium))
                .foregroundStyle(tint ?? (isHovered ? theme.textPrimary.color : theme.textSecondary.color))
                .frame(width: 22, height: 22)
                .background(isHovered ? theme.bgHover.color : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { isHovered = $0 }
    }
}

/// Compact custom `RRULE` builder popover (`EVENT_WORKFLOWS_AND_ICS.md` §5.1).
private struct CustomRRULEBuilderView: View {
    @Environment(\.taktTheme) private var theme
    let startDate: Date
    let onApply: (String) -> Void
    let onCancel: () -> Void

    @State private var interval: Int
    @State private var frequency: RecurrenceFrequency
    @State private var selectedWeekdays: Set<Weekday>
    @State private var endMode: EndMode = .never
    @State private var endDate: Date
    @State private var occurrenceCount: Int = 10

    private enum EndMode: String, CaseIterable {
        case never = "Never"
        case onDate = "On date"
        case afterCount = "After"
    }

    init(
        startDate: Date,
        currentRRULE: String?,
        onApply: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.startDate = startDate
        self.onApply = onApply
        self.onCancel = onCancel

        let existing = currentRRULE.flatMap(RecurrenceRule.init(rruleString:))
        _interval = State(initialValue: max(1, min(99, existing?.interval ?? 1)))
        _frequency = State(initialValue: existing?.frequency ?? .weekly)
        if let days = existing?.byDay, !days.isEmpty {
            _selectedWeekdays = State(initialValue: Set(days.map(\.weekday)))
        } else {
            let weekdayIndex = Calendar.current.component(.weekday, from: startDate)
            let weekday = Weekday(calendarWeekday: weekdayIndex) ?? .monday
            _selectedWeekdays = State(initialValue: [weekday])
        }
        _endDate = State(initialValue: existing?.until ?? Calendar.current.date(byAdding: .month, value: 3, to: startDate) ?? startDate)
        if let count = existing?.count {
            _endMode = State(initialValue: .afterCount)
            _occurrenceCount = State(initialValue: max(1, min(999, count)))
        } else if existing?.until != nil {
            _endMode = State(initialValue: .onDate)
        }
    }

    private var builtRule: RecurrenceRule {
        let byDay: [ByDayRule] = frequency == .weekly
            ? selectedWeekdays.sorted(by: { $0.calendarWeekday < $1.calendarWeekday }).map { ByDayRule(weekday: $0) }
            : []
        let until = endMode == .onDate ? endDate : nil
        let count = endMode == .afterCount ? max(1, occurrenceCount) : nil
        return RecurrenceRule(
            frequency: frequency,
            interval: max(1, interval),
            count: count,
            until: until,
            byDay: byDay
        )
    }

    private var accentForeground: Color {
        theme.accent.contrastRatio(with: .white) >= 3.2
            ? TaktColor.white.color
            : theme.todayText.color
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Custom repeat")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.textPrimary.color)

            HStack(spacing: 6) {
                Text("Every")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textSecondary.color)
                Stepper(value: $interval, in: 1...99) {
                    Text("\(interval)")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .frame(minWidth: 20)
                }
                Picker("", selection: $frequency) {
                    Text("day(s)").tag(RecurrenceFrequency.daily)
                    Text("week(s)").tag(RecurrenceFrequency.weekly)
                    Text("month(s)").tag(RecurrenceFrequency.monthly)
                    Text("year(s)").tag(RecurrenceFrequency.yearly)
                }
                .labelsHidden()
            }

            if frequency == .weekly {
                HStack(spacing: 4) {
                    ForEach(
                        [Weekday.monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday],
                        id: \.self
                    ) { day in
                        let isSelected = selectedWeekdays.contains(day)
                        Button {
                            if isSelected && selectedWeekdays.count > 1 {
                                selectedWeekdays.remove(day)
                            } else {
                                selectedWeekdays.insert(day)
                            }
                        } label: {
                            let label = day.rawValue.prefix(1) + day.rawValue.dropFirst().prefix(1).lowercased()
                            Text(label)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(isSelected ? accentForeground : theme.textSecondary.color)
                                .frame(width: 28, height: 24)
                                .background(isSelected ? theme.accent.color : theme.bgElevated.color)
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Picker("Ends", selection: $endMode) {
                ForEach(EndMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if endMode == .onDate {
                DatePicker("", selection: $endDate, displayedComponents: .date)
                    .labelsHidden()
            } else if endMode == .afterCount {
                Stepper(value: $occurrenceCount, in: 1...999) {
                    Text("\(occurrenceCount) occurrences")
                        .font(.system(size: 12).monospacedDigit())
                }
            }

            Text(EventEditorLogic.describeRRULE(builtRule.rruleString))
                .font(.system(size: 11))
                .foregroundStyle(theme.textMuted.color)

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textSecondary.color)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    onApply(builtRule.rruleString)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accentForeground)
                .padding(.horizontal, 12)
                .frame(height: 24)
                .background(theme.accent.color)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .frame(width: 260)
        .background(theme.bgSidebar.color)
    }
}
