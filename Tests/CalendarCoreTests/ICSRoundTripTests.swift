import Foundation
import Testing
@testable import CalendarCore

@Suite("CalendarCore RFC 5545 ICS Parser & Exporter Tests")
struct ICSRoundTripTests {
    private let calendarID = UUID()
    private let fixedStamp = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z

    @Test("Exporter emits required RFC 5545 headers, CRLF, PRODID, and deterministic DTSTAMP")
    func headersAndDeterministicOutput() throws {
        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 6, day: 15, hour: 14, minute: 30, in: "UTC"))
        let event = Event(
            calendarID: calendarID,
            iCalUID: "det-001@takt.local",
            title: "Architecture Sync",
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            timeZoneID: "UTC"
        )

        let first = ICSExporter.exportEvent(event, dtStamp: fixedStamp)
        let second = ICSExporter.exportEvent(event, dtStamp: fixedStamp)

        #expect(first == second)
        #expect(first.contains("BEGIN:VCALENDAR\r\n"))
        #expect(first.contains("VERSION:2.0\r\n"))
        #expect(first.contains("PRODID:-//Takt//macOS//EN\r\n"))
        #expect(first.contains("CALSCALE:GREGORIAN\r\n"))
        #expect(first.contains("DTSTAMP:20260101T000000Z\r\n"))
        #expect(first.contains("END:VCALENDAR\r\n"))
        #expect(first.hasSuffix("\r\n"))
    }

    @Test("Timed UTC event round-trips cleanly")
    func timedUTCEventRoundTrip() throws {
        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 8, day: 20, hour: 16, minute: 0, in: "UTC"))
        let end = start.addingTimeInterval(2700)
        let url = try #require(URL(string: "https://meet.google.com/abc-defg-hij"))

        let event = Event(
            calendarID: calendarID,
            iCalUID: "utc-event-1@takt.local",
            title: "Design Review",
            notes: "Review updated typography scale",
            location: "Studio A",
            meetingURL: url,
            startDate: start,
            endDate: end,
            timeZoneID: "UTC",
            status: .tentative,
            transparency: .transparent,
            visibility: .private
        )

        let ics = ICSExporter.exportEvent(event, dtStamp: fixedStamp)
        let parsed = ICSParser.parse(ics, calendarID: calendarID)

        #expect(parsed.warnings.isEmpty)
        #expect(parsed.events.count == 1)

        let out = parsed.events[0]
        #expect(out.iCalUID == event.iCalUID)
        #expect(out.title == event.title)
        #expect(out.notes == event.notes)
        #expect(out.location == event.location)
        #expect(out.meetingURL == event.meetingURL)
        #expect(out.startDate == event.startDate)
        #expect(out.endDate == event.endDate)
        #expect(out.timeZoneID == "UTC")
        #expect(out.isAllDay == false)
        #expect(out.status == .tentative)
        #expect(out.transparency == .transparent)
        #expect(out.visibility == .private)
    }

    @Test("Timed TZID events (America/Los_Angeles, Europe/Berlin, DST boundary) round-trip")
    func timedTZIDAndDSTBoundaryRoundTrip() throws {
        let laTZ = "America/Los_Angeles"
        let berlinTZ = "Europe/Berlin"

        // Spring-forward day in America/Los_Angeles (2026-03-08)
        let laStart = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 8, hour: 9, minute: 0, in: laTZ))
        let laEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 8, hour: 10, minute: 30, in: laTZ))

        // DST fall-back day in Europe/Berlin (2026-10-25)
        let berlinStart = try #require(TimezoneMath.makeDate(year: 2026, month: 10, day: 25, hour: 11, minute: 15, in: berlinTZ))
        let berlinEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 10, day: 25, hour: 12, minute: 0, in: berlinTZ))

        let laEvent = Event(
            calendarID: calendarID,
            iCalUID: "la-dst@takt.local",
            title: "SF Morning Check-in",
            startDate: laStart,
            endDate: laEnd,
            timeZoneID: laTZ
        )
        let berlinEvent = Event(
            calendarID: calendarID,
            iCalUID: "berlin-dst@takt.local",
            title: "Berlin Sync",
            startDate: berlinStart,
            endDate: berlinEnd,
            timeZoneID: berlinTZ
        )

        let ics = ICSExporter.exportEvents([laEvent, berlinEvent], dtStamp: fixedStamp)
        #expect(ics.contains("DTSTART;TZID=America/Los_Angeles:20260308T090000\r\n"))
        #expect(ics.contains("DTSTART;TZID=Europe/Berlin:20261025T111500\r\n"))
        #expect(ics.contains("BEGIN:VTIMEZONE\r\n"))

        let parsed = ICSParser.parse(ics, calendarID: calendarID)
        #expect(parsed.warnings.isEmpty)
        #expect(parsed.events.count == 2)

        #expect(parsed.events[0].timeZoneID == laTZ)
        #expect(parsed.events[0].startDate == laStart)
        #expect(parsed.events[0].endDate == laEnd)

        #expect(parsed.events[1].timeZoneID == berlinTZ)
        #expect(parsed.events[1].startDate == berlinStart)
        #expect(parsed.events[1].endDate == berlinEnd)
    }

    @Test("Windows TZID mapping and VTIMEZONE offset fallback")
    func windowsTZIDAndVTimeZoneFallback() throws {
        let ics = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Test//Test//EN",
            "BEGIN:VTIMEZONE",
            "TZID:Custom/Plus0530",
            "BEGIN:STANDARD",
            "DTSTART:19700101T000000",
            "TZOFFSETFROM:+0530",
            "TZOFFSETTO:+0530",
            "END:STANDARD",
            "END:VTIMEZONE",
            "BEGIN:VEVENT",
            "UID:win-1",
            "DTSTART;TZID=Pacific Standard Time:20260701T090000",
            "DTEND;TZID=Pacific Standard Time:20260701T100000",
            "SUMMARY:Seattle Call",
            "END:VEVENT",
            "BEGIN:VEVENT",
            "UID:win-2",
            "DTSTART;TZID=\"W. Europe Standard Time\":20260701T180000",
            "DTEND;TZID=\"W. Europe Standard Time\":20260701T190000",
            "SUMMARY:Berlin Call",
            "END:VEVENT",
            "BEGIN:VEVENT",
            "UID:vtz-1",
            "DTSTART;TZID=Custom/Plus0530:20260701T100000",
            "DTEND;TZID=Custom/Plus0530:20260701T110000",
            "SUMMARY:Custom Offset Call",
            "END:VEVENT",
            "END:VCALENDAR",
        ].joined(separator: "\r\n")

        let parsed = ICSParser.parse(ics, calendarID: calendarID)
        #expect(parsed.events.count == 3)

        let expectedLA = try #require(TimezoneMath.makeDate(year: 2026, month: 7, day: 1, hour: 9, in: "America/Los_Angeles"))
        #expect(parsed.events[0].timeZoneID == "America/Los_Angeles")
        #expect(parsed.events[0].startDate == expectedLA)

        let expectedBerlin = try #require(TimezoneMath.makeDate(year: 2026, month: 7, day: 1, hour: 18, in: "Europe/Berlin"))
        #expect(parsed.events[1].timeZoneID == "Europe/Berlin")
        #expect(parsed.events[1].startDate == expectedBerlin)

        let expectedCustom = try #require(TimezoneMath.makeDate(year: 2026, month: 7, day: 1, hour: 4, minute: 30, in: "UTC"))
        #expect(parsed.events[2].startDate == expectedCustom)
        #expect(parsed.warnings.count == 1) // fallback warning for Custom/Plus0530
    }

    @Test("All-day single and multi-day VALUE=DATE events preserve exclusive DTEND with zero day shift")
    func allDayZeroDayShiftRoundTrip() throws {
        let tz = "America/Los_Angeles"
        let singleStart = try #require(TimezoneMath.makeDate(year: 2026, month: 12, day: 25, in: tz))
        let singleEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 12, day: 26, in: tz))
        let multiStart = try #require(TimezoneMath.makeDate(year: 2026, month: 5, day: 10, in: tz))
        let multiEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 5, day: 13, in: tz))

        let single = Event(
            calendarID: calendarID,
            iCalUID: "allday-1@takt.local",
            title: "Holiday",
            startDate: singleStart,
            endDate: singleEnd,
            timeZoneID: tz,
            isAllDay: true
        )
        let multi = Event(
            calendarID: calendarID,
            iCalUID: "allday-multi@takt.local",
            title: "Offsite",
            startDate: multiStart,
            endDate: multiEnd,
            timeZoneID: tz,
            isAllDay: true
        )

        let ics = ICSExporter.exportEvents([single, multi], dtStamp: fixedStamp)
        #expect(ics.contains("DTSTART;VALUE=DATE:20261225\r\n"))
        #expect(ics.contains("DTEND;VALUE=DATE:20261226\r\n"))
        #expect(ics.contains("DTSTART;VALUE=DATE:20260510\r\n"))
        #expect(ics.contains("DTEND;VALUE=DATE:20260513\r\n"))

        let parsed = ICSParser.parse(ics, calendarID: calendarID, defaultTimeZoneID: tz)
        #expect(parsed.warnings.isEmpty)
        #expect(parsed.events.count == 2)

        let cal = TimezoneMath.calendar(for: tz)
        let pSingle = parsed.events[0]
        #expect(pSingle.isAllDay == true)
        #expect(cal.component(.year, from: pSingle.startDate) == 2026)
        #expect(cal.component(.month, from: pSingle.startDate) == 12)
        #expect(cal.component(.day, from: pSingle.startDate) == 25)
        #expect(cal.component(.day, from: pSingle.endDate) == 26)

        let pMulti = parsed.events[1]
        #expect(pMulti.isAllDay == true)
        #expect(cal.component(.day, from: pMulti.startDate) == 10)
        #expect(cal.component(.day, from: pMulti.endDate) == 13)

        // Malformed equal DTSTART == DTEND on VALUE=DATE is repaired to 1 day with warning
        let malformedAllDay = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Test//Test//EN",
            "BEGIN:VEVENT",
            "UID:bad-allday",
            "DTSTART;VALUE=DATE:20260401",
            "DTEND;VALUE=DATE:20260401",
            "SUMMARY:Same Day",
            "END:VEVENT",
            "END:VCALENDAR",
        ].joined(separator: "\r\n")
        let repaired = ICSParser.parse(malformedAllDay, calendarID: calendarID, defaultTimeZoneID: tz)
        #expect(repaired.events.count == 1)
        #expect(repaired.warnings.count == 1)
        #expect(cal.component(.day, from: repaired.events[0].endDate) == 2)
    }

    @Test("Recurring RRULE + EXDATE + RECURRENCE-ID override round-trip and links master ID")
    func recurringWithExdateAndOverrideRoundTrip() throws {
        let tz = "America/Los_Angeles"
        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 2, hour: 9, minute: 0, in: tz))
        let ex1 = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 4, hour: 9, minute: 0, in: tz))
        let ex2 = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 6, hour: 9, minute: 0, in: tz))
        let recID = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 9, hour: 9, minute: 0, in: tz))
        let overrideStart = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 9, hour: 11, minute: 0, in: tz))

        let master = Event(
            calendarID: calendarID,
            iCalUID: "standup-series@takt.local",
            title: "Daily Standup",
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=WEEKLY;BYDAY=MO,WE,FR;COUNT=6",
            exdates: [ex1, ex2]
        )
        let override = Event(
            calendarID: calendarID,
            iCalUID: "standup-series@takt.local",
            title: "Daily Standup (Moved)",
            startDate: overrideStart,
            endDate: overrideStart.addingTimeInterval(2700),
            timeZoneID: tz,
            recurringMasterID: master.id,
            recurrenceID: recID
        )

        // Export override BEFORE master to verify two-pass master linking
        let ics = ICSExporter.exportEvents([override, master], dtStamp: fixedStamp)
        let parsed = ICSParser.parse(ics, calendarID: calendarID)

        #expect(parsed.warnings.isEmpty)
        #expect(parsed.events.count == 2)

        let pOverride = parsed.events[0]
        let pMaster = parsed.events[1]
        #expect(pMaster.rrule == master.rrule)
        #expect(pMaster.exdates == [ex1, ex2])
        #expect(pOverride.recurrenceID == recID)
        #expect(pOverride.recurringMasterID == pMaster.id)
        #expect(pOverride.startDate == overrideStart)
    }

    @Test("DURATION-only VEVENT parses timed and day durations")
    func durationOnlyEvents() throws {
        let ics = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Test//Test//EN",
            "BEGIN:VEVENT",
            "UID:dur-timed",
            "DTSTART:20260901T100000Z",
            "DURATION:PT1H30M",
            "SUMMARY:Workshop",
            "END:VEVENT",
            "BEGIN:VEVENT",
            "UID:dur-days",
            "DTSTART;VALUE=DATE:20260905",
            "DURATION:P2D",
            "SUMMARY:Retreat",
            "END:VEVENT",
            "END:VCALENDAR",
        ].joined(separator: "\r\n")

        let parsed = ICSParser.parse(ics, calendarID: calendarID, defaultTimeZoneID: "UTC")
        #expect(parsed.warnings.isEmpty)
        #expect(parsed.events.count == 2)

        #expect(parsed.events[0].endDate.timeIntervalSince(parsed.events[0].startDate) == 5400)
        #expect(parsed.events[1].isAllDay == true)
        let cal = TimezoneMath.calendar(for: "UTC")
        #expect(cal.component(.day, from: parsed.events[1].endDate) == 7)
    }

    @Test("Long UTF-8/emoji DESCRIPTION with escaped chars folds at <= 75 octets and round-trips")
    func lineFoldingAndTextEscapingRoundTrip() throws {
        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 4, day: 10, hour: 13, in: "UTC"))
        let longNotes = [
            "Agenda: review Q2 roadmap, finalize pricing; check backslash \\ path.",
            "Attendees: Zoë, Renée, 田中太郎, José 🚀✨🎉🔥💡",
            "Notes line 3 with repeated UTF-8 multibyte text: café naïve über résumé — こんにちは世界!",
            "Final line: a,b;c\\nliteral? No, real newline above."
        ].joined(separator: "\n")

        let event = Event(
            calendarID: calendarID,
            iCalUID: "fold-utf8@takt.local",
            title: "Launch, Plan; Review \\ Q2 🚀",
            notes: longNotes,
            location: "Room 4; Floor 2, Building A",
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            timeZoneID: "UTC"
        )

        let ics = ICSExporter.exportEvent(event, dtStamp: fixedStamp)

        // Verify every physical line obeys RFC 5545 75-octet maximum
        let physicalLines = ics.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        for line in physicalLines {
            #expect(line.utf8.count <= 75, "Line exceeded 75 UTF-8 octets (\(line.utf8.count)): \(line)")
        }
        // Verify continuation folding actually occurred
        #expect(physicalLines.contains { $0.hasPrefix(" ") })

        let parsed = ICSParser.parse(ics, calendarID: calendarID)
        #expect(parsed.warnings.isEmpty)
        #expect(parsed.events.count == 1)
        #expect(parsed.events[0].title == event.title)
        #expect(parsed.events[0].notes == event.notes)
        #expect(parsed.events[0].location == event.location)
    }

    @Test("Attendees, organizer, VALARM reminders, and calendar export round-trip")
    func attendeesOrganizerAndAlarmsRoundTrip() throws {
        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 11, day: 12, hour: 15, in: "UTC"))
        let encodedReminders = try JSONEncoder().encode([
            ICSReminder(method: "popup", minutes: 15),
            ICSReminder(method: "email", minutes: 60),
        ])
        let remindersJSON = try #require(String(data: encodedReminders, encoding: .utf8))
        let event = Event(
            calendarID: calendarID,
            iCalUID: "invite-1@takt.local",
            title: "Quarterly Review",
            notes: "Join link: https://zoom.us/j/987654321?pwd=xyz",
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            timeZoneID: "UTC",
            organizerEmail: "alice@example.com",
            organizerName: "Alice, Lead",
            remindersJSON: remindersJSON
        )
        let attendees = [
            EventAttendee(
                eventID: event.id,
                email: "bob@example.com",
                displayName: "Bob Smith",
                responseStatus: .accepted,
                isOptional: false
            ),
            EventAttendee(
                eventID: event.id,
                email: "carol@example.com",
                displayName: "Carol; Design",
                responseStatus: .tentative,
                isOptional: true
            ),
        ]
        let calendar = CalendarSource(
            accountID: UUID(),
            remoteID: "local-work",
            title: "Work Calendar"
        )

        let ics = ICSExporter.exportCalendar(
            calendar,
            events: [event],
            attendeesByEventID: [event.id: attendees],
            dtStamp: fixedStamp
        )
        #expect(ics.contains("X-WR-CALNAME:Work Calendar\r\n"))
        #expect(ics.contains("TRIGGER:-PT15M\r\n"))
        #expect(ics.contains("TRIGGER:-PT1H\r\n"))

        let parsed = ICSParser.parse(ics, calendarID: calendarID)
        #expect(parsed.warnings.isEmpty)
        #expect(parsed.calendarName == "Work Calendar")
        #expect(parsed.parsedEvents.count == 1)

        let item = parsed.parsedEvents[0]
        #expect(item.event.organizerEmail == "alice@example.com")
        #expect(item.event.organizerName == "Alice, Lead")
        #expect(item.event.meetingURL?.host() == "zoom.us")
        #expect(item.rawURL == nil) // extracted from notes via MeetingLinkExtractor
        #expect(item.attendees.count == 2)
        #expect(item.attendees[0].email == "bob@example.com")
        #expect(item.attendees[0].displayName == "Bob Smith")
        #expect(item.attendees[0].responseStatus == .accepted)
        #expect(item.attendees[0].isOptional == false)
        #expect(item.attendees[1].email == "carol@example.com")
        #expect(item.attendees[1].displayName == "Carol; Design")
        #expect(item.attendees[1].responseStatus == .tentative)
        #expect(item.attendees[1].isOptional == true)
        #expect(item.reminders == [
            ICSReminder(method: "popup", minutes: 15),
            ICSReminder(method: "email", minutes: 60),
        ])
    }

    @Test("Google-wrapped remindersJSON exports cleanly as VALARM")
    func googleRemindersJSONExportCompatibility() throws {
        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 5, day: 1, hour: 12, in: "UTC"))
        let event = Event(
            calendarID: calendarID,
            iCalUID: "google-rem@takt.local",
            title: "Reminder Test",
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            timeZoneID: "UTC",
            remindersJSON: #"{"useDefault":false,"overrides":[{"method":"popup","minutes":10}]}"#
        )
        let ics = ICSExporter.exportEvent(event, dtStamp: fixedStamp)
        #expect(ics.contains("BEGIN:VALARM\r\n"))
        #expect(ics.contains("TRIGGER:-PT10M\r\n"))
        let parsed = ICSParser.parse(ics, calendarID: calendarID)
        #expect(parsed.parsedEvents[0].reminders == [ICSReminder(method: "popup", minutes: 10)])
    }

    @Test("Malformed events produce warnings without aborting valid sibling events")
    func malformedEventTolerance() {
        let ics = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Broken//Test//EN",
            "METHOD:REQUEST",
            "MALFORMED LINE WITHOUT COLON",
            "BEGIN:VEVENT",
            "UID:missing-dtstart",
            "SUMMARY:No Start",
            "END:VEVENT",
            "BEGIN:VEVENT",
            "UID:bad-dtstart",
            "DTSTART:NOT-A-DATE",
            "SUMMARY:Bad Start",
            "END:VEVENT",
            "BEGIN:VEVENT",
            "UID:valid-event",
            "DTSTART:20260715T120000Z",
            "DTEND:20260715T130000Z",
            "SUMMARY:Valid Event",
            "END:VEVENT",
            "BEGIN:VEVENT",
            "UID:unterminated",
            "DTSTART:20260716T120000Z",
            "END:VCALENDAR",
        ].joined(separator: "\n")

        let parsed = ICSParser.parse(ics, calendarID: calendarID)
        #expect(parsed.method == .request)
        #expect(parsed.events.count == 1)
        #expect(parsed.events[0].iCalUID == "valid-event")
        #expect(parsed.events[0].title == "Valid Event")
        #expect(parsed.warnings.count >= 4)
    }

    @Test("Multiple EXDATE lines and comma-separated values both parse")
    func multipleExdateLines() throws {
        let ics = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Test//Test//EN",
            "BEGIN:VEVENT",
            "UID:multi-ex",
            "DTSTART:20260501T090000Z",
            "DTEND:20260501T100000Z",
            "RRULE:FREQ=DAILY;COUNT=5",
            "EXDATE:20260502T090000Z,20260503T090000Z",
            "EXDATE:20260504T090000Z",
            "SUMMARY:Daily",
            "END:VEVENT",
            "END:VCALENDAR",
        ].joined(separator: "\r\n")

        let parsed = ICSParser.parse(ics, calendarID: calendarID)
        #expect(parsed.warnings.isEmpty)
        #expect(parsed.events.count == 1)
        #expect(parsed.events[0].exdates.count == 3)
    }

    @Test("CRLF, CR, and LF newlines all escape cleanly to \\n")
    func escapeMixedNewlines() {
        #expect(ICSExporter.escapeText("a\r\nb\rc\nd") == "a\\nb\\nc\\nd")
    }
}
