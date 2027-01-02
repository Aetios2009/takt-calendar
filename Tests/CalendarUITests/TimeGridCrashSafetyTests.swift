import AppKit
import CalendarCore
@testable import CalendarUI
import Foundation
import XCTest

final class TimeGridCrashSafetyTests: XCTestCase {
    private func makeUTCCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        if let utc = TimeZone(secondsFromGMT: 0) {
            cal.timeZone = utc
        }
        return cal
    }

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int = 0,
        _ minute: Int = 0,
        calendar: Calendar
    ) -> Date {
        let comps = DateComponents(
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        )
        return calendar.date(from: comps) ?? Date(timeIntervalSince1970: 0)
    }

    @MainActor
    private func makeCanvas(
        events: [TaktGridEventItem],
        days: [Date],
        calendar: Calendar,
        frame: NSRect = NSRect(x: 0, y: 0, width: 700, height: 1248)
    ) -> TimeGridCanvasView {
        let canvas = TimeGridCanvasView(frame: frame)
        canvas.applyBatch(
            theme: .taktDark,
            primaryTimeZone: calendar.timeZone,
            bufferDayCount: 2,
            panOffsetX: 0,
            hourHeight: 52,
            workingHoursStart: 9,
            workingHoursEnd: 18,
            days: days,
            taktEvents: events,
            selectedEventID: nil,
            draftEvent: nil,
            isAvailabilityMode: false,
            use24HourTime: true,
            availableCalendars: [],
            menuHandlers: TaktEventContextMenuHandlers(),
            callbacks: TimeGridCallbacks()
        )
        return canvas
    }

    // MARK: - Tooltip Ownership & Lifetime Safety

    @MainActor
    func testTooltipRegistrationLookupAndClearingWithNilUserData() {
        let cal = makeUTCCalendar()
        let day = date(2027, 1, 2, calendar: cal)
        let event = TaktGridEventItem(
            id: "ev-tip-1",
            title: "Design Sync",
            startDate: date(2027, 1, 2, 10, 0, calendar: cal),
            endDate: date(2027, 1, 2, 11, 0, calendar: cal)
        )

        let canvas = makeCanvas(events: [event], days: [day], calendar: cal)
        XCTAssertEqual(canvas.tooltipTextByTag.count, 1)

        guard let (tag, expectedText) = canvas.tooltipTextByTag.first else {
            XCTFail("Expected registered tooltip tag")
            return
        }
        XCTAssertTrue(expectedText.contains("Design Sync"))
        XCTAssertTrue(expectedText.contains("10:00"))
        XCTAssertTrue(expectedText.contains("11:00"))

        // Querying with nil userData must safely return the stored string.
        let resolved = canvas.view(canvas, stringForToolTip: tag, point: .zero, userData: nil)
        XCTAssertEqual(resolved, expectedText)

        // Querying with an unrelated sender view or unknown tag must return empty string.
        let otherView = NSView(frame: .zero)
        XCTAssertEqual(canvas.view(otherView, stringForToolTip: tag, point: .zero, userData: nil), "")
        XCTAssertEqual(canvas.view(canvas, stringForToolTip: tag + 999, point: .zero, userData: nil), "")

        // Clearing tooltips must remove all entries and prevent stale lookups.
        canvas.clearTooltips()
        XCTAssertTrue(canvas.tooltipTextByTag.isEmpty)
        XCTAssertEqual(canvas.view(canvas, stringForToolTip: tag, point: .zero, userData: nil), "")
    }

    @MainActor
    func testRapidRebuildClearDetachAndDeinitTooltipLifecycle() {
        let cal = makeUTCCalendar()
        let day = date(2027, 1, 2, calendar: cal)
        let events = (0..<12).map { index in
            TaktGridEventItem(
                id: "ev-\(index)",
                title: "Dynamic Event \(index) \(String(repeating: "x", count: 40))",
                startDate: date(2027, 1, 2, 8 + (index % 10), 0, calendar: cal),
                endDate: date(2027, 1, 2, 9 + (index % 10), 0, calendar: cal)
            )
        }

        weak var weakCanvas: TimeGridCanvasView?
        autoreleasepool {
            let canvas = makeCanvas(events: events, days: [day], calendar: cal)
            weakCanvas = canvas

            var previousTags: [NSView.ToolTipTag] = []
            for iteration in 0..<40 {
                autoreleasepool {
                    canvas.panOffsetX = CGFloat(iteration % 5) * 12
                    canvas.rebuildTooltips()
                    for (tag, text) in canvas.tooltipTextByTag {
                        XCTAssertEqual(
                            canvas.view(canvas, stringForToolTip: tag, point: .zero, userData: nil),
                            text
                        )
                    }
                    previousTags = Array(canvas.tooltipTextByTag.keys)
                    if iteration.isMultiple(of: 2) {
                        canvas.clearTooltips()
                        XCTAssertTrue(canvas.tooltipTextByTag.isEmpty)
                        for staleTag in previousTags {
                            XCTAssertEqual(
                                canvas.view(canvas, stringForToolTip: staleTag, point: .zero, userData: nil),
                                ""
                            )
                        }
                    }
                }
            }

            // Re-populate and detach from window -> must clear tooltips immediately.
            canvas.rebuildTooltips()
            XCTAssertFalse(canvas.tooltipTextByTag.isEmpty)
            let activeTags = Array(canvas.tooltipTextByTag.keys)
            canvas.viewWillMove(toWindow: nil)
            XCTAssertTrue(canvas.tooltipTextByTag.isEmpty)
            for tag in activeTags {
                XCTAssertEqual(canvas.view(canvas, stringForToolTip: tag, point: .zero, userData: nil), "")
            }

            // Re-populate once more right before deinit.
            canvas.rebuildTooltips()
            XCTAssertFalse(canvas.tooltipTextByTag.isEmpty)
        }

        XCTAssertNil(weakCanvas, "TimeGridCanvasView must deallocate cleanly without tooltip retain cycles")
    }

    @MainActor
    func testTooltipsIgnoreOffscreenEventsAndNonFiniteBounds() {
        let cal = makeUTCCalendar()
        let day = date(2027, 1, 2, calendar: cal)
        let event = TaktGridEventItem(
            id: "ev-bounds",
            title: "Bounded",
            startDate: date(2027, 1, 2, 10, 0, calendar: cal),
            endDate: date(2027, 1, 2, 11, 0, calendar: cal)
        )
        let canvas = makeCanvas(events: [event], days: [day], calendar: cal)
        XCTAssertFalse(canvas.tooltipTextByTag.isEmpty)

        // Panning far outside viewport must register zero tooltips.
        canvas.panOffsetX = 50_000
        canvas.rebuildTooltips()
        XCTAssertTrue(canvas.tooltipTextByTag.isEmpty)

        // NaN/Infinite panOffsetX must sanitize back to 0 without crashing.
        canvas.panOffsetX = .nan
        XCTAssertEqual(canvas.panOffsetX, 0)
        canvas.panOffsetX = .infinity
        XCTAssertEqual(canvas.panOffsetX, 0)
        canvas.panOffsetX = -.infinity
        XCTAssertEqual(canvas.panOffsetX, 0)

        // Zero-sized frame must safely clear tooltips.
        canvas.setFrameSize(.zero)
        canvas.rebuildTooltips()
        XCTAssertTrue(canvas.tooltipTextByTag.isEmpty)
    }

    // MARK: - Non-Finite & Out-of-Bounds Math Guards

    @MainActor
    func testCanvasAndMathGuardsAgainstNaNInfAndNegativeBuffer() {
        let cal = makeUTCCalendar()
        let day = date(2027, 1, 2, calendar: cal)
        let canvas = makeCanvas(events: [], days: [day], calendar: cal)

        // Invalid hourHeight values must never stick or crash.
        let validHourHeight = canvas.hourHeight
        canvas.hourHeight = .nan
        XCTAssertEqual(canvas.hourHeight, validHourHeight)
        canvas.hourHeight = .infinity
        XCTAssertEqual(canvas.hourHeight, validHourHeight)
        canvas.hourHeight = -10
        XCTAssertEqual(canvas.hourHeight, validHourHeight)
        canvas.hourHeight = 0
        XCTAssertEqual(canvas.hourHeight, validHourHeight)

        // Negative bufferDayCount must clamp to 0 instead of trapping Range construction.
        canvas.bufferDayCount = -5
        XCTAssertEqual(canvas.bufferDayCount, 0)
        canvas.recomputeLayout(force: true)

        // Non-finite inputs to clampedMoveStartMinute must not trap Int conversion.
        XCTAssertEqual(
            TimeGridCanvasView.clampedMoveStartMinute(
                pointerY: .nan,
                grabOffsetMinutes: 15,
                durationMinutes: 60,
                hourHeight: 52,
                dayDurationMinutes: 1440,
                snap: .fifteenMinutes
            ),
            0
        )
        XCTAssertEqual(
            TimeGridCanvasView.clampedMoveStartMinute(
                pointerY: .infinity,
                grabOffsetMinutes: 15,
                durationMinutes: 60,
                hourHeight: 0,
                dayDurationMinutes: 1440,
                snap: .fifteenMinutes
            ),
            0
        )
        XCTAssertEqual(
            TimeGridCanvasView.clampedMoveStartMinute(
                pointerY: 1e30,
                grabOffsetMinutes: 0,
                durationMinutes: 60,
                hourHeight: 52,
                dayDurationMinutes: 1440,
                snap: .fifteenMinutes
            ),
            1380
        )

        // Out-of-bounds / NaN hit testing must return nil safely.
        XCTAssertNil(canvas.hitTestEventForTesting(at: NSPoint(x: CGFloat.nan, y: 100)))
        XCTAssertNil(canvas.hitTestEventForTesting(at: NSPoint(x: CGFloat.infinity, y: 100)))
        XCTAssertNil(canvas.hitTestEventForTesting(at: NSPoint(x: 1e30, y: 100)))
        XCTAssertNil(canvas.hitTestEventForTesting(at: NSPoint(x: -1e30, y: 100)))

        // Pan physics non-finite inputs must never trap.
        XCTAssertEqual(
            TimeGridPanPhysics.computeVelocityX(
                samples: [
                    .init(time: .nan, deltaX: .infinity),
                    .init(time: 1.0, deltaX: .nan)
                ],
                now: 1.0
            ),
            0
        )
        XCTAssertEqual(
            TimeGridPanPhysics.targetDayShift(panOffsetX: .nan, velocityX: .infinity, columnWidth: 100, maxShift: 5),
            0
        )
        XCTAssertEqual(
            TimeGridPanPhysics.targetDayShift(panOffsetX: 10, velocityX: 1e30, columnWidth: 100, maxShift: 5),
            5
        )
        XCTAssertEqual(
            TimeGridPanPhysics.targetDayShift(panOffsetX: 10, velocityX: -1e30, columnWidth: 100, maxShift: 5),
            -5
        )
        XCTAssertTrue(TimeGridPanPhysics.snapDuration(distance: .nan, columnWidth: 0).isFinite)
        XCTAssertTrue(TimeGridPanPhysics.easeOutCubic(.nan).isFinite)
        XCTAssertEqual(TimeGridContainerView.delayUntilNextMinuteBoundary(from: .distantFuture), 60.05, accuracy: 0.001)
        XCTAssertEqual(TimeGridContainerView.delayUntilNextMinuteBoundary(from: Date(timeIntervalSince1970: .nan)), 60.0)
        XCTAssertEqual(TimeGridContainerView.delayUntilNextMinuteBoundary(from: Date(timeIntervalSince1970: .infinity)), 60.0)
    }

    // MARK: - Multi-Day Drag Layer Cleanup

    @MainActor
    func testMultiDayDragLayersCleanedUpOnCancelAndWindowDetach() {
        let cal = makeUTCCalendar()
        let days = (0..<4).map { offset in
            date(2027, 1, 2 + offset, calendar: cal)
        }
        let canvas = makeCanvas(events: [], days: days, calendar: cal, frame: NSRect(x: 0, y: 0, width: 800, height: 1248))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = canvas

        guard let downEvent = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 100, y: 200),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ), let dragEvent = NSEvent.mouseEvent(
            with: .leftMouseDragged,
            location: NSPoint(x: 550, y: 300),
            modifierFlags: [],
            timestamp: 0.1,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 1
        ) else {
            XCTFail("Failed to synthesize mouse events")
            return
        }

        canvas.mouseDown(with: downEvent)
        canvas.mouseDragged(with: dragEvent)
        XCTAssertGreaterThan(canvas.multiDayDragLayers.count, 1)

        // Cancel must detach and empty all multi-day drag layers.
        XCTAssertTrue(canvas.cancelActiveInteraction(clearHover: true))
        XCTAssertTrue(canvas.multiDayDragLayers.isEmpty)

        // Drag again, then detach from window -> must clean up again.
        canvas.mouseDown(with: downEvent)
        canvas.mouseDragged(with: dragEvent)
        XCTAssertGreaterThan(canvas.multiDayDragLayers.count, 1)

        canvas.viewWillMove(toWindow: nil)
        XCTAssertTrue(canvas.multiDayDragLayers.isEmpty)
        XCTAssertTrue(canvas.tooltipTextByTag.isEmpty)
    }

    // MARK: - AllDayStripView & TimeGutterView Safety

    @MainActor
    func testAllDayStripAndTimeGutterSurviveNegativeBufferAndNonFiniteValues() {
        let cal = makeUTCCalendar()
        let event = TaktGridEventItem(
            id: "allday-1",
            title: "Offsite",
            startDate: date(2027, 1, 2, calendar: cal),
            endDate: date(2027, 1, 4, calendar: cal),
            isAllDay: true
        )
        let strip = AllDayStripView(frame: NSRect(x: 0, y: 0, width: 600, height: 32))
        strip.dayCount = 3
        strip.bufferDayOffset = -5 // Previously caused `2...(-1)` inverted Range fatal trap in draw(_:).
        strip.taktPlacedEvents = [
            TaktPlacedAllDayEvent(event: event, startDayIndex: 0, endDayIndex: 2, rowIndex: 0)
        ]
        strip.panOffsetX = .nan
        XCTAssertEqual(strip.panOffsetX, 0)
        guard let stripBitmap = makeBitmap(size: strip.bounds.size) else {
            XCTFail("Failed to allocate bitmap for AllDayStripView")
            return
        }
        strip.cacheDisplay(in: strip.bounds, to: stripBitmap)
        strip.viewWillMove(toWindow: nil)

        let gutter = TimeGutterView(frame: NSRect(x: 0, y: 0, width: 54, height: 600))
        gutter.totalHours = 0
        XCTAssertEqual(gutter.totalHours, 1)
        gutter.totalHours = 10_000
        XCTAssertEqual(gutter.totalHours, 48)
        gutter.hourHeight = .nan
        XCTAssertGreaterThan(gutter.hourHeight, 0)
        gutter.scrollOffsetY = .infinity
        XCTAssertEqual(gutter.scrollOffsetY, 0)
        gutter.currentTimeY = .nan
        XCTAssertNil(gutter.currentTimeY)
        guard let gutterBitmap = makeBitmap(size: gutter.bounds.size) else {
            XCTFail("Failed to allocate bitmap for TimeGutterView")
            return
        }
        gutter.cacheDisplay(in: gutter.bounds, to: gutterBitmap)
    }

    @MainActor
    func testTimeGridContainerDeallocatesCleanly() {
        let cal = makeUTCCalendar()
        let day = date(2027, 1, 2, calendar: cal)
        weak var weakContainer: TimeGridContainerView?

        autoreleasepool {
            let container = TimeGridContainerView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
            weakContainer = container
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.contentView = container
            container.applyTakt(
                days: [day],
                events: [],
                selectedDate: day,
                selectedEventID: nil,
                theme: .taktDark,
                preferences: .default,
                primaryTimeZone: cal.timeZone
            )
            container.layoutSubtreeIfNeeded()
            window.contentView = nil
        }

        XCTAssertNil(weakContainer, "TimeGridContainerView must deallocate cleanly")
    }

    private func makeBitmap(size: NSSize) -> NSBitmapImageRep? {
        NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(1, Int(size.width)),
            pixelsHigh: max(1, Int(size.height)),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
    }
}
