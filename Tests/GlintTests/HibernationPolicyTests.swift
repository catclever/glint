import Foundation
import XCTest
@testable import GlintCore

final class HibernationPolicyTests: XCTestCase {

    func testDefaultPresetsAndConstants() {
        XCTAssertEqual(HibernationPolicy.defaultHibernateMinutes, 5)
        XCTAssertEqual(HibernationPolicy.presetMinutes, [5, 15, 30, 60, 0])
    }

    func testHibernatesOffscreenUnpinnedActiveToolsAtFiveMinuteBoundary() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let justBelowThreshold = ToolActivitySnapshot(
            toolID: "below",
            state: .active,
            isCurrentlyVisibleOnScreen: false,
            pinned: false,
            hibernateAfterMinutes: 5,
            idleSince: now.addingTimeInterval(-299.9)
        )
        let exactThreshold = ToolActivitySnapshot(
            toolID: "exact",
            state: .active,
            isCurrentlyVisibleOnScreen: false,
            pinned: false,
            hibernateAfterMinutes: 5,
            idleSince: now.addingTimeInterval(-300.0)
        )
        let wellPastThreshold = ToolActivitySnapshot(
            toolID: "past",
            state: .active,
            isCurrentlyVisibleOnScreen: false,
            pinned: false,
            hibernateAfterMinutes: 5,
            idleSince: now.addingTimeInterval(-600.0)
        )

        let result = HibernationPolicy.toolsToHibernate(
            snapshots: [justBelowThreshold, exactThreshold, wellPastThreshold],
            now: now
        )
        XCTAssertEqual(result, ["exact", "past"])
    }

    func testPinnedVisibleNeverHibernateAndNonActiveStatesAreImmune() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let longAgo = now.addingTimeInterval(-7200.0) // 2 hours idle

        let snapshots = [
            ToolActivitySnapshot(
                toolID: "pinned-active",
                state: .active,
                isCurrentlyVisibleOnScreen: false,
                pinned: true,
                hibernateAfterMinutes: 5,
                idleSince: longAgo
            ),
            ToolActivitySnapshot(
                toolID: "visible-active",
                state: .active,
                isCurrentlyVisibleOnScreen: true,
                pinned: false,
                hibernateAfterMinutes: 5,
                idleSince: longAgo
            ),
            ToolActivitySnapshot(
                toolID: "never-hibernate-zero",
                state: .active,
                isCurrentlyVisibleOnScreen: false,
                pinned: false,
                hibernateAfterMinutes: 0,
                idleSince: longAgo
            ),
            ToolActivitySnapshot(
                toolID: "never-hibernate-negative",
                state: .active,
                isCurrentlyVisibleOnScreen: false,
                pinned: false,
                hibernateAfterMinutes: -1,
                idleSince: longAgo
            ),
            ToolActivitySnapshot(
                toolID: "already-hibernated",
                state: .hibernated,
                isCurrentlyVisibleOnScreen: false,
                pinned: false,
                hibernateAfterMinutes: 5,
                idleSince: longAgo
            ),
            ToolActivitySnapshot(
                toolID: "unloaded",
                state: .unloaded,
                isCurrentlyVisibleOnScreen: false,
                pinned: false,
                hibernateAfterMinutes: 5,
                idleSince: longAgo
            ),
            ToolActivitySnapshot(
                toolID: "missing-idle-since",
                state: .active,
                isCurrentlyVisibleOnScreen: false,
                pinned: false,
                hibernateAfterMinutes: 5,
                idleSince: nil
            ),
            ToolActivitySnapshot(
                toolID: "eligible",
                state: .active,
                isCurrentlyVisibleOnScreen: false,
                pinned: false,
                hibernateAfterMinutes: 5,
                idleSince: longAgo
            )
        ]

        XCTAssertEqual(HibernationPolicy.toolsToHibernate(snapshots: snapshots, now: now), ["eligible"])
    }

    func testCustomTimeoutAndIdleSecondsOverride() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let fifteenMinTool = ToolActivitySnapshot(
            toolID: "fifteen",
            state: .active,
            isCurrentlyVisibleOnScreen: false,
            pinned: false,
            hibernateAfterMinutes: 15,
            idleSince: now.addingTimeInterval(-600.0) // 10 min
        )
        let fiveMinTool = ToolActivitySnapshot(
            toolID: "five",
            state: .active,
            isCurrentlyVisibleOnScreen: false,
            pinned: false,
            hibernateAfterMinutes: 5,
            idleSince: now.addingTimeInterval(-600.0) // 10 min
        )

        XCTAssertEqual(
            HibernationPolicy.toolsToHibernate(snapshots: [fifteenMinTool, fiveMinTool], now: now),
            ["five"]
        )

        // Override threshold for fast tests (e.g., 2 seconds)
        let recent = ToolActivitySnapshot(
            toolID: "recent",
            state: .active,
            isCurrentlyVisibleOnScreen: false,
            pinned: false,
            hibernateAfterMinutes: 60,
            idleSince: now.addingTimeInterval(-3.0)
        )
        XCTAssertEqual(
            HibernationPolicy.toolsToHibernate(snapshots: [recent], now: now, idleSecondsOverride: 2.0),
            ["recent"]
        )
        XCTAssertEqual(
            HibernationPolicy.toolsToHibernate(snapshots: [recent], now: now, idleSecondsOverride: 5.0),
            []
        )
    }

    func testRequiresAppNapSuppressionWhileAnyToolIsActive() {
        let unpinnedHiddenActive = ToolActivitySnapshot(
            toolID: "gmail-hidden",
            state: .active,
            isCurrentlyVisibleOnScreen: false,
            pinned: false,
            hibernateAfterMinutes: 5
        )
        let unpinnedVisibleActive = ToolActivitySnapshot(
            toolID: "gmail-visible",
            state: .active,
            isCurrentlyVisibleOnScreen: true,
            pinned: false,
            hibernateAfterMinutes: 5
        )
        let unpinnedHibernated = ToolActivitySnapshot(
            toolID: "gmail-hibernated",
            state: .hibernated,
            isCurrentlyVisibleOnScreen: false,
            pinned: false,
            hibernateAfterMinutes: 5
        )
        let unpinnedUnloaded = ToolActivitySnapshot(
            toolID: "gmail-unloaded",
            state: .unloaded,
            isCurrentlyVisibleOnScreen: false,
            pinned: false,
            hibernateAfterMinutes: 5
        )
        let pinnedUnloaded = ToolActivitySnapshot(
            toolID: "qqmail",
            state: .unloaded,
            isCurrentlyVisibleOnScreen: false,
            pinned: true,
            hibernateAfterMinutes: 5
        )
        let pinnedHibernated = ToolActivitySnapshot(
            toolID: "aliyun",
            state: .hibernated,
            isCurrentlyVisibleOnScreen: false,
            pinned: true,
            hibernateAfterMinutes: 5
        )
        let pinnedHiddenActive = ToolActivitySnapshot(
            toolID: "slack",
            state: .active,
            isCurrentlyVisibleOnScreen: false,
            pinned: true,
            hibernateAfterMinutes: 5
        )

        XCTAssertFalse(HibernationPolicy.requiresAppNapSuppression(snapshots: []))
        XCTAssertFalse(HibernationPolicy.requiresAppNapSuppression(snapshots: [pinnedUnloaded, pinnedHibernated]))
        XCTAssertTrue(HibernationPolicy.requiresAppNapSuppression(snapshots: [unpinnedHiddenActive]))
        XCTAssertTrue(HibernationPolicy.requiresAppNapSuppression(snapshots: [unpinnedVisibleActive]))
        XCTAssertTrue(HibernationPolicy.requiresAppNapSuppression(snapshots: [pinnedHiddenActive]))
        XCTAssertFalse(HibernationPolicy.requiresAppNapSuppression(snapshots: [unpinnedHibernated, unpinnedUnloaded, pinnedUnloaded, pinnedHibernated]))
    }
}
