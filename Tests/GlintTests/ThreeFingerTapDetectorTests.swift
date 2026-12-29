import XCTest
@testable import GlintCore

final class ThreeFingerTapDetectorTests: XCTestCase {

    // MARK: - Helper Touch Generators

    private func threeFingers(
        centerX: Double = 0.50,
        centerY: Double = 0.50,
        spread: Double = 0.14
    ) -> [TrackpadTouchPoint] {
        [
            TrackpadTouchPoint(id: 1, x: centerX - spread, y: centerY),
            TrackpadTouchPoint(id: 2, x: centerX, y: centerY + spread),
            TrackpadTouchPoint(id: 3, x: centerX + spread, y: centerY)
        ]
    }

    private func twoFingers(centerX: Double = 0.50, centerY: Double = 0.50) -> [TrackpadTouchPoint] {
        [
            TrackpadTouchPoint(id: 1, x: centerX - 0.10, y: centerY),
            TrackpadTouchPoint(id: 2, x: centerX + 0.10, y: centerY)
        ]
    }

    private func oneFinger(x: Double = 0.50, y: Double = 0.50) -> [TrackpadTouchPoint] {
        [TrackpadTouchPoint(id: 1, x: x, y: y)]
    }

    private func fourFingers() -> [TrackpadTouchPoint] {
        [
            TrackpadTouchPoint(id: 1, x: 0.25, y: 0.60),
            TrackpadTouchPoint(id: 2, x: 0.42, y: 0.65),
            TrackpadTouchPoint(id: 3, x: 0.58, y: 0.62),
            TrackpadTouchPoint(id: 4, x: 0.75, y: 0.55)
        ]
    }

    // MARK: - 1. Clean Staggered 3-Finger Tap

    func testNaturalStaggeredThreeFingerTapTriggersCleanlyOnLiftOff() {
        var detector = ThreeFingerTapDetector()

        // 0 -> 1 -> 2 -> 3 -> 3 (0.015 drift) -> 2 -> 1 -> 0 in 140ms
        XCTAssertEqual(detector.process(touches: oneFinger(), timestamp: 10.00), .none)
        XCTAssertEqual(detector.process(touches: twoFingers(), timestamp: 10.02), .none)
        XCTAssertEqual(detector.process(touches: threeFingers(centerX: 0.500, centerY: 0.500), timestamp: 10.04), .none)
        XCTAssertEqual(detector.maxTouchCountInSequence, 3)

        // Small natural micro-drift of 0.015 (well under 0.065 limit)
        XCTAssertEqual(detector.process(touches: threeFingers(centerX: 0.515, centerY: 0.500), timestamp: 10.09), .none)
        XCTAssertEqual(detector.process(touches: twoFingers(), timestamp: 10.11), .none)
        XCTAssertEqual(detector.process(touches: oneFinger(), timestamp: 10.13), .none)

        // Full lift-off triggers `.tapped`
        XCTAssertEqual(detector.process(touches: [], timestamp: 10.14), .tapped)
        XCTAssertNil(detector.lastRejectReason)
        XCTAssertEqual(detector.lastObservedCentroidDrift, 0.015, accuracy: 0.0005)
        XCTAssertEqual(detector.currentTouchCount, 0)
        XCTAssertEqual(detector.maxTouchCountInSequence, 0)

        // Trailing empty frame (e.g. AppKit `.endGesture`) must not re-fire
        XCTAssertEqual(detector.process(touches: [], timestamp: 10.15), .none)
    }

    // MARK: - 2. 3-Finger Swipe Rejection

    func testThreeFingerSwipeRejectedWithCentroidDrifted() {
        var detector = ThreeFingerTapDetector()

        XCTAssertEqual(detector.process(touches: threeFingers(centerX: 0.35, centerY: 0.50), timestamp: 20.00), .none)
        XCTAssertEqual(detector.process(touches: threeFingers(centerX: 0.40, centerY: 0.50), timestamp: 20.04), .none)
        XCTAssertEqual(detector.process(touches: threeFingers(centerX: 0.46, centerY: 0.50), timestamp: 20.08), .none)

        XCTAssertEqual(detector.process(touches: [], timestamp: 20.12), .none)
        XCTAssertEqual(detector.lastRejectReason, .centroidDrifted)
        XCTAssertGreaterThan(detector.lastObservedCentroidDrift, ThreeFingerTapDetector.maxCentroidDrift)
    }

    // MARK: - 3. Long Resting Hold Rejection

    func testThreeFingerLongHoldRejectedWithDurationTooLong() {
        var detector = ThreeFingerTapDetector()

        // Case A: 3-finger duration exceeds 0.40s (450ms)
        XCTAssertEqual(detector.process(touches: threeFingers(), timestamp: 30.00), .none)
        XCTAssertEqual(detector.process(touches: threeFingers(), timestamp: 30.25), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 30.45), .none)
        XCTAssertEqual(detector.lastRejectReason, .durationTooLong)

        // Case B: Total sequence duration exceeds 0.55s even though 3-finger phase is only 0.20s
        XCTAssertEqual(detector.process(touches: oneFinger(), timestamp: 40.00), .none)
        XCTAssertEqual(detector.process(touches: threeFingers(), timestamp: 40.40), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 40.60), .none)
        XCTAssertEqual(detector.lastRejectReason, .durationTooLong)
    }

    // MARK: - 4. 1-Finger & 2-Finger Tap Rejection

    func testOneAndTwoFingerTapsRejectedWithTooFewFingers() {
        var detector = ThreeFingerTapDetector()

        // 1-finger tap
        XCTAssertEqual(detector.process(touches: oneFinger(), timestamp: 50.00), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 50.08), .none)
        XCTAssertEqual(detector.lastRejectReason, .tooFewFingers)

        // 2-finger tap
        XCTAssertEqual(detector.process(touches: oneFinger(), timestamp: 51.00), .none)
        XCTAssertEqual(detector.process(touches: twoFingers(), timestamp: 51.02), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 51.10), .none)
        XCTAssertEqual(detector.lastRejectReason, .tooFewFingers)
    }

    // MARK: - 5. 4-Finger Gesture Taint Rejection

    func testFourFingerGestureRejectedEvenWhenDroppingThroughThreeFingers() {
        var detector = ThreeFingerTapDetector()

        XCTAssertEqual(detector.process(touches: fourFingers(), timestamp: 60.00), .none)
        XCTAssertEqual(detector.process(touches: threeFingers(), timestamp: 60.05), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 60.10), .none)
        XCTAssertEqual(detector.lastRejectReason, .taintedByExtraFingers)

        // Subsequent clean 3-finger tap succeeds once taint is cleared on lift-off
        XCTAssertEqual(detector.process(touches: threeFingers(), timestamp: 61.00), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 61.09), .tapped)
        XCTAssertNil(detector.lastRejectReason)
    }

    // MARK: - 6. Scroll / Zoom / Drag Interference Rejection

    func testInterferenceTaintsActiveSequenceAndRejectsTap() {
        var detector = ThreeFingerTapDetector()

        // Interference while idle must not poison a future tap
        detector.markInterference()

        XCTAssertEqual(detector.process(touches: threeFingers(), timestamp: 70.00), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 70.08), .tapped)

        // Interference during an active sequence taints and rejects on lift-off
        XCTAssertEqual(detector.process(touches: threeFingers(), timestamp: 71.00), .none)
        detector.markInterference()
        XCTAssertEqual(detector.process(touches: threeFingers(), timestamp: 71.05), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 71.10), .none)
        XCTAssertEqual(detector.lastRejectReason, .taintedByInterference)
    }

    // MARK: - 7. Rapid Double-Tap Cooldown & Re-Arming

    func testRapidDoubleTapRejectsWithinCooldownThenRearms() {
        var detector = ThreeFingerTapDetector()

        // First clean tap fires at t = 80.10
        XCTAssertEqual(detector.process(touches: threeFingers(), timestamp: 80.00), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 80.10), .tapped)
        XCTAssertNil(detector.lastRejectReason)

        // Second clean tap finishes 0.20s later (< 0.35s cooldown) -> rejected
        XCTAssertEqual(detector.process(touches: threeFingers(), timestamp: 80.22), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 80.30), .none)
        XCTAssertEqual(detector.lastRejectReason, .cooldown)

        // Third clean tap finishes 0.45s after first tap (>= 0.35s cooldown) -> fires cleanly
        XCTAssertEqual(detector.process(touches: threeFingers(), timestamp: 80.48), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 80.55), .tapped)
        XCTAssertNil(detector.lastRejectReason)
    }

    // MARK: - 8. Spread Change & Full Reset Coverage

    func testThreeFingerSpreadDeltaRejectedWithSpreadChanged() {
        var detector = ThreeFingerTapDetector()

        // Fingers keep same centroid but expand sharply (delta > 0.075)
        XCTAssertEqual(detector.process(touches: threeFingers(centerX: 0.50, centerY: 0.50, spread: 0.10), timestamp: 90.00), .none)
        XCTAssertEqual(detector.process(touches: threeFingers(centerX: 0.50, centerY: 0.50, spread: 0.22), timestamp: 90.08), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 90.14), .none)
        XCTAssertEqual(detector.lastRejectReason, .spreadChanged)
        XCTAssertGreaterThan(detector.lastObservedSpreadDelta, ThreeFingerTapDetector.maxSpreadDelta)
    }

    func testResetClearsCooldownAndDiagnostics() {
        var detector = ThreeFingerTapDetector()

        XCTAssertEqual(detector.process(touches: threeFingers(), timestamp: 100.00), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 100.08), .tapped)

        detector.reset()
        XCTAssertEqual(detector, ThreeFingerTapDetector())

        // Immediately after explicit reset, cooldown is cleared so tap fires immediately
        XCTAssertEqual(detector.process(touches: threeFingers(), timestamp: 100.12), .none)
        XCTAssertEqual(detector.process(touches: [], timestamp: 100.18), .tapped)
    }
}
