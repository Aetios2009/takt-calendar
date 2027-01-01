import Foundation

/// Pure-Swift RFC 5545 `.ics` exporter emitting `PRODID:-//Takt//macOS//EN`
/// with CRLF line endings and UTF-8-safe 75-octet line folding.
public enum ICSExporter {
    public static let productIdentifier = "-//Takt//macOS//EN"
    private static let crlf = "\r\n"

    /// Exports a single event into an RFC 5545 `VCALENDAR` string.
    public static func exportEvent(
        _ event: Event,
        attendees: [EventAttendee] = [],
        calendarName: String? = nil,
        dtStamp: Date = Date()
    ) -> String {
        exportEvents(
            [event],
            attendeesByEventID: attendees.isEmpty ? [:] : [event.id: attendees],
            calendarName: calendarName,
            dtStamp: dtStamp
        )
    }

    /// Exports an entire `CalendarSource` and its events.
    public static func exportCalendar(
        _ calendar: CalendarSource,
        events: [Event],
        attendeesByEventID: [UUID: [EventAttendee]] = [:],
        dtStamp: Date = Date()
    ) -> String {
        exportEvents(
            events,
            attendeesByEventID: attendeesByEventID,
            calendarName: calendar.title,
            dtStamp: dtStamp
        )
    }

    /// Exports an array of events into an RFC 5545 `VCALENDAR` string.
    public static func exportEvents(
        _ events: [Event],
        attendeesByEventID: [UUID: [EventAttendee]] = [:],
        calendarName: String? = nil,
        method: ICSMethod? = nil,
        dtStamp: Date = Date()
    ) -> String {
        var lines: [String] = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:\(productIdentifier)",
            "CALSCALE:GREGORIAN",
        ]

        if let method {
            lines.append("METHOD:\(method.rawValue)")
        }
        if let calendarName, !calendarName.isEmpty {
            lines.append("X-WR-CALNAME:\(escapeText(calendarName))")
        }

        // Emit VTIMEZONE blocks for unique non-UTC timed TZIDs
        let nonUTCTimeZones = uniqueNonUTCTimeZones(for: events)
        for tzID in nonUTCTimeZones {
            lines.append(contentsOf: vTimeZoneLines(for: tzID, events: events))
        }

        let formattedStamp = formatUTCDateTime(dtStamp)
        for event in events {
            let attendees = attendeesByEventID[event.id] ?? []
            lines.append(contentsOf: vEventLines(for: event, attendees: attendees, dtStamp: formattedStamp))
        }

        lines.append("END:VCALENDAR")
        return lines.map(foldLine).joined(separator: crlf) + crlf
    }

    /// Exports an array of events as UTF-8 `Data`.
    public static func exportData(
        _ events: [Event],
        attendeesByEventID: [UUID: [EventAttendee]] = [:],
        calendarName: String? = nil,
        method: ICSMethod? = nil,
        dtStamp: Date = Date()
    ) -> Data {
        Data(exportEvents(
            events,
            attendeesByEventID: attendeesByEventID,
            calendarName: calendarName,
            method: method,
            dtStamp: dtStamp
        ).utf8)
    }

    // MARK: - VEVENT Serialization

    private static func vEventLines(
        for event: Event,
        attendees: [EventAttendee],
        dtStamp: String
    ) -> [String] {
        var lines: [String] = ["BEGIN:VEVENT"]
        let uid = (event.iCalUID?.isEmpty == false) ? event.iCalUID! : "\(event.id.uuidString)@takt.local"
        lines.append("UID:\(escapeText(uid))")
        lines.append("DTSTAMP:\(dtStamp)")

        let isUTC = isUTCIdentifier(event.timeZoneID)

        if event.isAllDay {
            lines.append("DTSTART;VALUE=DATE:\(formatDateOnly(event.startDate, timeZoneID: event.timeZoneID))")
            lines.append("DTEND;VALUE=DATE:\(formatDateOnly(event.endDate, timeZoneID: event.timeZoneID))")
        } else if isUTC {
            lines.append("DTSTART:\(formatUTCDateTime(event.startDate))")
            lines.append("DTEND:\(formatUTCDateTime(event.endDate))")
        } else {
            let tzParam = quoteParameterIfNeeded(event.timeZoneID)
            lines.append("DTSTART;TZID=\(tzParam):\(formatLocalDateTime(event.startDate, timeZoneID: event.timeZoneID))")
            lines.append("DTEND;TZID=\(tzParam):\(formatLocalDateTime(event.endDate, timeZoneID: event.timeZoneID))")
        }

        if let recurrenceID = event.recurrenceID {
            if event.isAllDay {
                lines.append("RECURRENCE-ID;VALUE=DATE:\(formatDateOnly(recurrenceID, timeZoneID: event.timeZoneID))")
            } else if isUTC {
                lines.append("RECURRENCE-ID:\(formatUTCDateTime(recurrenceID))")
            } else {
                let tzParam = quoteParameterIfNeeded(event.timeZoneID)
                lines.append("RECURRENCE-ID;TZID=\(tzParam):\(formatLocalDateTime(recurrenceID, timeZoneID: event.timeZoneID))")
            }
        }

        if let rrule = event.rrule, !rrule.isEmpty {
            let cleaned = rrule.replacingOccurrences(of: "RRULE:", with: "", options: [.anchored, .caseInsensitive])
            lines.append("RRULE:\(cleaned)")
        }

        if !event.exdates.isEmpty {
            if event.isAllDay {
                let values = event.exdates.map { formatDateOnly($0, timeZoneID: event.timeZoneID) }.joined(separator: ",")
                lines.append("EXDATE;VALUE=DATE:\(values)")
            } else if isUTC {
                let values = event.exdates.map(formatUTCDateTime).joined(separator: ",")
                lines.append("EXDATE:\(values)")
            } else {
                let tzParam = quoteParameterIfNeeded(event.timeZoneID)
                let values = event.exdates.map { formatLocalDateTime($0, timeZoneID: event.timeZoneID) }.joined(separator: ",")
                lines.append("EXDATE;TZID=\(tzParam):\(values)")
            }
        }

        lines.append("SUMMARY:\(escapeText(event.title))")

        if let notes = event.notes, !notes.isEmpty {
            lines.append("DESCRIPTION:\(escapeText(notes))")
        }
        if let location = event.location, !location.isEmpty {
            lines.append("LOCATION:\(escapeText(location))")
        }
        if let meetingURL = event.meetingURL {
            lines.append("URL:\(meetingURL.absoluteString)")
        }

        lines.append("STATUS:\(event.status.rawValue.uppercased())")
        lines.append("TRANSP:\(event.transparency.rawValue.uppercased())")

        switch event.visibility {
        case .public:
            lines.append("CLASS:PUBLIC")
        case .private:
            lines.append("CLASS:PRIVATE")
        case .default:
            break
        }

        if let orgEmail = event.organizerEmail, !orgEmail.isEmpty {
            var orgLine = "ORGANIZER"
            if let orgName = event.organizerName, !orgName.isEmpty {
                orgLine += ";CN=\(quoteParameterIfNeeded(orgName))"
            }
            orgLine += ":mailto:\(orgEmail)"
            lines.append(orgLine)
        }

        for attendee in attendees {
            var parts = ["ATTENDEE"]
            if let name = attendee.displayName, !name.isEmpty {
                parts.append("CN=\(quoteParameterIfNeeded(name))")
            }
            parts.append("ROLE=\(attendee.isOptional ? "OPT-PARTICIPANT" : "REQ-PARTICIPANT")")
            parts.append("PARTSTAT=\(formatResponseStatus(attendee.responseStatus))")
            lines.append("\(parts.joined(separator: ";")):mailto:\(attendee.email)")
        }

        let reminders = decodeReminders(from: event.remindersJSON)
        for reminder in reminders {
            lines.append("BEGIN:VALARM")
            lines.append("ACTION:\(reminder.method.lowercased() == "email" ? "EMAIL" : "DISPLAY")")
            lines.append("TRIGGER:\(formatReminderTrigger(minutes: reminder.minutes))")
            lines.append("DESCRIPTION:\(escapeText(reminder.method.lowercased() == "email" ? event.title : "Reminder"))")
            lines.append("END:VALARM")
        }

        lines.append("END:VEVENT")
        return lines
    }

    // MARK: - VTIMEZONE Helpers

    private static func uniqueNonUTCTimeZones(for events: [Event]) -> [String] {
        var seen: Set<String> = []
        var ordered: [String] = []
        for event in events where !event.isAllDay && !isUTCIdentifier(event.timeZoneID) {
            if TimeZone(identifier: event.timeZoneID) != nil && seen.insert(event.timeZoneID).inserted {
                ordered.append(event.timeZoneID)
            }
        }
        return ordered
    }

    private static func vTimeZoneLines(for tzID: String, events: [Event]) -> [String] {
        guard let tz = TimeZone(identifier: tzID) else { return [] }
        let refDate = events.first(where: { !$0.isAllDay && $0.timeZoneID == tzID })?.startDate ?? Date()
        let offset = tz.secondsFromGMT(for: refDate)
        let offsetStr = ICSTimeZoneMapper.formatUTCOffset(offset)
        let abbr = tz.abbreviation(for: refDate) ?? tzID
        let componentName = tz.isDaylightSavingTime(for: refDate) ? "DAYLIGHT" : "STANDARD"

        return [
            "BEGIN:VTIMEZONE",
            "TZID:\(tzID)",
            "BEGIN:\(componentName)",
            "DTSTART:19700101T000000",
            "TZOFFSETFROM:\(offsetStr)",
            "TZOFFSETTO:\(offsetStr)",
            "TZNAME:\(abbr)",
            "END:\(componentName)",
            "END:VTIMEZONE",
        ]
    }

    // MARK: - RFC 5545 Folding & Escaping

    /// Folds a single content line at 75 UTF-8 octets (74 octets on continuation lines
    /// after the leading ASCII space), never splitting multi-byte UTF-8 sequences or grapheme clusters.
    public static func foldLine(_ line: String) -> String {
        let maxFirstOctets = 75
        let maxContinuationOctets = 74

        if line.utf8.count <= maxFirstOctets {
            return line
        }

        var folded: [String] = []
        var current = ""
        var currentBytes = 0
        var limit = maxFirstOctets

        for ch in line {
            let charBytes = String(ch).utf8.count
            if currentBytes > 0 && currentBytes + charBytes > limit {
                folded.append(current)
                current = " "
                currentBytes = 0
                limit = maxContinuationOctets
            }
            if charBytes > limit {
                // Defensive fallback for extraordinarily long grapheme clusters
                for scalar in ch.unicodeScalars {
                    let sBytes = String(scalar).utf8.count
                    if currentBytes > 0 && currentBytes + sBytes > limit {
                        folded.append(current)
                        current = " "
                        currentBytes = 0
                        limit = maxContinuationOctets
                    }
                    current.unicodeScalars.append(scalar)
                    currentBytes += sBytes
                }
            } else {
                current.append(ch)
                currentBytes += charBytes
            }
        }

        if !current.isEmpty {
            folded.append(current)
        }
        return folded.joined(separator: crlf)
    }

    /// Escapes RFC 5545 TEXT values (`\`, `;`, `,`, and newlines).
    public static func escapeText(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.utf8.count)
        let scalars = Array(raw.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let scalar = scalars[i]
            switch scalar {
            case "\\":
                result.append("\\\\")
            case ";":
                result.append("\\;")
            case ",":
                result.append("\\,")
            case "\r":
                if i + 1 < scalars.count && scalars[i + 1] == "\n" {
                    i += 1
                }
                result.append("\\n")
            case "\n":
                result.append("\\n")
            default:
                result.unicodeScalars.append(scalar)
            }
            i += 1
        }
        return result
    }

    // MARK: - Formatting Helpers

    private static func quoteParameterIfNeeded(_ raw: String) -> String {
        let sanitized = raw.replacingOccurrences(of: "\"", with: "")
        let needsQuotes = sanitized.contains(":") || sanitized.contains(";") || sanitized.contains(",") || sanitized.contains(" ")
        return needsQuotes ? "\"\(sanitized)\"" : sanitized
    }

    private static func isUTCIdentifier(_ tzID: String) -> Bool {
        let upper = tzID.uppercased()
        return upper == "UTC" || upper == "GMT" || upper == "ETC/UTC" || upper == "ETC/GMT" || upper == "Z"
    }

    private static func formatUTCDateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }

    private static func formatLocalDateTime(_ date: Date, timeZoneID: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: timeZoneID) ?? .gmt
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        return formatter.string(from: date)
    }

    private static func formatDateOnly(_ date: Date, timeZoneID: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: timeZoneID) ?? .current
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: date)
    }

    private static func formatResponseStatus(_ status: AttendeeResponseStatus) -> String {
        switch status {
        case .needsAction: return "NEEDS-ACTION"
        case .accepted: return "ACCEPTED"
        case .declined: return "DECLINED"
        case .tentative: return "TENTATIVE"
        }
    }

    private static func formatReminderTrigger(minutes: Int) -> String {
        let clamped = max(0, minutes)
        if clamped == 0 {
            return "PT0S"
        }
        if clamped % 1440 == 0 {
            return "-P\(clamped / 1440)D"
        }
        if clamped % 60 == 0 {
            return "-PT\(clamped / 60)H"
        }
        return "-PT\(clamped)M"
    }

    private static func decodeReminders(from json: String?) -> [ICSReminder] {
        guard let json, let data = json.data(using: .utf8) else { return [] }
        if let array = try? JSONDecoder().decode([ICSReminder].self, from: data) {
            return array
        }
        // Compatibility fallback with GoogleEventReminders JSON shape ({useDefault, overrides: [{method, minutes}]})
        struct GoogleLikeReminders: Decodable {
            struct Override: Decodable {
                let method: String?
                let minutes: Int?
            }
            let overrides: [Override]?
        }
        if let wrapped = try? JSONDecoder().decode(GoogleLikeReminders.self, from: data),
           let overrides = wrapped.overrides {
            return overrides.compactMap { item in
                guard let minutes = item.minutes else { return nil }
                return ICSReminder(method: item.method ?? "popup", minutes: minutes)
            }
        }
        return []
    }
}
