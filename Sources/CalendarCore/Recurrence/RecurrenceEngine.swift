import Foundation

/// RFC 5545 on-demand recurrence expansion engine.
/// Expands master events only for the queried viewport window while respecting
/// DST transitions, `EXDATE` exclusions, and `RECURRENCE-ID` overrides.
public enum RecurrenceEngine {
    private static let maxGeneratedIterations = 20_000

    private static func safeBucketKey(for date: Date) -> Int64? {
        let epoch = date.timeIntervalSince1970
        guard epoch.isFinite else { return nil }
        let rounded = epoch.rounded()
        guard rounded >= Double(Int64.min / 2), rounded <= Double(Int64.max / 2) else { return nil }
        return Int64(rounded)
    }

    private struct CivilDay: Hashable {
        let year: Int
        let month: Int
        let day: Int

        init(date: Date, calendar: Calendar) {
            let comps = calendar.dateComponents([.year, .month, .day], from: date)
            self.year = comps.year ?? 0
            self.month = comps.month ?? 0
            self.day = comps.day ?? 0
        }
    }

    private struct ExdateIndex {
        let isAllDay: Bool
        let calendar: Calendar
        var civilDays: Set<CivilDay> = []
        var timedBuckets: [Int64: [Date]] = [:]

        init(exdates: [Date], isAllDay: Bool, calendar: Calendar) {
            self.isAllDay = isAllDay
            self.calendar = calendar
            if isAllDay {
                civilDays.reserveCapacity(exdates.count)
                for date in exdates where date.timeIntervalSince1970.isFinite {
                    civilDays.insert(CivilDay(date: date, calendar: calendar))
                }
            } else {
                for date in exdates {
                    guard let key = RecurrenceEngine.safeBucketKey(for: date) else { continue }
                    timedBuckets[key, default: []].append(date)
                }
            }
        }

        func contains(_ date: Date) -> Bool {
            guard date.timeIntervalSince1970.isFinite else { return false }
            if isAllDay {
                return civilDays.contains(CivilDay(date: date, calendar: calendar))
            }
            guard let key = RecurrenceEngine.safeBucketKey(for: date) else { return false }
            let low = key == Int64.min ? key : key - 1
            let high = key == Int64.max ? key : key + 1
            for candidateKey in low...high {
                if let bucket = timedBuckets[candidateKey],
                   bucket.contains(where: { abs($0.timeIntervalSince(date)) < 1.0 }) {
                    return true
                }
            }
            return false
        }
    }

    private struct OverrideIndex {
        let isAllDay: Bool
        let calendar: Calendar
        var civilBuckets: [CivilDay: [Event]] = [:]
        var timedBuckets: [Int64: [Event]] = [:]

        init(overrides: [Event], isAllDay: Bool, calendar: Calendar) {
            self.isAllDay = isAllDay
            self.calendar = calendar
            for override in overrides {
                let target = override.recurrenceID ?? override.startDate
                guard target.timeIntervalSince1970.isFinite else { continue }
                if isAllDay {
                    civilBuckets[CivilDay(date: target, calendar: calendar), default: []].append(override)
                } else {
                    guard let key = RecurrenceEngine.safeBucketKey(for: target) else { continue }
                    timedBuckets[key, default: []].append(override)
                }
            }
        }

        func matches(for occurrenceStart: Date) -> [Event] {
            guard occurrenceStart.timeIntervalSince1970.isFinite else { return [] }
            if isAllDay {
                return civilBuckets[CivilDay(date: occurrenceStart, calendar: calendar)] ?? []
            }
            guard let key = RecurrenceEngine.safeBucketKey(for: occurrenceStart) else { return [] }
            let low = key == Int64.min ? key : key - 1
            let high = key == Int64.max ? key : key + 1
            var result: [Event] = []
            for candidateKey in low...high {
                if let bucket = timedBuckets[candidateKey] {
                    for override in bucket {
                        let target = override.recurrenceID ?? override.startDate
                        if abs(target.timeIntervalSince(occurrenceStart)) < 1.0 {
                            result.append(override)
                        }
                    }
                }
            }
            return result
        }
    }

    public static func expand(
        master: Event,
        in window: DateInterval,
        exdates: [Date] = [],
        overrides: [Event] = []
    ) -> [EventOccurrence] {
        guard master.status != .cancelled,
              master.startDate.timeIntervalSince1970.isFinite,
              master.endDate.timeIntervalSince1970.isFinite,
              window.start.timeIntervalSince1970.isFinite,
              window.end.timeIntervalSince1970.isFinite else { return [] }

        let allExdates = master.exdates + exdates
        let duration = max(0, master.endDate.timeIntervalSince(master.startDate))

        guard let rruleString = master.rrule,
              let rule = RecurrenceRule(rruleString: rruleString, timeZoneID: master.timeZoneID) else {
            let safeEnd = max(master.startDate, master.endDate)
            guard intersects(start: master.startDate, end: safeEnd, window: window) else { return [] }
            return [EventOccurrence(masterEvent: master, occurrenceStart: master.startDate, occurrenceEnd: safeEnd)]
        }

        guard isRuleFeasible(rule) else { return [] }

        let effectiveOverrides = overrides.filter { $0.recurringMasterID == master.id }
        var occurrences: [EventOccurrence] = []
        var matchedOverrideIDs: Set<UUID> = []

        var cal = TimezoneMath.calendar(for: master.timeZoneID)
        cal.firstWeekday = rule.weekStart.calendarWeekday

        let exdateIndex = ExdateIndex(exdates: allExdates, isAllDay: master.isAllDay, calendar: cal)
        let overrideIndex = OverrideIndex(overrides: effectiveOverrides, isAllDay: master.isAllDay, calendar: cal)
        let allDaySpanDays: Int? = master.isAllDay ? computeAllDaySpanDays(master: master, calendar: cal) : nil

        let timeComponents = cal.dateComponents([.hour, .minute, .second], from: master.startDate)
        let generated = generateCandidateStarts(
            masterStart: master.startDate,
            rule: rule,
            calendar: cal,
            timeComponents: timeComponents,
            windowEnd: window.end
        )

        var emittedCount = 0
        for start in generated.dates {
            if let until = rule.until, start > until {
                break
            }
            if let count = rule.count, emittedCount >= count {
                break
            }
            emittedCount += 1

            if exdateIndex.contains(start) {
                continue
            }

            let end = computeOccurrenceEnd(start: start, duration: duration, allDaySpanDays: allDaySpanDays, calendar: cal)

            // Check if a RECURRENCE-ID override exists for this slot
            let slotOverrides = overrideIndex.matches(for: start)
            if !slotOverrides.isEmpty {
                for slotOverride in slotOverrides {
                    matchedOverrideIDs.insert(slotOverride.id)
                }
                let chosen = slotOverrides.max { lhs, rhs in lhs.updatedAt < rhs.updatedAt } ?? slotOverrides[0]
                let overrideEnd = max(chosen.startDate, chosen.endDate)
                if chosen.status != .cancelled && intersects(
                    start: chosen.startDate,
                    end: overrideEnd,
                    window: window
                ) {
                    occurrences.append(
                        EventOccurrence(
                            masterEvent: chosen,
                            occurrenceStart: chosen.startDate,
                            occurrenceEnd: overrideEnd,
                            isDetachedOverride: true
                        )
                    )
                }
                continue
            }

            if intersects(start: start, end: end, window: window) {
                occurrences.append(
                    EventOccurrence(
                        masterEvent: master,
                        occurrenceStart: start,
                        occurrenceEnd: end,
                        isDetachedOverride: false
                    )
                )
            }
        }

        // Include rescheduled overrides whose original occurrence slot fell outside `window`
        // (for example, an occurrence pulled earlier from after `window.end`).
        for override in effectiveOverrides
        where !matchedOverrideIDs.contains(override.id)
            && override.status != .cancelled
            && override.startDate.timeIntervalSince1970.isFinite
            && override.endDate.timeIntervalSince1970.isFinite {
            let overrideEnd = max(override.startDate, override.endDate)
            if intersects(start: override.startDate, end: overrideEnd, window: window) {
                occurrences.append(
                    EventOccurrence(
                        masterEvent: override,
                        occurrenceStart: override.startDate,
                        occurrenceEnd: overrideEnd,
                        isDetachedOverride: true
                    )
                )
            }
        }

        return occurrences.sorted { $0.occurrenceStart < $1.occurrenceStart }
    }

    /// Precomputes the upper-bound timestamp for SQLite range filtering.
    /// Returns `nil` for unbounded recurring events.
    public static func computeRecurrenceEnd(master: Event) -> Date? {
        guard master.startDate.timeIntervalSince1970.isFinite,
              master.endDate.timeIntervalSince1970.isFinite else {
            return nil
        }
        guard let rruleString = master.rrule,
              let rule = RecurrenceRule(rruleString: rruleString, timeZoneID: master.timeZoneID) else {
            return master.endDate
        }

        guard isRuleFeasible(rule) else {
            return master.startDate
        }

        let duration = max(0, master.endDate.timeIntervalSince(master.startDate))
        var cal = TimezoneMath.calendar(for: master.timeZoneID)
        cal.firstWeekday = rule.weekStart.calendarWeekday
        let allDaySpanDays: Int? = master.isAllDay ? computeAllDaySpanDays(master: master, calendar: cal) : nil
        let untilEnd = rule.until.map {
            computeOccurrenceEnd(start: $0, duration: duration, allDaySpanDays: allDaySpanDays, calendar: cal)
        }

        guard let count = rule.count else {
            return untilEnd
        }

        let timeComponents = cal.dateComponents([.hour, .minute, .second], from: master.startDate)

        let generated = generateCandidateStarts(
            masterStart: master.startDate,
            rule: rule,
            calendar: cal,
            timeComponents: timeComponents,
            windowEnd: rule.until ?? Date.distantFuture,
            limitCount: count
        )
        // Avoid persisting a prematurely truncated upper bound if iteration cap was hit before COUNT completed.
        if generated.hitIterationCap && generated.dates.count < count {
            return untilEnd
        }
        guard let lastStart = generated.dates.prefix(count).last else {
            return master.endDate
        }
        let countEnd = computeOccurrenceEnd(start: lastStart, duration: duration, allDaySpanDays: allDaySpanDays, calendar: cal)
        if let untilEnd {
            return min(untilEnd, countEnd)
        }
        return countEnd
    }

    // MARK: - Candidate Generation

    private struct CandidateGenerationResult {
        let dates: [Date]
        let hitIterationCap: Bool
    }

    private static func computeAllDaySpanDays(master: Event, calendar: Calendar) -> Int {
        guard master.endDate > master.startDate else { return 0 }
        let startDay = calendar.startOfDay(for: master.startDate)
        let endDay = calendar.startOfDay(for: master.endDate)
        let rawDays = calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 1
        return max(1, rawDays)
    }

    private static func computeOccurrenceEnd(
        start: Date,
        duration: TimeInterval,
        allDaySpanDays: Int?,
        calendar: Calendar
    ) -> Date {
        if let allDaySpanDays {
            guard allDaySpanDays > 0 else { return start }
            return calendar.date(byAdding: .day, value: allDaySpanDays, to: start) ?? start.addingTimeInterval(duration)
        }
        return start.addingTimeInterval(duration)
    }

    private static func applyBySetPos(_ candidates: [Date], bySetPos: [Int]) -> [Date] {
        guard !bySetPos.isEmpty, !candidates.isEmpty else { return candidates }
        var selected: Set<Int> = []
        let count = candidates.count
        for pos in bySetPos {
            if pos > 0, pos <= count {
                selected.insert(pos - 1)
            } else if pos < 0, pos >= -count {
                selected.insert(count + pos)
            }
        }
        return selected.sorted().map { candidates[$0] }
    }

    private static func generateCandidateStarts(
        masterStart: Date,
        rule: RecurrenceRule,
        calendar: Calendar,
        timeComponents: DateComponents,
        windowEnd: Date,
        limitCount: Int? = nil
    ) -> CandidateGenerationResult {
        var results: [Date] = []
        let hardLimit = min(limitCount ?? rule.count ?? Int.max, maxGeneratedIterations)
        let stopDate = rule.until.map { min($0, windowEnd) } ?? windowEnd
        var hitCap = false

        switch rule.frequency {
        case .daily:
            var step = 0
            var previousCandidate: Date?
            while results.count < hardLimit && step < maxGeneratedIterations {
                let (dayOffset, overflow) = step.multipliedReportingOverflow(by: rule.interval)
                guard !overflow,
                      dayOffset <= 3_650_000,
                      let candidate = calendar.date(byAdding: .day, value: dayOffset, to: masterStart) else { break }
                if let prev = previousCandidate, candidate <= prev { break }
                previousCandidate = candidate
                if candidate > stopDate { break }
                if matchesFilters(candidate, rule: rule, calendar: calendar) {
                    results.append(candidate)
                }
                step += 1
            }
            if step >= maxGeneratedIterations && results.count < hardLimit {
                hitCap = true
            }

        case .weekly:
            let targetWeekdays: Set<Int> = rule.byDay.isEmpty
                ? [calendar.component(.weekday, from: masterStart)]
                : Set(rule.byDay.map(\.weekday.calendarWeekday))

            let masterWeekday = calendar.component(.weekday, from: masterStart)
            let daysFromWeekStart = (masterWeekday - rule.weekStart.calendarWeekday + 7) % 7
            let anchorDayStart = calendar.startOfDay(for: masterStart)
            let weekStartDay = calendar.date(byAdding: .day, value: -daysFromWeekStart, to: anchorDayStart)
                ?? anchorDayStart

            var weekStep = 0
            var previousPeriodStart: Date?
            while results.count < hardLimit && weekStep < maxGeneratedIterations {
                let (weekOffset, wOverflow) = weekStep.multipliedReportingOverflow(by: rule.interval)
                let (dayBaseOffset, dOverflow) = weekOffset.multipliedReportingOverflow(by: 7)
                guard !wOverflow, !dOverflow,
                      dayBaseOffset <= 3_650_000,
                      let periodStart = calendar.date(byAdding: .day, value: dayBaseOffset, to: weekStartDay) else {
                    break
                }
                if let prev = previousPeriodStart, periodStart <= prev { break }
                previousPeriodStart = periodStart
                if periodStart > stopDate { break }

                var weekCandidates: [Date] = []
                for dayOffset in 0..<7 {
                    guard let day = calendar.date(byAdding: .day, value: dayOffset, to: periodStart) else { continue }
                    let weekday = calendar.component(.weekday, from: day)
                    guard targetWeekdays.contains(weekday) else { continue }
                    guard let candidate = applyTime(timeComponents, to: day, calendar: calendar) else { continue }
                    if !rule.byMonth.isEmpty && !rule.byMonth.contains(calendar.component(.month, from: candidate)) {
                        continue
                    }
                    if !rule.byMonthDay.isEmpty && !matchesMonthDay(candidate, byMonthDay: rule.byMonthDay, calendar: calendar) {
                        continue
                    }
                    weekCandidates.append(candidate)
                }

                for candidate in applyBySetPos(weekCandidates, bySetPos: rule.bySetPos) {
                    if candidate < masterStart { continue }
                    if candidate > stopDate { return CandidateGenerationResult(dates: results, hitIterationCap: false) }
                    results.append(candidate)
                    if results.count >= hardLimit { return CandidateGenerationResult(dates: results, hitIterationCap: false) }
                }
                weekStep += 1
            }
            if weekStep >= maxGeneratedIterations && results.count < hardLimit {
                hitCap = true
            }

        case .monthly:
            let anchorYM = calendar.dateComponents([.year, .month, .day], from: masterStart)
            guard let anchorYear = anchorYM.year,
                  let anchorMonth = anchorYM.month,
                  let anchorDay = anchorYM.day,
                  let firstOfAnchorMonth = calendar.date(from: DateComponents(year: anchorYear, month: anchorMonth, day: 1)) else {
                return CandidateGenerationResult(dates: results, hitIterationCap: false)
            }
            var monthStep = 0
            var previousMonthDate: Date?
            while results.count < hardLimit && monthStep < maxGeneratedIterations {
                let (monthOffset, overflow) = monthStep.multipliedReportingOverflow(by: rule.interval)
                guard !overflow,
                      monthOffset <= 120_000,
                      let monthDate = calendar.date(byAdding: .month, value: monthOffset, to: firstOfAnchorMonth) else {
                    break
                }
                if let prev = previousMonthDate, monthDate <= prev { break }
                previousMonthDate = monthDate
                let ym = calendar.dateComponents([.year, .month], from: monthDate)
                guard let year = ym.year, let month = ym.month else { break }

                if monthDate > stopDate {
                    break
                }

                if !rule.byMonth.isEmpty && !rule.byMonth.contains(month) {
                    monthStep += 1
                    continue
                }

                let days = monthlyDays(
                    year: year,
                    month: month,
                    anchorDay: anchorDay,
                    rule: rule,
                    calendar: calendar
                )

                var monthCandidates: [Date] = []
                monthCandidates.reserveCapacity(days.count)
                for day in days {
                    var comps = DateComponents()
                    comps.year = year
                    comps.month = month
                    comps.day = day
                    comps.hour = timeComponents.hour
                    comps.minute = timeComponents.minute
                    comps.second = timeComponents.second
                    if let candidate = calendar.date(from: comps) {
                        monthCandidates.append(candidate)
                    }
                }

                for candidate in applyBySetPos(monthCandidates, bySetPos: rule.bySetPos) {
                    if candidate < masterStart { continue }
                    if candidate > stopDate { return CandidateGenerationResult(dates: results, hitIterationCap: false) }
                    results.append(candidate)
                    if results.count >= hardLimit { return CandidateGenerationResult(dates: results, hitIterationCap: false) }
                }

                monthStep += 1
            }
            if monthStep >= maxGeneratedIterations && results.count < hardLimit {
                hitCap = true
            }

        case .yearly:
            let anchorYMD = calendar.dateComponents([.year, .month, .day], from: masterStart)
            guard let anchorYear = anchorYMD.year,
                  let anchorMonth = anchorYMD.month,
                  let anchorDay = anchorYMD.day,
                  let anchorJan1 = calendar.date(from: DateComponents(year: anchorYear, month: 1, day: 1)) else {
                return CandidateGenerationResult(dates: results, hitIterationCap: false)
            }
            let targetMonths = rule.byMonth.isEmpty ? [anchorMonth] : Array(Set(rule.byMonth)).sorted()
            var yearStep = 0
            var previousYearDate: Date?

            while results.count < hardLimit && yearStep < maxGeneratedIterations {
                let (yearOffset, overflow) = yearStep.multipliedReportingOverflow(by: rule.interval)
                guard !overflow,
                      yearOffset <= 10_000,
                      let yearDate = calendar.date(byAdding: .year, value: yearOffset, to: anchorJan1) else {
                    break
                }
                if let prev = previousYearDate, yearDate <= prev { break }
                previousYearDate = yearDate
                if yearDate > stopDate {
                    break
                }
                let year = calendar.component(.year, from: yearDate)

                var yearCandidates: [Date] = []
                for month in targetMonths {
                    let days = monthlyDays(
                        year: year,
                        month: month,
                        anchorDay: anchorDay,
                        rule: rule,
                        calendar: calendar,
                        clampAnchorOnLeapMismatch: rule.byMonthDay.isEmpty && rule.byDay.isEmpty
                    )

                    for day in days {
                        var comps = DateComponents()
                        comps.year = year
                        comps.month = month
                        comps.day = day
                        comps.hour = timeComponents.hour
                        comps.minute = timeComponents.minute
                        comps.second = timeComponents.second
                        if let candidate = calendar.date(from: comps) {
                            yearCandidates.append(candidate)
                        }
                    }
                }

                for candidate in applyBySetPos(yearCandidates, bySetPos: rule.bySetPos) {
                    if candidate < masterStart { continue }
                    if candidate > stopDate { return CandidateGenerationResult(dates: results, hitIterationCap: false) }
                    results.append(candidate)
                    if results.count >= hardLimit { return CandidateGenerationResult(dates: results, hitIterationCap: false) }
                }

                yearStep += 1
            }
            if yearStep >= maxGeneratedIterations && results.count < hardLimit {
                hitCap = true
            }
        }

        return CandidateGenerationResult(dates: results, hitIterationCap: hitCap)
    }

    private static func monthlyDays(
        year: Int,
        month: Int,
        anchorDay: Int,
        rule: RecurrenceRule,
        calendar: Calendar,
        clampAnchorOnLeapMismatch: Bool = true
    ) -> [Int] {
        guard let firstOfMonth = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let range = calendar.range(of: .day, in: .month, for: firstOfMonth) else {
            return []
        }
        let maxDay = range.count
        let firstWeekday = calendar.component(.weekday, from: firstOfMonth)

        var byDayMatched: Set<Int>?
        if !rule.byDay.isEmpty {
            var matched: Set<Int> = []
            for byDay in rule.byDay {
                let targetWeekday = byDay.weekday.calendarWeekday
                let firstMatchDay = 1 + ((targetWeekday - firstWeekday + 7) % 7)
                var matchingDays: [Int] = []
                matchingDays.reserveCapacity(5)
                var d = firstMatchDay
                while d <= maxDay {
                    matchingDays.append(d)
                    d += 7
                }
                if let ordinal = byDay.ordinal {
                    if ordinal > 0, ordinal <= matchingDays.count {
                        matched.insert(matchingDays[ordinal - 1])
                    } else if ordinal < 0, ordinal >= -matchingDays.count {
                        matched.insert(matchingDays[matchingDays.count + ordinal])
                    }
                } else {
                    matched.formUnion(matchingDays)
                }
            }
            byDayMatched = matched
        }

        var byMonthDayMatched: Set<Int>?
        if !rule.byMonthDay.isEmpty {
            let resolved = rule.byMonthDay.compactMap { day -> Int? in
                if day > 0, day <= maxDay { return day }
                if day < 0 {
                    let target = maxDay + 1 + day
                    return (1...maxDay).contains(target) ? target : nil
                }
                return nil
            }
            byMonthDayMatched = Set(resolved)
        }

        if let byDayMatched, let byMonthDayMatched {
            return byDayMatched.intersection(byMonthDayMatched).sorted()
        }
        if let byDayMatched {
            return byDayMatched.sorted()
        }
        if let byMonthDayMatched {
            return byMonthDayMatched.sorted()
        }

        if clampAnchorOnLeapMismatch {
            return [min(anchorDay, maxDay)]
        }
        return anchorDay <= maxDay ? [anchorDay] : []
    }

    private static func isRuleFeasible(_ rule: RecurrenceRule) -> Bool {
        if let count = rule.count, count <= 0 {
            return false
        }
        if !rule.byMonth.isEmpty && !rule.byMonthDay.isEmpty {
            let hasPossibleDay = rule.byMonth.contains { month in
                guard let maxPossible = maxDaysInMonth(month) else { return false }
                return rule.byMonthDay.contains { day in
                    day != 0 && (-maxPossible...maxPossible).contains(day)
                }
            }
            if !hasPossibleDay {
                return false
            }
        }
        if (rule.frequency == .monthly || rule.frequency == .yearly) && !rule.byDay.isEmpty {
            let hasPossibleByDay = rule.byDay.contains { byDay in
                guard let ordinal = byDay.ordinal else { return true }
                if rule.frequency == .monthly || !rule.byMonth.isEmpty {
                    return ordinal != 0 && (-5...5).contains(ordinal)
                }
                return ordinal != 0 && (-53...53).contains(ordinal)
            }
            if !hasPossibleByDay {
                return false
            }
        }
        return true
    }

    private static func maxDaysInMonth(_ month: Int) -> Int? {
        switch month {
        case 2: return 29
        case 4, 6, 9, 11: return 30
        case 1, 3, 5, 7, 8, 10, 12: return 31
        default: return nil
        }
    }

    private static func matchesMonthDay(_ date: Date, byMonthDay: [Int], calendar: Calendar) -> Bool {
        let day = calendar.component(.day, from: date)
        guard let range = calendar.range(of: .day, in: .month, for: date) else {
            return byMonthDay.contains(day)
        }
        let maxDay = range.count
        return byMonthDay.contains { ruleDay in
            if ruleDay > 0 { return ruleDay == day }
            if ruleDay < 0 { return maxDay + 1 + ruleDay == day }
            return false
        }
    }

    private static func matchesFilters(_ date: Date, rule: RecurrenceRule, calendar: Calendar) -> Bool {
        if !rule.byMonth.isEmpty && !rule.byMonth.contains(calendar.component(.month, from: date)) {
            return false
        }
        if !rule.byDay.isEmpty {
            let wd = calendar.component(.weekday, from: date)
            if !rule.byDay.contains(where: { $0.weekday.calendarWeekday == wd }) {
                return false
            }
        }
        if !rule.byMonthDay.isEmpty && !matchesMonthDay(date, byMonthDay: rule.byMonthDay, calendar: calendar) {
            return false
        }
        return true
    }

    private static func applyTime(_ timeComponents: DateComponents, to day: Date, calendar: Calendar) -> Date? {
        var comps = calendar.dateComponents([.year, .month, .day], from: day)
        comps.hour = timeComponents.hour
        comps.minute = timeComponents.minute
        comps.second = timeComponents.second
        return calendar.date(from: comps)
    }

    private static func intersects(start: Date, end: Date, window: DateInterval) -> Bool {
        if end == start {
            return start >= window.start && start < window.end
        }
        return end > window.start && start < window.end
    }
}
