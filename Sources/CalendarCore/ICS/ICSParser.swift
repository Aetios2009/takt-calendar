import Foundation

/// Pure-Swift RFC 5545 `.ics` parser with zero external dependencies.
public enum ICSParser {
    /// Parses UTF-8 `.ics` `Data` into structured `ICSParseResult`.
    public static func parse(
        data: Data,
        calendarID: UUID = UUID(),
        defaultTimeZoneID: String = TimeZone.current.identifier
    ) -> ICSParseResult {
        let text: String
        if let utf8 = String(data: data, encoding: .utf8) {
            text = utf8
        } else if let unfoldedUTF8 = String(data: unfoldUTF8Bytes(data), encoding: .utf8) {
            text = unfoldedUTF8
        } else if let latin1 = String(data: data, encoding: .isoLatin1) {
            text = latin1
        } else {
            return ICSParseResult(warnings: [ICSWarning(message: "Unable to decode .ics data as UTF-8 or ISO Latin-1")])
        }
        return parse(text, calendarID: calendarID, defaultTimeZoneID: defaultTimeZoneID)
    }

    /// Removes RFC 5545 folding sequences (`CRLF/LF/CR` followed by SP or HTAB) at the byte level
    /// so files folded mid-UTF-8-codepoint still decode cleanly as UTF-8.
    private static func unfoldUTF8Bytes(_ data: Data) -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(data.count)
        let source = Array(data)
        var i = 0
        while i < source.count {
            let b = source[i]
            if b == 0x0D { // CR
                if i + 2 < source.count && source[i + 1] == 0x0A && (source[i + 2] == 0x20 || source[i + 2] == 0x09) {
                    i += 3
                    continue
                }
                if i + 1 < source.count && (source[i + 1] == 0x20 || source[i + 1] == 0x09) {
                    i += 2
                    continue
                }
            } else if b == 0x0A { // LF
                if i + 1 < source.count && (source[i + 1] == 0x20 || source[i + 1] == 0x09) {
                    i += 2
                    continue
                }
            }
            bytes.append(b)
            i += 1
        }
        return Data(bytes)
    }

    /// Parses an RFC 5545 `.ics` string into structured `ICSParseResult`.
    public static func parse(
        _ content: String,
        calendarID: UUID = UUID(),
        defaultTimeZoneID: String = TimeZone.current.identifier
    ) -> ICSParseResult {
        let unfoldedLines = unfoldLines(content)
        var method: ICSMethod?
        var calendarName: String?
        var warnings: [ICSWarning] = []
        var vTimeZones: [String: ICSTimeZoneMapper.VTimeZoneFallback] = [:]

        // Component stack parsing
        var inVCalendar = false
        var componentStack: [String] = []
        var currentTZID: String?
        var currentTZStandardOffset: Int?
        var currentTZDaylightOffset: Int?
        var rawEvents: [RawVEvent] = []
        var currentEvent: RawVEvent?
        var currentAlarm: RawVAlarm?

        for unfolded in unfoldedLines {
            guard !unfolded.text.isEmpty else { continue }
            guard let prop = parsePropertyLine(unfolded.text) else {
                warnings.append(ICSWarning(line: unfolded.lineNumber, message: "Skipping malformed property line: \(unfolded.text)"))
                continue
            }

            let name = prop.name.uppercased()
            let valueUpper = prop.value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

            if name == "BEGIN" {
                componentStack.append(valueUpper)
                switch valueUpper {
                case "VCALENDAR":
                    inVCalendar = true
                case "VTIMEZONE":
                    currentTZID = nil
                    currentTZStandardOffset = nil
                    currentTZDaylightOffset = nil
                case "VEVENT":
                    currentEvent = RawVEvent(startLine: unfolded.lineNumber)
                case "VALARM":
                    if currentEvent != nil {
                        currentAlarm = RawVAlarm()
                    }
                default:
                    break
                }
                continue
            }

            if name == "END" {
                let ended = componentStack.last
                if ended == valueUpper {
                    componentStack.removeLast()
                }
                switch valueUpper {
                case "VCALENDAR":
                    inVCalendar = false
                case "VTIMEZONE":
                    if let tzid = currentTZID {
                        let fallback = ICSTimeZoneMapper.VTimeZoneFallback(
                            standardOffsetSeconds: currentTZStandardOffset,
                            daylightOffsetSeconds: currentTZDaylightOffset
                        )
                        vTimeZones[tzid] = fallback
                        vTimeZones[tzid.lowercased()] = fallback
                    }
                    currentTZID = nil
                case "VALARM":
                    if let alarm = currentAlarm {
                        currentEvent?.alarms.append(alarm)
                    }
                    currentAlarm = nil
                case "VEVENT":
                    if let event = currentEvent {
                        rawEvents.append(event)
                    }
                    currentEvent = nil
                    currentAlarm = nil
                default:
                    break
                }
                continue
            }

            // Route property based on innermost component
            let currentComponent = componentStack.last
            if currentComponent == "VALARM" {
                switch name {
                case "ACTION":
                    currentAlarm?.action = valueUpper
                case "TRIGGER":
                    currentAlarm?.trigger = prop
                default:
                    break
                }
            } else if currentComponent == "VEVENT" {
                currentEvent?.properties.append((prop, unfolded.lineNumber))
            } else if currentComponent == "STANDARD" && componentStack.contains("VTIMEZONE") {
                if name == "TZOFFSETTO", let offset = ICSTimeZoneMapper.parseUTCOffset(prop.value) {
                    currentTZStandardOffset = offset
                }
            } else if currentComponent == "DAYLIGHT" && componentStack.contains("VTIMEZONE") {
                if name == "TZOFFSETTO", let offset = ICSTimeZoneMapper.parseUTCOffset(prop.value) {
                    currentTZDaylightOffset = offset
                }
            } else if currentComponent == "VTIMEZONE" {
                if name == "TZID" {
                    currentTZID = unescapeText(prop.value).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } else if inVCalendar && currentComponent == "VCALENDAR" {
                switch name {
                case "METHOD":
                    method = ICSMethod(rawValue: prop.value)
                case "X-WR-CALNAME":
                    let decoded = unescapeText(prop.value).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !decoded.isEmpty {
                        calendarName = decoded
                    }
                default:
                    break
                }
            }
        }

        if currentEvent != nil {
            warnings.append(ICSWarning(
                line: currentEvent?.startLine,
                message: "Unterminated VEVENT block ignored"
            ))
        }

        // First pass: convert each RawVEvent into ICSParsedEvent
        var parsedEvents: [ICSParsedEvent] = []
        var masterIDByUID: [String: UUID] = [:]

        for raw in rawEvents {
            let result = buildParsedEvent(
                from: raw,
                calendarID: calendarID,
                vTimeZones: vTimeZones,
                defaultTimeZoneID: defaultTimeZoneID
            )
            warnings.append(contentsOf: result.warnings)
            guard let parsed = result.event else { continue }
            parsedEvents.append(parsed)
            if parsed.event.recurrenceID == nil,
               let uid = parsed.event.iCalUID,
               !uid.isEmpty {
                masterIDByUID[uid] = parsed.event.id
            }
        }

        // Second pass: link RECURRENCE-ID overrides to their master event IDs
        for idx in parsedEvents.indices {
            if parsedEvents[idx].event.recurrenceID != nil,
               parsedEvents[idx].event.recurringMasterID == nil,
               let uid = parsedEvents[idx].event.iCalUID,
               let masterID = masterIDByUID[uid] {
                parsedEvents[idx].event.recurringMasterID = masterID
            }
        }

        return ICSParseResult(
            method: method,
            calendarName: calendarName,
            parsedEvents: parsedEvents,
            warnings: warnings
        )
    }

    // MARK: - Line Unfolding & Property Parsing (RFC 5545 §3.1)

    struct UnfoldedLine {
        let lineNumber: Int
        let text: String
    }

    static func unfoldLines(_ content: String) -> [UnfoldedLine] {
        // Normalize CRLF and bare CR to LF at the scalar level (in Swift, "\r\n" is one Character!)
        var normalized = ""
        normalized.reserveCapacity(content.utf8.count)
        let scalars = Array(content.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let scalar = scalars[i]
            if scalar == "\r" {
                normalized.unicodeScalars.append("\n")
                if i + 1 < scalars.count && scalars[i + 1] == "\n" {
                    i += 1
                }
            } else {
                normalized.unicodeScalars.append(scalar)
            }
            i += 1
        }

        let physicalLines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        var result: [UnfoldedLine] = []
        result.reserveCapacity(physicalLines.count)

        for (index, rawSub) in physicalLines.enumerated() {
            let line = String(rawSub)
            if let first = line.first, first == " " || first == "\t", !result.isEmpty {
                result[result.count - 1] = UnfoldedLine(
                    lineNumber: result[result.count - 1].lineNumber,
                    text: result[result.count - 1].text + String(line.dropFirst())
                )
            } else {
                result.append(UnfoldedLine(lineNumber: index + 1, text: line))
            }
        }
        return result
    }

    struct ParsedProperty {
        let name: String
        let parameters: [String: [String]]
        let value: String

        func firstParameter(_ key: String) -> String? {
            parameters[key.uppercased()]?.first
        }
    }

    static func parsePropertyLine(_ line: String) -> ParsedProperty? {
        // Find first ':' or ';' outside double quotes
        var inQuotes = false
        var nameEndIndex: String.Index?
        var colonIndex: String.Index?
        var idx = line.startIndex

        while idx < line.endIndex {
            let ch = line[idx]
            if ch == "\"" {
                inQuotes.toggle()
            } else if !inQuotes {
                if ch == ";" && nameEndIndex == nil {
                    nameEndIndex = idx
                } else if ch == ":" {
                    colonIndex = idx
                    if nameEndIndex == nil {
                        nameEndIndex = idx
                    }
                    break
                }
            }
            idx = line.index(after: idx)
        }

        guard let colon = colonIndex, let nameEnd = nameEndIndex else {
            return nil
        }

        let name = String(line[..<nameEnd]).trimmingCharacters(in: .whitespaces).uppercased()
        guard !name.isEmpty else { return nil }

        let valueStart = line.index(after: colon)
        let value = String(line[valueStart...])

        var parameters: [String: [String]] = [:]
        if nameEnd < colon {
            let paramSectionStart = line.index(after: nameEnd)
            let paramSection = String(line[paramSectionStart..<colon])
            parameters = parseParameters(paramSection)
        }

        return ParsedProperty(name: name, parameters: parameters, value: value)
    }

    private static func parseParameters(_ section: String) -> [String: [String]] {
        var params: [String: [String]] = [:]
        var segments: [String] = []
        var current = ""
        var inQuotes = false

        for ch in section {
            if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
            } else if ch == ";" && !inQuotes {
                segments.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            segments.append(current)
        }

        for segment in segments {
            guard let eq = segment.firstIndex(of: "=") else { continue }
            let key = String(segment[..<eq]).trimmingCharacters(in: .whitespaces).uppercased()
            let rawValues = String(segment[segment.index(after: eq)...])
            guard !key.isEmpty else { continue }

            var values: [String] = []
            var valBuf = ""
            var valInQuotes = false
            for ch in rawValues {
                if ch == "\"" {
                    valInQuotes.toggle()
                } else if ch == "," && !valInQuotes {
                    values.append(valBuf)
                    valBuf = ""
                } else {
                    valBuf.append(ch)
                }
            }
            values.append(valBuf)
            params[key, default: []].append(contentsOf: values)
        }
        return params
    }

    /// Single-pass RFC 5545 text unescaping (`\\`, `\n`, `\N`, `\,`, `\;`).
    static func unescapeText(_ raw: String) -> String {
        var output = ""
        output.reserveCapacity(raw.utf8.count)
        var idx = raw.startIndex
        while idx < raw.endIndex {
            let ch = raw[idx]
            if ch == "\\" {
                let next = raw.index(after: idx)
                if next < raw.endIndex {
                    let escaped = raw[next]
                    switch escaped {
                    case "n", "N":
                        output.append("\n")
                    case ",":
                        output.append(",")
                    case ";":
                        output.append(";")
                    case "\\":
                        output.append("\\")
                    default:
                        output.append(escaped)
                    }
                    idx = raw.index(after: next)
                    continue
                }
            }
            output.append(ch)
            idx = raw.index(after: idx)
        }
        return output
    }

    /// Splits a property value on unescaped commas (e.g. for `CATEGORIES`).
    static func splitUnescapedCommas(_ raw: String) -> [String] {
        var result: [String] = []
        var buffer = ""
        var idx = raw.startIndex
        while idx < raw.endIndex {
            let ch = raw[idx]
            if ch == "\\" {
                let next = raw.index(after: idx)
                if next < raw.endIndex {
                    buffer.append(ch)
                    buffer.append(raw[next])
                    idx = raw.index(after: next)
                    continue
                }
            } else if ch == "," {
                result.append(buffer)
                buffer = ""
                idx = raw.index(after: idx)
                continue
            }
            buffer.append(ch)
            idx = raw.index(after: idx)
        }
        result.append(buffer)
        return result
    }

    // MARK: - VEVENT Conversion

    private struct RawVAlarm {
        var action: String?
        var trigger: ParsedProperty?
    }

    private struct RawVEvent {
        let startLine: Int
        var properties: [(ParsedProperty, Int)] = []
        var alarms: [RawVAlarm] = []
    }

    private static func buildParsedEvent(
        from raw: RawVEvent,
        calendarID: UUID,
        vTimeZones: [String: ICSTimeZoneMapper.VTimeZoneFallback],
        defaultTimeZoneID: String
    ) -> (event: ICSParsedEvent?, warnings: [ICSWarning]) {
        var warnings: [ICSWarning] = []
        var uid: String?
        var summary: String?
        var descriptionText: String?
        var location: String?
        var rawURL: URL?
        var dtStartProp: (ParsedProperty, Int)?
        var dtEndProp: (ParsedProperty, Int)?
        var durationStr: String?
        var rrule: String?
        var exdateProps: [(ParsedProperty, Int)] = []
        var recurrenceIDProp: (ParsedProperty, Int)?
        var status: EventStatus = .confirmed
        var transparency: EventTransparency = .opaque
        var visibility: EventVisibility = .default
        var organizerEmail: String?
        var organizerName: String?
        var attendeeProps: [ParsedProperty] = []
        var sequence: Int?
        var lastModified: Date?
        var updatedAt: Date?
        var categories: [String] = []

        for (prop, line) in raw.properties {
            let name = prop.name
            switch name {
            case "UID":
                uid = prop.value.trimmingCharacters(in: .whitespacesAndNewlines)
            case "SUMMARY":
                summary = unescapeText(prop.value)
            case "DESCRIPTION":
                descriptionText = unescapeText(prop.value)
            case "LOCATION":
                location = unescapeText(prop.value)
            case "URL":
                let trimmed = prop.value.trimmingCharacters(in: .whitespacesAndNewlines)
                if let parsed = URL(string: trimmed) {
                    rawURL = parsed
                } else if !trimmed.isEmpty {
                    warnings.append(ICSWarning(line: line, uid: uid, message: "Invalid URL value ignored: \(trimmed)"))
                }
            case "DTSTART":
                dtStartProp = (prop, line)
            case "DTEND":
                dtEndProp = (prop, line)
            case "DURATION":
                durationStr = prop.value.trimmingCharacters(in: .whitespacesAndNewlines)
            case "RRULE":
                rrule = prop.value.trimmingCharacters(in: .whitespacesAndNewlines)
            case "EXDATE":
                exdateProps.append((prop, line))
            case "RECURRENCE-ID":
                recurrenceIDProp = (prop, line)
            case "STATUS":
                switch prop.value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
                case "CONFIRMED": status = .confirmed
                case "TENTATIVE": status = .tentative
                case "CANCELLED": status = .cancelled
                default: break
                }
            case "TRANSP":
                switch prop.value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
                case "OPAQUE": transparency = .opaque
                case "TRANSPARENT": transparency = .transparent
                default: break
                }
            case "CLASS":
                switch prop.value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
                case "PUBLIC": visibility = .public
                case "PRIVATE", "CONFIDENTIAL": visibility = .private
                default: visibility = .default
                }
            case "ORGANIZER":
                organizerEmail = stripMailto(prop.value)
                organizerName = prop.firstParameter("CN").map(unescapeText)
            case "ATTENDEE":
                attendeeProps.append(prop)
            case "SEQUENCE":
                sequence = Int(prop.value.trimmingCharacters(in: .whitespacesAndNewlines))
            case "CATEGORIES":
                let parsedCategories = splitUnescapedCommas(prop.value)
                    .map { unescapeText($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                categories.append(contentsOf: parsedCategories)
            case "LAST-MODIFIED":
                lastModified = parseDateTimeProperty(
                    prop,
                    vTimeZones: vTimeZones,
                    defaultTimeZoneID: "UTC"
                )?.date
            case "DTSTAMP":
                updatedAt = parseDateTimeProperty(
                    prop,
                    vTimeZones: vTimeZones,
                    defaultTimeZoneID: "UTC"
                )?.date
            default:
                break
            }
        }

        guard let (startProp, startLine) = dtStartProp else {
            warnings.append(ICSWarning(
                line: raw.startLine,
                uid: uid,
                message: "Skipping VEVENT missing required DTSTART"
            ))
            return (nil, warnings)
        }

        guard let parsedStart = parseDateTimeProperty(
            startProp,
            vTimeZones: vTimeZones,
            defaultTimeZoneID: defaultTimeZoneID
        ) else {
            warnings.append(ICSWarning(
                line: startLine,
                uid: uid,
                message: "Skipping VEVENT with invalid DTSTART: \(startProp.value)"
            ))
            return (nil, warnings)
        }

        if parsedStart.usedTZFallback, let tzid = startProp.firstParameter("TZID") {
            warnings.append(ICSWarning(
                line: startLine,
                uid: uid,
                message: "Unknown TZID '\(tzid)' resolved via fallback '\(parsedStart.timeZoneID)'"
            ))
        }

        let startDate = parsedStart.date
        let isAllDay = parsedStart.isAllDay
        let timeZoneID = parsedStart.timeZoneID

        // Compute endDate from DTEND, DURATION, or RFC 5545 default
        let endDate: Date
        if let (endProp, endLine) = dtEndProp {
            if let parsedEnd = parseDateTimeProperty(
                endProp,
                vTimeZones: vTimeZones,
                defaultTimeZoneID: timeZoneID
            ) {
                if isAllDay && parsedEnd.date <= startDate {
                    warnings.append(ICSWarning(
                        line: endLine,
                        uid: uid,
                        message: "All-day DTEND <= DTSTART repaired to 1 day"
                    ))
                    endDate = TimezoneMath.addingDays(1, to: startDate, in: timeZoneID)
                } else if parsedEnd.date < startDate {
                    warnings.append(ICSWarning(
                        line: endLine,
                        uid: uid,
                        message: "DTEND before DTSTART repaired to match DTSTART"
                    ))
                    endDate = startDate
                } else {
                    endDate = parsedEnd.date
                }
            } else {
                warnings.append(ICSWarning(
                    line: endLine,
                    uid: uid,
                    message: "Invalid DTEND ignored: \(endProp.value)"
                ))
                endDate = isAllDay ? TimezoneMath.addingDays(1, to: startDate, in: timeZoneID) : startDate
            }
        } else if let durationStr, let duration = parseDuration(durationStr) {
            if duration.isDateOnly && duration.seconds == 0 {
                endDate = TimezoneMath.addingDays(duration.days, to: startDate, in: timeZoneID)
            } else {
                let withDays = duration.days != 0
                    ? TimezoneMath.addingDays(duration.days, to: startDate, in: timeZoneID)
                    : startDate
                let candidateEnd = withDays.addingTimeInterval(TimeInterval(duration.seconds))
                endDate = candidateEnd.timeIntervalSince1970.isFinite && candidateEnd >= startDate ? candidateEnd : startDate
            }
        } else {
            endDate = isAllDay ? TimezoneMath.addingDays(1, to: startDate, in: timeZoneID) : startDate
        }

        // Parse EXDATE (multiple properties and comma-separated values)
        var exdates: [Date] = []
        for (exProp, exLine) in exdateProps {
            let values = exProp.value.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            for val in values where !val.isEmpty {
                let single = ParsedProperty(name: "EXDATE", parameters: exProp.parameters, value: val)
                if let parsed = parseDateTimeProperty(single, vTimeZones: vTimeZones, defaultTimeZoneID: timeZoneID) {
                    exdates.append(parsed.date)
                } else {
                    warnings.append(ICSWarning(line: exLine, uid: uid, message: "Invalid EXDATE value ignored: \(val)"))
                }
            }
        }

        // Parse RECURRENCE-ID
        var recurrenceID: Date?
        if let (recProp, recLine) = recurrenceIDProp {
            if let parsed = parseDateTimeProperty(recProp, vTimeZones: vTimeZones, defaultTimeZoneID: timeZoneID) {
                recurrenceID = parsed.date
            } else {
                warnings.append(ICSWarning(line: recLine, uid: uid, message: "Invalid RECURRENCE-ID ignored: \(recProp.value)"))
            }
        }

        // Parse VALARMs into reminders
        var reminders: [ICSReminder] = []
        for alarm in raw.alarms {
            guard let triggerProp = alarm.trigger else { continue }
            let valueType = triggerProp.firstParameter("VALUE")?.uppercased()
            if valueType == "DATE-TIME" {
                warnings.append(ICSWarning(uid: uid, message: "Skipping absolute DATE-TIME VALARM trigger"))
                continue
            }
            guard let parsedTrigger = parseDuration(triggerProp.value) else {
                warnings.append(ICSWarning(uid: uid, message: "Skipping invalid VALARM trigger: \(triggerProp.value)"))
                continue
            }
            if triggerProp.firstParameter("RELATED")?.uppercased() == "END" {
                warnings.append(ICSWarning(uid: uid, message: "Skipping RELATED=END VALARM trigger: \(triggerProp.value)"))
                continue
            }
            let (daySeconds, mulOverflow) = parsedTrigger.days.multipliedReportingOverflow(by: 86_400)
            let (totalSeconds, addOverflow) = daySeconds.addingReportingOverflow(parsedTrigger.seconds)
            if mulOverflow || addOverflow {
                warnings.append(ICSWarning(uid: uid, message: "Skipping overflowing VALARM trigger: \(triggerProp.value)"))
                continue
            }
            if totalSeconds > 0 {
                warnings.append(ICSWarning(uid: uid, message: "Skipping positive VALARM trigger after start: \(triggerProp.value)"))
                continue
            }
            // Standard reminder triggers are negative (before start) or zero
            let rawMinutes = (-Double(totalSeconds) / 60.0).rounded()
            let minutesBefore: Int
            if rawMinutes.isFinite {
                minutesBefore = max(0, Int(min(Double(Int.max / 2), max(0, rawMinutes))))
            } else {
                minutesBefore = 0
            }
            let method = (alarm.action == "EMAIL") ? "email" : "popup"
            reminders.append(ICSReminder(method: method, minutes: minutesBefore))
        }

        let remindersJSON = EventRemindersCodec.encode(reminders)

        let eventID = UUID()
        let attendees: [EventAttendee] = attendeeProps.compactMap { prop in
            guard let email = stripMailto(prop.value), !email.isEmpty else { return nil }
            let displayName = prop.firstParameter("CN").map(unescapeText)
            let partstat = parseResponseStatus(prop.firstParameter("PARTSTAT"))
            let role = prop.firstParameter("ROLE")?.uppercased()
            let isOptional = (role == "OPT-PARTICIPANT")
            let isAttendeeOrganizer = organizerEmail.map { $0.caseInsensitiveCompare(email) == .orderedSame } ?? false
            return EventAttendee(
                eventID: eventID,
                email: email,
                displayName: displayName,
                responseStatus: partstat,
                isOptional: isOptional,
                isOrganizer: isAttendeeOrganizer
            )
        }

        // Use explicit URL if present, otherwise extract meeting URL from location/notes
        let meetingURL = rawURL ?? MeetingLinkExtractor.extractURL(location: location, notes: descriptionText)

        let title: String
        if let summary, !summary.isEmpty {
            title = summary
        } else {
            title = "(No title)"
        }

        let event = Event(
            id: eventID,
            calendarID: calendarID,
            iCalUID: (uid?.isEmpty == false) ? uid : nil,
            title: title,
            notes: descriptionText,
            location: location,
            meetingURL: meetingURL,
            startDate: startDate,
            endDate: endDate,
            timeZoneID: timeZoneID,
            isAllDay: isAllDay,
            rrule: rrule,
            exdates: exdates,
            status: status,
            updatedAt: lastModified ?? updatedAt ?? Date(),
            recurrenceID: recurrenceID,
            organizerEmail: organizerEmail,
            organizerName: organizerName,
            isOrganizer: organizerEmail == nil,
            transparency: transparency,
            visibility: visibility,
            remindersJSON: remindersJSON
        )

        return (
            ICSParsedEvent(
                event: event,
                attendees: attendees,
                reminders: reminders,
                sequence: sequence,
                lastModified: lastModified,
                rawURL: rawURL,
                categories: categories
            ),
            warnings
        )
    }

    // MARK: - Date / Time / Duration Helpers

    struct ParsedDateTime {
        let date: Date
        let isAllDay: Bool
        let timeZoneID: String
        let usedTZFallback: Bool
    }

    static func parseDateTimeProperty(
        _ prop: ParsedProperty,
        vTimeZones: [String: ICSTimeZoneMapper.VTimeZoneFallback],
        defaultTimeZoneID: String
    ) -> ParsedDateTime? {
        let rawValue = prop.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawValue.isEmpty else { return nil }

        let valueType = prop.firstParameter("VALUE")?.uppercased()
        let isDateOnly = (valueType == "DATE") || (rawValue.count == 8 && rawValue.allSatisfy(\.isNumber))

        if isDateOnly {
            let tzidParam = prop.firstParameter("TZID")
            let tzRes = tzidParam.map {
                ICSTimeZoneMapper.resolve(tzid: $0, vTimeZones: vTimeZones, fallbackTimeZoneID: defaultTimeZoneID)
            }
            let tzID = tzRes?.identifier ?? defaultTimeZoneID
            guard let date = parseDateOnly(rawValue, in: tzID) else { return nil }
            return ParsedDateTime(date: date, isAllDay: true, timeZoneID: tzID, usedTZFallback: tzRes?.usedFallback ?? false)
        }

        if rawValue.hasSuffix("Z") || rawValue.hasSuffix("z") {
            guard let date = parseDateTimeComponents(String(rawValue.dropLast()), timeZone: .gmt) else {
                return nil
            }
            return ParsedDateTime(date: date, isAllDay: false, timeZoneID: "UTC", usedTZFallback: false)
        }

        if let tzid = prop.firstParameter("TZID") {
            let resolved = ICSTimeZoneMapper.resolve(
                tzid: tzid,
                vTimeZones: vTimeZones,
                fallbackTimeZoneID: defaultTimeZoneID
            )
            guard let date = parseDateTimeComponents(rawValue, timeZone: resolved.timeZone) else {
                return nil
            }
            return ParsedDateTime(
                date: date,
                isAllDay: false,
                timeZoneID: resolved.identifier,
                usedTZFallback: resolved.usedFallback
            )
        }

        // Floating local time
        let fallbackTZ = TimeZone(identifier: defaultTimeZoneID) ?? .current
        guard let date = parseDateTimeComponents(rawValue, timeZone: fallbackTZ) else {
            return nil
        }
        return ParsedDateTime(date: date, isAllDay: false, timeZoneID: fallbackTZ.identifier, usedTZFallback: false)
    }

    private static func parseDateOnly(_ raw: String, in timeZoneID: String) -> Date? {
        guard raw.count == 8, raw.allSatisfy(\.isNumber) else { return nil }
        let yStart = raw.startIndex
        let mStart = raw.index(yStart, offsetBy: 4)
        let dStart = raw.index(mStart, offsetBy: 2)
        guard let year = Int(raw[yStart..<mStart]),
              let month = Int(raw[mStart..<dStart]),
              let day = Int(raw[dStart...]),
              (1...12).contains(month),
              (1...31).contains(day),
              let date = TimezoneMath.makeDate(year: year, month: month, day: day, in: timeZoneID) else { return nil }
        let check = TimezoneMath.calendar(for: timeZoneID).dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return date
    }

    private static func parseDateTimeComponents(_ raw: String, timeZone: TimeZone) -> Date? {
        // Expect YYYYMMDDTHHMMSS
        guard raw.count == 15 else { return nil }
        let tIdx = raw.index(raw.startIndex, offsetBy: 8)
        guard raw[tIdx] == "T" || raw[tIdx] == "t" else { return nil }
        let datePart = String(raw[..<tIdx])
        let timePart = String(raw[raw.index(after: tIdx)...])
        guard datePart.allSatisfy(\.isNumber), timePart.allSatisfy(\.isNumber) else { return nil }

        let yEnd = datePart.index(datePart.startIndex, offsetBy: 4)
        let mEnd = datePart.index(yEnd, offsetBy: 2)
        let hEnd = timePart.index(timePart.startIndex, offsetBy: 2)
        let minEnd = timePart.index(hEnd, offsetBy: 2)

        guard let year = Int(datePart[..<yEnd]),
              let month = Int(datePart[yEnd..<mEnd]),
              let day = Int(datePart[mEnd...]),
              let hour = Int(timePart[..<hEnd]),
              let minute = Int(timePart[hEnd..<minEnd]),
              let second = Int(timePart[minEnd...]),
              (1...12).contains(month),
              (1...31).contains(day),
              (0...23).contains(hour),
              (0...59).contains(minute),
              (0...60).contains(second) else { return nil }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = min(second, 59)
        guard let date = cal.date(from: comps) else { return nil }
        let check = cal.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return date
    }

    struct ParsedDuration {
        let days: Int
        let seconds: Int
        let isDateOnly: Bool
    }

    /// Parses RFC 5545 duration `[+-]P([nW]|[nD])(T[nH][nM][nS])`.
    static func parseDuration(_ raw: String) -> ParsedDuration? {
        var str = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !str.isEmpty else { return nil }

        var sign = 1
        if str.first == "-" {
            sign = -1
            str.removeFirst()
        } else if str.first == "+" {
            str.removeFirst()
        }

        guard str.first == "P" else { return nil }
        str.removeFirst()
        guard !str.isEmpty else { return nil }

        var days = 0
        var seconds = 0
        var inTime = false
        var numberBuffer = ""
        var sawComponent = false

        for ch in str {
            if ch == "T" {
                guard !inTime, numberBuffer.isEmpty else { return nil }
                inTime = true
                continue
            }
            if ch.isNumber {
                numberBuffer.append(ch)
                continue
            }
            guard let value = Int(numberBuffer) else { return nil }
            numberBuffer = ""
            sawComponent = true

            if !inTime {
                switch ch {
                case "W":
                    let (wDays, mulOv) = value.multipliedReportingOverflow(by: 7)
                    let (newDays, addOv) = days.addingReportingOverflow(wDays)
                    guard !mulOv, !addOv else { return nil }
                    days = newDays
                case "D":
                    let (newDays, addOv) = days.addingReportingOverflow(value)
                    guard !addOv else { return nil }
                    days = newDays
                default: return nil
                }
            } else {
                switch ch {
                case "H":
                    let (hSec, mulOv) = value.multipliedReportingOverflow(by: 3600)
                    let (newSec, addOv) = seconds.addingReportingOverflow(hSec)
                    guard !mulOv, !addOv else { return nil }
                    seconds = newSec
                case "M":
                    let (mSec, mulOv) = value.multipliedReportingOverflow(by: 60)
                    let (newSec, addOv) = seconds.addingReportingOverflow(mSec)
                    guard !mulOv, !addOv else { return nil }
                    seconds = newSec
                case "S":
                    let (newSec, addOv) = seconds.addingReportingOverflow(value)
                    guard !addOv else { return nil }
                    seconds = newSec
                default: return nil
                }
            }
        }

        guard sawComponent, numberBuffer.isEmpty else { return nil }
        return ParsedDuration(days: sign * days, seconds: sign * seconds, isDateOnly: !inTime)
    }

    private static func stripMailto(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("mailto:") {
            return String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private static func parseResponseStatus(_ raw: String?) -> AttendeeResponseStatus {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() else {
            return .needsAction
        }
        switch normalized {
        case "ACCEPTED": return .accepted
        case "DECLINED": return .declined
        case "TENTATIVE": return .tentative
        default: return .needsAction
        }
    }
}
