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
        } else if let ordinal = Int(prefix), ordinal != 0, (-53...53).contains(ordinal) {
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
    public var untilIsDateOnly: Bool
    public var byDay: [ByDayRule]
    public var byMonthDay: [Int]
    public var byMonth: [Int]
    public var bySetPos: [Int]
    public var byYearDay: [Int]
    public var byWeekNo: [Int]
    public var byHour: [Int]
    public var byMinute: [Int]
    public var bySecond: [Int]
    public var weekStart: Weekday

    public init(
        frequency: RecurrenceFrequency,
        interval: Int = 1,
        count: Int? = nil,
        until: Date? = nil,
        untilIsDateOnly: Bool = false,
        byDay: [ByDayRule] = [],
        byMonthDay: [Int] = [],
        byMonth: [Int] = [],
        bySetPos: [Int] = [],
        byYearDay: [Int] = [],
        byWeekNo: [Int] = [],
        byHour: [Int] = [],
        byMinute: [Int] = [],
        bySecond: [Int] = [],
        weekStart: Weekday = .monday
    ) {
        self.frequency = frequency
        self.interval = max(1, interval)
        self.count = count.map { max(0, $0) }
        if let until, until.timeIntervalSince1970.isFinite {
            self.until = until
        } else {
            self.until = nil
        }
        self.untilIsDateOnly = untilIsDateOnly
        self.byDay = byDay
        self.byMonthDay = byMonthDay
        self.byMonth = byMonth
        self.bySetPos = bySetPos
        self.byYearDay = byYearDay
        self.byWeekNo = byWeekNo
        self.byHour = byHour
        self.byMinute = byMinute
        self.bySecond = bySecond
        self.weekStart = weekStart
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            frequency: try container.decode(RecurrenceFrequency.self, forKey: .frequency),
            interval: try container.decodeIfPresent(Int.self, forKey: .interval) ?? 1,
            count: try container.decodeIfPresent(Int.self, forKey: .count),
            until: try container.decodeIfPresent(Date.self, forKey: .until),
            untilIsDateOnly: try container.decodeIfPresent(Bool.self, forKey: .untilIsDateOnly) ?? false,
            byDay: try container.decodeIfPresent([ByDayRule].self, forKey: .byDay) ?? [],
            byMonthDay: try container.decodeIfPresent([Int].self, forKey: .byMonthDay) ?? [],
            byMonth: try container.decodeIfPresent([Int].self, forKey: .byMonth) ?? [],
            bySetPos: try container.decodeIfPresent([Int].self, forKey: .bySetPos) ?? [],
            byYearDay: try container.decodeIfPresent([Int].self, forKey: .byYearDay) ?? [],
            byWeekNo: try container.decodeIfPresent([Int].self, forKey: .byWeekNo) ?? [],
            byHour: try container.decodeIfPresent([Int].self, forKey: .byHour) ?? [],
            byMinute: try container.decodeIfPresent([Int].self, forKey: .byMinute) ?? [],
            bySecond: try container.decodeIfPresent([Int].self, forKey: .bySecond) ?? [],
            weekStart: try container.decodeIfPresent(Weekday.self, forKey: .weekStart) ?? .monday
        )
    }

    public init?(rruleString: String) {
        self.init(rruleString: rruleString, timeZoneID: "UTC")
    }

    public init?(rruleString: String, timeZoneID: String) {
        let cleaned = rruleString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "RRULE:", with: "", options: [.anchored, .caseInsensitive])

        var frequency: RecurrenceFrequency?
        var interval = 1
        var count: Int?
        var until: Date?
        var untilIsDateOnly = false
        var byDay: [ByDayRule] = []
        var byMonthDay: [Int] = []
        var byMonth: [Int] = []
        var bySetPos: [Int] = []
        var byYearDay: [Int] = []
        var byWeekNo: [Int] = []
        var byHour: [Int] = []
        var byMinute: [Int] = []
        var bySecond: [Int] = []
        var weekStart: Weekday = .monday

        for part in cleaned.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let key = kv[0].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let value = kv[1].trimmingCharacters(in: .whitespacesAndNewlines)

            switch key {
            case "FREQ":
                frequency = RecurrenceFrequency(rawValue: value.uppercased())
            case "INTERVAL":
                if let parsed = Int(value), parsed >= 1 {
                    interval = parsed
                }
            case "COUNT":
                if let parsed = Int(value) {
                    count = max(0, parsed)
                }
            case "UNTIL":
                let parsed = Self.parseUntilDate(value, timeZoneID: timeZoneID)
                until = parsed?.date
                untilIsDateOnly = parsed?.isDateOnly ?? false
            case "BYDAY":
                byDay = value.split(separator: ",").compactMap { ByDayRule(token: String($0)) }
            case "BYMONTHDAY":
                byMonthDay = value.split(separator: ",")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .filter { $0 != 0 && (-31...31).contains($0) }
            case "BYMONTH":
                byMonth = value.split(separator: ",")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .filter { (1...12).contains($0) }
            case "BYSETPOS":
                bySetPos = value.split(separator: ",")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .filter { $0 != 0 && (-366...366).contains($0) }
            case "BYYEARDAY":
                byYearDay = value.split(separator: ",")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .filter { $0 != 0 && (-366...366).contains($0) }
            case "BYWEEKNO":
                byWeekNo = value.split(separator: ",")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .filter { $0 != 0 && (-53...53).contains($0) }
            case "BYHOUR":
                byHour = value.split(separator: ",")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .filter { (0...23).contains($0) }
            case "BYMINUTE":
                byMinute = value.split(separator: ",")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .filter { (0...59).contains($0) }
            case "BYSECOND":
                bySecond = value.split(separator: ",")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .filter { (0...60).contains($0) }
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
            untilIsDateOnly: untilIsDateOnly,
            byDay: byDay,
            byMonthDay: byMonthDay,
            byMonth: byMonth,
            bySetPos: bySetPos,
            byYearDay: byYearDay,
            byWeekNo: byWeekNo,
            byHour: byHour,
            byMinute: byMinute,
            bySecond: bySecond,
            weekStart: weekStart
        )
    }

    public var rruleString: String {
        rruleString(timeZoneID: "UTC")
    }

    public func rruleString(timeZoneID: String) -> String {
        var parts = ["FREQ=\(frequency.rawValue)"]
        if interval > 1 {
            parts.append("INTERVAL=\(interval)")
        }
        if let count {
            parts.append("COUNT=\(count)")
        }
        if let until {
            if untilIsDateOnly {
                parts.append("UNTIL=\(Self.formatUntilDateOnly(until, timeZoneID: timeZoneID))")
            } else {
                parts.append("UNTIL=\(Self.formatUntilDate(until))")
            }
        }
        if !byMonth.isEmpty {
            parts.append("BYMONTH=\(byMonth.map(String.init).joined(separator: ","))")
        }
        if !byWeekNo.isEmpty {
            parts.append("BYWEEKNO=\(byWeekNo.map(String.init).joined(separator: ","))")
        }
        if !byYearDay.isEmpty {
            parts.append("BYYEARDAY=\(byYearDay.map(String.init).joined(separator: ","))")
        }
        if !byMonthDay.isEmpty {
            parts.append("BYMONTHDAY=\(byMonthDay.map(String.init).joined(separator: ","))")
        }
        if !byDay.isEmpty {
            parts.append("BYDAY=\(byDay.map(\.rruleToken).joined(separator: ","))")
        }
        if !byHour.isEmpty {
            parts.append("BYHOUR=\(byHour.map(String.init).joined(separator: ","))")
        }
        if !byMinute.isEmpty {
            parts.append("BYMINUTE=\(byMinute.map(String.init).joined(separator: ","))")
        }
        if !bySecond.isEmpty {
            parts.append("BYSECOND=\(bySecond.map(String.init).joined(separator: ","))")
        }
        if !bySetPos.isEmpty {
            parts.append("BYSETPOS=\(bySetPos.map(String.init).joined(separator: ","))")
        }
        if weekStart != .monday {
            parts.append("WKST=\(weekStart.rawValue)")
        }
        return parts.joined(separator: ";")
    }

    private static func parseUntilDate(_ raw: String, timeZoneID: String) -> (date: Date, isDateOnly: Bool)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")

        if trimmed.hasSuffix("Z") {
            formatter.timeZone = .gmt
            formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            guard let date = formatter.date(from: trimmed) else { return nil }
            return (date, false)
        } else if trimmed.contains("T") {
            formatter.timeZone = TimeZone(identifier: timeZoneID) ?? .gmt
            formatter.dateFormat = "yyyyMMdd'T'HHmmss"
            guard let date = formatter.date(from: trimmed) else { return nil }
            return (date, false)
        } else {
            formatter.timeZone = TimeZone(identifier: timeZoneID) ?? .gmt
            formatter.dateFormat = "yyyyMMdd"
            guard let startOfDay = formatter.date(from: trimmed) else { return nil }
            let nextDay = TimezoneMath.endOfDay(for: startOfDay, in: timeZoneID)
            return (nextDay.addingTimeInterval(-0.001), true)
        }
    }

    private static func formatUntilDate(_ date: Date) -> String {
        let safeDate = date.timeIntervalSince1970.isFinite ? date : Date(timeIntervalSince1970: 0)
        let cal = TimezoneMath.calendar(for: "UTC")
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: safeDate)
        return String(
            format: "%04d%02d%02dT%02d%02d%02dZ",
            c.year ?? 1970, c.month ?? 1, c.day ?? 1,
            c.hour ?? 0, c.minute ?? 0, c.second ?? 0
        )
    }

    private static func formatUntilDateOnly(_ date: Date, timeZoneID: String) -> String {
        let safeDate = date.timeIntervalSince1970.isFinite ? date : Date(timeIntervalSince1970: 0)
        let cal = TimezoneMath.calendar(for: timeZoneID)
        let c = cal.dateComponents([.year, .month, .day], from: safeDate)
        return String(format: "%04d%02d%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }
}
