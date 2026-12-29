import Foundation

/// Event emitted by `ThreeFingerTapDetector` when indirect trackpad touch frames complete.
public enum ThreeFingerTapEvent: Equatable, Sendable {
    case none
    case tapped
}

/// Diagnostic reason why a completed trackpad touch sequence did not fire a three-finger tap.
public enum ThreeFingerTapRejectReason: String, Equatable, Sendable {
    case tooFewFingers
    case taintedByExtraFingers
    case taintedByInterference
    case durationTooLong
    case centroidDrifted
    case spreadChanged
    case cooldown
}

/// Pure, `Equatable`, `Sendable` state machine recognizing a crisp three-finger trackpad tap
/// (`0 -> ... -> 3 -> ... -> 0` clean lift-off) while rejecting 1/2-finger taps/scrolls,
/// 3-finger swipes (Spaces / Mission Control), 3-finger pinch/spread changes, 4/5-finger gestures,
/// resting hands, and scroll/zoom/drag interference.
public struct ThreeFingerTapDetector: Equatable, Sendable {
    private struct Point2D: Equatable, Sendable {
        let x: Double
        let y: Double
    }

    // MARK: - Tuning Constants

    public static let maxThreeFingerDuration: TimeInterval = 0.40
    public static let maxTotalSequenceDuration: TimeInterval = 0.55
    public static let maxCentroidDrift: Double = 0.065
    public static let maxSpreadDelta: Double = 0.075
    public static let cooldownDuration: TimeInterval = 0.35

    // MARK: - Observable State (Telemetry & Testing)

    public private(set) var maxTouchCountInSequence: Int = 0
    public private(set) var currentTouchCount: Int = 0
    public private(set) var lastObservedCentroidDrift: Double = 0.0
    public private(set) var lastObservedSpreadDelta: Double = 0.0
    public private(set) var lastRejectReason: ThreeFingerTapRejectReason?

    /// Returns `true` when an indirect touch sequence is currently in progress.
    public var isSequenceActive: Bool {
        sequenceStartTime != nil || currentTouchCount > 0
    }

    // MARK: - Internal Sequence State

    private var sequenceStartTime: TimeInterval?
    private var threeFingerStartTime: TimeInterval?
    private var initialThreeCentroid: Point2D?
    private var initialThreeSpread: Double?
    private var maxObservedCentroidDrift: Double = 0.0
    private var maxObservedSpreadDelta: Double = 0.0
    private var isTaintedByExtraFingers: Bool = false
    private var isTaintedByInterference: Bool = false
    private var lastTriggerTimestamp: TimeInterval?

    public init() {}

    /// Resets all sequence state, cooldown memory, and observable diagnostics cleanly.
    public mutating func reset() {
        resetSequence()
        lastTriggerTimestamp = nil
        lastObservedCentroidDrift = 0.0
        lastObservedSpreadDelta = 0.0
        lastRejectReason = nil
    }

    /// Marks the currently active touch sequence as tainted by concurrent AppKit scroll,
    /// zoom, swipe, rotate, or drag events so it cannot trigger a tap upon lift-off.
    public mutating func markInterference() {
        if sequenceStartTime != nil || currentTouchCount > 0 {
            isTaintedByInterference = true
        }
    }

    /// Processes a single frame of indirect trackpad touches at `timestamp` and returns `.tapped`
    /// on full lift-off (`touches.isEmpty`) when the completed sequence is a clean 3-finger tap.
    public mutating func process(touches: [TrackpadTouchPoint], timestamp: TimeInterval) -> ThreeFingerTapEvent {
        if touches.isEmpty {
            guard maxTouchCountInSequence > 0 else {
                currentTouchCount = 0
                return .none
            }

            if isTaintedByExtraFingers {
                lastRejectReason = .taintedByExtraFingers
            } else if isTaintedByInterference {
                lastRejectReason = .taintedByInterference
            } else if maxTouchCountInSequence != 3 {
                lastRejectReason = .tooFewFingers
            } else if let t3 = threeFingerStartTime,
                      let tSeq = sequenceStartTime,
                      (timestamp - t3) > Self.maxThreeFingerDuration
                          || (timestamp - tSeq) > Self.maxTotalSequenceDuration {
                lastRejectReason = .durationTooLong
            } else if maxObservedCentroidDrift > Self.maxCentroidDrift {
                lastRejectReason = .centroidDrifted
            } else if maxObservedSpreadDelta > Self.maxSpreadDelta {
                lastRejectReason = .spreadChanged
            } else if let last = lastTriggerTimestamp,
                      (timestamp - last) < Self.cooldownDuration {
                lastRejectReason = .cooldown
            } else {
                lastTriggerTimestamp = timestamp
                lastRejectReason = nil
                resetSequence()
                return .tapped
            }

            resetSequence()
            return .none
        }

        if sequenceStartTime == nil {
            sequenceStartTime = timestamp
            lastObservedCentroidDrift = 0.0
            lastObservedSpreadDelta = 0.0
            lastRejectReason = nil
        }

        currentTouchCount = touches.count
        maxTouchCountInSequence = max(maxTouchCountInSequence, touches.count)

        if touches.count >= 4 {
            isTaintedByExtraFingers = true
            return .none
        }

        if touches.count == 3 && !isTaintedByExtraFingers && !isTaintedByInterference {
            let cx = touches.reduce(0.0) { $0 + $1.x } / 3.0
            let cy = touches.reduce(0.0) { $0 + $1.y } / 3.0
            let spread = touches.reduce(0.0) { $0 + hypot($1.x - cx, $1.y - cy) } / 3.0

            if threeFingerStartTime == nil {
                threeFingerStartTime = timestamp
                initialThreeCentroid = Point2D(x: cx, y: cy)
                initialThreeSpread = spread
            } else if let initC = initialThreeCentroid, let initSpread = initialThreeSpread {
                let drift = hypot(cx - initC.x, cy - initC.y)
                let spreadDelta = abs(spread - initSpread)
                maxObservedCentroidDrift = max(maxObservedCentroidDrift, drift)
                maxObservedSpreadDelta = max(maxObservedSpreadDelta, spreadDelta)
                lastObservedCentroidDrift = maxObservedCentroidDrift
                lastObservedSpreadDelta = maxObservedSpreadDelta
            }
        }

        return .none
    }

    // MARK: - Private Helpers

    /// Clears per-sequence tracking state while preserving `lastTriggerTimestamp` cooldown
    /// and the just-completed sequence's diagnostic fields (`lastObserved*`, `lastRejectReason`).
    private mutating func resetSequence() {
        sequenceStartTime = nil
        threeFingerStartTime = nil
        initialThreeCentroid = nil
        initialThreeSpread = nil
        maxTouchCountInSequence = 0
        currentTouchCount = 0
        maxObservedCentroidDrift = 0.0
        maxObservedSpreadDelta = 0.0
        isTaintedByExtraFingers = false
        isTaintedByInterference = false
    }
}
