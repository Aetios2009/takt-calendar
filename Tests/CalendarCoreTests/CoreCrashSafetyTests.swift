import CoreGraphics
import Foundation
import Testing
@testable import CalendarCore

@Suite("CalendarCore Crash Safety & Adversarial Fuzz Tests")
struct CoreCrashSafetyTests {
    private let calendarID = UUID()

    // MARK: - ICSParser & ICSExporter Adversarial Inputs

    @Test("ICSParser survives empty, binary, non-UTF8, truncated, mixed-CRLF, and gigantic lines")
    func icsParserAdversarialPayloads() {
        let empty = ICSParser.parse("", calendarID: calendarID)
        #expect(empty.events.isEmpty)

        // Random-looking non-UTF8 binary data with null bytes and invalid lead bytes
        let binary = Data([0xFF, 0xFE, 0x00, 0x80, 0x81, 0xC0, 0xC1, 0xF5, 0x0D, 0x0A, 0x20, 0xFF, 0x00])
        _ = ICSParser.parse(data: binary, calendarID: calendarID)

        // Truncated / missing END:VEVENT / mismatched END:VALARM
        let truncated = [
            "BEGIN:VCALENDAR",
            "BEGIN:VTIMEZONE",
            "TZID:NonExistent/City",
            "BEGIN:STANDARD",
            "TZOFFSETTO:+9999",
            "END:VEVENT",
            "BEGIN:VEVENT",
            "UID:dup-uid",
            "DTSTART:20260101T100000Z",
            "BEGIN:VALARM",
            "TRIGGER:-P999999999999999999999999W",
            "END:VALARM",
            "BEGIN:VEVENT",
            "UID:dup-uid",
            "DTSTART:20260102T100000Z",
            "DTEND:garbage",
            "RRULE:FREQ=DAILY;INTERVAL=-1;COUNT=-10;BYDAY=999MO,-999FR",
            "EXDATE:bad,20260230,20260102T100000Z",
            "ATTENDEE;CN=\"unclosed quote:mailto:a@b.com",
            "SUMMARY:No End VEVENT"
        ].joined(separator: "\r")
        let truncatedResult = ICSParser.parse(truncated, calendarID: calendarID)
        #expect(!truncatedResult.warnings.isEmpty)

        // Mixed CRLF/CR/LF and gigantic 120KB single SUMMARY line
        let hugeSummary = String(repeating: "A", count: 120_000)
        let hugeICS = "BEGIN:VCALENDAR\r\nVERSION:2.0\nBEGIN:VEVENT\r"
            + "UID:huge-1\r\nDTSTART:20260301T090000Z\nDTEND:20260301T100000Z\r\n"
            + "SUMMARY:\(hugeSummary)\r\nEND:VEVENT\nEND:VCALENDAR\r"
        let hugeResult = ICSParser.parse(hugeICS, calendarID: calendarID)
        #expect(hugeResult.events.count == 1)
        #expect(hugeResult.events[0].title.count == 120_000)
    }

    @Test("ICSParser handles duplicate UIDs and malformed VTIMEZONE/ATTENDEE/URL/DURATION cleanly")
    func icsParserDuplicateUIDsAndMalformedProps() {
        let ics = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "BEGIN:VTIMEZONE",
            "TZID:Fake/Zone",
            "BEGIN:STANDARD",
            "TZOFFSETTO:invalid",
            "END:STANDARD",
            "END:VTIMEZONE",
            "BEGIN:VEVENT",
            "UID:same-uid",
            "DTSTART;TZID=Fake/Zone:20260601T090000",
            "DURATION:PT999999999999999999999S",
            "SUMMARY:First",
            "END:VEVENT",
            "BEGIN:VEVENT",
            "UID:same-uid",
            "DTSTART:20260602T090000Z",
            "RECURRENCE-ID:not-a-date",
            "ATTENDEE:   ",
            "ATTENDEE:mailto:",
            "URL:not a valid url :::",
            "SUMMARY:",
            "END:VEVENT",
            "END:VCALENDAR"
        ].joined(separator: "\r\n")

        let parsed = ICSParser.parse(ics, calendarID: calendarID)
        #expect(parsed.events.count == 2)
        #expect(parsed.events[1].title == "(No title)")
    }

    @Test("ICSExporter and ICSTimeZoneMapper handle non-finite dates and extreme offsets")
    func icsExporterAndTZMapperExtremes() {
        let nanDate = Date(timeIntervalSince1970: .nan)
        let infDate = Date(timeIntervalSince1970: .infinity)
        let event = Event(
            calendarID: calendarID,
            iCalUID: "",
            title: "NaN Event",
            startDate: nanDate,
            endDate: infDate,
            timeZoneID: "America/Los_Angeles",
            exdates: [nanDate, infDate],
            remindersJSON: "{corrupt json"
        )
        let exported = ICSExporter.exportEvent(event, dtStamp: nanDate)
        #expect(exported.contains("BEGIN:VEVENT"))
        #expect(exported.contains("END:VEVENT"))

        let allDayEvent = Event(
            calendarID: calendarID,
            title: "All-Day Inf",
            startDate: Date(timeIntervalSince1970: -.infinity),
            endDate: infDate,
            timeZoneID: "Invalid/TZID",
            isAllDay: true
        )
        let exportedAllDay = ICSExporter.exportEvent(allDayEvent, dtStamp: infDate)
        #expect(exportedAllDay.contains("BEGIN:VEVENT"))

        // Must never trap on abs(Int.min)
        #expect(!ICSTimeZoneMapper.formatUTCOffset(Int.min).isEmpty)
        #expect(!ICSTimeZoneMapper.formatUTCOffset(Int.max).isEmpty)
    }

    // MARK: - RecurrenceEngine & RecurrenceRule Extremes

    @Test("RecurrenceEngine handles year 0001, year 9999, extreme COUNT/INTERVAL, Int.min BYSETPOS/BYDAY")
    func recurrenceExtremeDatesAndIntMin() throws {
        let tz = "UTC"
        let year0001 = try #require(TimezoneMath.makeDate(year: 1, month: 1, day: 1, hour: 9, in: tz))
        let year9999 = try #require(TimezoneMath.makeDate(year: 9999, month: 12, day: 31, hour: 9, in: tz))
        let window0001 = DateInterval(start: year0001, end: year0001.addingTimeInterval(3 * 86_400))
        let window9999 = DateInterval(start: year9999.addingTimeInterval(-86_400), end: year9999.addingTimeInterval(86_400))

        let earlyMaster = Event(
            calendarID: calendarID,
            title: "Year 0001",
            startDate: year0001,
            endDate: year0001.addingTimeInterval(3600),
            timeZoneID: tz,
            rrule: "FREQ=DAILY;INTERVAL=\(Int.max);COUNT=\(Int.max)"
        )
        let earlyOccs = RecurrenceEngine.expand(master: earlyMaster, in: window0001)
        #expect(earlyOccs.count == 1)
        _ = RecurrenceEngine.computeRecurrenceEnd(master: earlyMaster)

        let lateMaster = Event(
            calendarID: calendarID,
            title: "Year 9999",
            startDate: year9999,
            endDate: year9999.addingTimeInterval(3600),
            timeZoneID: tz,
            rrule: "FREQ=YEARLY;INTERVAL=1;COUNT=5"
        )
        let lateOccs = RecurrenceEngine.expand(master: lateMaster, in: window9999)
        #expect(lateOccs.count == 1)
        _ = RecurrenceEngine.computeRecurrenceEnd(master: lateMaster)

        // Direct RecurrenceRule with Int.min/Int.max values must not trap on abs()
        let extremeRule = RecurrenceRule(
            frequency: .monthly,
            interval: Int.min,
            count: -100,
            until: Date(timeIntervalSince1970: .nan),
            byDay: [ByDayRule(ordinal: Int.min, weekday: .monday)],
            byMonthDay: [Int.min, Int.max],
            byMonth: [1],
            bySetPos: [Int.min, Int.max]
        )
        #expect(extremeRule.interval == 1)
        #expect(extremeRule.count == 0)
        #expect(extremeRule.until == nil)

        let extremeMaster = Event(
            calendarID: calendarID,
            title: "Extreme Rule",
            startDate: Date(timeIntervalSince1970: 1_767_225_600),
            endDate: Date(timeIntervalSince1970: 1_767_229_200),
            timeZoneID: tz,
            rrule: extremeRule.rruleString
        )
        #expect(RecurrenceEngine.expand(master: extremeMaster, in: window0001).isEmpty)
    }

    @Test("RecurrenceEngine and EventOccurrence.id survive NaN, Inf, and distant dates")
    func recurrenceAndOccurrenceIDNonFiniteDates() {
        let nanDate = Date(timeIntervalSince1970: .nan)
        let infDate = Date(timeIntervalSince1970: .infinity)
        let negInfDate = Date(timeIntervalSince1970: -.infinity)
        let validStart = Date(timeIntervalSince1970: 1_767_225_600)
        let validWindow = DateInterval(start: validStart, end: validStart.addingTimeInterval(7 * 86_400))

        // EventOccurrence.id must never trap
        let dummy = Event(calendarID: calendarID, title: "Dummy", startDate: validStart, endDate: validStart)
        for badDate in [nanDate, infDate, negInfDate, .distantPast, .distantFuture] {
            let occ = EventOccurrence(masterEvent: dummy, occurrenceStart: badDate, occurrenceEnd: badDate)
            #expect(!occ.id.isEmpty)
        }

        // Non-finite master dates return empty safely
        let nanMaster = Event(calendarID: calendarID, title: "NaN", startDate: nanDate, endDate: validStart, rrule: "FREQ=DAILY")
        #expect(RecurrenceEngine.expand(master: nanMaster, in: validWindow).isEmpty)
        #expect(RecurrenceEngine.computeRecurrenceEnd(master: nanMaster) == nil)

        // Non-finite exdates and overrides are ignored safely
        let master = Event(
            calendarID: calendarID,
            title: "Valid Master",
            startDate: validStart,
            endDate: validStart.addingTimeInterval(1800),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;COUNT=2",
            exdates: [nanDate, infDate, negInfDate, .distantPast, .distantFuture]
        )
        let badOverride = Event(
            calendarID: calendarID,
            title: "Bad Override",
            startDate: nanDate,
            endDate: infDate,
            recurringMasterID: master.id,
            recurrenceID: infDate
        )
        let occs = RecurrenceEngine.expand(master: master, in: validWindow, overrides: [badOverride])
        #expect(occs.count == 2)
    }

    // MARK: - OverlapLayoutEngine & TimeGridGeometry

    @Test("OverlapLayoutEngine survives NaN, Inf, zero, and negative layout parameters and dates")
    func overlapLayoutNonFiniteAndNegativeInputs() {
        let dayStart = Date(timeIntervalSince1970: 1_767_225_600)
        let dayEnd = dayStart.addingTimeInterval(86_400)
        let nanDate = Date(timeIntervalSince1970: .nan)

        let events = [
            TimeGridEvent(id: "ok", title: "OK", startDate: dayStart, endDate: dayStart.addingTimeInterval(3600)),
            TimeGridEvent(id: "nan", title: "NaN", startDate: nanDate, endDate: dayEnd),
            TimeGridEvent(id: "inv", title: "Inverted", startDate: dayStart.addingTimeInterval(3600), endDate: dayStart),
            TimeGridEvent(id: "allday-bad", title: "AllDay Bad", startDate: nanDate, endDate: dayEnd, isAllDay: true),
            TimeGridEvent(id: "allday-inv", title: "AllDay Inv", startDate: dayEnd, endDate: dayStart, isAllDay: true)
        ]

        let placed = OverlapLayoutEngine.layoutDayEvents(
            events,
            dayStart: dayStart,
            dayEnd: dayEnd,
            dayIndex: 0,
            dayOriginX: .nan,
            dayWidth: -10,
            hourHeight: .infinity,
            minVisualMinutes: -30,
            innerGutter: .nan,
            horizontalPadding: -.infinity,
            minTileHeight: -5
        )
        #expect(placed.count == 2)
        for item in placed {
            #expect(item.frame.origin.x.isFinite)
            #expect(item.frame.origin.y.isFinite)
            #expect(item.frame.width.isFinite)
            #expect(item.frame.height.isFinite)
        }

        // Non-finite dayStart/dayEnd returns empty
        #expect(OverlapLayoutEngine.layoutDayEvents(
            events, dayStart: nanDate, dayEnd: dayEnd, dayIndex: 0, dayOriginX: 0, dayWidth: 200, hourHeight: 60
        ).isEmpty)

        // All-day layout ignores NaN and inverted spans
        let allDayPlaced = OverlapLayoutEngine.layoutAllDayEvents(
            events, days: [nanDate, dayStart], calendar: TimezoneMath.calendar(for: "UTC")
        )
        #expect(allDayPlaced.isEmpty)
    }

    @Test("TimeGridGeometry survives non-finite init, coordinates, dates, and edgeThreshold")
    func timeGridGeometryCrashSafety() {
        let dayStart = Date(timeIntervalSince1970: 1_767_225_600)
        let cal = TimezoneMath.calendar(for: "UTC")
        let geo = TimeGridGeometry(days: [dayStart], calendar: cal, dayColumnWidth: .nan, hourHeight: -50)

        #expect(geo.dayColumnWidth == 1)
        #expect(geo.hourHeight == 1)
        #expect(geo.dayIndex(forX: .nan) == 0)
        #expect(geo.minuteOffset(forY: .nan, dayIndex: 0, snap: .fifteenMinutes) == 0)
        #expect(geo.yPosition(forDate: Date(timeIntervalSince1970: .nan), dayIndex: 0) == nil)
        #expect(geo.hitTestEvent(at: CGPoint(x: CGFloat.nan, y: 0), placedEventsByDay: [[]], edgeThreshold: .nan) == .none)
    }

    // MARK: - NaturalLanguageParser, MeetingLinkExtractor, EventRemindersCodec

    @Test("NaturalLanguageParser survives integer overflow, invalid clock times, and non-finite referenceDate")
    func naturalLanguageParserOverflowSafety() {
        let ref = Date(timeIntervalSince1970: 1_767_225_600)
        let inputs = [
            "",
            "in 99999999999999999999 hours",
            "in 9223372036854775807 hours",
            "in 9223372036854775807 minutes",
            "Sync at 2pm for 9223372036854775807 hours",
            "Sync 99:99pm - 99:99am",
            "Meeting at 88:77pm",
            String(repeating: "tomorrow 2pm ", count: 200)
        ]

        for input in inputs {
            let draft = NaturalLanguageParser.parse(input, referenceDate: ref, timeZoneID: "Invalid/Zone")
            #expect(draft.startDate.timeIntervalSince1970.isFinite)
            #expect(draft.endDate.timeIntervalSince1970.isFinite)
        }

        let nanRefDraft = NaturalLanguageParser.parse("Call in 2h", referenceDate: Date(timeIntervalSince1970: .nan))
        #expect(nanRefDraft.startDate.timeIntervalSince1970.isFinite)
        #expect(nanRefDraft.endDate.timeIntervalSince1970.isFinite)
    }

    @Test("MeetingLinkExtractor and EventRemindersCodec handle huge/corrupt inputs safely")
    func meetingLinkAndRemindersAdversarial() {
        let hugeText = String(repeating: "http://not-zoom.us/ ", count: 5_000)
        #expect(MeetingLinkExtractor.extractURL(from: hugeText) == nil)
        #expect(MeetingLinkExtractor.extractURL(from: "") == nil)

        #expect(EventRemindersCodec.decode(from: nil).isEmpty)
        #expect(EventRemindersCodec.decode(from: "").isEmpty)
        #expect(EventRemindersCodec.decode(from: "{bad").isEmpty)
        #expect(EventRemindersCodec.decode(from: #"[{"method":"popup","minutes":-50}]"#) == [ICSReminder(method: "popup", minutes: 0)])
    }
}
