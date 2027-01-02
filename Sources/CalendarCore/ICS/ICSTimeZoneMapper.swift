import Foundation

/// Resolves RFC 5545 `TZID` values to Foundation `TimeZone` identifiers using:
/// 1. Exact IANA match
/// 2. Built-in Windows-to-IANA mapping table
/// 3. Parsed `VTIMEZONE` UTC offset fallback
/// 4. Local system timezone fallback
enum ICSTimeZoneMapper {
    struct Resolution: Sendable {
        let timeZone: TimeZone
        let identifier: String
        let usedFallback: Bool
    }

    /// Minimal UTC offset fallback extracted from a `VTIMEZONE` block.
    struct VTimeZoneFallback: Sendable {
        let standardOffsetSeconds: Int?
        let daylightOffsetSeconds: Int?
    }

    static let windowsToIANA: [String: String] = [
        "dateline standard time": "Etc/GMT+12",
        "utc-11": "Etc/GMT+11",
        "aleutian standard time": "America/Adak",
        "hawaiian standard time": "Pacific/Honolulu",
        "alaskan standard time": "America/Anchorage",
        "pacific standard time": "America/Los_Angeles",
        "pacific standard time (mexico)": "America/Tijuana",
        "us mountain standard time": "America/Phoenix",
        "mountain standard time": "America/Denver",
        "mountain standard time (mexico)": "America/Mazatlan",
        "central america standard time": "America/Guatemala",
        "central standard time": "America/Chicago",
        "central standard time (mexico)": "America/Mexico_City",
        "canada central standard time": "America/Regina",
        "eastern standard time": "America/New_York",
        "us eastern standard time": "America/Indiana/Indianapolis",
        "sa pacific standard time": "America/Bogota",
        "atlantic standard time": "America/Halifax",
        "newfoundland standard time": "America/St_Johns",
        "e. south america standard time": "America/Sao_Paulo",
        "argentina standard time": "America/Argentina/Buenos_Aires",
        "greenland standard time": "America/Nuuk",
        "azores standard time": "Atlantic/Azores",
        "utc": "UTC",
        "coordinated universal time": "UTC",
        "gmt standard time": "Europe/London",
        "greenwich standard time": "Atlantic/Reykjavik",
        "w. europe standard time": "Europe/Berlin",
        "central europe standard time": "Europe/Budapest",
        "romance standard time": "Europe/Paris",
        "central european standard time": "Europe/Warsaw",
        "w. central africa standard time": "Africa/Lagos",
        "e. europe standard time": "Europe/Chisinau",
        "fle standard time": "Europe/Kyiv",
        "gtb standard time": "Europe/Bucharest",
        "south africa standard time": "Africa/Johannesburg",
        "egypt standard time": "Africa/Cairo",
        "israel standard time": "Asia/Jerusalem",
        "turkey standard time": "Europe/Istanbul",
        "arab standard time": "Asia/Riyadh",
        "russian standard time": "Europe/Moscow",
        "e. africa standard time": "Africa/Nairobi",
        "arabian standard time": "Asia/Dubai",
        "pakistan standard time": "Asia/Karachi",
        "india standard time": "Asia/Kolkata",
        "bangladesh standard time": "Asia/Dhaka",
        "se asia standard time": "Asia/Bangkok",
        "china standard time": "Asia/Shanghai",
        "singapore standard time": "Asia/Singapore",
        "taipei standard time": "Asia/Taipei",
        "w. australia standard time": "Australia/Perth",
        "tokyo standard time": "Asia/Tokyo",
        "korea standard time": "Asia/Seoul",
        "cen. australia standard time": "Australia/Adelaide",
        "aus central standard time": "Australia/Darwin",
        "aus eastern standard time": "Australia/Sydney",
        "e. australia standard time": "Australia/Brisbane",
        "new zealand standard time": "Pacific/Auckland",
        "tonga standard time": "Pacific/Tongatapu",
        "samoa standard time": "Pacific/Apia",
        "fiji standard time": "Pacific/Fiji",
        "tasmania standard time": "Australia/Hobart",
        "west pacific standard time": "Pacific/Port_Moresby",
        "yakutsk standard time": "Asia/Yakutsk",
        "vladivostok standard time": "Asia/Vladivostok",
        "north asia east standard time": "Asia/Irkutsk",
        "north asia standard time": "Asia/Krasnoyarsk",
        "n. central asia standard time": "Asia/Novosibirsk",
        "ekaterinburg standard time": "Asia/Yekaterinburg",
        "central asia standard time": "Asia/Almaty",
        "iran standard time": "Asia/Tehran",
        "azerbaijan standard time": "Asia/Baku",
        "caucasus standard time": "Asia/Yerevan",
        "georgian standard time": "Asia/Tbilisi",
        "jordan standard time": "Asia/Amman",
        "middle east standard time": "Asia/Beirut",
        "syria standard time": "Asia/Damascus",
        "kaliningrad standard time": "Europe/Kaliningrad",
        "belarus standard time": "Europe/Minsk",
        "morocco standard time": "Africa/Casablanca",
        "namibia standard time": "Africa/Windhoek",
        "sudan standard time": "Africa/Khartoum",
        "libya standard time": "Africa/Tripoli",
        "cape verde standard time": "Atlantic/Cape_Verde",
        "paraguay standard time": "America/Asuncion",
        "pacific sa standard time": "America/Santiago",
        "venezuela standard time": "America/Caracas",
        "sa eastern standard time": "America/Cayenne",
        "sa western standard time": "America/La_Paz",
        "cuba standard time": "America/Havana",
        "haiti standard time": "America/Port-au-Prince",
        "eastern standard time (mexico)": "America/Cancun",
        "central brazilian standard time": "America/Cuiaba",
        "yukon standard time": "America/Whitehorse",
        "sri lanka standard time": "Asia/Colombo",
        "nepal standard time": "Asia/Kathmandu",
        "myanmar standard time": "Asia/Yangon",
        "tomsk standard time": "Asia/Tomsk",
        "saratov standard time": "Europe/Saratov",
        "astrakhan standard time": "Europe/Astrakhan",
        "volgograd standard time": "Europe/Volgograd",
        "west bank standard time": "Asia/Hebron",
        "qyzylorda standard time": "Asia/Qyzylorda",
        "altai standard time": "Asia/Barnaul",
        "omsk standard time": "Asia/Omsk",
        "magadan standard time": "Asia/Magadan",
        "sakhalin standard time": "Asia/Sakhalin",
        "chatham islands standard time": "Pacific/Chatham",
        "line islands standard time": "Pacific/Kiritimati",
        "marquesas standard time": "Pacific/Marquesas",
        "mauritius standard time": "Indian/Mauritius",
        "magallanes standard time": "America/Punta_Arenas",
        "montevideo standard time": "America/Montevideo",
        "tocantins standard time": "America/Araguaina",
        "bahia standard time": "America/Bahia",
        "saint pierre standard time": "America/Miquelon",
        "turks and caicos standard time": "America/Grand_Turk",
    ]

    static func resolve(
        tzid: String,
        vTimeZones: [String: VTimeZoneFallback],
        fallbackTimeZoneID: String = TimeZone.current.identifier
    ) -> Resolution {
        let trimmed = tzid.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Exact IANA match (also handles "UTC" / "GMT")
        if let tz = TimeZone(identifier: trimmed) {
            return Resolution(timeZone: tz, identifier: tz.identifier, usedFallback: false)
        }

        // Normalize common Microsoft / Apple prefixes like "/freeassociation.sourceforge.net/..."
        let normalizedKey = trimmed.lowercased()

        // 2. Built-in Windows-to-IANA lookup
        if let ianaID = windowsToIANA[normalizedKey], let tz = TimeZone(identifier: ianaID) {
            return Resolution(timeZone: tz, identifier: tz.identifier, usedFallback: false)
        }

        // 3. Trailing path segment check for Evolution / freeassociation TZIDs
        if let lastSlash = trimmed.lastIndex(of: "/") {
            let tail = String(trimmed[trimmed.index(after: lastSlash)...])
            if let tz = TimeZone(identifier: tail) {
                return Resolution(timeZone: tz, identifier: tz.identifier, usedFallback: false)
            }
            // Also try last two components (e.g., America/Los_Angeles)
            let parts = trimmed.split(separator: "/")
            if parts.count >= 2 {
                let twoPart = "\(parts[parts.count - 2])/\(parts[parts.count - 1])"
                if let tz = TimeZone(identifier: twoPart) {
                    return Resolution(timeZone: tz, identifier: tz.identifier, usedFallback: false)
                }
            }
        }

        // 4. VTIMEZONE STANDARD/DAYLIGHT offset fallback
        if let vtz = vTimeZones[trimmed] ?? vTimeZones[normalizedKey],
           let offset = vtz.standardOffsetSeconds ?? vtz.daylightOffsetSeconds,
           let tz = TimeZone(secondsFromGMT: offset) {
            return Resolution(timeZone: tz, identifier: tz.identifier, usedFallback: true)
        }

        // 5. Fallback timezone
        let fallback = TimeZone(identifier: fallbackTimeZoneID) ?? .current
        return Resolution(timeZone: fallback, identifier: fallback.identifier, usedFallback: true)
    }

    /// Parses an RFC 5545 UTC offset string (`+HHMM`, `-HHMM`, `+HHMMSS`, `-HHMMSS`).
    static func parseUTCOffset(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 5 || trimmed.count == 7 else { return nil }
        let signChar = trimmed.first
        guard signChar == "+" || signChar == "-" else { return nil }
        let sign = (signChar == "-") ? -1 : 1
        let digits = String(trimmed.dropFirst())
        guard digits.allSatisfy(\.isNumber) else { return nil }

        let hhStart = digits.startIndex
        let hhEnd = digits.index(hhStart, offsetBy: 2)
        let mmEnd = digits.index(hhEnd, offsetBy: 2)
        guard let hours = Int(digits[hhStart..<hhEnd]),
              let minutes = Int(digits[hhEnd..<mmEnd]),
              hours < 24, minutes < 60 else { return nil }
        var seconds = 0
        if digits.count == 6 {
            guard let s = Int(digits[mmEnd...]), s < 60 else { return nil }
            seconds = s
        }
        return sign * (hours * 3600 + minutes * 60 + seconds)
    }

    /// Formats a UTC offset in seconds as RFC 5545 `+HHMM` / `-HHMM`.
    static func formatUTCOffset(_ seconds: Int) -> String {
        let clamped = max(-86_399, min(86_399, seconds))
        let sign = clamped < 0 ? "-" : "+"
        let total = (clamped < 0 ? -clamped : clamped) / 60
        let hours = total / 60
        let minutes = total % 60
        return String(format: "%@%02d%02d", sign, hours, minutes)
    }
}
