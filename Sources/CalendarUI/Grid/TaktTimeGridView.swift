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

    public func makeNSView(context: Context) -> TimeGridContainerView {
        let view = TimeGridContainerView()
        applyState(to: view)
        return view
    }

    public func updateNSView(_ nsView: TimeGridContainerView, context: Context) {
        applyState(to: nsView)
    }

    @MainActor
    private func applyState(to view: TimeGridContainerView) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = primaryTimeZone
        calendar.firstWeekday = state.preferences.weekStartsOn.firstWeekday

        let range = state.visibleDateRange
        let startDay = calendar.startOfDay(for: range.start)
        let columnCount = max(1, min(9, state.viewMode.columnCount ?? 7))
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

        let selectedOccurrenceID: String? = state.selectedEventID.flatMap { selectedID in
            state.visibleOccurrences.first(where: { $0.masterEvent.id == selectedID })?.id
        }

        let menuHandlers = TaktEventContextMenuHandlers.delegating(to: actionDelegate)

        let callbacks = TimeGridCallbacks(
            onSelectTaktEvent: { item in
                state.presentEvent(id: item?.masterEventID)
            },
            onCreateEvent: { startDate, endDate in
                guard let targetCalID = state.calendars.first(where: {
                    state.visibleCalendarIDs.contains($0.id) && !$0.isReadOnly && !$0.accessRole.isReadOnly
                })?.id ?? state.calendars.first(where: { !$0.isReadOnly })?.id else {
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
                let targetAnchor: Date
                if case let .customDays(count) = state.viewMode, count == 9 {
                    targetAnchor = calendar.date(byAdding: .day, value: 1, to: shiftedStartDate) ?? shiftedStartDate
                } else {
                    targetAnchor = shiftedStartDate
                }
                state.selectedDate = targetAnchor
                state.recomputeVisibleDateRange(calendar: calendar)
            },
            onSelectDate: { day in
                state.selectedDate = day
            },
            onDrillDownDay: { day in
                state.selectedDate = day
                state.selectViewMode(.day, calendar: calendar)
            }
        )

        view.applyTakt(
            days: days,
            events: gridItems,
            selectedDate: state.selectedDate,
            selectedEventID: selectedOccurrenceID,
            theme: state.resolvedTheme,
            preferences: state.preferences,
            primaryTimeZone: primaryTimeZone,
            secondaryTimeZone: secondaryTimeZone,
            availableCalendars: state.calendars,
            menuHandlers: menuHandlers,
            callbacks: callbacks
        )
    }
}
