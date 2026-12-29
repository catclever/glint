import XCTest
@testable import GlintCore

final class PinchGestureDetectorTests: XCTestCase {

    // MARK: - Helper Touch Triangle Generator

    private func triangle(centerX: Double, centerY: Double, radius: Double) -> [TrackpadTouchPoint] {
        [
            TrackpadTouchPoint(id: 1, x: centerX - radius, y: centerY + radius * 0.6),
            TrackpadTouchPoint(id: 2, x: centerX + radius, y: centerY + radius * 0.6),
            TrackpadTouchPoint(id: 3, x: centerX, y: centerY - radius)
        ]
    }

    // MARK: - Core Recognition & Single-Trigger Latch

    func testThreeFingerInwardPinchFiresOnceAndRearmsAfterFullRelease() {
        var detector = PinchGestureDetector()

        // Frame 1: Wide 3-finger baseline (radius = 0.20 -> spread > 0.07)
        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.5, centerY: 0.5, radius: 0.20)), .none)
        XCTAssertNotNil(detector.initialSpread)
        XCTAssertFalse(detector.hasTriggeredInCurrentSequence)

        // Frame 2: Slight contraction (ratio ~ 0.80 > 0.62) -> should not fire yet
        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.5, centerY: 0.5, radius: 0.16)), .none)

        // Frame 3: Strong inward pinch (ratio = 0.55 <= 0.62, reduction > 0.045) -> fires once
        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.5, centerY: 0.5, radius: 0.11)), .pinchClosed)
        XCTAssertTrue(detector.hasTriggeredInCurrentSequence)

        // Frame 4: Further inward contraction in same touch sequence -> must not double-fire
        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.5, centerY: 0.5, radius: 0.06)), .none)

        // Frame 5: Lifting fingers down to 2 -> still suppressed until full release
        XCTAssertEqual(
            detector.process(touches: [
                TrackpadTouchPoint(id: 1, x: 0.45, y: 0.52),
                TrackpadTouchPoint(id: 2, x: 0.55, y: 0.52)
            ]),
            .none
        )

        // Frame 6: Full release resets detector cleanly
        XCTAssertEqual(detector.process(touches: []), .none)
        XCTAssertFalse(detector.hasTriggeredInCurrentSequence)
        XCTAssertNil(detector.initialSpread)
        XCTAssertEqual(detector.lastTouchCount, 0)

        // Second independent 3-finger pinch fires cleanly again
        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.5, centerY: 0.5, radius: 0.22)), .none)
        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.5, centerY: 0.5, radius: 0.10)), .pinchClosed)
    }

    // MARK: - False-Positive Rejections

    func testThreeFingerParallelSwipeIsIgnored() {
        var detector = PinchGestureDetector()

        // Swipe 3 fingers across the trackpad from x = 0.20 -> x = 0.70
        let centersX = [0.20, 0.30, 0.42, 0.56, 0.70]
        for cx in centersX {
            let event = detector.process(touches: triangle(centerX: cx, centerY: 0.5, radius: 0.18))
            XCTAssertEqual(event, .none)
        }

        // Even if fingers slightly converge at the end of a long swipe, centroid drift already tainted sequence
        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.75, centerY: 0.5, radius: 0.08)), .none)
    }

    func testTwoFingerPinchAndOneFingerDragNeverTrigger() {
        var detector = PinchGestureDetector()

        // 1 finger
        XCTAssertEqual(detector.process(touches: [TrackpadTouchPoint(id: 1, x: 0.5, y: 0.5)]), .none)
        XCTAssertEqual(detector.lastTouchCount, 1)

        // 2-finger inward pinch (typical Safari zoom gesture)
        let twoFingerFrames: [[TrackpadTouchPoint]] = [
            [TrackpadTouchPoint(id: 1, x: 0.20, y: 0.50), TrackpadTouchPoint(id: 2, x: 0.80, y: 0.50)],
            [TrackpadTouchPoint(id: 1, x: 0.35, y: 0.50), TrackpadTouchPoint(id: 2, x: 0.65, y: 0.50)],
            [TrackpadTouchPoint(id: 1, x: 0.46, y: 0.50), TrackpadTouchPoint(id: 2, x: 0.54, y: 0.50)]
        ]
        for frame in twoFingerFrames {
            XCTAssertEqual(detector.process(touches: frame), .none)
            XCTAssertNil(detector.initialSpread)
        }
    }

    func testFourFingerLaunchpadPinchTaintsSequenceEvenWhenDroppingToThreeFingers() {
        var detector = PinchGestureDetector()

        // 4 fingers wide (Launchpad gesture start)
        let fourWide = [
            TrackpadTouchPoint(id: 1, x: 0.20, y: 0.75),
            TrackpadTouchPoint(id: 2, x: 0.80, y: 0.75),
            TrackpadTouchPoint(id: 3, x: 0.25, y: 0.25),
            TrackpadTouchPoint(id: 4, x: 0.75, y: 0.25)
        ]
        XCTAssertEqual(detector.process(touches: fourWide), .none)
        XCTAssertTrue(detector.isTaintedByExtraFingers)

        // 1 finger lifts leaving 3 fingers pinching inward — MUST still be ignored
        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.5, centerY: 0.5, radius: 0.22)), .none)
        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.5, centerY: 0.5, radius: 0.08)), .none)
        XCTAssertFalse(detector.hasTriggeredInCurrentSequence)

        // Full release clears taint and allows subsequent clean 3-finger pinch
        XCTAssertEqual(detector.process(touches: []), .none)
        XCTAssertFalse(detector.isTaintedByExtraFingers)

        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.5, centerY: 0.5, radius: 0.20)), .none)
        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.5, centerY: 0.5, radius: 0.10)), .pinchClosed)
    }

    func testTightInitialClusterWaitsUntilSpreadExceedsMinimumAndOutwardSpreadIgnored() {
        var detector = PinchGestureDetector()

        // Tiny spread (< 0.07): does not latch initial baseline yet
        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.5, centerY: 0.5, radius: 0.03)), .none)
        XCTAssertNil(detector.initialSpread)

        // Fingers open up past minimumInitialSpread -> latches baseline
        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.5, centerY: 0.5, radius: 0.15)), .none)
        XCTAssertNotNil(detector.initialSpread)

        // Outward spread (zoom out) -> ratio > 1.0, never triggers
        XCTAssertEqual(detector.process(touches: triangle(centerX: 0.5, centerY: 0.5, radius: 0.28)), .none)
        XCTAssertGreaterThan(detector.lastSpreadRatio ?? 0.0, 1.0)
        XCTAssertFalse(detector.hasTriggeredInCurrentSequence)
    }
}
