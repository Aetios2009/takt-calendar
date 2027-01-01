import Foundation

/// DST-safe date and timezone utilities using explicit `TimeZone` identifiers
/// rather than fixed 86,400-second offsets.
public enum TimezoneMath {
    public static func calendar(for timeZoneID: String) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: timeZoneID) ?? .gmt
        return cal
    }

    public static func startOfDay(for date: Date, in timeZoneID: String) -> Date {
        calendar(for: timeZoneID).startOfDay(for: date)
    }

    public static func endOfDay(for date: Date, in timeZoneID: String) -> Date {
        let cal = calendar(for: timeZoneID)
        let start = cal.startOfDay(for: date)
        return cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
    }

    public static func addingDays(_ days: Int, to date: Date, in timeZoneID: String) -> Date {
        let cal = calendar(for: timeZoneID)
        return cal.date(byAdding: .day, value: days, to: date) ?? date
    }

    public static func addingMonths(_ months: Int, to date: Date, in timeZoneID: String) -> Date {
        let cal = calendar(for: timeZoneID)
        return cal.date(byAdding: .month, value: months, to: date) ?? date
    }

    public static func addingYears(_ years: Int, to date: Date, in timeZoneID: String) -> Date {
        let cal = calendar(for: timeZoneID)
        return cal.date(byAdding: .year, value: years, to: date) ?? date
    }

    public static func hoursInDay(containing date: Date, in timeZoneID: String) -> Double {
        let start = startOfDay(for: date, in: timeZoneID)
        let end = endOfDay(for: date, in: timeZoneID)
        return end.timeIntervalSince(start) / 3600.0
    }

    public static func makeDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int = 0,
        minute: Int = 0,
        second: Int = 0,
        in timeZoneID: String
    ) -> Date? {
        let cal = calendar(for: timeZoneID)
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return cal.date(from: components)
    }
}
