import Foundation
import SwiftUI

/// Parsed wall-clock time-of-day returned by `TaktTimeParser`.
public struct TaktParsedTime: Hashable, Sendable {
    public let hour: Int
    public let minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = max(0, min(23, hour))
        self.minute = max(0, min(59, minute))
    }

    public var minutesFromMidnight: Int {
        hour * 60 + minute
    }
}

/// Deterministic, zero-AI keyboard time parser (`EVENT_WORKFLOWS_AND_ICS.md` §3.1).
/// Supports formats like `930`, `1430`, `14:15`, `2pm`, `230p`, `2.30p`, `9a`, `noon`,
/// `midnight`, and relative deltas (`+30m`, `+1h`, `+90`) when editing End Time.
public enum TaktTimeParser {
    public static func parse(
        _ rawInput: String,
        referenceStartMinutes: Int? = nil,
        biasPMForBareHour: Bool = true
    ) -> TaktParsedTime? {
        let input = rawInput
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
            .lowercased()
        guard !input.isEmpty else { return nil }

        // Keywords
        if input == "noon" {
            return TaktParsedTime(hour: 12, minute: 0)
        }
        if input == "midnight" {
            return TaktParsedTime(hour: 0, minute: 0)
        }

        // Relative delta for end-time input (`+30m`, `+1h`, `+1.5h`, `+90`)
        if input.hasPrefix("+"), let startMinutes = referenceStartMinutes {
            let body = String(input.dropFirst())
            var deltaMinutes: Int?
            if body.hasSuffix("h") {
                let hourStr = String(body.dropLast())
                if !hourStr.isEmpty,
                   hourStr.first?.isNumber == true,
                   hourStr.allSatisfy({ $0.isNumber || $0 == "." }),
                   let hours = Double(hourStr),
                   hours.isFinite,
                   hours > 0,
                   hours <= 24 * 365 {
                    deltaMinutes = Int((hours * 60.0).rounded())
                }
            } else if body.hasSuffix("m") {
                let minStr = String(body.dropLast())
                if !minStr.isEmpty,
                   minStr.allSatisfy(\.isNumber),
                   let mins = Int(minStr),
                   mins > 0 {
                    deltaMinutes = mins
                }
            } else if !body.isEmpty,
                      body.allSatisfy(\.isNumber),
                      let mins = Int(body),
                      mins > 0 {
                deltaMinutes = mins
            }
            if let deltaMinutes {
                let wrappedStart = ((startMinutes % 1440) + 1440) % 1440
                let wrappedDelta = deltaMinutes % 1440
                let total = (wrappedStart + wrappedDelta) % 1440
                return TaktParsedTime(hour: total / 60, minute: total % 60)
            }
            return nil
        }

        // Meridiem suffix
        var meridiem: String?
        var digitsPart = input
        if digitsPart.hasSuffix("am") {
            meridiem = "am"
            digitsPart = String(digitsPart.dropLast(2))
        } else if digitsPart.hasSuffix("pm") {
            meridiem = "pm"
            digitsPart = String(digitsPart.dropLast(2))
        } else if digitsPart.hasSuffix("a") {
            meridiem = "am"
            digitsPart = String(digitsPart.dropLast(1))
        } else if digitsPart.hasSuffix("p") {
            meridiem = "pm"
            digitsPart = String(digitsPart.dropLast(1))
        }

        guard !digitsPart.isEmpty else { return nil }

        let hasColon = digitsPart.contains(":")
        let hasDot = digitsPart.contains(".")
        guard !(hasColon && hasDot) else { return nil }

        let rawHour: Int
        let rawMinute: Int

        if hasColon {
            let parts = digitsPart.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  !parts[0].isEmpty,
                  parts[1].count == 2,
                  parts[0].allSatisfy(\.isNumber),
                  parts[1].allSatisfy(\.isNumber),
                  let h = Int(parts[0]),
                  let m = Int(parts[1]),
                  (0...59).contains(m) else {
                return nil
            }
            rawHour = h
            rawMinute = m
        } else if hasDot {
            let parts = digitsPart.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  !parts[0].isEmpty,
                  !parts[1].isEmpty,
                  parts[0].allSatisfy(\.isNumber),
                  parts[1].allSatisfy(\.isNumber),
                  let h = Int(parts[0]) else {
                return nil
            }
            if parts[1].count == 2 {
                // Clock format (`2.30p`, `9.05`, `14.30`)
                guard let m = Int(parts[1]), (0...59).contains(m) else { return nil }
                rawHour = h
                rawMinute = m
            } else if parts[1].count == 1 {
                // Decimal hours (`9.5` -> `09:30`, `1.5p` -> `13:30`)
                guard let tenths = Int(parts[1]) else { return nil }
                rawHour = h
                rawMinute = tenths * 6
            } else {
                return nil
            }
        } else {
            guard digitsPart.allSatisfy(\.isNumber) else { return nil }
            switch digitsPart.count {
            case 1, 2:
                guard let h = Int(digitsPart) else { return nil }
                rawHour = h
                rawMinute = 0
            case 3:
                let hStr = String(digitsPart.prefix(1))
                let mStr = String(digitsPart.suffix(2))
                guard let h = Int(hStr), let m = Int(mStr), (0...59).contains(m) else { return nil }
                rawHour = h
                rawMinute = m
            case 4:
                let hStr = String(digitsPart.prefix(2))
                let mStr = String(digitsPart.suffix(2))
                guard let h = Int(hStr), let m = Int(mStr), (0...59).contains(m) else { return nil }
                rawHour = h
                rawMinute = m
            default:
                return nil
            }
        }

        var hour = rawHour
        if let meridiem {
            guard (1...12).contains(hour) else { return nil }
            if meridiem == "am" {
                hour = (hour == 12) ? 0 : hour
            } else {
                hour = (hour == 12) ? 12 : hour + 12
            }
            return TaktParsedTime(hour: hour, minute: rawMinute)
        }

        // No explicit am/pm
        guard (0...23).contains(hour) else { return nil }

        // End-time disambiguation: strictly after start time when ambiguous (`1...12`)
        if let startMinutes = referenceStartMinutes, (1...12).contains(hour) {
            let amHour = hour == 12 ? 0 : hour
            let pmHour = hour == 12 ? 12 : hour + 12
            let amTotal = amHour * 60 + rawMinute
            let pmTotal = pmHour * 60 + rawMinute
            if amTotal > startMinutes {
                hour = amHour
            } else if pmTotal > startMinutes {
                hour = pmHour
            } else {
                hour = pmHour
            }
            return TaktParsedTime(hour: hour, minute: rawMinute)
        }

        // Bare start-time heuristic (`1...6` bias PM only when enabled and no leading zero)
        if biasPMForBareHour,
           !hasColon,
           !hasDot,
           digitsPart.count == 1,
           (1...6).contains(hour) {
            hour += 12
        }

        return TaktParsedTime(hour: hour, minute: rawMinute)
    }

    public static func format(minutesFromMidnight: Int, uses24Hour: Bool) -> String {
        let clamped = ((minutesFromMidnight % 1440) + 1440) % 1440
        let hour = clamped / 60
        let minute = clamped % 60
        if uses24Hour {
            return String(format: "%02d:%02d", hour, minute)
        }
        let suffix = hour < 12 ? "AM" : "PM"
        let displayHour = hour % 12 == 0 ? 12 : hour % 12
        return String(format: "%d:%02d %@", displayHour, minute, suffix)
    }

    public static func formatDuration(minutes: Int) -> String {
        let safe = max(0, minutes)
        let hours = safe / 60
        let mins = safe % 60
        if hours == 0 {
            return "\(mins)m"
        }
        if mins == 0 {
            return "\(hours)h"
        }
        return "\(hours)h \(mins)m"
    }

    public static func quarterHourSlots() -> [Int] {
        stride(from: 0, to: 1440, by: 15).map { $0 }
    }
}

/// Notion-style fast typeable + selectable 15-minute time combobox (`VISUAL_SPEC.md` §9.2).
public struct TimeComboBox: View {
    @Environment(\.taktTheme) private var theme

    @Binding public var minutesFromMidnight: Int
    public let uses24Hour: Bool
    public let isEndTime: Bool
    public let referenceStartMinutes: Int?
    public let baseStartDate: Date?
    public let isDisabled: Bool
    public let timeZone: TimeZone?

    @State private var textValue = ""
    @State private var isShowingDropdown = false
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    public init(
        minutesFromMidnight: Binding<Int>,
        uses24Hour: Bool,
        isEndTime: Bool = false,
        referenceStartMinutes: Int? = nil,
        isDisabled: Bool = false,
        baseStartDate: Date? = nil,
        timeZone: TimeZone? = nil
    ) {
        self._minutesFromMidnight = minutesFromMidnight
        self.uses24Hour = uses24Hour
        self.isEndTime = isEndTime
        self.referenceStartMinutes = referenceStartMinutes
        self.baseStartDate = baseStartDate
        self.isDisabled = isDisabled
        self.timeZone = timeZone
    }

    public var body: some View {
        HStack(spacing: 2) {
            TextField("", text: $textValue)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(isDisabled ? theme.textMuted.color : theme.textPrimary.color)
                .frame(width: uses24Hour ? 42 : 60)
                .focused($isFocused)
                .disabled(isDisabled)
                .onSubmit {
                    commitText()
                }
                .onChange(of: isFocused) { _, focused in
                    if !focused {
                        commitText()
                    }
                }

            if !isDisabled {
                Button {
                    isShowingDropdown.toggle()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(theme.textMuted.color)
                        .frame(width: 12, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Choose time")
                .help("Choose time")
                .popover(isPresented: $isShowingDropdown, arrowEdge: .bottom) {
                    slotPickerList
                }
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 24)
        .background(theme.bgElevated.color)
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(
                    isFocused ? theme.accent.color : (isHovered ? theme.borderStrong.color : theme.borderSubtle.color),
                    lineWidth: 1
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .onHover { isHovered = $0 }
        .onAppear {
            syncDisplayText()
        }
        .onChange(of: minutesFromMidnight) { _, _ in
            if !isFocused {
                syncDisplayText()
            }
        }
        .onChange(of: uses24Hour) { _, _ in
            syncDisplayText()
        }
    }

    private var slotPickerList: some View {
        let allSlots = TaktTimeParser.quarterHourSlots()
        let slots: [Int] = if isEndTime, let ref = referenceStartMinutes {
            allSlots.filter { $0 > ref }
        } else {
            allSlots
        }
        return ScrollViewReader { proxy in
            Group {
                if slots.isEmpty {
                    Text("No later times today")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textMuted.color)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(10)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(slots, id: \.self) { slot in
                                let isSelected = abs(slot - minutesFromMidnight) < 15
                                Button {
                                    minutesFromMidnight = slot
                                    syncDisplayText()
                                    isShowingDropdown = false
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(TaktTimeParser.format(minutesFromMidnight: slot, uses24Hour: uses24Hour))
                                            .font(.system(size: 12, weight: isSelected ? .semibold : .regular).monospacedDigit())
                                            .foregroundStyle(isSelected ? theme.accent.color : theme.textPrimary.color)
                                        if isEndTime, let ref = referenceStartMinutes {
                                            Text(TaktTimeParser.formatDuration(minutes: slot - ref))
                                                .font(.system(size: 10.5).monospacedDigit())
                                                .foregroundStyle(theme.textMuted.color)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .frame(height: 24)
                                    .background(isSelected ? theme.bgSelection.color : .clear)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .id(slot)
                            }
                        }
                        .padding(6)
                    }
                    .onAppear {
                        let target = (minutesFromMidnight / 15) * 15
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
            }
            .frame(width: isEndTime ? 156 : 108, height: slots.isEmpty ? 64 : 220)
            .background(theme.bgSidebar.color)
            .taktTheme(theme)
            .preferredColorScheme(theme.colorScheme)
        }
    }

    private func syncDisplayText() {
        textValue = TaktTimeParser.format(minutesFromMidnight: minutesFromMidnight, uses24Hour: uses24Hour)
    }

    private func commitText() {
        if let durationMinutes = EventEditorLogic.parseDurationMinutes(textValue) {
            if let baseStartDate {
                let resolvedDate = baseStartDate.addingTimeInterval(TimeInterval(durationMinutes * 60))
                var calendar = Calendar.current
                calendar.timeZone = timeZone ?? .current
                let comps = calendar.dateComponents([.hour, .minute], from: resolvedDate)
                minutesFromMidnight = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
                syncDisplayText()
                return
            }
            if isEndTime, let referenceStartMinutes {
                let total = ((referenceStartMinutes + durationMinutes) % 1440 + 1440) % 1440
                minutesFromMidnight = total
                syncDisplayText()
                return
            }
        }
        if let parsed = TaktTimeParser.parse(
            textValue,
            referenceStartMinutes: isEndTime ? referenceStartMinutes : nil,
            biasPMForBareHour: !isEndTime
        ) {
            minutesFromMidnight = parsed.minutesFromMidnight
        }
        syncDisplayText()
    }
}
