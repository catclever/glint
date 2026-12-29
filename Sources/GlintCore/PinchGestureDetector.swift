import Foundation

/// Normalized indirect trackpad touch coordinate in `[0, 1] × [0, 1]`.
public struct TrackpadTouchPoint: Equatable, Sendable {
    public let id: Int
    public let x: Double
    public let y: Double

    public init(id: Int, x: Double, y: Double) {
        self.id = id
        self.x = x
        self.y = y
    }
}

/// Event emitted by `PinchGestureDetector` as trackpad touch frames arrive.
public enum PinchGestureEvent: Equatable, Sendable {
    case none
    case pinchClosed
}

/// Pure, `Sendable` state machine recognizing a three-finger inward pinch-to-close gesture
/// on macOS indirect trackpads while rejecting 1/2-finger pinches, 4/5-finger Launchpad pinches,
/// and 3-finger parallel swipes.
public struct PinchGestureDetector: Equatable, Sendable {
    public static let minimumInitialSpread: Double = 0.07
    public static let triggerSpreadRatio: Double = 0.62
    public static let minimumSpreadReduction: Double = 0.045
    public static let maximumCentroidDrift: Double = 0.18

    public private(set) var initialSpread: Double?
    public private(set) var initialCentroid: (x: Double, y: Double)?
    public private(set) var hasTriggeredInCurrentSequence: Bool = false
    public private(set) var isTaintedByExtraFingers: Bool = false
    public private(set) var lastTouchCount: Int = 0
    public private(set) var lastSpreadRatio: Double?

    private var isTaintedByCentroidDrift: Bool = false

    public init() {}

    public static func == (lhs: PinchGestureDetector, rhs: PinchGestureDetector) -> Bool {
        lhs.initialSpread == rhs.initialSpread
            && lhs.initialCentroid?.x == rhs.initialCentroid?.x
            && lhs.initialCentroid?.y == rhs.initialCentroid?.y
            && lhs.hasTriggeredInCurrentSequence == rhs.hasTriggeredInCurrentSequence
            && lhs.isTaintedByExtraFingers == rhs.isTaintedByExtraFingers
            && lhs.lastTouchCount == rhs.lastTouchCount
            && lhs.lastSpreadRatio == rhs.lastSpreadRatio
            && lhs.isTaintedByCentroidDrift == rhs.isTaintedByCentroidDrift
    }

    /// Clears all gesture baseline, trigger, and taint state (typically upon full finger release).
    public mutating func reset() {
        initialSpread = nil
        initialCentroid = nil
        hasTriggeredInCurrentSequence = false
        isTaintedByExtraFingers = false
        lastTouchCount = 0
        lastSpreadRatio = nil
        isTaintedByCentroidDrift = false
    }

    /// Processes a single frame of indirect trackpad touches and returns `.pinchClosed`
    /// at most once per touch sequence when a clean three-finger inward pinch completes.
    public mutating func process(touches: [TrackpadTouchPoint]) -> PinchGestureEvent {
        if touches.isEmpty {
            reset()
            return .none
        }

        lastTouchCount = touches.count

        if touches.count >= 4 {
            isTaintedByExtraFingers = true
            initialSpread = nil
            initialCentroid = nil
            lastSpreadRatio = nil
            return .none
        }

        guard touches.count == 3 else {
            initialSpread = nil
            initialCentroid = nil
            lastSpreadRatio = nil
            return .none
        }

        guard !isTaintedByExtraFingers,
              !hasTriggeredInCurrentSequence,
              !isTaintedByCentroidDrift else {
            return .none
        }

        let cx = touches.reduce(0.0) { $0 + $1.x } / 3.0
        let cy = touches.reduce(0.0) { $0 + $1.y } / 3.0
        let spread = touches.reduce(0.0) { $0 + hypot($1.x - cx, $1.y - cy) } / 3.0

        guard let initSpread = initialSpread, let initC = initialCentroid else {
            if spread >= Self.minimumInitialSpread {
                initialSpread = spread
                initialCentroid = (x: cx, y: cy)
                lastSpreadRatio = 1.0
            }
            return .none
        }

        let drift = hypot(cx - initC.x, cy - initC.y)
        if drift > Self.maximumCentroidDrift {
            isTaintedByCentroidDrift = true
            initialSpread = nil
            initialCentroid = nil
            lastSpreadRatio = nil
            return .none
        }

        let ratio = spread / initSpread
        lastSpreadRatio = ratio

        if ratio <= Self.triggerSpreadRatio,
           (initSpread - spread) >= Self.minimumSpreadReduction {
            hasTriggeredInCurrentSequence = true
            return .pinchClosed
        }

        return .none
    }
}
