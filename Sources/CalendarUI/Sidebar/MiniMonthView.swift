import CalendarCore
import Foundation
import SwiftUI

/// Single day cell produced by `MiniMonthGridBuilder`.
public struct MiniMonthDay: Identifiable, Hashable, Sendable {
    public let id: String
    public let date: Date
    public let dayNumber: Int
    public let isInDisplayedMonth: Bool
    public let isToday: Bool
    public let isSelected: Bool
    public let hasEvents: Bool
    public let isInVisibleRange: Bool

    public init(
        date: Date,
        dayNumber: Int,
        isInDisplayedMonth: Bool,
        isToday: Bool,
        isSelected: Bool,
        hasEvents: Bool,
        isInVisibleRange: Bool = false,
        id: String? = nil
    ) {
        self.date = date
        self.dayNumber = dayNumber
        self.isInDisplayedMonth = isInDisplayedMonth
        self.isToday = isToday
        self.isSelected = isSelected
        self.hasEvents = hasEvents
        self.isInVisibleRange = isInVisibleRange
        self.id = id ?? "\(Int64(date.timeIntervalSince1970))"
    }
}

/// Pure, testable calendar grid math for the sidebar Mini-Month navigator.
public enum MiniMonthGridBuilder {
    /// Generates a 6-row × 7-column (`42`-cell) month grid honoring `weekStartsOn`.
    public static func buildGrid(
        for displayedMonth: Date,
        selectedDate: Date,
        today: Date = Date(),
        weekStartsOn: WeekdayStart = .monday,
        eventDates: Set<DateComponents> = [],
        visibleDateRange: DateInterval? = nil,
        calendar baseCalendar: Calendar = .current
    ) -> [MiniMonthDay] {
        var calendar = baseCalendar
        calendar.firstWeekday = weekStartsOn.firstWeekday
        calendar.minimumDaysInFirstWeek = 1

        let monthComponents = calendar.dateComponents([.year, .month], from: displayedMonth)
        guard let firstOfMonth = calendar.date(from: monthComponents) else {
            return []
        }

        let firstWeekday = calendar.component(.weekday, from: firstOfMonth)
        let leadingDays = (firstWeekday - weekStartsOn.firstWeekday + 7) % 7
        guard let gridStart = calendar.date(byAdding: .day, value: -leadingDays, to: firstOfMonth) else {
            return []
        }

        let displayedYear = monthComponents.year
        let displayedMonthNumber = monthComponents.month
        let selectedKey = dayComponents(for: selectedDate, calendar: calendar)
        let todayKey = dayComponents(for: today, calendar: calendar)

        var cells: [MiniMonthDay] = []
        cells.reserveCapacity(42)

        for offset in 0..<42 {
            guard let cellDate = calendar.date(byAdding: .day, value: offset, to: gridStart) else { continue }
            let comps = dayComponents(for: cellDate, calendar: calendar)
            let isInMonth = (comps.year == displayedYear && comps.month == displayedMonthNumber)
            let dayNum = comps.day ?? 1
            let isInVisibleRange: Bool
            if let visibleDateRange {
                let cellEnd = calendar.date(byAdding: .day, value: 1, to: cellDate) ?? cellDate.addingTimeInterval(86_400)
                isInVisibleRange = cellDate < visibleDateRange.end && cellEnd > visibleDateRange.start
            } else {
                isInVisibleRange = false
            }
            cells.append(
                MiniMonthDay(
                    date: cellDate,
                    dayNumber: dayNum,
                    isInDisplayedMonth: isInMonth,
                    isToday: comps == todayKey,
                    isSelected: comps == selectedKey,
                    hasEvents: eventDates.contains(comps),
                    isInVisibleRange: isInVisibleRange,
                    id: "\(comps.year ?? 0)-\(comps.month ?? 0)-\(comps.day ?? 0)-\(offset)"
                )
            )
        }
        return cells
    }

    public static func dayComponents(for date: Date, calendar: Calendar = .current) -> DateComponents {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return DateComponents(year: comps.year, month: comps.month, day: comps.day)
    }

    /// Computes day keys that have at least one non-cancelled occurrence, advancing by
    /// calendar day so 23-hour DST spring-forward days never drop multi-day event dots.
    public static func eventDates(
        for occurrences: [EventOccurrence],
        calendar: Calendar = .current
    ) -> Set<DateComponents> {
        var dates = Set<DateComponents>()
        for occurrence in occurrences {
            guard occurrence.masterEvent.status != .cancelled else { continue }
            let startDay = calendar.startOfDay(for: occurrence.occurrenceStart)
            dates.insert(dayComponents(for: startDay, calendar: calendar))
            if let nextDay = calendar.date(byAdding: .day, value: 1, to: startDay),
               occurrence.occurrenceEnd > nextDay {
                let lastIncluded = occurrence.occurrenceEnd.addingTimeInterval(-1)
                var cursor = nextDay
                var guardCount = 0
                while cursor <= lastIncluded && guardCount < 62 {
                    dates.insert(dayComponents(for: cursor, calendar: calendar))
                    guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                    cursor = next
                    guardCount += 1
                }
            }
        }
        return dates
    }

    public static func weekdaySymbols(weekStartsOn: WeekdayStart) -> [String] {
        switch weekStartsOn {
        case .monday:
            return ["M", "T", "W", "T", "F", "S", "S"]
        case .sunday:
            return ["S", "M", "T", "W", "T", "F", "S"]
        }
    }

    public static func monthTitle(for displayedMonth: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        if let locale = calendar.locale, !locale.identifier.isEmpty {
            formatter.locale = locale
        }
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "MMMM"
        return formatter.string(from: displayedMonth)
    }

    public static func yearString(for displayedMonth: Date, calendar: Calendar = .current) -> String {
        String(calendar.component(.year, from: displayedMonth))
    }

    public static func startOfMonth(for date: Date, calendar: Calendar = .current) -> Date {
        let comps = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: comps) ?? date
    }

    public static func shiftMonth(_ date: Date, by delta: Int, calendar: Calendar = .current) -> Date {
        let normalized = startOfMonth(for: date, calendar: calendar)
        return calendar.date(byAdding: .month, value: delta, to: normalized) ?? normalized
    }

    public static func isSameMonth(_ lhs: Date, _ rhs: Date, calendar: Calendar = .current) -> Bool {
        let a = calendar.dateComponents([.year, .month], from: lhs)
        let b = calendar.dateComponents([.year, .month], from: rhs)
        return a.year == b.year && a.month == b.month
    }

    public static func isoWeekNumber(for date: Date, calendar baseCalendar: Calendar = .current) -> Int {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = baseCalendar.timeZone
        return iso.component(.weekOfYear, from: date)
    }
}

/// Compact sidebar mini-month navigator (`VISUAL_SPEC.md` §5.1).
public struct MiniMonthView: View {
    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public let selectedDate: Date
    public let weekStartsOn: WeekdayStart
    public let eventDates: Set<DateComponents>
    public let visibleDateRange: DateInterval?
    public let showWeekNumbers: Bool
    public let today: Date
    public let onSelectDate: (Date) -> Void

    @State private var displayedMonth: Date
    @State private var isHeaderHovered = false
    @State private var slideDirection: CGFloat = 1
    @FocusState private var isGridFocused: Bool

    public init(
        selectedDate: Date,
        weekStartsOn: WeekdayStart,
        eventDates: Set<DateComponents> = [],
        visibleDateRange: DateInterval? = nil,
        showWeekNumbers: Bool = true,
        today: Date = Date(),
        onSelectDate: @escaping (Date) -> Void
    ) {
        self.selectedDate = selectedDate
        self.weekStartsOn = weekStartsOn
        self.eventDates = eventDates
        self.visibleDateRange = visibleDateRange
        self.showWeekNumbers = showWeekNumbers
        self.today = today
        self.onSelectDate = onSelectDate
        self._displayedMonth = State(initialValue: MiniMonthGridBuilder.startOfMonth(for: selectedDate))
    }

    private var gridCells: [MiniMonthDay] {
        MiniMonthGridBuilder.buildGrid(
            for: displayedMonth,
            selectedDate: selectedDate,
            today: today,
            weekStartsOn: weekStartsOn,
            eventDates: eventDates,
            visibleDateRange: visibleDateRange
        )
    }

    private var rows: [[MiniMonthDay]] {
        let cells = gridCells
        return stride(from: 0, to: cells.count, by: 7).map { start in
            Array(cells[start..<min(start + 7, cells.count)])
        }
    }

    private let weekNumberColumnWidth: CGFloat = 18

    private var isViewingCurrentMonth: Bool {
        MiniMonthGridBuilder.isSameMonth(displayedMonth, today)
    }

    private var monthTransition: AnyTransition {
        if reduceMotion {
            return .identity
        }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: 10 * slideDirection)),
            removal: .opacity.combined(with: .offset(x: -10 * slideDirection))
        )
    }

    private func shiftDisplayedMonth(by delta: Int) {
        slideDirection = delta >= 0 ? 1 : -1
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            displayedMonth = MiniMonthGridBuilder.shiftMonth(displayedMonth, by: delta)
        }
    }

    private func navigateSelection(byDays delta: Int) {
        guard let nextDate = Calendar.current.date(byAdding: .day, value: delta, to: selectedDate) else { return }
        if !MiniMonthGridBuilder.isSameMonth(displayedMonth, nextDate) {
            slideDirection = nextDate > displayedMonth ? 1 : -1
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                displayedMonth = MiniMonthGridBuilder.startOfMonth(for: nextDate)
            }
        }
        onSelectDate(nextDate)
    }

    public var body: some View {
        VStack(spacing: 4) {
            // Header row (24 pt): Month + Year, contextual Today icon button & chevron buttons
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    Text(MiniMonthGridBuilder.monthTitle(for: displayedMonth))
                        .font(TaktTypography.sidebarMiniMonthTitleFont)
                        .tracking(-0.13)
                        .foregroundStyle(theme.textPrimary.color)
                        .lineLimit(1)
                    Text(MiniMonthGridBuilder.yearString(for: displayedMonth))
                        .font(.system(size: 13, weight: .regular).monospacedDigit())
                        .foregroundStyle(theme.textMuted.color)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)

                Spacer(minLength: 4)

                if !isViewingCurrentMonth {
                    MiniMonthTodayPill {
                        slideDirection = today >= displayedMonth ? 1 : -1
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                            displayedMonth = MiniMonthGridBuilder.startOfMonth(for: today)
                        }
                        onSelectDate(today)
                    }
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.92)))
                }

                HStack(spacing: 2) {
                    MiniMonthChevronButton(systemImage: "chevron.left", helpText: "Previous Month") {
                        shiftDisplayedMonth(by: -1)
                    }
                    MiniMonthChevronButton(systemImage: "chevron.right", helpText: "Next Month") {
                        shiftDisplayedMonth(by: 1)
                    }
                }
                .opacity(isHeaderHovered || !isViewingCurrentMonth ? 1.0 : 0.45)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHeaderHovered)
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .onHover { isHeaderHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isViewingCurrentMonth)

            // Weekday strip (20 pt)
            HStack(spacing: 0) {
                if showWeekNumbers {
                    Color.clear
                        .frame(width: weekNumberColumnWidth, height: 20)
                }
                ForEach(Array(MiniMonthGridBuilder.weekdaySymbols(weekStartsOn: weekStartsOn).enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(TaktTypography.sidebarWeekdayFont)
                        .tracking(0.21)
                        .foregroundStyle(theme.textMuted.color)
                        .frame(maxWidth: .infinity)
                        .frame(height: 20)
                }
            }

            // 6-row × 7-column day grid (22 pt rows) with optional clickable ISO week numbers
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 0) {
                        if showWeekNumbers {
                            if let repDate = (row.count > 3 ? row[3] : row.first)?.date {
                                let weekStartDate = row.first?.date ?? repDate
                                let weekNumber = MiniMonthGridBuilder.isoWeekNumber(for: repDate)
                                MiniMonthWeekNumberButton(weekNumber: weekNumber, width: weekNumberColumnWidth) {
                                    if !MiniMonthGridBuilder.isSameMonth(displayedMonth, weekStartDate) {
                                        slideDirection = weekStartDate >= displayedMonth ? 1 : -1
                                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                            displayedMonth = MiniMonthGridBuilder.startOfMonth(for: weekStartDate)
                                        }
                                    }
                                    onSelectDate(weekStartDate)
                                }
                            } else {
                                Color.clear
                                    .frame(width: weekNumberColumnWidth, height: 22)
                            }
                        }

                        ForEach(Array(row.enumerated()), id: \.element.id) { colIndex, cell in
                            let prevInRange = colIndex > 0 && row[colIndex - 1].isInVisibleRange
                            let nextInRange = colIndex < row.count - 1 && row[colIndex + 1].isInVisibleRange
                            MiniMonthDayCell(
                                day: cell,
                                connectsLeading: prevInRange,
                                connectsTrailing: nextInRange,
                                showFocusRing: isGridFocused && cell.isSelected
                            ) {
                                if !cell.isInDisplayedMonth {
                                    slideDirection = cell.date >= displayedMonth ? 1 : -1
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                        displayedMonth = MiniMonthGridBuilder.startOfMonth(for: cell.date)
                                    }
                                }
                                onSelectDate(cell.date)
                            }
                        }
                    }
                }
            }
            .id(displayedMonth)
            .transition(monthTransition)
            .clipped()
            .focusable()
            .focusEffectDisabled()
            .focused($isGridFocused)
            .onKeyPress(.leftArrow) {
                navigateSelection(byDays: -1)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                navigateSelection(byDays: 1)
                return .handled
            }
            .onKeyPress(.upArrow) {
                navigateSelection(byDays: -7)
                return .handled
            }
            .onKeyPress(.downArrow) {
                navigateSelection(byDays: 7)
                return .handled
            }
        }
        .onChange(of: selectedDate) { _, newDate in
            if !MiniMonthGridBuilder.isSameMonth(displayedMonth, newDate) {
                slideDirection = newDate >= displayedMonth ? 1 : -1
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    displayedMonth = MiniMonthGridBuilder.startOfMonth(for: newDate)
                }
            }
        }
    }
}

private struct MiniMonthTodayPill: View {
    @Environment(\.taktTheme) private var theme
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.uturn.left")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(theme.nowLine.color)
                .frame(width: 18, height: 18)
                .background(theme.nowLine.withOpacity(isHovered ? 0.22 : 0.12).color)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("Jump to Today")
        .onHover { isHovered = $0 }
    }
}

private struct MiniMonthWeekNumberButton: View {
    @Environment(\.taktTheme) private var theme
    let weekNumber: Int
    let width: CGFloat
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text("\(weekNumber)")
                .font(.system(size: 9.5, weight: isHovered ? .medium : .regular).monospacedDigit())
                .foregroundStyle(isHovered ? theme.textPrimary.color : theme.textMuted.color.opacity(0.7))
                .frame(width: width - 2, height: 18)
                .background(isHovered ? theme.bgHover.color : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(width: width, height: 22, alignment: .leading)
        .help("Jump to Week \(weekNumber)")
        .onHover { isHovered = $0 }
    }
}

private struct MiniMonthChevronButton: View {
    @Environment(\.taktTheme) private var theme
    let systemImage: String
    let helpText: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isHovered ? theme.textPrimary.color : theme.textSecondary.color)
                .frame(width: 16, height: 16)
                .background(isHovered ? theme.bgHover.color : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { isHovered = $0 }
    }
}

private struct MiniMonthDayCell: View {
    @Environment(\.taktTheme) private var theme
    let day: MiniMonthDay
    let connectsLeading: Bool
    let connectsTrailing: Bool
    let showFocusRing: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                if day.isInVisibleRange {
                    let leadingRadius: CGFloat = connectsLeading ? 0 : 7
                    let trailingRadius: CGFloat = connectsTrailing ? 0 : 7
                    UnevenRoundedRectangle(
                        topLeadingRadius: leadingRadius,
                        bottomLeadingRadius: leadingRadius,
                        bottomTrailingRadius: trailingRadius,
                        topTrailingRadius: trailingRadius,
                        style: .continuous
                    )
                    .fill(theme.textPrimary.withOpacity(0.065).color)
                    .frame(maxWidth: .infinity)
                    .frame(height: 19)
                    .padding(.leading, connectsLeading ? 0 : 1)
                    .padding(.trailing, connectsTrailing ? 0 : 1)
                }

                if day.isToday {
                    Circle()
                        .fill(theme.nowLine.color)
                        .frame(width: 20, height: 20)
                } else if day.isSelected {
                    Circle()
                        .strokeBorder(theme.textMuted.withOpacity(0.45).color, lineWidth: 1)
                        .frame(width: 20, height: 20)
                } else if isHovered {
                    Circle()
                        .fill(theme.bgHover.color)
                        .overlay(
                            Circle()
                                .strokeBorder(theme.borderSubtle.color.opacity(0.6), lineWidth: 0.5)
                        )
                        .frame(width: 20, height: 20)
                }

                if showFocusRing {
                    Circle()
                        .strokeBorder(theme.accent.withOpacity(0.75).color, lineWidth: 1.5)
                        .frame(width: 21, height: 21)
                }

                VStack(spacing: 1) {
                    Text("\(day.dayNumber)")
                        .font(day.isToday ? TaktTypography.sidebarMiniMonthTodayFont : TaktTypography.sidebarMiniMonthDayFont)
                        .foregroundStyle(textColor)
                        .opacity(day.isInDisplayedMonth || day.isToday ? 1.0 : 0.38)

                    if day.hasEvents {
                        Circle()
                            .fill(day.isToday ? Color.white.opacity(0.85) : theme.textMuted.withOpacity(0.65).color)
                            .frame(width: 2.5, height: 2.5)
                    } else {
                        Spacer()
                            .frame(width: 2.5, height: 2.5)
                    }
                }
                .offset(y: day.hasEvents ? 1 : 0)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private var textColor: Color {
        if day.isToday {
            return .white
        }
        if day.isSelected {
            return theme.textPrimary.color
        }
        return day.isInDisplayedMonth ? theme.textSecondary.color : theme.textMuted.color
    }
}
