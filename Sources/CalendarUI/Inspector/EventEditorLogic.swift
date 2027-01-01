import CalendarCore
import Foundation

/// Pure, testable business rules for the Hybrid Event Editor (`EVENT_WORKFLOWS_AND_ICS.md`).
public enum EventEditorLogic {
    /// Creates a new draft anchored to the next 15-minute boundary on `selectedDate`.
    public static func makeNewDraft(
        selectedDate: Date,
        calendars: [CalendarSource],
        accounts: [Account] = [],
        visibleCalendarIDs: Set<UUID> = [],
        defaultDurationMinutes: Int = 30,
        defaultReminderMinutes: Int = 10,
        now: Date = Date(),
        calendar baseCalendar: Calendar = .current
    ) -> EventDraft? {
        guard let targetCalendar = CalendarAppState.preferredNewEventCalendar(
            calendars: calendars,
            accounts: accounts,
            visibleCalendarIDs: visibleCalendarIDs
        ) else {
            return nil
        }

        let start: Date
        if baseCalendar.isDate(selectedDate, inSameDayAs: now) {
            let comps = baseCalendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
            let minute = comps.minute ?? 0
            let nextQuarter = ((minute / 15) + 1) * 15
            var rounded = comps
            rounded.minute = nextQuarter
            rounded.second = 0
            start = baseCalendar.date(from: rounded) ?? now
        } else {
            var comps = baseCalendar.dateComponents([.year, .month, .day], from: selectedDate)
            comps.hour = 9
            comps.minute = 0
            comps.second = 0
            start = baseCalendar.date(from: comps) ?? selectedDate
        }

        let end = start.addingTimeInterval(TimeInterval(max(15, defaultDurationMinutes) * 60))
        return EventDraft(
            calendarID: targetCalendar.id,
            title: "",
            startDate: start,
            endDate: end,
            timeZoneID: baseCalendar.timeZone.identifier,
            isAllDay: false,
            reminderMinutes: defaultReminderMinutes
        )
    }

    /// Builds an editable draft from an existing `EventOccurrence`.
    public static func makeDraft(from occurrence: EventOccurrence) -> EventDraft {
        let event = occurrence.masterEvent
        let extractedMeetingURL = event.meetingURL
            ?? MeetingLinkExtractor.extractURL(location: event.location, notes: event.notes)

        return EventDraft(
            existingEventID: event.id,
            calendarID: event.calendarID,
            title: event.title,
            startDate: occurrence.occurrenceStart,
            endDate: occurrence.occurrenceEnd,
            timeZoneID: event.timeZoneID,
            isAllDay: event.isAllDay,
            rrule: event.rrule,
            location: event.location ?? "",
            meetingURL: extractedMeetingURL,
            notes: event.notes ?? "",
            transparency: event.transparency,
            visibility: event.visibility,
            colorID: event.colorID,
            reminderMinutes: 10,
            requestGoogleMeet: false,
            attendees: []
        )
    }

    /// Returns `true` when the user cannot edit event details on this calendar/event.
    public static func isReadOnly(calendar: CalendarSource?, event: Event?) -> Bool {
        if let calendar, calendar.isReadOnly || calendar.accessRole.isReadOnly {
            return true
        }
        if let event, !event.isOrganizer && !event.guestsCanModify {
            return true
        }
        return false
    }

    /// Returns `true` when any editable field on `draft` differs from `original`.
    public static func isDirty(draft: EventDraft, original: EventDraft) -> Bool {
        draft.calendarID != original.calendarID
            || draft.title != original.title
            || draft.startDate != original.startDate
            || draft.endDate != original.endDate
            || draft.timeZoneID != original.timeZoneID
            || draft.isAllDay != original.isAllDay
            || draft.rrule != original.rrule
            || draft.location != original.location
            || draft.meetingURL != original.meetingURL
            || draft.notes != original.notes
            || draft.transparency != original.transparency
            || draft.visibility != original.visibility
            || draft.colorID != original.colorID
            || draft.reminderMinutes != original.reminderMinutes
            || draft.requestGoogleMeet != original.requestGoogleMeet
            || draft.attendees != original.attendees
    }

    /// Validates a draft before committing to storage/sync.
    public static func validationError(for draft: EventDraft, calendar: CalendarSource?) -> String? {
        if let calendar, calendar.isReadOnly || calendar.accessRole.isReadOnly {
            return "This calendar is read-only."
        }
        if !draft.isAllDay && draft.endDate <= draft.startDate {
            return "End time must be after start time."
        }
        if draft.isAllDay && draft.endDate < draft.startDate {
            return "End date cannot be before start date."
        }
        return nil
    }

    /// Draft-first rule: discard empty brand-new drafts silently if nothing meaningful was added.
    public static func shouldDiscardEmptyNewDraft(draft: EventDraft) -> Bool {
        guard draft.existingEventID == nil else { return false }
        let titleEmpty = draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let locationEmpty = draft.location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let notesEmpty = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return titleEmpty && locationEmpty && notesEmpty && draft.attendees.isEmpty && draft.rrule == nil
    }

    /// Determines whether the `"Send invitation/update emails?"` prompt should appear (`EVENT_WORKFLOWS_AND_ICS.md` §6.3).
    public static func requiresSendUpdatesPrompt(
        draft: EventDraft,
        original: EventDraft?,
        isDelete: Bool,
        isReadOnly: Bool
    ) -> Bool {
        guard !isReadOnly else { return false }
        let nonSelfGuests = draft.attendees.filter { !$0.isSelf }
        guard !nonSelfGuests.isEmpty else { return false }
        if isDelete { return true }
        guard let original else { return true }
        return draft.title != original.title
            || draft.startDate != original.startDate
            || draft.endDate != original.endDate
            || draft.isAllDay != original.isAllDay
            || draft.timeZoneID != original.timeZoneID
            || draft.rrule != original.rrule
            || draft.location != original.location
            || draft.meetingURL != original.meetingURL
            || draft.attendees.map(\.email) != original.attendees.map(\.email)
    }

    /// Returns the exact recurring scope options per `EVENT_WORKFLOWS_AND_ICS.md` §5.2.
    public static func recurringScopeOptions(
        isRecurring: Bool,
        isFirstOccurrence: Bool,
        didEditRRULE: Bool,
        isDelete: Bool
    ) -> [RecurrenceEditScopeOption] {
        guard isRecurring else { return [] }
        if isDelete {
            return [.this, .thisAndFollowing, .all]
        }
        if didEditRRULE && !isFirstOccurrence {
            return [.thisAndFollowing, .all]
        }
        if isFirstOccurrence {
            return [.this, .all]
        }
        return [.this, .thisAndFollowing, .all]
    }

    /// Generates standard repeat preset entries relative to `startDate`.
    public static func repeatPresets(
        for startDate: Date,
        timeZoneID: String
    ) -> [(label: String, rrule: String?)] {
        let cal = TimezoneMath.calendar(for: timeZoneID)
        let weekdayIndex = cal.component(.weekday, from: startDate)
        let weekday = Weekday(calendarWeekday: weekdayIndex) ?? .monday
        let dayOfMonth = cal.component(.day, from: startDate)

        let weekdayName = DateFormatter().weekdaySymbols[max(0, min(6, weekdayIndex - 1))]
        let monthFormatter = DateFormatter()
        monthFormatter.calendar = cal
        monthFormatter.timeZone = cal.timeZone
        monthFormatter.dateFormat = "MMMM d"
        let annualLabel = monthFormatter.string(from: startDate)

        return [
            ("Does not repeat", nil),
            ("Daily", "FREQ=DAILY"),
            ("Weekly on \(weekdayName)", "FREQ=WEEKLY;BYDAY=\(weekday.rawValue)"),
            ("Monthly on day \(dayOfMonth)", "FREQ=MONTHLY;BYMONTHDAY=\(dayOfMonth)"),
            ("Every weekday (Mon–Fri)", "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"),
            ("Annually on \(annualLabel)", "FREQ=YEARLY")
        ]
    }

    /// Produces a concise human-readable summary of an `RRULE` string.
    public static func describeRRULE(_ rrule: String?) -> String {
        guard let rrule, !rrule.isEmpty, let parsed = RecurrenceRule(rruleString: rrule) else {
            return "Does not repeat"
        }

        let unit: String
        switch parsed.frequency {
        case .daily: unit = parsed.interval == 1 ? "day" : "days"
        case .weekly: unit = parsed.interval == 1 ? "week" : "weeks"
        case .monthly: unit = parsed.interval == 1 ? "month" : "months"
        case .yearly: unit = parsed.interval == 1 ? "year" : "years"
        }

        var parts: [String] = []
        if parsed.interval == 1 {
            switch parsed.frequency {
            case .daily: parts.append("Daily")
            case .weekly: parts.append("Weekly")
            case .monthly: parts.append("Monthly")
            case .yearly: parts.append("Yearly")
            }
        } else {
            parts.append("Every \(parsed.interval) \(unit)")
        }

        if !parsed.byDay.isEmpty {
            let days = parsed.byDay.map { $0.weekday.rawValue.capitalized }.joined(separator: ", ")
            parts.append("on \(days)")
        } else if !parsed.byMonthDay.isEmpty {
            let days = parsed.byMonthDay.map(String.init).joined(separator: ", ")
            parts.append("on day \(days)")
        }

        if let count = parsed.count {
            parts.append("(\(count)x)")
        } else if let until = parsed.until {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            parts.append("until \(formatter.string(from: until))")
        }

        return parts.joined(separator: " ")
    }

    /// Extracts all distinct web URLs from notes and location for the Links/Attachments section.
    public static func extractURLs(location: String, notes: String) -> [URL] {
        let combined = [location, notes].joined(separator: "\n")
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return []
        }
        let range = NSRange(combined.startIndex..<combined.endIndex, in: combined)
        var seen = Set<URL>()
        var urls: [URL] = []
        detector.enumerateMatches(in: combined, options: [], range: range) { result, _, _ in
            guard let url = result?.url,
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                return
            }
            if seen.insert(url).inserted {
                urls.append(url)
            }
        }
        return urls
    }
}
