import CalendarCore
import SwiftUI

/// Stage 2-ready SwiftUI wrapper around the upgraded AppKit `TimeGridContainerView`.
/// Binds directly to `CalendarAppState` and routes all mutations, header clicks,
/// trackpad panning updates, and context-menu actions through `CalendarUIActionDelegate`.
public struct TaktTimeGridView: NSViewRepresentable {
    public let state: CalendarAppState
    public let actionDelegate: (any CalendarUIActionDelegate)?
    public let primaryTimeZone: TimeZone
    public let secondaryTimeZone: TimeZone?
    public let attendeesByEventID: [UUID: [EventAttendee]]

    @State private var weatherByDayKey: [String: DailyWeatherSummary] = [:]

    public init(
        state: CalendarAppState,
        actionDelegate: (any CalendarUIActionDelegate)? = nil,
        primaryTimeZone: TimeZone = .current,
        secondaryTimeZone: TimeZone? = nil,
        attendeesByEventID: [UUID: [EventAttendee]] = [:]
    ) {
        self.state = state
        self.actionDelegate = actionDelegate
        self.primaryTimeZone = primaryTimeZone
        self.secondaryTimeZone = secondaryTimeZone
        self.attendeesByEventID = attendeesByEventID
    }

    public final class Coordinator {
        var lastWeatherFetchKey: String?
        nonisolated(unsafe) var weatherFetchTask: Task<Void, Never>?

        deinit {
            weatherFetchTask?.cancel()
        }
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> TimeGridContainerView {
        let view = TimeGridContainerView()
        applyState(to: view, coordinator: context.coordinator)
        return view
    }

    public func updateNSView(_ nsView: TimeGridContainerView, context: Context) {
        applyState(to: nsView, coordinator: context.coordinator)
    }

    @MainActor
    private func applyState(to view: TimeGridContainerView, coordinator: Coordinator) {
        syncWeatherIfNeeded(coordinator: coordinator)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = primaryTimeZone
        calendar.firstWeekday = state.preferences.weekStartsOn.firstWeekday

        let range = state.visibleDateRange
        let startDay = calendar.startOfDay(for: range.start)
        let columnCount = max(1, min(31, state.viewMode.columnCount ?? 7))
        let days: [Date] = (0..<columnCount).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: startDay)
        }

        let gridItems: [TaktGridEventItem] = state.visibleOccurrences.map { occurrence in
            TaktGridEventItem.from(
                occurrence: occurrence,
                state: state,
                attendeesByEventID: attendeesByEventID
            )
        }

        let resolvedSelectedOccurrenceID: String? = state.selectedEventID.flatMap { selectedID in
            if let occurrenceID = state.selectedOccurrenceID,
               state.visibleOccurrences.contains(where: { $0.id == occurrenceID && $0.masterEvent.id == selectedID }) {
                return occurrenceID
            }
            return state.visibleOccurrences.first(where: { $0.masterEvent.id == selectedID })?.id
        }

        let draftGridItem: TaktGridEventItem? = {
            guard let draft = state.activeDraft, draft.existingEventID == nil else { return nil }
            let cal = state.calendar(forID: draft.calendarID)
            let draftColor = cal.map { state.color(for: $0) } ?? state.resolvedTheme.accent
            let draftEnd = draft.endDate > draft.startDate
                ? draft.endDate
                : draft.startDate.addingTimeInterval(900)
            return TaktGridEventItem(
                id: "draft-\(draft.id.uuidString)",
                masterEventID: draft.id,
                calendarID: draft.calendarID,
                calendarTitle: cal?.title ?? "",
                title: draft.title.isEmpty ? "New Event" : draft.title,
                location: draft.location.isEmpty ? nil : draft.location,
                notes: draft.notes.isEmpty ? nil : draft.notes,
                startDate: draft.startDate,
                endDate: draftEnd,
                isAllDay: draft.isAllDay,
                color: draftColor
            )
        }()

        let menuHandlers = TaktEventContextMenuHandlers.delegating(to: actionDelegate)

        let callbacks = TimeGridCallbacks(
            onSelectTaktEvent: { item in
                if let item {
                    state.selectedOccurrenceID = item.id
                    state.presentEvent(id: item.masterEventID)
                } else {
                    state.activeDraft = nil
                    state.selectedOccurrenceID = nil
                    state.selectedEventID = nil
                    state.dismissEditor()
                }
            },
            onCreateEvent: { startDate, endDate in
                guard let targetCalID = state.preferredNewEventCalendar()?.id else {
                    return
                }
                state.activeDraft = EventDraft(
                    calendarID: targetCalID,
                    title: "",
                    startDate: startDate,
                    endDate: endDate,
                    timeZoneID: primaryTimeZone.identifier,
                    reminderMinutes: state.preferences.defaultReminderMinutes
                )
                state.selectedOccurrenceID = nil
                state.presentEvent(id: nil)
            },
            onMoveTaktEvent: { item, newStart, newEnd in
                let scope: RecurrenceEditScopeOption = item.isRecurring ? .this : .all
                actionDelegate?.moveEvent(
                    eventID: item.masterEventID,
                    startDate: newStart,
                    endDate: newEnd,
                    recurrenceScope: scope
                )
            },
            onResizeTaktEvent: { item, newStart, newEnd in
                let scope: RecurrenceEditScopeOption = item.isRecurring ? .this : .all
                actionDelegate?.resizeEvent(
                    eventID: item.masterEventID,
                    startDate: newStart,
                    endDate: newEnd,
                    recurrenceScope: scope
                )
            },
            onDuplicateTaktEvent: { item, newStart, newEnd in
                actionDelegate?.duplicateEvent(
                    eventID: item.masterEventID,
                    startDate: newStart,
                    endDate: newEnd
                )
            },
            onPanAnchorChanged: { shiftedStartDate in
                state.slideVisibleWindow(toStart: shiftedStartDate, calendar: calendar)
            },
            onSelectDate: { day in
                state.selectedDate = day
            },
            onDrillDownDay: { day in
                state.selectedDate = day
                state.selectViewMode(.day, calendar: calendar)
            },
            onChangeDayCount: { delta in
                let current = state.viewMode.columnCount ?? 7
                let next = max(1, min(31, current + delta))
                guard next != current else { return }
                let targetMode: CalendarViewMode = next == 1 ? .day : (next == 7 ? .week : .customDays(next))
                state.selectViewMode(targetMode, calendar: calendar)
            },
            onChangeSecondaryTimeZone: { newTimeZone in
                var updated = state.preferences
                updated.secondaryTimeZoneID = newTimeZone?.identifier
                state.preferences = updated
                actionDelegate?.updatePreferences(updated)
            }
        )

        let resolvedSecondaryTimeZone: TimeZone? = state.preferences.secondaryTimeZoneID
            .flatMap { TimeZone(identifier: $0) }
            ?? secondaryTimeZone

        view.applyTakt(
            days: days,
            events: gridItems,
            selectedDate: state.selectedDate,
            selectedEventID: resolvedSelectedOccurrenceID,
            draftEvent: draftGridItem,
            theme: state.resolvedTheme,
            preferences: state.preferences,
            primaryTimeZone: primaryTimeZone,
            secondaryTimeZone: resolvedSecondaryTimeZone,
            availableCalendars: state.calendars,
            weatherByDayKey: state.preferences.showWeatherInHeaders ? weatherByDayKey : [:],
            weatherUseCelsius: state.preferences.weatherUseCelsius,
            menuHandlers: menuHandlers,
            callbacks: callbacks
        )
    }

    @MainActor
    private func syncWeatherIfNeeded(coordinator: Coordinator) {
        guard state.preferences.showWeatherInHeaders else {
            coordinator.weatherFetchTask?.cancel()
            coordinator.weatherFetchTask = nil
            coordinator.lastWeatherFetchKey = nil
            if !weatherByDayKey.isEmpty {
                let weatherBinding = $weatherByDayKey
                Task { @MainActor in
                    weatherBinding.wrappedValue = [:]
                }
            }
            return
        }

        let lat = state.preferences.weatherLatitude
        let lon = state.preferences.weatherLongitude
        let fetchKey = String(format: "%.2f,%.2f", lat, lon)
        guard coordinator.lastWeatherFetchKey != fetchKey else { return }
        coordinator.lastWeatherFetchKey = fetchKey
        coordinator.weatherFetchTask?.cancel()

        let weatherBinding = $weatherByDayKey
        coordinator.weatherFetchTask = Task { @MainActor in
            let fetched = await TaktWeatherService.shared.forecast(latitude: lat, longitude: lon)
            guard !Task.isCancelled else { return }
            weatherBinding.wrappedValue = fetched
        }
    }
}
