import Foundation

public enum RecurrenceFrequency: String, Codable, Sendable, CaseIterable {
    case daily = "DAILY"
    case weekly = "WEEKLY"
    case monthly = "MONTHLY"
    case yearly = "YEARLY"
}

public enum Weekday: String, Codable, Sendable, CaseIterable {
    case sunday = "SU"
    case monday = "MO"
    case tuesday = "TU"
    case wednesday = "WE"
    case thursday = "TH"
    case friday = "FR"
    case saturday = "SA"

    /// `Calendar.Component.weekday` (1 = Sunday ... 7 = Saturday).
    public var calendarWeekday: Int {
        switch self {
        case .sunday: return 1
        case .monday: return 2
        case .tuesday: return 3
        case .wednesday: return 4
        case .thursday: return 5
        case .friday: return 6
        case .saturday: return 7
        }
    }

    public init?(calendarWeekday: Int) {
        switch calendarWeekday {
        case 1: self = .sunday
        case 2: self = .monday
        case 3: self = .tuesday
        case 4: self = .wednesday
        case 5: self = .thursday
        case 6: self = .friday
        case 7: self = .saturday
        default: return nil
        }
    }
}

public struct ByDayRule: Hashable, Codable, Sendable {
    public let ordinal: Int?
    public let weekday: Weekday

    public init(ordinal: Int? = nil, weekday: Weekday) {
        self.ordinal = ordinal
        self.weekday = weekday
    }

    public init?(token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard trimmed.count >= 2 else { return nil }
        let daySuffix = String(trimmed.suffix(2))
        guard let weekday = Weekday(rawValue: daySuffix) else { return nil }
        let prefix = String(trimmed.dropLast(2))
        if prefix.isEmpty {
            self.ordinal = nil
            self.weekday = weekday
        } else if let ordinal = Int(prefix), ordinal != 0 {
            self.ordinal = ordinal
            self.weekday = weekday
        } else {
            return nil
        }
    }

    public var rruleToken: String {
        if let ordinal {
            return "\(ordinal)\(weekday.rawValue)"
        }
        return weekday.rawValue
    }
}

public struct RecurrenceRule: Hashable, Codable, Sendable {
    public var frequency: RecurrenceFrequency
    public var interval: Int
    public var count: Int?
    public var until: Date?
    public var byDay: [ByDayRule]
    public var byMonthDay: [Int]
    public var byMonth: [Int]
    public var weekStart: Weekday

    public init(
        frequency: RecurrenceFrequency,
        interval: Int = 1,
        count: Int? = nil,
        until: Date? = nil,
        byDay: [ByDayRule] = [],
        byMonthDay: [Int] = [],
        byMonth: [Int] = [],
        weekStart: Weekday = .monday
    ) {
        self.frequency = frequency
        self.interval = max(1, interval)
        self.count = count
        self.until = until
        self.byDay = byDay
        self.byMonthDay = byMonthDay
        self.byMonth = byMonth
        self.weekStart = weekStart
    }

    public init?(rruleString: String) {
        let cleaned = rruleString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "RRULE:", with: "", options: [.anchored, .caseInsensitive])

        var frequency: RecurrenceFrequency?
        var interval = 1
        var count: Int?
        var until: Date?
        var byDay: [ByDayRule] = []
        var byMonthDay: [Int] = []
        var byMonth: [Int] = []
        var weekStart: Weekday = .monday

        for part in cleaned.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let key = kv[0].uppercased()
            let value = String(kv[1])

            switch key {
            case "FREQ":
                frequency = RecurrenceFrequency(rawValue: value.uppercased())
            case "INTERVAL":
                if let parsed = Int(value), parsed >= 1 {
                    interval = parsed
                }
            case "COUNT":
                if let parsed = Int(value), parsed >= 1 {
                    count = parsed
                }
            case "UNTIL":
                until = Self.parseUntilDate(value)
            case "BYDAY":
                byDay = value.split(separator: ",").compactMap { ByDayRule(token: String($0)) }
            case "BYMONTHDAY":
                byMonthDay = value.split(separator: ",").compactMap { Int($0) }.filter { $0 != 0 }
            case "BYMONTH":
                byMonth = value.split(separator: ",").compactMap { Int($0) }.filter { (1...12).contains($0) }
            case "WKST":
                if let parsed = Weekday(rawValue: value.uppercased()) {
                    weekStart = parsed
                }
            default:
                break
            }
        }

        guard let frequency else { return nil }
        self.init(
            frequency: frequency,
            interval: interval,
            count: count,
            until: until,
            byDay: byDay,
            byMonthDay: byMonthDay,
            byMonth: byMonth,
            weekStart: weekStart
        )
    }

    public var rruleString: String {
        var parts = ["FREQ=\(frequency.rawValue)"]
        if interval > 1 {
            parts.append("INTERVAL=\(interval)")
        }
        if let count {
            parts.append("COUNT=\(count)")
        }
        if let until {
            parts.append("UNTIL=\(Self.formatUntilDate(until))")
        }
        if !byMonth.isEmpty {
            parts.append("BYMONTH=\(byMonth.map(String.init).joined(separator: ","))")
        }
        if !byMonthDay.isEmpty {
            parts.append("BYMONTHDAY=\(byMonthDay.map(String.init).joined(separator: ","))")
        }
        if !byDay.isEmpty {
            parts.append("BYDAY=\(byDay.map(\.rruleToken).joined(separator: ","))")
        }
        if weekStart != .monday {
            parts.append("WKST=\(weekStart.rawValue)")
        }
        return parts.joined(separator: ";")
    }

    private static func parseUntilDate(_ raw: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt

        if raw.hasSuffix("Z") {
            formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            return formatter.date(from: raw)
        } else if raw.contains("T") {
            formatter.dateFormat = "yyyyMMdd'T'HHmmss"
            return formatter.date(from: raw)
        } else {
            formatter.dateFormat = "yyyyMMdd"
            guard let startOfDay = formatter.date(from: raw) else { return nil }
            return startOfDay.addingTimeInterval(86_399)
        }
    }

    private static func formatUntilDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }
}
