import Foundation

/// Formats dragged open time slots for clipboard sharing (e.g., "Thu, Jan 2: 2:00 PM – 4:00 PM EST").
public enum AvailabilityFormatter {
    public static func format(
        startDate: Date,
        endDate: Date,
        timeZone: TimeZone,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> String {
        let dayFormatter = DateFormatter()
        dayFormatter.locale = locale
        dayFormatter.timeZone = timeZone
        dayFormatter.dateFormat = "EEE, MMM d"

        let timeFormatter = DateFormatter()
        timeFormatter.locale = locale
        timeFormatter.timeZone = timeZone
        timeFormatter.dateFormat = "h:mm a"

        let tzAbbrev = timeZone.abbreviation(for: startDate) ?? timeZone.identifier
        let dayStr = dayFormatter.string(from: startDate)
        let startStr = timeFormatter.string(from: startDate)
        let endStr = timeFormatter.string(from: endDate)

        return "\(dayStr): \(startStr) – \(endStr) \(tzAbbrev)"
    }
}
