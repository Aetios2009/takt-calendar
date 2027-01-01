import Foundation

/// RFC 5545 on-demand recurrence expansion engine.
/// Expands master events only for the queried viewport window while respecting
/// DST transitions, `EXDATE` exclusions, and `RECURRENCE-ID` overrides.
public enum RecurrenceEngine {
    private static let maxGeneratedIterations = 20_000

    public static func expand(
        master: Event,
        in window: DateInterval,
        exdates: [Date] = [],
        overrides: [Event] = []
    ) -> [EventOccurrence] {
        guard master.status != .cancelled else { return [] }

        let allExdates = master.exdates + exdates
        let duration = max(0, master.endDate.timeIntervalSince(master.startDate))

        guard let rruleString = master.rrule, let rule = RecurrenceRule(rruleString: rruleString) else {
            let masterInterval = DateInterval(start: master.startDate, end: master.endDate)
            guard masterInterval.intersects(window) else { return [] }
            return [EventOccurrence(masterEvent: master, occurrenceStart: master.startDate, occurrenceEnd: master.endDate)]
        }

        let effectiveOverrides = overrides.filter { $0.recurringMasterID == master.id }
        var occurrences: [EventOccurrence] = []
        var matchedOverrideIDs: Set<UUID> = []

        var cal = TimezoneMath.calendar(for: master.timeZoneID)
        cal.firstWeekday = rule.weekStart.calendarWeekday

        let timeComponents = cal.dateComponents([.hour, .minute, .second], from: master.startDate)
        let candidateStarts = generateCandidateStarts(
            masterStart: master.startDate,
            rule: rule,
            calendar: cal,
            timeComponents: timeComponents,
            windowEnd: window.end
        )

        var emittedCount = 0
        for start in candidateStarts {
            if let until = rule.until, start > until {
                break
            }
            if let count = rule.count, emittedCount >= count {
                break
            }
            emittedCount += 1

            if isExcluded(start, exdates: allExdates) {
                continue
            }

            let end = start.addingTimeInterval(duration)

            // Check if a RECURRENCE-ID override exists for this slot
            if let override = matchingOverride(for: start, in: effectiveOverrides) {
                matchedOverrideIDs.insert(override.id)
                if override.status != .cancelled && intersects(
                    start: override.startDate,
                    end: override.endDate,
                    window: window
                ) {
                    occurrences.append(
                        EventOccurrence(
                            masterEvent: override,
                            occurrenceStart: override.startDate,
                            occurrenceEnd: override.endDate,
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
        where !matchedOverrideIDs.contains(override.id) && override.status != .cancelled {
            if intersects(start: override.startDate, end: override.endDate, window: window) {
                occurrences.append(
                    EventOccurrence(
                        masterEvent: override,
                        occurrenceStart: override.startDate,
                        occurrenceEnd: override.endDate,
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
        guard let rruleString = master.rrule, let rule = RecurrenceRule(rruleString: rruleString) else {
            return master.endDate
        }

        let duration = max(0, master.endDate.timeIntervalSince(master.startDate))
        let untilEnd = rule.until?.addingTimeInterval(duration)

        guard let count = rule.count else {
            return untilEnd
        }

        var cal = TimezoneMath.calendar(for: master.timeZoneID)
        cal.firstWeekday = rule.weekStart.calendarWeekday
        let timeComponents = cal.dateComponents([.hour, .minute, .second], from: master.startDate)

        let starts = generateCandidateStarts(
            masterStart: master.startDate,
            rule: rule,
            calendar: cal,
            timeComponents: timeComponents,
            windowEnd: rule.until ?? Date.distantFuture,
            limitCount: count
        )
        let countEnd = starts.prefix(count).last?.addingTimeInterval(duration) ?? master.endDate
        if let untilEnd {
            return min(untilEnd, countEnd)
        }
        return countEnd
    }

    // MARK: - Candidate Generation

    private static func generateCandidateStarts(
        masterStart: Date,
        rule: RecurrenceRule,
        calendar: Calendar,
        timeComponents: DateComponents,
        windowEnd: Date,
        limitCount: Int? = nil
    ) -> [Date] {
        var results: [Date] = []
        let hardLimit = min(limitCount ?? rule.count ?? Int.max, maxGeneratedIterations)
        let stopDate = min(rule.until ?? .distantFuture, windowEnd)

        switch rule.frequency {
        case .daily:
            var step = 0
            while results.count < hardLimit && step < maxGeneratedIterations {
                guard let candidate = calendar.date(byAdding: .day, value: step * rule.interval, to: masterStart) else { break }
                if candidate > stopDate { break }
                if matchesFilters(candidate, rule: rule, calendar: calendar) {
                    results.append(candidate)
                }
                step += 1
            }

        case .weekly:
            let targetWeekdays: Set<Int> = rule.byDay.isEmpty
                ? [calendar.component(.weekday, from: masterStart)]
                : Set(rule.byDay.map(\.weekday.calendarWeekday))

            let weekStartDay = calendar.dateInterval(of: .weekOfYear, for: masterStart)?.start
                ?? calendar.startOfDay(for: masterStart)

            var weekStep = 0
            while results.count < hardLimit && weekStep < maxGeneratedIterations {
                guard let periodStart = calendar.date(byAdding: .weekOfYear, value: weekStep * rule.interval, to: weekStartDay) else {
                    break
                }
                if periodStart > stopDate { break }

                for dayOffset in 0..<7 {
                    guard let day = calendar.date(byAdding: .day, value: dayOffset, to: periodStart) else { continue }
                    let weekday = calendar.component(.weekday, from: day)
                    guard targetWeekdays.contains(weekday) else { continue }
                    guard let candidate = applyTime(timeComponents, to: day, calendar: calendar) else { continue }
                    if candidate < masterStart { continue }
                    if candidate > stopDate { return results }
                    if rule.byMonth.isEmpty || rule.byMonth.contains(calendar.component(.month, from: candidate)) {
                        results.append(candidate)
                        if results.count >= hardLimit { return results }
                    }
                }
                weekStep += 1
            }

        case .monthly:
            let anchorDay = calendar.component(.day, from: masterStart)
            var monthStep = 0
            while results.count < hardLimit && monthStep < maxGeneratedIterations {
                guard let monthDate = calendar.date(byAdding: .month, value: monthStep * rule.interval, to: calendar.startOfDay(for: masterStart)) else {
                    break
                }
                let ym = calendar.dateComponents([.year, .month], from: monthDate)
                guard let year = ym.year, let month = ym.month else { break }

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

                for day in days {
                    var comps = DateComponents()
                    comps.year = year
                    comps.month = month
                    comps.day = day
                    comps.hour = timeComponents.hour
                    comps.minute = timeComponents.minute
                    comps.second = timeComponents.second
                    guard let candidate = calendar.date(from: comps) else { continue }
                    if candidate < masterStart { continue }
                    if candidate > stopDate { return results }
                    results.append(candidate)
                    if results.count >= hardLimit { return results }
                }

                if let firstOfMonth = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                   firstOfMonth > stopDate {
                    break
                }
                monthStep += 1
            }

        case .yearly:
            let anchorMonth = calendar.component(.month, from: masterStart)
            let anchorDay = calendar.component(.day, from: masterStart)
            var yearStep = 0

            while results.count < hardLimit && yearStep < maxGeneratedIterations {
                guard let yearDate = calendar.date(byAdding: .year, value: yearStep * rule.interval, to: calendar.startOfDay(for: masterStart)) else {
                    break
                }
                let year = calendar.component(.year, from: yearDate)
                let months = rule.byMonth.isEmpty ? [anchorMonth] : rule.byMonth.sorted()

                for month in months {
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
                        guard let candidate = calendar.date(from: comps) else { continue }
                        if candidate < masterStart { continue }
                        if candidate > stopDate { return results }
                        results.append(candidate)
                        if results.count >= hardLimit { return results }
                    }
                }

                if let jan1 = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
                   jan1 > stopDate {
                    break
                }
                yearStep += 1
            }
        }

        return results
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

        if !rule.byDay.isEmpty {
            var matched: Set<Int> = []
            for byDay in rule.byDay {
                let matchingDays = (1...maxDay).filter { day in
                    guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return false }
                    return calendar.component(.weekday, from: date) == byDay.weekday.calendarWeekday
                }
                if let ordinal = byDay.ordinal {
                    if ordinal > 0, ordinal <= matchingDays.count {
                        matched.insert(matchingDays[ordinal - 1])
                    } else if ordinal < 0, abs(ordinal) <= matchingDays.count {
                        matched.insert(matchingDays[matchingDays.count + ordinal])
                    }
                } else {
                    matched.formUnion(matchingDays)
                }
            }
            return matched.sorted()
        }

        if !rule.byMonthDay.isEmpty {
            let resolved = rule.byMonthDay.compactMap { day -> Int? in
                if day > 0, day <= maxDay { return day }
                if day < 0 {
                    let target = maxDay + 1 + day
                    return (1...maxDay).contains(target) ? target : nil
                }
                return nil
            }
            return Array(Set(resolved)).sorted()
        }

        if clampAnchorOnLeapMismatch {
            return [min(anchorDay, maxDay)]
        }
        return anchorDay <= maxDay ? [anchorDay] : []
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
        if !rule.byMonthDay.isEmpty {
            let day = calendar.component(.day, from: date)
            if !rule.byMonthDay.contains(day) {
                return false
            }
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

    private static func isExcluded(_ date: Date, exdates: [Date]) -> Bool {
        exdates.contains { abs($0.timeIntervalSince(date)) < 1.0 }
    }

    private static func intersects(start: Date, end: Date, window: DateInterval) -> Bool {
        if end == start {
            return start >= window.start && start < window.end
        }
        return end > window.start && start < window.end
    }

    private static func matchingOverride(for occurrenceStart: Date, in overrides: [Event]) -> Event? {
        overrides.first { abs(($0.recurrenceID ?? $0.startDate).timeIntervalSince(occurrenceStart)) < 1.0 }
    }
}
