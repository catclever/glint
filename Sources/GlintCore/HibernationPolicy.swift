import Foundation

/// Lifecycle state for a Mode B tool's `WKWebView` instance.
public enum ToolLifecycleState: String, Equatable, Sendable {
    /// No `WKWebView` has been instantiated yet (or it has not been visited in this session).
    case unloaded
    /// Live `WKWebView` is mounted in memory (visible or keeping background connection alive).
    case active
    /// `WKWebView` was released to reclaim RAM while preserving `WKWebsiteDataStore` session & last URL.
    case hibernated
}

/// Immutable point-in-time snapshot used by `HibernationPolicy` to evaluate eviction and App Nap suppression.
public struct ToolActivitySnapshot: Equatable, Sendable {
    public let toolID: String
    public let state: ToolLifecycleState
    public let isCurrentlyVisibleOnScreen: Bool
    public let pinned: Bool
    public let hibernateAfterMinutes: Int
    public let idleSince: Date?

    public init(
        toolID: String,
        state: ToolLifecycleState,
        isCurrentlyVisibleOnScreen: Bool,
        pinned: Bool,
        hibernateAfterMinutes: Int,
        idleSince: Date? = nil
    ) {
        self.toolID = toolID
        self.state = state
        self.isCurrentlyVisibleOnScreen = isCurrentlyVisibleOnScreen
        self.pinned = pinned
        self.hibernateAfterMinutes = hibernateAfterMinutes
        self.idleSince = idleSince
    }
}

/// Pure policy evaluating which background Mode B tool WebViews should hibernate and when App Nap must be suppressed.
public enum HibernationPolicy {
    /// Default inactivity timeout in minutes before an unpinned, offscreen WebView hibernates.
    public static let defaultHibernateMinutes: Int = 5

    /// Standard hibernation interval presets exposed in tool context menus (`0` disables hibernation).
    public static let presetMinutes: [Int] = [5, 15, 30, 60, 0]

    /// Returns tool IDs (in input order) eligible for memory reclamation at `now`.
    ///
    /// A tool is eligible iff:
    /// - `state == .active`
    /// - `!isCurrentlyVisibleOnScreen`
    /// - `!pinned`
    /// - `hibernateAfterMinutes > 0`
    /// - `idleSince != nil` and `now.timeIntervalSince(idleSince) >= threshold`
    public static func toolsToHibernate(
        snapshots: [ToolActivitySnapshot],
        now: Date,
        idleSecondsOverride: TimeInterval? = nil
    ) -> [String] {
        snapshots.compactMap { snapshot in
            guard snapshot.state == .active,
                  !snapshot.isCurrentlyVisibleOnScreen,
                  !snapshot.pinned,
                  snapshot.hibernateAfterMinutes > 0,
                  let idleSince = snapshot.idleSince else {
                return nil
            }

            let threshold = idleSecondsOverride ?? TimeInterval(snapshot.hibernateAfterMinutes * 60)
            guard now.timeIntervalSince(idleSince) >= threshold else {
                return nil
            }
            return snapshot.toolID
        }
    }

    /// Returns `true` when at least one tool has a live `.active` WebView within its normal
    /// hibernation cycle (or is pinned), so macOS App Nap stays suppressed (`beginActivity`) and
    /// background connections/state remain responsive, releasing automatically once all unpinned tools
    /// hibernate on schedule.
    public static func requiresAppNapSuppression(snapshots: [ToolActivitySnapshot]) -> Bool {
        snapshots.contains { $0.state == .active }
    }
}
