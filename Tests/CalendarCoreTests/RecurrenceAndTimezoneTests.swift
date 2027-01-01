import Foundation
import Testing
@testable import CalendarCore

@Suite("CalendarCore Recurrence, Timezone & Parsing Tests")
struct RecurrenceAndTimezoneTests {
    private let calendarID = UUID()

    @Test("DST spring-forward and fall-back day lengths in America/Los_Angeles")
    func dstDayLengths() throws {
        let tz = "America/Los_Angeles"
        let springForward = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 8, hour: 12, in: tz))
        let fallBack = try #require(TimezoneMath.makeDate(year: 2026, month: 11, day: 1, hour: 12, in: tz))

        #expect(TimezoneMath.hoursInDay(containing: springForward, in: tz) == 23.0)
        #expect(TimezoneMath.hoursInDay(containing: fallBack, in: tz) == 25.0)
    }

    @Test("Daily recurrence preserves wall-clock time across DST spring-forward")
    func dailyRecurrenceAcrossDST() throws {
        let tz = "America/Los_Angeles"
        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 7, hour: 9, minute: 0, in: tz))
        let end = start.addingTimeInterval(3600)
        let windowEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 10, hour: 23, minute: 59, in: tz))

        let master = Event(
            calendarID: calendarID,
            title: "Morning Standup",
            startDate: start,
            endDate: end,
            timeZoneID: tz,
            rrule: "FREQ=DAILY;COUNT=3"
        )

        let occurrences = RecurrenceEngine.expand(master: master, in: DateInterval(start: start, end: windowEnd))
        #expect(occurrences.count == 3)

        let cal = TimezoneMath.calendar(for: tz)
        for occ in occurrences {
            #expect(cal.component(.hour, from: occ.occurrenceStart) == 9)
            #expect(cal.component(.minute, from: occ.occurrenceStart) == 0)
        }
    }

    @Test("Weekly BYDAY=MO,WE,FR with COUNT")
    func weeklyByDay() throws {
        let tz = "UTC"
        // 2026-01-05 is a Monday
        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 5, hour: 10, in: tz))
        let master = Event(
            calendarID: calendarID,
            title: "MWF Sync",
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=WEEKLY;BYDAY=MO,WE,FR;COUNT=4"
        )
        let windowEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 20, hour: 0, in: tz))
        let occurrences = RecurrenceEngine.expand(master: master, in: DateInterval(start: start, end: windowEnd))
        #expect(occurrences.count == 4)

        let cal = TimezoneMath.calendar(for: tz)
        let days = occurrences.map { cal.component(.day, from: $0.occurrenceStart) }
        #expect(days == [5, 7, 9, 12])
    }

    @Test("Monthly ordinal BYDAY=2MO and -1FR")
    func monthlyOrdinals() throws {
        let tz = "UTC"
        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 1, hour: 15, in: tz))
        let windowEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 1, hour: 0, in: tz))

        let secondMonday = Event(
            calendarID: calendarID,
            title: "2nd Monday",
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            timeZoneID: tz,
            rrule: "FREQ=MONTHLY;BYDAY=2MO;COUNT=2"
        )
        let secondMonOccs = RecurrenceEngine.expand(master: secondMonday, in: DateInterval(start: start, end: windowEnd))
        let cal = TimezoneMath.calendar(for: tz)
        #expect(secondMonOccs.map { cal.component(.day, from: $0.occurrenceStart) } == [12, 9])

        let lastFriday = Event(
            calendarID: calendarID,
            title: "Last Friday",
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            timeZoneID: tz,
            rrule: "FREQ=MONTHLY;BYDAY=-1FR;COUNT=2"
        )
        let lastFriOccs = RecurrenceEngine.expand(master: lastFriday, in: DateInterval(start: start, end: windowEnd))
        #expect(lastFriOccs.map { cal.component(.day, from: $0.occurrenceStart) } == [30, 27])
    }

    @Test("Month-end clamping Jan 31 -> Feb 28/29 and Leap Year Feb 29")
    func monthEndAndLeapYearClamping() throws {
        let tz = "UTC"
        let jan31 = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 31, hour: 10, in: tz))
        let apr1 = try #require(TimezoneMath.makeDate(year: 2026, month: 4, day: 1, hour: 0, in: tz))

        let monthly = Event(
            calendarID: calendarID,
            title: "Month End",
            startDate: jan31,
            endDate: jan31.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=MONTHLY;COUNT=3"
        )
        let occs = RecurrenceEngine.expand(master: monthly, in: DateInterval(start: jan31, end: apr1))
        let cal = TimezoneMath.calendar(for: tz)
        #expect(occs.map { cal.component(.day, from: $0.occurrenceStart) } == [31, 28, 31])

        // Leap year 2024 Feb 29 -> 2025 Feb 28
        let feb29 = try #require(TimezoneMath.makeDate(year: 2024, month: 2, day: 29, hour: 12, in: tz))
        let end2026 = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 1, hour: 0, in: tz))
        let yearly = Event(
            calendarID: calendarID,
            title: "Leap Anniversary",
            startDate: feb29,
            endDate: feb29.addingTimeInterval(3600),
            timeZoneID: tz,
            rrule: "FREQ=YEARLY;COUNT=2"
        )
        let leapOccs = RecurrenceEngine.expand(master: yearly, in: DateInterval(start: feb29, end: end2026))
        #expect(leapOccs.count == 2)
        #expect(cal.component(.day, from: leapOccs[1].occurrenceStart) == 28)
    }

    @Test("EXDATE exclusions and RECURRENCE-ID overrides")
    func exdateAndOverrides() throws {
        let tz = "UTC"
        let day1 = try #require(TimezoneMath.makeDate(year: 2026, month: 5, day: 1, hour: 9, in: tz))
        let day2 = try #require(TimezoneMath.makeDate(year: 2026, month: 5, day: 2, hour: 9, in: tz))
        let day3 = try #require(TimezoneMath.makeDate(year: 2026, month: 5, day: 3, hour: 9, in: tz))
        let windowEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 5, day: 5, hour: 0, in: tz))

        let master = Event(
            calendarID: calendarID,
            title: "Daily",
            startDate: day1,
            endDate: day1.addingTimeInterval(3600),
            timeZoneID: tz,
            rrule: "FREQ=DAILY;COUNT=3",
            exdates: [day2]
        )

        let override = Event(
            calendarID: calendarID,
            title: "Daily (Rescheduled)",
            startDate: day3,
            endDate: day3.addingTimeInterval(5400),
            timeZoneID: tz,
            recurringMasterID: master.id
        )

        let occs = RecurrenceEngine.expand(
            master: master,
            in: DateInterval(start: day1, end: windowEnd),
            overrides: [override]
        )
        #expect(occs.count == 2)
        #expect(occs[0].occurrenceStart == day1)
        #expect(occs[1].isDetachedOverride == true)
        #expect(occs[1].masterEvent.title == "Daily (Rescheduled)")
    }

    @Test("Meeting link extractor detects Zoom, Meet, Teams, FaceTime, Webex")
    func meetingLinkExtraction() {
        #expect(MeetingLinkExtractor.extractURL(location: "https://zoom.us/j/123456789?pwd=abc", notes: nil)?.host() == "zoom.us")
        #expect(MeetingLinkExtractor.extractURL(location: nil, notes: "Join at https://meet.google.com/abc-defg-hij.")?.host() == "meet.google.com")
        #expect(MeetingLinkExtractor.extractURL(location: nil, notes: "https://teams.microsoft.com/l/meetup-join/19%3ameeting")?.host() == "teams.microsoft.com")
        #expect(MeetingLinkExtractor.extractURL(location: "https://facetime.apple.com/join#v=1&p=xyz", notes: nil)?.host() == "facetime.apple.com")
        #expect(MeetingLinkExtractor.extractURL(location: nil, notes: "https://acme.webex.com/meet/room1")?.host() == "acme.webex.com")
    }

    @Test("Natural language quick-add parser handles relative dates and time ranges")
    func naturalLanguageParsing() throws {
        let tz = "UTC"
        let ref = try #require(TimezoneMath.makeDate(year: 2026, month: 6, day: 10, hour: 9, minute: 0, in: tz))
        let draft = NaturalLanguageParser.parse("Sync with Maya tomorrow 2pm-3pm", referenceDate: ref, timeZoneID: tz)

        let cal = TimezoneMath.calendar(for: tz)
        #expect(draft.title == "Sync with Maya")
        #expect(draft.isAllDay == false)
        #expect(cal.component(.day, from: draft.startDate) == 11)
        #expect(cal.component(.hour, from: draft.startDate) == 14)
        #expect(cal.component(.hour, from: draft.endDate) == 15)
    }
}
