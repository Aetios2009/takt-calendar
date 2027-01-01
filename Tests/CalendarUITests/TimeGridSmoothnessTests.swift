import AppKit
import CalendarCore
@testable import CalendarUI
import Foundation
import XCTest

final class TimeGridSmoothnessTests: XCTestCase {
    private func makeCalendar(identifier: String = "America/Los_Angeles") -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: identifier)!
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
        return calendar.date(from: comps)!
    }

    // MARK: - Layout Skip & Idempotency

    @MainActor
    func testCanvasSkipsRecomputeWhenInputsUnchanged() {
        let cal = makeCalendar(identifier: "UTC")
        let day = date(2026, 12, 31, calendar: cal)
        let event = TaktGridEventItem(
            id: "ev-1",
            title: "Standup",
            startDate: date(2026, 12, 31, 9, 0, calendar: cal),
            endDate: date(2026, 12, 31, 9, 30, calendar: cal)
        )
        let canvas = TimeGridCanvasView(frame: NSRect(x: 0, y: 0, width: 700, height: 1248))

        canvas.applyBatch(
            theme: .taktDark,
            primaryTimeZone: cal.timeZone,
            bufferDayCount: 3,
            panOffsetX: 0,
            hourHeight: 52,
            workingHoursStart: 9,
            workingHoursEnd: 18,
            days: [day],
            taktEvents: [event],
            selectedEventID: nil,
            draftEvent: nil,
            isAvailabilityMode: false,
            use24HourTime: false,
            availableCalendars: [],
            menuHandlers: TaktEventContextMenuHandlers(),
            callbacks: TimeGridCallbacks()
        )
        let firstCount = canvas.layoutRecomputeCount
        XCTAssertEqual(firstCount, 1)

        // Identical inputs (even with changed selection or panOffsetX) must skip full recompute.
        canvas.applyBatch(
            theme: .taktDark,
            primaryTimeZone: cal.timeZone,
            bufferDayCount: 3,
            panOffsetX: 42,
            hourHeight: 52,
            workingHoursStart: 9,
            workingHoursEnd: 18,
            days: [day],
            taktEvents: [event],
            selectedEventID: "ev-1",
            draftEvent: nil,
            isAvailabilityMode: false,
            use24HourTime: false,
            availableCalendars: [],
            menuHandlers: TaktEventContextMenuHandlers(),
            callbacks: TimeGridCallbacks()
        )
        XCTAssertEqual(canvas.layoutRecomputeCount, firstCount)

        // Changing hourHeight must trigger recompute.
        canvas.applyBatch(
            theme: .taktDark,
            primaryTimeZone: cal.timeZone,
            bufferDayCount: 3,
            panOffsetX: 42,
            hourHeight: 64,
            workingHoursStart: 9,
            workingHoursEnd: 18,
            days: [day],
            taktEvents: [event],
            selectedEventID: "ev-1",
            draftEvent: nil,
            isAvailabilityMode: false,
            use24HourTime: false,
            availableCalendars: [],
            menuHandlers: TaktEventContextMenuHandlers(),
            callbacks: TimeGridCallbacks()
        )
        XCTAssertEqual(canvas.layoutRecomputeCount, firstCount + 1)

        // Changing width must trigger recompute; changing height alone must not.
        let beforeResize = canvas.layoutRecomputeCount
        canvas.setFrameSize(NSSize(width: 700, height: 1400))
        XCTAssertEqual(canvas.layoutRecomputeCount, beforeResize)
        canvas.setFrameSize(NSSize(width: 800, height: 1400))
        XCTAssertEqual(canvas.layoutRecomputeCount, beforeResize + 1)
    }

    // MARK: - Velocity-Aware Snap Physics

    func testVelocityBasedSnapTargetMath() {
        let colWidth: CGFloat = 200
        let maxShift = 3

        // Slow drag < 50% snaps back to 0.
        XCTAssertEqual(
            TimeGridPanPhysics.targetDayShift(panOffsetX: 80, velocityX: 100, columnWidth: colWidth, maxShift: maxShift),
            0
        )

        // Fast forward flick < 50% snaps to +1.
        XCTAssertEqual(
            TimeGridPanPhysics.targetDayShift(panOffsetX: 60, velocityX: 600, columnWidth: colWidth, maxShift: maxShift),
            1
        )

        // Fast backward flick < 50% snaps to -1.
        XCTAssertEqual(
            TimeGridPanPhysics.targetDayShift(panOffsetX: -50, velocityX: -500, columnWidth: colWidth, maxShift: maxShift),
            -1
        )

        // Reverse flick cancels a large forward drag.
        XCTAssertEqual(
            TimeGridPanPhysics.targetDayShift(panOffsetX: 160, velocityX: -500, columnWidth: colWidth, maxShift: maxShift),
            0
        )

        // Multi-day flick advances multiple columns and clamps to ±maxShift.
        XCTAssertEqual(
            TimeGridPanPhysics.targetDayShift(panOffsetX: 180, velocityX: 2200, columnWidth: colWidth, maxShift: maxShift),
            3
        )
        XCTAssertEqual(
            TimeGridPanPhysics.targetDayShift(panOffsetX: 400, velocityX: 5000, columnWidth: colWidth, maxShift: maxShift),
            3
        )
        XCTAssertEqual(
            TimeGridPanPhysics.targetDayShift(panOffsetX: -400, velocityX: -5000, columnWidth: colWidth, maxShift: maxShift),
            -3
        )

        // Zero column width or maxShift stays safely at 0.
        XCTAssertEqual(
            TimeGridPanPhysics.targetDayShift(panOffsetX: 100, velocityX: 800, columnWidth: 0, maxShift: maxShift),
            0
        )
        XCTAssertEqual(
            TimeGridPanPhysics.targetDayShift(panOffsetX: 100, velocityX: 800, columnWidth: colWidth, maxShift: 0),
            0
        )
    }

    func testComputeVelocityHandlesActiveFlickBounceAndPause() {
        let now: CFTimeInterval = 10.0

        // Active forward flick with tiny bounce-back still reads strongly positive.
        let bounceSamples = [
            TimeGridPanPhysics.VelocitySample(time: now - 0.06, deltaX: 30),
            TimeGridPanPhysics.VelocitySample(time: now - 0.04, deltaX: 25),
            TimeGridPanPhysics.VelocitySample(time: now - 0.02, deltaX: 20),
            TimeGridPanPhysics.VelocitySample(time: now - 0.005, deltaX: -2)
        ]
        XCTAssertGreaterThan(TimeGridPanPhysics.computeVelocityX(samples: bounceSamples, now: now), 1000)

        // Paused finger before release (last sample older than 50ms) returns 0.
        let pausedSamples = [
            TimeGridPanPhysics.VelocitySample(time: now - 0.09, deltaX: 40),
            TimeGridPanPhysics.VelocitySample(time: now - 0.07, deltaX: 40)
        ]
        XCTAssertEqual(TimeGridPanPhysics.computeVelocityX(samples: pausedSamples, now: now), 0)

        // Two tightly spaced samples within 4ms use safe fallback rather than dividing by zero or returning 0.
        let tightSamples = [
            TimeGridPanPhysics.VelocitySample(time: now - 0.002, deltaX: 10),
            TimeGridPanPhysics.VelocitySample(time: now - 0.001, deltaX: 10)
        ]
        XCTAssertGreaterThan(TimeGridPanPhysics.computeVelocityX(samples: tightSamples, now: now), 1000)
    }

    func testSnapDurationAndEaseOutCubicBounds() {
        XCTAssertEqual(TimeGridPanPhysics.easeOutCubic(0), 0, accuracy: 0.0001)
        XCTAssertEqual(TimeGridPanPhysics.easeOutCubic(1), 1, accuracy: 0.0001)
        XCTAssertGreaterThan(TimeGridPanPhysics.easeOutCubic(0.5), 0.5)
        XCTAssertEqual(TimeGridPanPhysics.easeOutCubic(-0.5), 0, accuracy: 0.0001)
        XCTAssertEqual(TimeGridPanPhysics.easeOutCubic(2.0), 1, accuracy: 0.0001)

        let shortDur = TimeGridPanPhysics.snapDuration(distance: 20, columnWidth: 200)
        let longDur = TimeGridPanPhysics.snapDuration(distance: 800, columnWidth: 200)
        XCTAssertGreaterThanOrEqual(shortDur, TimeGridPanPhysics.minSnapDuration)
        XCTAssertLessThanOrEqual(longDur, TimeGridPanPhysics.maxSnapDuration)
        XCTAssertGreaterThanOrEqual(longDur, shortDur)
    }

    // MARK: - Axis-Lock State Machine

    func testAxisLockVerticalPassesThroughMomentumTail() {
        var state = TimeGridPanPhysics.AxisState()

        XCTAssertEqual(
            TimeGridPanPhysics.advanceAxisState(&state, dx: 0, dy: 0, phase: .mayBegin, momentumPhase: []),
            .passThrough
        )
        XCTAssertEqual(
            TimeGridPanPhysics.advanceAxisState(&state, dx: 1, dy: 8, phase: .began, momentumPhase: []),
            .passThrough
        )
        XCTAssertEqual(state.activeLock, .vertical)

        // End touch then hand off to slightly diagonal vertical momentum.
        XCTAssertEqual(
            TimeGridPanPhysics.advanceAxisState(&state, dx: 0, dy: 0, phase: .ended, momentumPhase: []),
            .passThrough
        )
        XCTAssertEqual(state.lastCommittedAxis, .vertical)

        XCTAssertEqual(
            TimeGridPanPhysics.advanceAxisState(&state, dx: 12, dy: 2, phase: [], momentumPhase: .began),
            .passThrough
        )
        XCTAssertEqual(state.activeLock, .vertical)

        XCTAssertEqual(
            TimeGridPanPhysics.advanceAxisState(&state, dx: 0, dy: 0, phase: [], momentumPhase: .ended),
            .passThrough
        )
        XCTAssertEqual(state, TimeGridPanPhysics.AxisState())
    }

    func testAxisLockHorizontalSnapsAndSuppressesMomentum() {
        var state = TimeGridPanPhysics.AxisState()

        // Ambiguous diagonal jitter with slight X bias is swallowed without locking.
        XCTAssertEqual(
            TimeGridPanPhysics.advanceAxisState(&state, dx: 3, dy: 2.8, phase: .began, momentumPhase: []),
            .swallow
        )
        XCTAssertEqual(state.activeLock, .none)

        // Clear horizontal motion locks horizontally.
        XCTAssertEqual(
            TimeGridPanPhysics.advanceAxisState(&state, dx: -10, dy: 1, phase: .changed, momentumPhase: []),
            .handleHorizontal
        )
        XCTAssertEqual(state.activeLock, .horizontal)

        // Vertical wobble after locking stays horizontal.
        XCTAssertEqual(
            TimeGridPanPhysics.advanceAxisState(&state, dx: -2, dy: 14, phase: .changed, momentumPhase: []),
            .handleHorizontal
        )

        // Lifting fingers triggers snap and suppresses trailing momentum.
        XCTAssertEqual(
            TimeGridPanPhysics.advanceAxisState(&state, dx: 0, dy: 0, phase: .ended, momentumPhase: []),
            .endHorizontalSnap
        )
        XCTAssertTrue(state.suppressingMomentum)
        XCTAssertEqual(
            TimeGridPanPhysics.advanceAxisState(&state, dx: -8, dy: 0, phase: [], momentumPhase: .began),
            .swallow
        )
        XCTAssertEqual(
            TimeGridPanPhysics.advanceAxisState(&state, dx: 0, dy: 0, phase: [], momentumPhase: .ended),
            .endMomentum
        )
        XCTAssertEqual(state, TimeGridPanPhysics.AxisState())
    }

    func testAxisLockResetsOnCancelAndNewTouchDuringMomentum() {
        var state = TimeGridPanPhysics.AxisState()

        _ = TimeGridPanPhysics.advanceAxisState(&state, dx: -12, dy: 0, phase: .began, momentumPhase: [])
        XCTAssertEqual(
            TimeGridPanPhysics.advanceAxisState(&state, dx: 0, dy: 0, phase: .cancelled, momentumPhase: []),
            .endHorizontalCancel
        )
        XCTAssertEqual(state, TimeGridPanPhysics.AxisState())

        // New physical touch interrupts residual momentum suppression cleanly.
        _ = TimeGridPanPhysics.advanceAxisState(&state, dx: -12, dy: 0, phase: .began, momentumPhase: [])
        _ = TimeGridPanPhysics.advanceAxisState(&state, dx: 0, dy: 0, phase: .ended, momentumPhase: [])
        XCTAssertTrue(state.suppressingMomentum)
        XCTAssertEqual(
            TimeGridPanPhysics.advanceAxisState(&state, dx: 12, dy: 0, phase: .began, momentumPhase: []),
            .handleHorizontal
        )
        XCTAssertFalse(state.suppressingMomentum)
        XCTAssertEqual(state.activeLock, .horizontal)
    }

    // MARK: - DST Day Duration & Drag Clamping

    @MainActor
    func testCanvasDurationHandlesDSTTransitions() {
        let cal = makeCalendar(identifier: "America/Los_Angeles")
        // 2026 spring-forward in America/Los_Angeles: March 8 (23 hours).
        let springDay = date(2026, 3, 8, calendar: cal)
        XCTAssertEqual(TimeGridCanvasView.canvasDurationHours(for: [springDay], calendar: cal), 23, accuracy: 0.001)

        // 2026 fall-back in America/Los_Angeles: November 1 (25 hours).
        let fallDay = date(2026, 11, 1, calendar: cal)
        XCTAssertEqual(TimeGridCanvasView.canvasDurationHours(for: [fallDay], calendar: cal), 25, accuracy: 0.001)

        // Standard day (24 hours).
        let normalDay = date(2026, 6, 15, calendar: cal)
        XCTAssertEqual(TimeGridCanvasView.canvasDurationHours(for: [normalDay], calendar: cal), 24, accuracy: 0.001)

        // Mixed week containing fall-back uses tallest day (25 hours).
        XCTAssertEqual(
            TimeGridCanvasView.canvasDurationHours(for: [normalDay, fallDay], calendar: cal),
            25,
            accuracy: 0.001
        )
    }

    @MainActor
    func testDragClampingRespectsDSTDayBoundsAndGrabOffset() {
        // Spring-forward 23h = 1380 min.
        let createRange = TimeGridCanvasView.clampedCreateRange(
            anchorMinute: 1380,
            currentMinute: 1410,
            snapMinutes: 15,
            dayDurationMinutes: 1380
        )
        XCTAssertEqual(createRange.start, 1365)
        XCTAssertEqual(createRange.end, 1380)

        // Fall-back 25h = 1500 min: moving a 60m event with 30m grabOffset past end clamps to 1440.
        let clampedFallStart = TimeGridCanvasView.clampedMoveStartMinute(
            pointerY: (1600.0 / 60.0) * 52.0,
            grabOffsetMinutes: 30,
            durationMinutes: 60,
            hourHeight: 52,
            dayDurationMinutes: 1500,
            snap: .fifteenMinutes
        )
        XCTAssertEqual(clampedFallStart, 1440)

        // Grab offset preserves pointer offset relative to start when dragging inside bounds.
        let movedWithOffset = TimeGridCanvasView.clampedMoveStartMinute(
            pointerY: (630.0 / 60.0) * 52.0,
            grabOffsetMinutes: 30,
            durationMinutes: 60,
            hourHeight: 52,
            dayDurationMinutes: 1440,
            snap: .fifteenMinutes
        )
        XCTAssertEqual(movedWithOffset, 600)

        // Top and bottom resize clamps preserve minimum snap step.
        XCTAssertEqual(
            TimeGridCanvasView.clampedResizeTopMinute(candidateMinute: 660, fixedEndMinute: 600, snapMinutes: 15),
            585
        )
        XCTAssertEqual(
            TimeGridCanvasView.clampedResizeBottomMinute(
                candidateMinute: 1500,
                fixedStartMinute: 1320,
                snapMinutes: 15,
                dayDurationMinutes: 1380
            ),
            1380
        )
    }

    // MARK: - Draft Clearing & Interaction Cancellation

    @MainActor
    func testCancelActiveInteractionOnEscapeAndResignFirstResponder() {
        let cal = makeCalendar(identifier: "UTC")
        let day = date(2026, 12, 31, calendar: cal)
        let canvas = TimeGridCanvasView(frame: NSRect(x: 0, y: 0, width: 400, height: 1248))
        canvas.days = [day]

        var createdCount = 0
        canvas.callbacks.onCreateEvent = { _, _ in createdCount += 1 }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = canvas

        // Simulate mouseDown to start creating an event.
        if let downEvent = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 100, y: 300),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ) {
            canvas.mouseDown(with: downEvent)
            XCTAssertTrue(canvas.isInteracting)
        }

        // Pressing Esc (keyCode 53) cancels interaction cleanly.
        if let escEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false,
            keyCode: 53
        ) {
            canvas.keyDown(with: escEvent)
            XCTAssertFalse(canvas.isInteracting)
        }

        // mouseUp after cancellation must not emit onCreateEvent.
        if let upEvent = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: NSPoint(x: 100, y: 350),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 0
        ) {
            canvas.mouseUp(with: upEvent)
            XCTAssertEqual(createdCount, 0)
        }

        // Losing first responder cancels active interaction cleanly.
        if let downEvent = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 100, y: 300),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 3,
            clickCount: 1,
            pressure: 1
        ) {
            canvas.mouseDown(with: downEvent)
            XCTAssertTrue(canvas.isInteracting)
            _ = canvas.resignFirstResponder()
            XCTAssertFalse(canvas.isInteracting)
        }
    }

    @MainActor
    func testDraftEventClearsCleanlyAndUpdatesCaches() {
        let cal = makeCalendar(identifier: "UTC")
        let day = date(2026, 12, 31, calendar: cal)
        let canvas = TimeGridCanvasView(frame: NSRect(x: 0, y: 0, width: 400, height: 1248))
        canvas.days = [day]

        let draft = TaktGridEventItem(
            id: "draft-1",
            title: "Draft",
            startDate: date(2026, 12, 31, 10, 0, calendar: cal),
            endDate: date(2026, 12, 31, 11, 0, calendar: cal)
        )
        canvas.draftEvent = draft
        XCTAssertEqual(canvas.draftEvent, draft)
        canvas.draftEvent = nil
        XCTAssertNil(canvas.draftEvent)

        // AllDayStripView height cache stays aligned on insert/clear.
        let strip = AllDayStripView(frame: NSRect(x: 0, y: 0, width: 400, height: 60))
        XCTAssertEqual(strip.requiredHeight, 0)
        strip.taktPlacedEvents = [
            TaktPlacedAllDayEvent(
                event: TaktGridEventItem(
                    id: "ad-1",
                    title: "Offsite",
                    startDate: day,
                    endDate: date(2027, 1, 1, calendar: cal),
                    isAllDay: true
                ),
                startDayIndex: 0,
                endDayIndex: 1,
                rowIndex: 0
            )
        ]
        XCTAssertGreaterThan(strip.requiredHeight, 0)
        strip.taktPlacedEvents = []
        XCTAssertEqual(strip.requiredHeight, 0)
    }

    @MainActor
    func testRenderCacheReusesFormattersCalendarsAndParagraphStyles() {
        let tz = TimeZone(identifier: "UTC")!
        let f1 = TimeGridRenderCache.dateFormatter(format: "HH:mm", timeZone: tz)
        let f2 = TimeGridRenderCache.dateFormatter(format: "HH:mm", timeZone: tz)
        XCTAssertTrue(f1 === f2)

        let c1 = TimeGridRenderCache.gregorianCalendar(for: tz)
        let c2 = TimeGridRenderCache.gregorianCalendar(for: tz)
        XCTAssertEqual(c1, c2)

        let sym1 = TimeGridRenderCache.tintedSymbol(name: "lock.fill", pointSize: 10, color: .white)
        let sym2 = TimeGridRenderCache.tintedSymbol(name: "lock.fill", pointSize: 10, color: .white)
        XCTAssertNotNil(sym1)
        XCTAssertTrue(sym1 === sym2)
    }

    // MARK: - Audit Regression Tests

    @MainActor
    func testO1DayBucketHitTestRespectsPanOffsetAndStagger() {
        let cal = makeCalendar(identifier: "UTC")
        let day0 = date(2026, 12, 30, calendar: cal)
        let day1 = date(2026, 12, 31, calendar: cal)
        let earlier = TaktGridEventItem(
            id: "e-early",
            title: "Earlier",
            startDate: date(2026, 12, 30, 9, 0, calendar: cal),
            endDate: date(2026, 12, 30, 11, 0, calendar: cal)
        )
        let later = TaktGridEventItem(
            id: "e-late",
            title: "Later",
            startDate: date(2026, 12, 30, 9, 30, calendar: cal),
            endDate: date(2026, 12, 30, 10, 30, calendar: cal)
        )
        let day1Event = TaktGridEventItem(
            id: "e-d1",
            title: "Tomorrow",
            startDate: date(2026, 12, 31, 10, 0, calendar: cal),
            endDate: date(2026, 12, 31, 11, 0, calendar: cal)
        )

        let canvas = TimeGridCanvasView(frame: NSRect(x: 0, y: 0, width: 400, height: 1248))
        canvas.hourHeight = 52
        canvas.days = [day0, day1]
        canvas.taktEvents = [earlier, later, day1Event]

        // Hit staggered overlay on day 0 (x in right half of col 0, y inside 9:30-10:30).
        let overlayHit = canvas.hitTestEventForTesting(at: NSPoint(x: 150, y: 10.0 * 52))
        XCTAssertEqual(overlayHit?.id, "e-late")
        XCTAssertEqual(overlayHit?.zone, .interior)

        // Hit day 1 event directly.
        let day1Hit = canvas.hitTestEventForTesting(at: NSPoint(x: 300, y: 10.5 * 52))
        XCTAssertEqual(day1Hit?.id, "e-d1")

        // Pan forward by 1 column (200 pt): day 1 event is now at x=100.
        canvas.panOffsetX = 200
        let pannedHit = canvas.hitTestEventForTesting(at: NSPoint(x: 100, y: 10.5 * 52))
        XCTAssertEqual(pannedHit?.id, "e-d1")
    }

    @MainActor
    func testOverlaySyncTracksPanOffsetWithoutPerPixelChurn() {
        let cal = makeCalendar(identifier: "UTC")
        let day = date(2026, 12, 31, calendar: cal)
        let canvas = TimeGridCanvasView(frame: NSRect(x: 0, y: 0, width: 400, height: 1248))
        canvas.days = [day]
        let initial = canvas.overlayRefreshCount

        // Sub-threshold shift does not rebuild tooltips/accessibility.
        canvas.panOffsetX = 0.2
        canvas.syncTooltipsAndAccessibilityIfNeeded()
        XCTAssertEqual(canvas.overlayRefreshCount, initial)

        // Meaningful pan shift refreshes overlays once and stays clean on repeat call.
        canvas.panOffsetX = 120
        canvas.syncTooltipsAndAccessibilityIfNeeded()
        XCTAssertEqual(canvas.overlayRefreshCount, initial + 1)
        canvas.syncTooltipsAndAccessibilityIfNeeded()
        XCTAssertEqual(canvas.overlayRefreshCount, initial + 1)
    }

    @MainActor
    func testMultiDayDragToCreateSpanForwardBackwardAndDST() {
        // Forward cross-day drag: day 0 22:00 -> day 1 02:00 (DST spring-forward 1380 min on day 0).
        let fwd = TimeGridCanvasView.clampedCreateSpan(
            anchorDay: 0,
            anchorMinute: 1320,
            currentDay: 1,
            currentMinute: 120,
            dayDurationsMinutes: [1380, 1440],
            snapMinutes: 15
        )
        XCTAssertEqual(fwd.startDay, 0)
        XCTAssertEqual(fwd.startMinute, 1320)
        XCTAssertEqual(fwd.endDay, 1)
        XCTAssertEqual(fwd.endMinute, 120)

        // Backward cross-day drag: anchored day 2 10:00 -> dragged to day 0 08:00.
        let bwd = TimeGridCanvasView.clampedCreateSpan(
            anchorDay: 2,
            anchorMinute: 600,
            currentDay: 0,
            currentMinute: 480,
            dayDurationsMinutes: [1440, 1440, 1440],
            snapMinutes: 15
        )
        XCTAssertEqual(bwd.startDay, 0)
        XCTAssertEqual(bwd.startMinute, 480)
        XCTAssertEqual(bwd.endDay, 2)
        XCTAssertEqual(bwd.endMinute, 600)

        // Same-day drag clamps to DST day duration.
        let dstSame = TimeGridCanvasView.clampedCreateSpan(
            anchorDay: 0,
            anchorMinute: 1380,
            currentDay: 0,
            currentMinute: 1440,
            dayDurationsMinutes: [1380],
            snapMinutes: 15
        )
        XCTAssertEqual(dstSame.startMinute, 1365)
        XCTAssertEqual(dstSame.endMinute, 1380)
    }

    @MainActor
    func testMultiDayMoveAndResizePreserveTrueDuration() {
        let cal = makeCalendar(identifier: "UTC")
        // Multi-day event: Dec 31 22:00 -> Jan 1 02:00 (4 hours).
        let origStart = date(2026, 12, 31, 22, 0, calendar: cal)
        let origEnd = date(2027, 1, 1, 2, 0, calendar: cal)

        // Move from day-2 continuation slice (Jan 1 00:00 -> Jan 1 01:30): shifts both ends by +90 min.
        let moved = TimeGridCanvasView.movedEventDates(
            originalStart: origStart,
            originalEnd: origEnd,
            originalSliceStart: date(2027, 1, 1, 0, 0, calendar: cal),
            targetSliceStart: date(2027, 1, 1, 1, 30, calendar: cal)
        )
        XCTAssertEqual(moved.start, date(2026, 12, 31, 23, 30, calendar: cal))
        XCTAssertEqual(moved.end, date(2027, 1, 1, 3, 30, calendar: cal))
        XCTAssertEqual(moved.end.timeIntervalSince(moved.start), 4 * 3600, accuracy: 0.001)

        // Resize top edge keeps true multi-day endDate (Jan 1 02:00), not midnight!
        let resizedStart = TimeGridCanvasView.clampedResizeTopDate(
            candidateStart: date(2026, 12, 31, 21, 0, calendar: cal),
            fixedEnd: origEnd,
            snapMinutes: 15
        )
        XCTAssertEqual(resizedStart, date(2026, 12, 31, 21, 0, calendar: cal))
        let clampedPastEnd = TimeGridCanvasView.clampedResizeTopDate(
            candidateStart: date(2027, 1, 1, 4, 0, calendar: cal),
            fixedEnd: origEnd,
            snapMinutes: 15
        )
        XCTAssertEqual(clampedPastEnd, date(2027, 1, 1, 1, 45, calendar: cal))

        // Resize bottom edge keeps true multi-day startDate (Dec 31 22:00), not Jan 1 00:00!
        let clampedPastStart = TimeGridCanvasView.clampedResizeBottomDate(
            candidateEnd: date(2026, 12, 31, 20, 0, calendar: cal),
            fixedStart: origStart,
            snapMinutes: 15
        )
        XCTAssertEqual(clampedPastStart, date(2026, 12, 31, 22, 15, calendar: cal))
    }

    @MainActor
    func testTimeGutterTickOffsetsMatchDSTElapsedHours() {
        let cal = makeCalendar(identifier: "America/Los_Angeles")
        let gutter = TimeGutterView(frame: NSRect(x: 0, y: 0, width: 54, height: 1200))
        gutter.primaryTimeZone = cal.timeZone

        // Spring-forward 2026-03-08 (23 hours)
        gutter.anchorDate = date(2026, 3, 8, calendar: cal)
        gutter.totalHours = 23
        let springOffsets = gutter.hourTickElapsedOffsets
        XCTAssertEqual(springOffsets.count, 23)
        XCTAssertEqual(springOffsets[0], 0, accuracy: 0.001)
        XCTAssertEqual(springOffsets[2], 2, accuracy: 0.001)
        XCTAssertEqual(springOffsets[22], 22, accuracy: 0.001)

        // Fall-back 2026-11-01 (25 hours)
        gutter.anchorDate = date(2026, 11, 1, calendar: cal)
        gutter.totalHours = 25
        let fallOffsets = gutter.hourTickElapsedOffsets
        XCTAssertEqual(fallOffsets.count, 25)
        XCTAssertEqual(fallOffsets[24], 24, accuracy: 0.001)
    }

    @MainActor
    func testMinuteTimerDelayAlignsToMinuteBoundary() {
        let base = Date(timeIntervalSince1970: 1_700_000_000) // exact :40s? compute mod 60
        let atExactBoundary = base.addingTimeInterval(-(base.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)))
        XCTAssertEqual(
            TimeGridContainerView.delayUntilNextMinuteBoundary(from: atExactBoundary),
            60.05,
            accuracy: 0.001
        )
        XCTAssertEqual(
            TimeGridContainerView.delayUntilNextMinuteBoundary(from: atExactBoundary.addingTimeInterval(47.0)),
            13.05,
            accuracy: 0.001
        )
        XCTAssertEqual(
            TimeGridContainerView.delayUntilNextMinuteBoundary(from: atExactBoundary.addingTimeInterval(59.98)),
            0.07,
            accuracy: 0.01
        )
    }

    @MainActor
    func testAllDayBarFlattensClippedCorners() {
        let clippedBoth = AllDayStripView.clippedCornerFlags(
            barRect: NSRect(x: -40, y: 4, width: 500, height: 20),
            viewportWidth: 400,
            startDayIndex: 0,
            endDayIndex: 10,
            bufferDayOffset: 3,
            dayCount: 5
        )
        XCTAssertTrue(clippedBoth.flatLeft)
        XCTAssertTrue(clippedBoth.flatRight)

        let unclipped = AllDayStripView.clippedCornerFlags(
            barRect: NSRect(x: 20, y: 4, width: 100, height: 20),
            viewportWidth: 400,
            startDayIndex: 3,
            endDayIndex: 5,
            bufferDayOffset: 3,
            dayCount: 5
        )
        XCTAssertFalse(unclipped.flatLeft)
        XCTAssertFalse(unclipped.flatRight)

        let flatPath = AllDayStripView.barPath(
            rect: NSRect(x: 0, y: 0, width: 100, height: 20),
            radius: 4,
            flatLeft: true,
            flatRight: true
        )
        let roundedPath = AllDayStripView.barPath(
            rect: NSRect(x: 0, y: 0, width: 100, height: 20),
            radius: 4,
            flatLeft: false,
            flatRight: false
        )
        // Flat path has only 4 line segments + close (elementCount == 5); rounded has curves too.
        XCTAssertEqual(flatPath.elementCount, 5)
        XCTAssertGreaterThan(roundedPath.elementCount, flatPath.elementCount)
        XCTAssertEqual(flatPath.bounds, NSRect(x: 0, y: 0, width: 100, height: 20))
    }
}
