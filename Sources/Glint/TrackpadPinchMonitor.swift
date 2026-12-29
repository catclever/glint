import AppKit
import Foundation
import GlintCore

/// Shared AppKit indirect-trackpad touch bridge feeding `ThreeFingerTapDetector`
/// to recognize crisp three-finger trackpad taps to close Mode A and Mode B panels.
@MainActor
final class TrackpadPinchMonitor {
    private static let isTelemetryEnabled: Bool = ProcessInfo.processInfo.environment["GLINT_PINCH_DEBUG"] == "1"
    private static let logFileURL = URL(fileURLWithPath: "/tmp/glint_pinch.log")
    private static let ignoredNotKeyThrottleInterval: TimeInterval = 0.60

    private var detector = ThreeFingerTapDetector()
    private var hasLoggedThreeFingerInSequence: Bool = false
    private var sequenceFirstTimestamp: TimeInterval?
    private var threeFingerFirstTimestamp: TimeInterval?
    private var lastIgnoredNotKeyLogTimestamp: TimeInterval?

    var onPinchClose: (@MainActor () -> Void)?

    /// Enables indirect trackpad touch delivery (`allowedTouchTypes = [.indirect]`) recursively across
    /// `rootView` and all existing subviews so `WKWebView` and its internal `WKFlippedView`/`WKContentView`
    /// forward three-finger touch frames through `NSWindow.sendEvent(_:)`.
    static func enableIndirectTouchesRecursively(on rootView: NSView) {
        rootView.allowedTouchTypes.insert(.indirect)
        rootView.wantsRestingTouches = false
        for subview in rootView.subviews {
            enableIndirectTouchesRecursively(on: subview)
        }
    }

    /// Clears all gesture baseline, cooldown, telemetry timestamps, and taint state.
    func reset() {
        detector.reset()
        hasLoggedThreeFingerInSequence = false
        sequenceFirstTimestamp = nil
        threeFingerFirstTimestamp = nil
        lastIgnoredNotKeyLogTimestamp = nil
    }

    /*
     * [Bug Fix — Duration & Non-Key Focus Telemetry for 3-Finger Tap Diagnostics]
     * 1. Problem Fixed: `/tmp/glint_pinch.log` previously omitted gesture duration (`dur`) and dropped
     *    non-key `.gesture` frames silently, making focus-loss and threshold tuning difficult to verify.
     * 2. Resolution Logic: Track `sequenceFirstTimestamp` and `threeFingerFirstTimestamp` to log `dur=%.3fs`
     *    (and `total=%.3fs`) on both `TAPPED_3F` and `REJECTED(...)` lines, and emit a single throttled
     *    `IGNORED_NOT_KEY touches=N` line whenever `!isPanelKey` receives a `.gesture` with >= 2 indirect touches.
     * 3. Caveats for Subsequent Development: Clear timestamp trackers on lift-off and `reset()` so stale
     *    timestamps from an aborted sequence never bleed into the next tap's telemetry.
     */
    /*
     * [Bug Fix — Gate Trackpad Pinch Telemetry Behind GLINT_PINCH_DEBUG]
     * 1. Problem Fixed: Unconditional `touches(matching: .touching, in: nil)` on unfocused `.gesture`
     *    events and synchronous disk writes to `/tmp/glint_pinch.log` added unnecessary allocations and
     *    main-thread I/O during normal trackpad interaction.
     * 2. Resolution Logic: Gate both the `!isPanelKey` `.gesture` touch-counting block and `logTelemetry(...)`
     *    behind `Self.isTelemetryEnabled` (`GLINT_PINCH_DEBUG == "1"`).
     * 3. Caveats for Subsequent Development: Keep `enableIndirectTouchesRecursively(on:)` untouched so
     *    three-finger tap detection on `WKWebView` remains unaffected.
     */
    /// Processes incoming `NSEvent`s from `NSWindow.sendEvent(_:)` when the owning panel is active and key.
    func handle(event: NSEvent, isPanelKey: Bool, panelLabel: String) {
        guard isPanelKey else {
            if detector.isSequenceActive {
                detector.reset()
                hasLoggedThreeFingerInSequence = false
                sequenceFirstTimestamp = nil
                threeFingerFirstTimestamp = nil
            }
            if Self.isTelemetryEnabled, event.type == .gesture {
                let indirectCount = event.touches(matching: .touching, in: nil).reduce(into: 0) { count, touch in
                    if touch.type == .indirect {
                        count += 1
                    }
                }
                if indirectCount >= 2 {
                    let now = event.timestamp
                    let shouldLog = lastIgnoredNotKeyLogTimestamp.map {
                        (now - $0) >= Self.ignoredNotKeyThrottleInterval
                    } ?? true
                    if shouldLog {
                        lastIgnoredNotKeyLogTimestamp = now
                        logTelemetry(
                            panelLabel: panelLabel,
                            eventTypeRawValue: event.type.rawValue,
                            touchCount: indirectCount,
                            detail: "IGNORED_NOT_KEY touches=\(indirectCount)"
                        )
                    }
                }
            }
            return
        }

        lastIgnoredNotKeyLogTimestamp = nil
        let eventType = event.type

        // Taint any active touch sequence when AppKit recognizes concurrent scroll, zoom, swipe,
        // rotate, or drag events so they cannot masquerade as a clean 3-finger tap.
        if eventType == .scrollWheel
            || eventType == .magnify
            || eventType == .swipe
            || eventType == .rotate
            || eventType == .leftMouseDragged {
            detector.markInterference()
            return
        }

        guard eventType == .gesture || eventType == .endGesture else {
            return
        }

        let points: [TrackpadTouchPoint]
        if eventType == .gesture {
            let rawTouches = event.touches(matching: .touching, in: nil)
            points = rawTouches.compactMap { touch in
                guard touch.type == .indirect else { return nil }
                let touchID = ObjectIdentifier(touch.identity as AnyObject).hashValue
                return TrackpadTouchPoint(
                    id: touchID,
                    x: Double(touch.normalizedPosition.x),
                    y: Double(touch.normalizedPosition.y)
                )
            }
        } else {
            // `.endGesture` signals gesture completion; pass empty touches without calling `touches(matching:in:)`.
            points = []
        }

        if !points.isEmpty {
            if sequenceFirstTimestamp == nil {
                sequenceFirstTimestamp = event.timestamp
            }
            if points.count == 3 && threeFingerFirstTimestamp == nil {
                threeFingerFirstTimestamp = event.timestamp
            }
        }

        let previousMaxTouches = detector.maxTouchCountInSequence
        let result = detector.process(touches: points, timestamp: event.timestamp)

        if result == .tapped {
            let dur = threeFingerFirstTimestamp.map { max(0.0, event.timestamp - $0) } ?? 0.0
            let totalDur = sequenceFirstTimestamp.map { max(0.0, event.timestamp - $0) } ?? dur
            hasLoggedThreeFingerInSequence = false
            sequenceFirstTimestamp = nil
            threeFingerFirstTimestamp = nil

            let detail = String(
                format: "TAPPED_3F dur=%.3fs total=%.3fs drift=%.4f spread=%.4f",
                dur,
                totalDur,
                detector.lastObservedCentroidDrift,
                detector.lastObservedSpreadDelta
            )
            logTelemetry(
                panelLabel: panelLabel,
                eventTypeRawValue: eventType.rawValue,
                touchCount: points.count,
                detail: detail
            )
            Task { @MainActor [weak self] in
                self?.onPinchClose?()
            }
            return
        }

        if points.isEmpty {
            let dur = threeFingerFirstTimestamp.map { max(0.0, event.timestamp - $0) } ?? 0.0
            let totalDur = sequenceFirstTimestamp.map { max(0.0, event.timestamp - $0) } ?? dur
            hasLoggedThreeFingerInSequence = false
            sequenceFirstTimestamp = nil
            threeFingerFirstTimestamp = nil

            if previousMaxTouches >= 3, let reason = detector.lastRejectReason {
                let detail = String(
                    format: "REJECTED(%@) max=%d dur=%.3fs total=%.3fs drift=%.4f spread=%.4f",
                    reason.rawValue,
                    previousMaxTouches,
                    dur,
                    totalDur,
                    detector.lastObservedCentroidDrift,
                    detector.lastObservedSpreadDelta
                )
                logTelemetry(
                    panelLabel: panelLabel,
                    eventTypeRawValue: eventType.rawValue,
                    touchCount: 0,
                    detail: detail
                )
            }
        } else if points.count == 3 && !hasLoggedThreeFingerInSequence {
            hasLoggedThreeFingerInSequence = true
            logTelemetry(
                panelLabel: panelLabel,
                eventTypeRawValue: eventType.rawValue,
                touchCount: 3,
                detail: "TOUCH_3F"
            )
        }
    }

    // MARK: - Compact Diagnostic Logging

    private func logTelemetry(
        panelLabel: String,
        eventTypeRawValue: UInt,
        touchCount: Int,
        detail: String
    ) {
        guard Self.isTelemetryEnabled else { return }

        let timestamp = ISO8601DateFormatter.string(
            from: Date(),
            timeZone: .current,
            formatOptions: [.withInternetDateTime, .withFractionalSeconds]
        )
        let line = "\(timestamp) [\(panelLabel)] type=\(eventTypeRawValue) touches=\(touchCount) \(detail)\n"

        guard let data = line.data(using: .utf8) else { return }
        let path = Self.logFileURL.path
        if FileManager.default.fileExists(atPath: path) {
            if let handle = try? FileHandle(forWritingTo: Self.logFileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            }
        } else {
            try? data.write(to: Self.logFileURL, options: .atomic)
        }
    }
}
