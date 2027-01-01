import Foundation

public struct ParsedEventDraft: Hashable, Sendable {
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool

    public init(title: String, startDate: Date, endDate: Date, isAllDay: Bool = false) {
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
    }
}

/// Lightweight local natural-language quick-add parser (Milestone 0 foundation;
/// expanded in Milestone 2).
public enum NaturalLanguageParser {
    public static func parse(
        _ input: String,
        referenceDate: Date = Date(),
        timeZoneID: String = TimeZone.current.identifier
    ) -> ParsedEventDraft {
        let cal = TimezoneMath.calendar(for: timeZoneID)
        var working = input.trimmingCharacters(in: .whitespacesAndNewlines)

        // Check relative "in Xh" / "in Xm"
        if let relativeMatch = firstMatch(
            in: working,
            pattern: #"\bin\s+(\d+)\s*(h|hr|hrs|hour|hours|m|min|mins|minutes)\b"#
        ) {
            let amount = Int(relativeMatch.groups[1]) ?? 1
            let unit = relativeMatch.groups[2].lowercased()
            let seconds = unit.hasPrefix("h") ? TimeInterval(amount * 3600) : TimeInterval(amount * 60)
            let start = referenceDate.addingTimeInterval(seconds)
            working = removing(range: relativeMatch.fullRange, from: working)

            let duration = parseDuration(in: &working) ?? 3600
            let title = normalizeTitle(working, fallback: input)
            return ParsedEventDraft(title: title, startDate: start, endDate: start.addingTimeInterval(duration))
        }

        // Determine target day
        var targetDay = cal.startOfDay(for: referenceDate)
        if let match = firstMatch(in: working, pattern: #"\btomorrow\b"#) {
            targetDay = cal.date(byAdding: .day, value: 1, to: targetDay) ?? targetDay
            working = removing(range: match.fullRange, from: working)
        } else if let match = firstMatch(in: working, pattern: #"\btoday\b"#) {
            working = removing(range: match.fullRange, from: working)
        } else if let match = firstMatch(
            in: working,
            pattern: #"\bnext\s+(mon|monday|tue|tuesday|wed|wednesday|thu|thursday|fri|friday|sat|saturday|sun|sunday)\b"#
        ) {
            if let weekday = parseWeekday(match.groups[1]) {
                targetDay = nextWeekday(weekday, after: targetDay, calendar: cal)
            }
            working = removing(range: match.fullRange, from: working)
        }

        // Determine time range e.g. "2pm-3pm" or "14:00 - 15:30"
        if let rangeMatch = firstMatch(
            in: working,
            pattern: #"\b(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*-\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b"#
        ) {
            let startHour = resolveHour(
                Int(rangeMatch.groups[1]) ?? 9,
                meridiem: rangeMatch.groups[3].isEmpty ? rangeMatch.groups[6] : rangeMatch.groups[3]
            )
            let startMinute = Int(rangeMatch.groups[2]) ?? 0
            let endHour = resolveHour(
                Int(rangeMatch.groups[4]) ?? 10,
                meridiem: rangeMatch.groups[6]
            )
            let endMinute = Int(rangeMatch.groups[5]) ?? 0

            let start = cal.date(bySettingHour: startHour, minute: startMinute, second: 0, of: targetDay) ?? targetDay
            var end = cal.date(bySettingHour: endHour, minute: endMinute, second: 0, of: targetDay) ?? start.addingTimeInterval(3600)
            if end <= start {
                end = end.addingTimeInterval(86_400)
            }
            working = removing(range: rangeMatch.fullRange, from: working)
            return ParsedEventDraft(title: normalizeTitle(working, fallback: input), startDate: start, endDate: end)
        }

        // Single time e.g. "2pm" or "14:30"
        if let timeMatch = firstMatch(in: working, pattern: #"\b(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b"#) {
            let hour = resolveHour(Int(timeMatch.groups[1]) ?? 9, meridiem: timeMatch.groups[3])
            let minute = Int(timeMatch.groups[2]) ?? 0
            let start = cal.date(bySettingHour: hour, minute: minute, second: 0, of: targetDay) ?? targetDay
            working = removing(range: timeMatch.fullRange, from: working)
            let duration = parseDuration(in: &working) ?? 3600
            return ParsedEventDraft(
                title: normalizeTitle(working, fallback: input),
                startDate: start,
                endDate: start.addingTimeInterval(duration)
            )
        }

        // Fallback: all-day on targetDay
        let end = TimezoneMath.endOfDay(for: targetDay, in: timeZoneID)
        return ParsedEventDraft(title: normalizeTitle(working, fallback: input), startDate: targetDay, endDate: end, isAllDay: true)
    }

    // MARK: - Helpers

    private struct RegexMatch {
        let fullRange: Range<String.Index>
        let groups: [String]
    }

    private static func firstMatch(in text: String, pattern: String) -> RegexMatch? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: nsRange),
              let fullRange = Range(match.range, in: text) else {
            return nil
        }
        let groups = (0..<match.numberOfRanges).map { idx -> String in
            let r = match.range(at: idx)
            guard r.location != NSNotFound, let swiftRange = Range(r, in: text) else { return "" }
            return String(text[swiftRange])
        }
        return RegexMatch(fullRange: fullRange, groups: groups)
    }

    private static func removing(range: Range<String.Index>, from text: String) -> String {
        var copy = text
        copy.removeSubrange(range)
        return copy
    }

    private static func parseDuration(in text: inout String) -> TimeInterval? {
        guard let match = firstMatch(
            in: text,
            pattern: #"\b(?:for\s+)?(\d+)\s*(h|hr|hrs|hour|hours|m|min|mins|minutes)\b"#
        ) else {
            return nil
        }
        let amount = Int(match.groups[1]) ?? 1
        let unit = match.groups[2].lowercased()
        text = removing(range: match.fullRange, from: text)
        return unit.hasPrefix("h") ? TimeInterval(amount * 3600) : TimeInterval(amount * 60)
    }

    private static func resolveHour(_ rawHour: Int, meridiem: String) -> Int {
        switch meridiem.lowercased() {
        case "pm":
            return rawHour < 12 ? rawHour + 12 : rawHour
        case "am":
            return rawHour == 12 ? 0 : rawHour
        default:
            return rawHour
        }
    }

    private static func parseWeekday(_ token: String) -> Int? {
        switch token.lowercased().prefix(3) {
        case "sun": return 1
        case "mon": return 2
        case "tue": return 3
        case "wed": return 4
        case "thu": return 5
        case "fri": return 6
        case "sat": return 7
        default: return nil
        }
    }

    private static func nextWeekday(_ weekday: Int, after dayStart: Date, calendar: Calendar) -> Date {
        for offset in 1...7 {
            if let candidate = calendar.date(byAdding: .day, value: offset, to: dayStart),
               calendar.component(.weekday, from: candidate) == weekday {
                return candidate
            }
        }
        return dayStart
    }

    private static func normalizeTitle(_ text: String, fallback: String) -> String {
        let collapsed = text
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? fallback.trimmingCharacters(in: .whitespacesAndNewlines) : collapsed
    }
}
