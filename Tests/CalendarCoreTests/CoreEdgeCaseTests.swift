import CoreGraphics
import Foundation
import Testing
@testable import CalendarCore

@Suite("CalendarCore Edge Cases & RFC 5545 Hardening Tests")
struct CoreEdgeCaseTests {
    private let calendarID = UUID()
    private let fixedStamp = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z

    // MARK: - Recurrence: WKST, UNTIL, COUNT + EXDATE

    @Test("WKST=MO vs WKST=SU groups biweekly multi-day weeks differently")
    func wkstWeeklyIntervalGrouping() throws {
        let tz = "UTC"
        // 2026-01-04 is a Sunday
        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 4, hour: 9, in: tz))
        let windowEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 25, hour: 0, in: tz))
        let cal = TimezoneMath.calendar(for: tz)

        // With WKST=MO (RFC 5545 default):
        // Week 0 (Mon Dec 29 - Sun Jan 4): Sun Jan 4
        // Week 2 (Mon Jan 12 - Sun Jan 18): Mon Jan 12, Sun Jan 18
        let mondayStart = Event(
            calendarID: calendarID,
            title: "Biweekly MO",
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU,MO;COUNT=3"
        )
        let moOccs = RecurrenceEngine.expand(master: mondayStart, in: DateInterval(start: start, end: windowEnd))
        #expect(moOccs.map { cal.component(.day, from: $0.occurrenceStart) } == [4, 12, 18])

        // With WKST=SU:
        // Week 0 (Sun Jan 4 - Sat Jan 10): Sun Jan 4, Mon Jan 5
        // Week 2 (Sun Jan 18 - Sat Jan 24): Sun Jan 18
        let sundayStart = Event(
            calendarID: calendarID,
            title: "Biweekly SU",
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=SU,MO;WKST=SU;COUNT=3"
        )
        let suOccs = RecurrenceEngine.expand(master: sundayStart, in: DateInterval(start: start, end: windowEnd))
        #expect(suOccs.map { cal.component(.day, from: $0.occurrenceStart) } == [4, 5, 18])
    }

    @Test("UNTIL is inclusive for UTC Z, floating local time, and date-only in negative/positive TZ offsets")
    func untilBoundarySemantics() throws {
        // 1. Exact UTC Z match is inclusive
        let utcStart = try #require(TimezoneMath.makeDate(year: 2026, month: 6, day: 1, hour: 10, in: "UTC"))
        let utcWindow = DateInterval(start: utcStart, end: utcStart.addingTimeInterval(10 * 86_400))
        let utcExact = Event(
            calendarID: calendarID,
            title: "UTC Exact UNTIL",
            startDate: utcStart,
            endDate: utcStart.addingTimeInterval(3600),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;UNTIL=20260603T100000Z"
        )
        #expect(RecurrenceEngine.expand(master: utcExact, in: utcWindow).count == 3)

        // 2. Floating local UNTIL in America/Los_Angeles (UTC-7 in June)
        let laTZ = "America/Los_Angeles"
        let laStart = try #require(TimezoneMath.makeDate(year: 2026, month: 6, day: 1, hour: 9, in: laTZ))
        let laWindow = DateInterval(start: laStart, end: laStart.addingTimeInterval(10 * 86_400))
        let laFloating = Event(
            calendarID: calendarID,
            title: "LA Floating UNTIL",
            startDate: laStart,
            endDate: laStart.addingTimeInterval(3600),
            timeZoneID: laTZ,
            rrule: "FREQ=DAILY;UNTIL=20260603T090000"
        )
        #expect(RecurrenceEngine.expand(master: laFloating, in: laWindow).count == 3)

        // 3. Date-only UNTIL in negative offset (late evening event at 20:00 EDT = next day UTC)
        let nyTZ = "America/New_York"
        let nyStart = try #require(TimezoneMath.makeDate(year: 2026, month: 6, day: 1, hour: 20, in: nyTZ))
        let nyWindow = DateInterval(start: nyStart, end: nyStart.addingTimeInterval(10 * 86_400))
        let nyDateOnly = Event(
            calendarID: calendarID,
            title: "NY Evening UNTIL",
            startDate: nyStart,
            endDate: nyStart.addingTimeInterval(3600),
            timeZoneID: nyTZ,
            rrule: "FREQ=DAILY;UNTIL=20260603"
        )
        #expect(RecurrenceEngine.expand(master: nyDateOnly, in: nyWindow).count == 3)

        // 4. Date-only UNTIL in positive offset (midnight event in Asia/Tokyo UTC+9)
        let jstTZ = "Asia/Tokyo"
        let jstStart = try #require(TimezoneMath.makeDate(year: 2026, month: 6, day: 1, hour: 0, in: jstTZ))
        let jstWindow = DateInterval(start: jstStart, end: jstStart.addingTimeInterval(10 * 86_400))
        let jstDateOnly = Event(
            calendarID: calendarID,
            title: "Tokyo Midnight UNTIL",
            startDate: jstStart,
            endDate: jstStart.addingTimeInterval(3600),
            timeZoneID: jstTZ,
            rrule: "FREQ=DAILY;UNTIL=20260603"
        )
        #expect(RecurrenceEngine.expand(master: jstDateOnly, in: jstWindow).count == 3)

        // 5. Date-only UNTIL on 25-hour fall-back day includes 23:30 PST occurrence
        let fbStart = try #require(TimezoneMath.makeDate(year: 2026, month: 10, day: 31, hour: 23, minute: 30, in: laTZ))
        let fbWindow = DateInterval(start: fbStart, end: fbStart.addingTimeInterval(5 * 86_400))
        let fbEvent = Event(
            calendarID: calendarID,
            title: "Fall-Back Late Night",
            startDate: fbStart,
            endDate: fbStart.addingTimeInterval(1800),
            timeZoneID: laTZ,
            rrule: "FREQ=DAILY;UNTIL=20261101"
        )
        #expect(RecurrenceEngine.expand(master: fbEvent, in: fbWindow).count == 2)
    }

    @Test("COUNT is applied before EXDATE removal per RFC 5545")
    func countBeforeExdateRemoval() throws {
        let tz = "UTC"
        let d1 = try #require(TimezoneMath.makeDate(year: 2026, month: 4, day: 1, hour: 9, in: tz))
        let d2 = try #require(TimezoneMath.makeDate(year: 2026, month: 4, day: 2, hour: 9, in: tz))
        let windowEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 4, day: 10, hour: 0, in: tz))

        let master = Event(
            calendarID: calendarID,
            title: "Daily COUNT+EXDATE",
            startDate: d1,
            endDate: d1.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=DAILY;COUNT=3",
            exdates: [d2]
        )

        let occs = RecurrenceEngine.expand(master: master, in: DateInterval(start: d1, end: windowEnd))
        let cal = TimezoneMath.calendar(for: tz)
        // Generated slots: Apr 1, Apr 2, Apr 3 (COUNT=3); Apr 2 excluded -> [Apr 1, Apr 3]
        #expect(occs.map { cal.component(.day, from: $0.occurrenceStart) } == [1, 3])
    }

    // MARK: - Recurrence: BYDAY, BYMONTHDAY, BYMONTH Combinations

    @Test("BYDAY ordinals handle 4- vs 5-occurrence months and negative offsets")
    func byDayOrdinalsAndNegativeOffsets() throws {
        let tz = "UTC"
        let cal = TimezoneMath.calendar(for: tz)
        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 1, hour: 10, in: tz))
        let end = try #require(TimezoneMath.makeDate(year: 2026, month: 5, day: 1, hour: 0, in: tz))

        // 2026: Jan (4 Mondays), Feb (4 Mondays), Mar (5 Mondays: 2,9,16,23,30), Apr (4 Mondays)
        let fifthMonday = Event(
            calendarID: calendarID,
            title: "5th Monday",
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            timeZoneID: tz,
            rrule: "FREQ=MONTHLY;BYDAY=5MO"
        )
        let fifthOccs = RecurrenceEngine.expand(master: fifthMonday, in: DateInterval(start: start, end: end))
        #expect(fifthOccs.count == 1)
        #expect(cal.component(.month, from: fifthOccs[0].occurrenceStart) == 3)
        #expect(cal.component(.day, from: fifthOccs[0].occurrenceStart) == 30)

        // -2SU in Jan 2026 (Sundays: 4,11,18,25 -> 18) and Feb 2026 (Sundays: 1,8,15,22 -> 15)
        let secondLastSun = Event(
            calendarID: calendarID,
            title: "2nd-to-last Sunday",
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            timeZoneID: tz,
            rrule: "FREQ=MONTHLY;BYDAY=-2SU;COUNT=2"
        )
        let sunOccs = RecurrenceEngine.expand(master: secondLastSun, in: DateInterval(start: start, end: end))
        #expect(sunOccs.map { cal.component(.day, from: $0.occurrenceStart) } == [18, 15])
    }

    @Test("Negative BYMONTHDAY handles leap, non-leap, century non-leap (2100), and leap century (2000)")
    func negativeByMonthDayLeapAndCentury() throws {
        let tz = "UTC"
        let cal = TimezoneMath.calendar(for: tz)

        let yearsAndLastFeb = [(2000, 29), (2024, 29), (2026, 28), (2100, 28)]
        for (year, expectedDay) in yearsAndLastFeb {
            let start = try #require(TimezoneMath.makeDate(year: year, month: 2, day: 1, hour: 12, in: tz))
            let end = try #require(TimezoneMath.makeDate(year: year, month: 3, day: 1, hour: 0, in: tz))
            let event = Event(
                calendarID: calendarID,
                title: "Last Day of Feb",
                startDate: start,
                endDate: start.addingTimeInterval(1800),
                timeZoneID: tz,
                rrule: "FREQ=MONTHLY;BYMONTHDAY=-1"
            )
            let occs = RecurrenceEngine.expand(master: event, in: DateInterval(start: start, end: end))
            #expect(occs.count == 1)
            #expect(cal.component(.day, from: occs[0].occurrenceStart) == expectedDay)
        }

        // -2 on Feb 2024 (28) and Feb 2026 (27)
        let feb24Start = try #require(TimezoneMath.makeDate(year: 2024, month: 2, day: 1, hour: 12, in: tz))
        let feb24End = try #require(TimezoneMath.makeDate(year: 2024, month: 3, day: 1, hour: 0, in: tz))
        let secondLast24 = Event(
            calendarID: calendarID,
            title: "Second-to-last Feb",
            startDate: feb24Start,
            endDate: feb24Start.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=MONTHLY;BYMONTHDAY=-2"
        )
        let secondLastOccs = RecurrenceEngine.expand(
            master: secondLast24,
            in: DateInterval(start: feb24Start, end: feb24End)
        )
        #expect(cal.component(.day, from: secondLastOccs[0].occurrenceStart) == 28)

        // DAILY with negative BYMONTHDAY=-1
        let janStart = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 25, hour: 9, in: tz))
        let marEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 5, hour: 0, in: tz))
        let dailyLast = Event(
            calendarID: calendarID,
            title: "Month-End Report",
            startDate: janStart,
            endDate: janStart.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=DAILY;BYMONTHDAY=-1"
        )
        let dailyOccs = RecurrenceEngine.expand(master: dailyLast, in: DateInterval(start: janStart, end: marEnd))
        #expect(dailyOccs.map { cal.component(.day, from: $0.occurrenceStart) } == [31, 28])
    }

    @Test("US Thanksgiving BYMONTH=11;BYDAY=4TH, Friday the 13th intersection, and duplicate BYMONTH dedup")
    func combinedByRules() throws {
        let tz = "UTC"
        let cal = TimezoneMath.calendar(for: tz)

        // US Thanksgiving 2026 (Nov 26), 2027 (Nov 25), 2028 (Nov 23)
        let tgStart = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 1, hour: 12, in: tz))
        let tgEnd = try #require(TimezoneMath.makeDate(year: 2029, month: 1, day: 1, hour: 0, in: tz))
        let thanksgiving = Event(
            calendarID: calendarID,
            title: "Thanksgiving",
            startDate: tgStart,
            endDate: tgStart.addingTimeInterval(3600),
            timeZoneID: tz,
            rrule: "FREQ=YEARLY;BYMONTH=11;BYDAY=4TH"
        )
        let tgOccs = RecurrenceEngine.expand(master: thanksgiving, in: DateInterval(start: tgStart, end: tgEnd))
        #expect(tgOccs.map { cal.component(.day, from: $0.occurrenceStart) } == [26, 25, 23])

        // Friday the 13th in 2026: Feb 13, Mar 13, Nov 13
        let friStart = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 1, hour: 12, in: tz))
        let friEnd = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 1, hour: 0, in: tz))
        let fri13 = Event(
            calendarID: calendarID,
            title: "Friday the 13th",
            startDate: friStart,
            endDate: friStart.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=MONTHLY;BYDAY=FR;BYMONTHDAY=13"
        )
        let friOccs = RecurrenceEngine.expand(master: fri13, in: DateInterval(start: friStart, end: friEnd))
        #expect(friOccs.map { cal.component(.month, from: $0.occurrenceStart) } == [2, 3, 11])
        #expect(friOccs.allSatisfy { cal.component(.day, from: $0.occurrenceStart) == 13 })

        // Duplicate BYMONTH=1,1 emits January only once per year
        let dupMonth = Event(
            calendarID: calendarID,
            title: "Dedup BYMONTH",
            startDate: friStart,
            endDate: friStart.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=YEARLY;BYMONTH=1,1;BYMONTHDAY=15;COUNT=2"
        )
        let dupOccs = RecurrenceEngine.expand(master: dupMonth, in: DateInterval(start: friStart, end: tgEnd))
        #expect(dupOccs.map { cal.component(.year, from: $0.occurrenceStart) } == [2026, 2027])
    }

    // MARK: - Recurrence: DST Spring-Forward Gap & Fall-Back Ambiguous Time

    @Test("Daily recurrence preserves wall-clock time after DST spring-forward gap and fall-back ambiguity")
    func dstGapAndAmbiguityPreserveWallClock() throws {
        let tz = "America/Los_Angeles"
        let cal = TimezoneMath.calendar(for: tz)

        // Spring-forward gap: 2026-03-08 02:30 does not exist in LA
        let sfStart = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 7, hour: 2, minute: 30, in: tz))
        let sfEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 10, hour: 23, minute: 59, in: tz))
        let sfMaster = Event(
            calendarID: calendarID,
            title: "Nightly Job SF",
            startDate: sfStart,
            endDate: sfStart.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=DAILY;COUNT=4"
        )
        let sfOccs = RecurrenceEngine.expand(master: sfMaster, in: DateInterval(start: sfStart, end: sfEnd))
        #expect(sfOccs.count == 4)
        // Day 0 (Mar 7) and Days 2-3 (Mar 9, Mar 10) MUST stay at 02:30
        for idx in [0, 2, 3] {
            #expect(cal.component(.hour, from: sfOccs[idx].occurrenceStart) == 2)
            #expect(cal.component(.minute, from: sfOccs[idx].occurrenceStart) == 30)
        }
        // Day 1 (Mar 8) must land on Mar 8 without drifting permanently
        #expect(cal.component(.day, from: sfOccs[1].occurrenceStart) == 8)

        // Fall-back ambiguity: 2026-11-01 01:30 occurs twice in LA
        let fbStart = try #require(TimezoneMath.makeDate(year: 2026, month: 10, day: 31, hour: 1, minute: 30, in: tz))
        let fbEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 11, day: 3, hour: 23, minute: 59, in: tz))
        let fbMaster = Event(
            calendarID: calendarID,
            title: "Nightly Job FB",
            startDate: fbStart,
            endDate: fbStart.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=DAILY;COUNT=4"
        )
        let fbOccs = RecurrenceEngine.expand(master: fbMaster, in: DateInterval(start: fbStart, end: fbEnd))
        #expect(fbOccs.count == 4)
        for occ in fbOccs {
            #expect(cal.component(.hour, from: occ.occurrenceStart) == 1)
            #expect(cal.component(.minute, from: occ.occurrenceStart) == 30)
        }
        #expect(fbOccs.map { cal.component(.day, from: $0.occurrenceStart) } == [31, 1, 2, 3])
    }

    // MARK: - Recurrence: RECURRENCE-ID Override Edge Cases & Malformed Guards

    @Test("Override moved out of window leaves no phantom original; duplicate overrides pick latest")
    func overrideMovedOutAndDuplicatePrecedence() throws {
        let tz = "UTC"
        let jan1 = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 1, hour: 10, in: tz))
        let jan2 = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 2, hour: 10, in: tz))
        let jan3 = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 3, hour: 10, in: tz))
        let jan10 = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 10, hour: 10, in: tz))

        let master = Event(
            calendarID: calendarID,
            title: "Daily",
            startDate: jan1,
            endDate: jan1.addingTimeInterval(3600),
            timeZoneID: tz,
            rrule: "FREQ=DAILY;COUNT=5"
        )
        let movedOut = Event(
            calendarID: calendarID,
            title: "Daily (Moved to Jan 10)",
            startDate: jan10,
            endDate: jan10.addingTimeInterval(3600),
            timeZoneID: tz,
            recurringMasterID: master.id,
            recurrenceID: jan2
        )
        let olderDup = Event(
            calendarID: calendarID,
            title: "Daily (Old Override)",
            startDate: jan3.addingTimeInterval(3600),
            endDate: jan3.addingTimeInterval(7200),
            timeZoneID: tz,
            recurringMasterID: master.id,
            updatedAt: jan1,
            recurrenceID: jan3
        )
        let newerDup = Event(
            calendarID: calendarID,
            title: "Daily (New Override)",
            startDate: jan3.addingTimeInterval(7200),
            endDate: jan3.addingTimeInterval(10_800),
            timeZoneID: tz,
            recurringMasterID: master.id,
            updatedAt: jan2,
            recurrenceID: jan3
        )

        let window = DateInterval(start: jan1, end: jan3.addingTimeInterval(86_400))
        let occs = RecurrenceEngine.expand(master: master, in: window, overrides: [movedOut, olderDup, newerDup])

        // Jan 1 (master), Jan 2 (suppressed — moved to Jan 10), Jan 3 (newerDup only)
        #expect(occs.count == 2)
        #expect(occs[0].occurrenceStart == jan1)
        #expect(occs[1].masterEvent.title == "Daily (New Override)")
        #expect(occs[1].isDetachedOverride == true)
    }

    @Test("Malformed recurrence rules terminate immediately without hanging or crashing")
    func malformedRulesTerminateImmediately() throws {
        let tz = "UTC"
        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 1, hour: 9, in: tz))
        let window = DateInterval(start: start, end: start.addingTimeInterval(365 * 86_400))

        let rules = [
            "FREQ=DAILY;COUNT=0",
            "FREQ=DAILY;COUNT=-5",
            "FREQ=DAILY;INTERVAL=0;COUNT=2",
            "FREQ=DAILY;INTERVAL=99999999999999999;COUNT=2",
            "FREQ=DAILY;BYMONTH=2;BYMONTHDAY=31",
            "FREQ=MONTHLY;BYMONTH=2;BYMONTHDAY=31",
            "FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=31",
            "FREQ=MONTHLY;BYDAY=6MO",
            "FREQ=MONTHLY;BYMONTH=11;UNTIL=20260301T000000Z"
        ]

        for rrule in rules {
            let event = Event(
                calendarID: calendarID,
                title: "Edge \(rrule)",
                startDate: start,
                endDate: start.addingTimeInterval(1800),
                timeZoneID: tz,
                rrule: rrule
            )
            let occs = RecurrenceEngine.expand(master: event, in: window)
            if rrule.contains("INTERVAL=0") {
                #expect(occs.count == 2)
            } else if rrule.contains("INTERVAL=99999999999999999") {
                #expect(occs.count == 1)
            } else {
                #expect(occs.isEmpty, "Expected empty occurrences for \(rrule)")
            }
            _ = RecurrenceEngine.computeRecurrenceEnd(master: event)
        }

        // Non-recurring event with endDate < startDate must not crash
        let inverted = Event(
            calendarID: calendarID,
            title: "Inverted",
            startDate: start,
            endDate: start.addingTimeInterval(-3600),
            timeZoneID: tz
        )
        let invOccs = RecurrenceEngine.expand(master: inverted, in: window)
        #expect(invOccs.count == 1)
        #expect(invOccs[0].occurrenceEnd == invOccs[0].occurrenceStart)

        // Half-open boundary: non-recurring event ending exactly at window.start is excluded
        let touching = Event(
            calendarID: calendarID,
            title: "Touching",
            startDate: start.addingTimeInterval(-3600),
            endDate: start,
            timeZoneID: tz
        )
        #expect(RecurrenceEngine.expand(master: touching, in: window).isEmpty)
    }

    // MARK: - Geometry, Overlap Layout & Meeting Link Extractor

    @Test("TimeGridGeometry handles DST 23h/25h yPosition and extreme/non-finite coordinates")
    func geometryExtremeCoordinatesAndDST() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let sfDay = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 8, in: "America/Los_Angeles"))
        let fbDay = try #require(TimezoneMath.makeDate(year: 2026, month: 11, day: 1, in: "America/Los_Angeles"))
        let sfEnd = try #require(cal.date(byAdding: .day, value: 1, to: sfDay))
        let fbEnd = try #require(cal.date(byAdding: .day, value: 1, to: fbDay))

        let geometry = TimeGridGeometry(days: [sfDay, fbDay], calendar: cal, dayColumnWidth: 200, hourHeight: 60)

        #expect(geometry.yPosition(forDate: sfDay, dayIndex: 0) == 0)
        #expect(geometry.yPosition(forDate: sfEnd, dayIndex: 0) == CGFloat(23 * 60))
        #expect(geometry.yPosition(forDate: fbEnd, dayIndex: 1) == CGFloat(25 * 60))

        // Negative, huge, NaN, and infinity must clamp safely without crashing
        #expect(geometry.dayIndex(forX: -500) == 0)
        #expect(geometry.dayIndex(forX: 1e25) == 1)
        #expect(geometry.dayIndex(forX: .nan) == 0)
        #expect(geometry.dayIndex(forX: .infinity) == 1)
        #expect(geometry.dayIndex(forX: -.infinity) == 0)

        #expect(geometry.minuteOffset(forY: -100, dayIndex: 0, snap: .fifteenMinutes) == 0)
        #expect(geometry.minuteOffset(forY: 1e25, dayIndex: 0, snap: .fifteenMinutes) == 1380)
        #expect(geometry.minuteOffset(forY: .nan, dayIndex: 0, snap: .fifteenMinutes) == 0)
        #expect(geometry.minuteOffset(forY: .infinity, dayIndex: 1, snap: .fiveMinutes) == 1500)
        #expect(geometry.minuteOffset(forY: -.infinity, dayIndex: 1, snap: .fiveMinutes) == 0)
    }

    @Test("OverlapLayoutEngine handles zero-duration events and identical ties deterministically")
    func overlapZeroDurationAndTies() throws {
        let dayStart = try #require(TimezoneMath.makeDate(year: 2026, month: 5, day: 1, in: "UTC"))
        let dayEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 5, day: 2, in: "UTC"))
        let nine = try #require(TimezoneMath.makeDate(year: 2026, month: 5, day: 1, hour: 9, in: "UTC"))

        let eventsA = [
            TimeGridEvent(id: "z2", title: "Zero 2", startDate: nine, endDate: nine),
            TimeGridEvent(id: "z1", title: "Zero 1", startDate: nine, endDate: nine),
            TimeGridEvent(id: "full", title: "Full Hour", startDate: nine, endDate: nine.addingTimeInterval(3600))
        ]
        let eventsB = Array(eventsA.reversed())

        let placedA = OverlapLayoutEngine.layoutDayEvents(
            eventsA, dayStart: dayStart, dayEnd: dayEnd, dayIndex: 0, dayOriginX: 0, dayWidth: 300, hourHeight: 60
        )
        let placedB = OverlapLayoutEngine.layoutDayEvents(
            eventsB, dayStart: dayStart, dayEnd: dayEnd, dayIndex: 0, dayOriginX: 0, dayWidth: 300, hourHeight: 60
        )

        #expect(placedA == placedB)
        #expect(placedA.count == 3)
        #expect(placedA.allSatisfy { $0.totalColumns == 3 })
        #expect(placedA[0].event.id == "full")
        #expect(placedA[1].event.id == "z1")
        #expect(placedA[2].event.id == "z2")
    }

    @Test("MeetingLinkExtractor trims trailing punctuation and handles query params across providers")
    func meetingLinkPunctuationEdgeCases() {
        #expect(
            MeetingLinkExtractor.extractURL(from: "(Join https://meet.google.com/abc-defg-hij).")?.absoluteString
                == "https://meet.google.com/abc-defg-hij"
        )
        #expect(
            MeetingLinkExtractor.extractURL(from: "<https://meet.google.com/abc-defg-hij?authuser=0&hs=122>,")?.absoluteString
                == "https://meet.google.com/abc-defg-hij?authuser=0&hs=122"
        )
        #expect(
            MeetingLinkExtractor.extractURL(from: "Link: `https://zoom.us/j/123456789?pwd=xyz.`")?.absoluteString
                == "https://zoom.us/j/123456789?pwd=xyz"
        )
        #expect(
            MeetingLinkExtractor.extractURL(from: "Join https://teams.live.com/meet/938123456789?p=abc…")?.absoluteString
                == "https://teams.live.com/meet/938123456789?p=abc"
        )
        #expect(
            MeetingLinkExtractor.extractURL(from: "Call https://webex.com/meet/design-team;")?.absoluteString
                == "https://webex.com/meet/design-team"
        )
        #expect(
            MeetingLinkExtractor.extractURL(from: "Join https://facetime.apple.com/join#v=1&p=abc!")?.absoluteString
                == "https://facetime.apple.com/join#v=1&p=abc"
        )
    }

    // MARK: - ICS Parser & Exporter Edge Cases

    @Test("ICSParser decodes UTF-8 lines folded mid-codepoint without ISO-Latin-1 mojibake")
    func midCodepointUTF8Unfolding() {
        // Split 4-byte emoji 🚀 (F0 9F 9A 80) right between bytes 2 and 3 across "\r\n "
        let prefix = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Test//EN\r\nBEGIN:VEVENT\r\nUID:utf8-split\r\nDTSTART:20260601T100000Z\r\nSUMMARY:Launch "
        let suffix = " day — café\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
        var raw = Data(prefix.utf8)
        raw.append(contentsOf: [0xF0, 0x9F]) // first 2 bytes of 🚀
        raw.append(contentsOf: [0x0D, 0x0A, 0x20]) // CRLF + SP fold
        raw.append(contentsOf: [0x9A, 0x80]) // last 2 bytes of 🚀
        raw.append(contentsOf: suffix.utf8)

        let parsed = ICSParser.parse(data: raw, calendarID: calendarID)
        #expect(parsed.events.count == 1)
        #expect(parsed.events[0].title == "Launch 🚀 day — café")
    }

    @Test("ICSParser handles escaped text, CATEGORIES, SEQUENCE, STATUS:CANCELLED, VALARM triggers, and impossible dates")
    func icsPropertiesAndMalformedTolerance() {
        let ics = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Test//EN",
            "BEGIN:VEVENT",
            "UID:rich-1",
            "DTSTART:20260801T120000Z",
            "SUMMARY:A\\, B\\; C \\\\ D",
            "DESCRIPTION:Line1\\nLine2\\NLine3\\\\nLiteral",
            "STATUS:CANCELLED",
            "SEQUENCE:4",
            "CATEGORIES:Work,Personal\\, Home",
            "CATEGORIES:Urgent",
            "BEGIN:VALARM",
            "ACTION:DISPLAY",
            "TRIGGER:-PT15M",
            "END:VALARM",
            "BEGIN:VALARM",
            "ACTION:DISPLAY",
            "TRIGGER:PT15M",
            "END:VALARM",
            "BEGIN:VALARM",
            "ACTION:DISPLAY",
            "TRIGGER:-P99999999999999999999D",
            "END:VALARM",
            "END:VEVENT",
            "BEGIN:VEVENT",
            "UID:bad-feb30",
            "DTSTART:20260230T100000Z",
            "SUMMARY:Impossible Date",
            "END:VEVENT",
            "END:VCALENDAR"
        ].joined(separator: "\r\n")

        let parsed = ICSParser.parse(ics, calendarID: calendarID)
        #expect(parsed.parsedEvents.count == 1)

        let item = parsed.parsedEvents[0]
        #expect(item.event.title == "A, B; C \\ D")
        #expect(item.event.notes == "Line1\nLine2\nLine3\\nLiteral")
        #expect(item.event.status == .cancelled)
        #expect(item.sequence == 4)
        #expect(item.categories == ["Work", "Personal, Home", "Urgent"])
        // Missing DTEND on timed event defaults to zero duration
        #expect(item.event.endDate == item.event.startDate)
        // Only the valid negative trigger (-PT15M) is kept; positive + overflowing emit warnings
        #expect(item.reminders == [ICSReminder(method: "popup", minutes: 15)])
        #expect(parsed.warnings.count == 3) // positive trigger, overflowing trigger, impossible Feb 30
    }

    @Test("ICSExporter foldLine stays strictly <= 75 octets for CJK and ZWJ emoji clusters")
    func exporterFoldLineStrictOctetBound() {
        let emojiRun = String(repeating: "👨‍👩‍👧‍👦🚀", count: 12)
        let line = "DESCRIPTION:" + emojiRun + String(repeating: "日本語", count: 20)
        let folded = ICSExporter.foldLine(line)

        let physicalLines = folded.components(separatedBy: "\r\n")
        for (idx, phys) in physicalLines.enumerated() {
            #expect(phys.utf8.count <= 75, "Line \(idx) exceeded 75 octets: \(phys.utf8.count)")
            if idx > 0 {
                #expect(phys.hasPrefix(" "))
            }
        }
        // Unfolding must recover exact original string
        let unfolded = ICSParser.unfoldLines(folded).map(\.text).joined()
        #expect(unfolded == line)
    }

    // MARK: - Research Audit Findings (DST All-Day, Civil Indexing, BYSETPOS, VTIMEZONE, Codec)

    @Test("All-day 1-day recurring event starting on Fall Back (25h) or Spring Forward (23h) stays exactly 1 calendar day")
    func allDayRecurrenceNoDSTDurationBleed() throws {
        let tz = "America/Los_Angeles"
        let cal = TimezoneMath.calendar(for: tz)

        // Fall Back 2026-11-01 (25 hours)
        let fbStart = try #require(TimezoneMath.makeDate(year: 2026, month: 11, day: 1, in: tz))
        let fbEnd = try #require(cal.date(byAdding: .day, value: 1, to: fbStart))
        let fbEvent = Event(
            calendarID: calendarID,
            title: "Daily All-Day FB",
            startDate: fbStart,
            endDate: fbEnd,
            timeZoneID: tz,
            isAllDay: true,
            rrule: "FREQ=DAILY;COUNT=4"
        )
        let fbWindow = DateInterval(start: fbStart, end: fbStart.addingTimeInterval(6 * 86_400))
        let fbOccs = RecurrenceEngine.expand(master: fbEvent, in: fbWindow)
        #expect(fbOccs.count == 4)
        for occ in fbOccs {
            let dayDelta = cal.dateComponents([.day], from: occ.occurrenceStart, to: occ.occurrenceEnd).day
            #expect(dayDelta == 1)
            #expect(cal.component(.hour, from: occ.occurrenceEnd) == 0)
            #expect(cal.component(.minute, from: occ.occurrenceEnd) == 0)
        }

        // Spring Forward 2026-03-08 (23 hours)
        let sfStart = try #require(TimezoneMath.makeDate(year: 2026, month: 3, day: 8, in: tz))
        let sfEnd = try #require(cal.date(byAdding: .day, value: 1, to: sfStart))
        let sfEvent = Event(
            calendarID: calendarID,
            title: "Daily All-Day SF",
            startDate: sfStart,
            endDate: sfEnd,
            timeZoneID: tz,
            isAllDay: true,
            rrule: "FREQ=DAILY;COUNT=4"
        )
        let sfWindow = DateInterval(start: sfStart, end: sfStart.addingTimeInterval(6 * 86_400))
        let sfOccs = RecurrenceEngine.expand(master: sfEvent, in: sfWindow)
        #expect(sfOccs.count == 4)
        for occ in sfOccs {
            let dayDelta = cal.dateComponents([.day], from: occ.occurrenceStart, to: occ.occurrenceEnd).day
            #expect(dayDelta == 1)
            #expect(cal.component(.hour, from: occ.occurrenceEnd) == 0)
            #expect(cal.component(.minute, from: occ.occurrenceEnd) == 0)
        }
    }

    @Test("All-day EXDATE and RECURRENCE-ID match by civil day in event timezone")
    func allDayCivilDayExdateAndOverrideMatching() throws {
        let tz = "America/Los_Angeles"
        let d1 = try #require(TimezoneMath.makeDate(year: 2026, month: 6, day: 1, in: tz))
        let d2End = try #require(TimezoneMath.makeDate(year: 2026, month: 6, day: 2, in: tz))
        // Shifted timestamp still on June 2 local time (14:00 PDT)
        let d2ShiftedExdate = try #require(TimezoneMath.makeDate(year: 2026, month: 6, day: 2, hour: 14, in: tz))
        // Shifted recurrenceID still on June 3 local time (12:00 PDT)
        let d3ShiftedRecID = try #require(TimezoneMath.makeDate(year: 2026, month: 6, day: 3, hour: 12, in: tz))
        let d3Start = try #require(TimezoneMath.makeDate(year: 2026, month: 6, day: 3, in: tz))
        let d4Start = try #require(TimezoneMath.makeDate(year: 2026, month: 6, day: 4, in: tz))

        let master = Event(
            calendarID: calendarID,
            title: "All-Day Series",
            startDate: d1,
            endDate: d2End,
            timeZoneID: tz,
            isAllDay: true,
            rrule: "FREQ=DAILY;COUNT=4",
            exdates: [d2ShiftedExdate]
        )
        let override = Event(
            calendarID: calendarID,
            title: "All-Day Override",
            startDate: d3Start,
            endDate: d4Start,
            timeZoneID: tz,
            isAllDay: true,
            recurringMasterID: master.id,
            recurrenceID: d3ShiftedRecID
        )

        let window = DateInterval(start: d1, end: d1.addingTimeInterval(6 * 86_400))
        let occs = RecurrenceEngine.expand(master: master, in: window, overrides: [override])
        // Day 1 (master), Day 2 (excluded via civil day), Day 3 (override), Day 4 (master)
        #expect(occs.count == 3)
        #expect(occs[1].isDetachedOverride == true)
        #expect(occs[1].masterEvent.title == "All-Day Override")
    }

    @Test("RecurrenceRule preserves extended RFC 5545 BY* parts, date-only UNTIL, and evaluates BYSETPOS=-1")
    func extendedRuleRoundTripAndBySetPos() throws {
        let raw = "FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;UNTIL=20260630"
        let rule = try #require(RecurrenceRule(rruleString: raw, timeZoneID: "UTC"))
        #expect(rule.untilIsDateOnly == true)
        #expect(rule.bySetPos == [-1])
        #expect(rule.rruleString == "FREQ=MONTHLY;UNTIL=20260630;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1")

        let preserved = try #require(
            RecurrenceRule(rruleString: "FREQ=YEARLY;BYWEEKNO=1,20;BYYEARDAY=100;BYHOUR=9;BYMINUTE=30;BYSECOND=0")
        )
        #expect(preserved.byWeekNo == [1, 20])
        #expect(preserved.byYearDay == [100])
        #expect(preserved.byHour == [9])
        #expect(preserved.byMinute == [30])
        #expect(preserved.bySecond == [0])
        #expect(preserved.rruleString.contains("BYWEEKNO=1,20"))
        #expect(preserved.rruleString.contains("BYYEARDAY=100"))
        #expect(preserved.rruleString.contains("BYHOUR=9"))
        #expect(preserved.rruleString.contains("BYMINUTE=30"))
        #expect(preserved.rruleString.contains("BYSECOND=0"))

        // Last weekday of Jan/Feb/Mar 2026: Jan 30 (Fri), Feb 27 (Fri), Mar 31 (Tue)
        let tz = "UTC"
        let cal = TimezoneMath.calendar(for: tz)
        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 1, hour: 17, in: tz))
        let end = try #require(TimezoneMath.makeDate(year: 2026, month: 4, day: 1, hour: 0, in: tz))
        let lastWeekday = Event(
            calendarID: calendarID,
            title: "Last Weekday",
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1"
        )
        let occs = RecurrenceEngine.expand(master: lastWeekday, in: DateInterval(start: start, end: end))
        #expect(occs.map { cal.component(.day, from: $0.occurrenceStart) } == [30, 27, 31])
    }

    @Test("ICSExporter emits accurate DST VTIMEZONE STANDARD/DAYLIGHT blocks and EventRemindersCodec handles both shapes")
    func vTimeZoneDSTAndRemindersCodec() throws {
        let laStart = try #require(TimezoneMath.makeDate(year: 2026, month: 6, day: 15, hour: 9, in: "America/Los_Angeles"))
        let laEvent = Event(
            calendarID: calendarID,
            iCalUID: "vtz-la@takt.local",
            title: "Summer Call",
            startDate: laStart,
            endDate: laStart.addingTimeInterval(3600),
            timeZoneID: "America/Los_Angeles"
        )
        let ics = ICSExporter.exportEvent(laEvent, dtStamp: fixedStamp)
        #expect(ics.contains("BEGIN:STANDARD\r\n"))
        #expect(ics.contains("BEGIN:DAYLIGHT\r\n"))
        #expect(ics.contains("TZOFFSETFROM:-0800\r\n"))
        #expect(ics.contains("TZOFFSETTO:-0700\r\n"))
        #expect(ics.contains("TZOFFSETFROM:-0700\r\n"))
        #expect(ics.contains("TZOFFSETTO:-0800\r\n"))

        // EventRemindersCodec decodes both array and Google-wrapped JSON
        let arrayJSON = #"[{"method":"popup","minutes":15},{"method":"email","minutes":60}]"#
        let wrappedJSON = #"{"useDefault":false,"overrides":[{"method":"popup","minutes":10}]}"#
        #expect(EventRemindersCodec.decode(from: arrayJSON) == [
            ICSReminder(method: "popup", minutes: 15),
            ICSReminder(method: "email", minutes: 60),
        ])
        #expect(EventRemindersCodec.decode(from: wrappedJSON) == [
            ICSReminder(method: "popup", minutes: 10),
        ])

        // Extended Windows->IANA mappings resolve cleanly
        #expect(ICSTimeZoneMapper.resolve(tzid: "Iran Standard Time", vTimeZones: [:]).identifier == "Asia/Tehran")
        #expect(ICSTimeZoneMapper.resolve(tzid: "Nepal Standard Time", vTimeZones: [:]).identifier == "Asia/Kathmandu")
        #expect(ICSTimeZoneMapper.resolve(tzid: "Morocco Standard Time", vTimeZones: [:]).identifier == "Africa/Casablanca")
        #expect(ICSTimeZoneMapper.resolve(tzid: "Pacific SA Standard Time", vTimeZones: [:]).identifier == "America/Santiago")
    }

    @Test("ICSParser skips RELATED=END VALARM triggers with warning")
    func valarmRelatedEndSkipped() {
        let ics = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Test//EN",
            "BEGIN:VEVENT",
            "UID:rel-end",
            "DTSTART:20260801T120000Z",
            "DTEND:20260801T130000Z",
            "SUMMARY:Meeting",
            "BEGIN:VALARM",
            "ACTION:DISPLAY",
            "TRIGGER;RELATED=END:-PT5M",
            "END:VALARM",
            "END:VEVENT",
            "END:VCALENDAR"
        ].joined(separator: "\r\n")

        let parsed = ICSParser.parse(ics, calendarID: calendarID)
        #expect(parsed.parsedEvents.count == 1)
        #expect(parsed.parsedEvents[0].reminders.isEmpty)
        #expect(parsed.warnings.count == 1)
    }
}
