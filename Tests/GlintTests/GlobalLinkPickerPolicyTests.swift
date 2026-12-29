import CoreGraphics
import Foundation
import XCTest
@testable import GlintCore

final class GlobalLinkPickerPolicyTests: XCTestCase {

    // MARK: - Modifier Parsing & Matching

    func testParseModifierSpecHandlesSingleCombosAliasesCaseAndInvalidFallbacks() {
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("fn"), .maskSecondaryFn)
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("  FN "), .maskSecondaryFn)
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("Function"), .maskSecondaryFn)

        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("option"), .maskAlternate)
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("ALT"), .maskAlternate)
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("opt"), .maskAlternate)

        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("control"), .maskControl)
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("Ctrl"), .maskControl)

        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("shift"), .maskShift)
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("command"), .maskCommand)
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("CMD"), .maskCommand)

        XCTAssertEqual(
            GlobalLinkPickerPolicy.parseModifierSpec("Option + Shift"),
            [.maskAlternate, .maskShift]
        )
        XCTAssertEqual(
            GlobalLinkPickerPolicy.parseModifierSpec("ctrl+cmd+fn"),
            [.maskControl, .maskCommand, .maskSecondaryFn]
        )

        // Empty / invalid / partially invalid specs safely fall back to `.maskSecondaryFn`
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec(""), .maskSecondaryFn)
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("   \n "), .maskSecondaryFn)
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("bogus"), .maskSecondaryFn)
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("cmd+bogus"), .maskSecondaryFn)
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("fn+"), .maskSecondaryFn)
        XCTAssertEqual(GlobalLinkPickerPolicy.parseModifierSpec("+option"), .maskSecondaryFn)
    }

    func testMatchesModifierFlagsIgnoresHardwareNoiseAndRejectsExtraModifiers() {
        let fnOnly = GlobalLinkPickerPolicy.parseModifierSpec("fn")

        // Exact match
        XCTAssertTrue(GlobalLinkPickerPolicy.matchesModifierFlags(.maskSecondaryFn, required: fnOnly))

        // Ignores `.maskNumericPad`, `.maskAlphaShift`, `.maskNonCoalesced`
        let fnWithHardwareNoise: CGEventFlags = [
            .maskSecondaryFn,
            .maskNumericPad,
            .maskAlphaShift,
            .maskNonCoalesced
        ]
        XCTAssertTrue(GlobalLinkPickerPolicy.matchesModifierFlags(fnWithHardwareNoise, required: fnOnly))

        // Rejects extra user modifiers such as Cmd+Fn or Option+Fn when Fn-only is configured
        XCTAssertFalse(
            GlobalLinkPickerPolicy.matchesModifierFlags([.maskSecondaryFn, .maskCommand], required: fnOnly)
        )
        XCTAssertFalse(
            GlobalLinkPickerPolicy.matchesModifierFlags([.maskSecondaryFn, .maskAlternate], required: fnOnly)
        )
        XCTAssertFalse(GlobalLinkPickerPolicy.matchesModifierFlags([], required: fnOnly))

        // Multi-modifier combo must match exactly among relevant modifiers
        let optionShift = GlobalLinkPickerPolicy.parseModifierSpec("option+shift")
        XCTAssertTrue(
            GlobalLinkPickerPolicy.matchesModifierFlags(
                [.maskAlternate, .maskShift, .maskAlphaShift],
                required: optionShift
            )
        )
        XCTAssertFalse(
            GlobalLinkPickerPolicy.matchesModifierFlags(.maskAlternate, required: optionShift)
        )
        XCTAssertFalse(
            GlobalLinkPickerPolicy.matchesModifierFlags(
                [.maskAlternate, .maskShift, .maskControl],
                required: optionShift
            )
        )

        // Empty required mask never matches
        XCTAssertFalse(GlobalLinkPickerPolicy.matchesModifierFlags(.maskSecondaryFn, required: []))
        XCTAssertFalse(GlobalLinkPickerPolicy.matchesModifierFlags([], required: []))
    }

    // MARK: - Process Eligibility

    func testIsEligibleTargetProcessExcludesSelfPIDGlintAndVelja() {
        XCTAssertFalse(
            GlobalLinkPickerPolicy.isEligibleTargetProcess(
                pid: 500,
                selfPID: 500,
                bundleIdentifier: "com.apple.Notes"
            )
        )
        XCTAssertFalse(
            GlobalLinkPickerPolicy.isEligibleTargetProcess(
                pid: 501,
                selfPID: 500,
                bundleIdentifier: BrowserHandoff.glintBundleID
            )
        )
        XCTAssertFalse(
            GlobalLinkPickerPolicy.isEligibleTargetProcess(
                pid: 501,
                selfPID: 500,
                bundleIdentifier: "  DEV.LOCAL.GLINT "
            )
        )
        XCTAssertFalse(
            GlobalLinkPickerPolicy.isEligibleTargetProcess(
                pid: 502,
                selfPID: 500,
                bundleIdentifier: BrowserHandoff.veljaBundleID
            )
        )
        XCTAssertFalse(
            GlobalLinkPickerPolicy.isEligibleTargetProcess(
                pid: 502,
                selfPID: 500,
                bundleIdentifier: "com.sindresorhus.velja"
            )
        )

        XCTAssertTrue(
            GlobalLinkPickerPolicy.isEligibleTargetProcess(
                pid: 600,
                selfPID: 500,
                bundleIdentifier: "com.google.Chrome"
            )
        )
        XCTAssertTrue(
            GlobalLinkPickerPolicy.isEligibleTargetProcess(
                pid: 601,
                selfPID: 500,
                bundleIdentifier: nil
            )
        )
    }

    // MARK: - URL Extraction & Sanitization

    func testExtractEligibleWebURLSupportsURLNSURLStringNSStringAndAppliesSanitization() {
        let trackedString = "https://example.com/article?utm_source=x&fbclid=fb1&id=42&spm=100#top"
        let expectedClean = URL(string: "https://example.com/article?id=42#top")!

        XCTAssertEqual(
            GlobalLinkPickerPolicy.extractEligibleWebURL(from: URL(string: trackedString)!, sanitize: true),
            expectedClean
        )
        XCTAssertEqual(
            GlobalLinkPickerPolicy.extractEligibleWebURL(from: NSURL(string: trackedString)!, sanitize: true),
            expectedClean
        )
        XCTAssertEqual(
            GlobalLinkPickerPolicy.extractEligibleWebURL(from: "  \(trackedString) \n", sanitize: true),
            expectedClean
        )
        XCTAssertEqual(
            GlobalLinkPickerPolicy.extractEligibleWebURL(from: NSString(string: trackedString), sanitize: true),
            expectedClean
        )

        // Preserves tracking params when `sanitize == false`
        XCTAssertEqual(
            GlobalLinkPickerPolicy.extractEligibleWebURL(from: trackedString, sanitize: false),
            URL(string: trackedString)!
        )
        XCTAssertEqual(
            GlobalLinkPickerPolicy.extractEligibleWebURL(from: "HTTP://localhost:3000/test", sanitize: true),
            URL(string: "HTTP://localhost:3000/test")!
        )

        // Rejects non-HTTP(S) schemes, missing hosts, empty values, and unsupported types
        let invalidInputs: [Any?] = [
            nil,
            "",
            "   ",
            "https://",
            "http:///path",
            "example.com/no-scheme",
            "file:///Users/example/Desktop/a.html",
            "javascript:alert(1)",
            "mailto:test@example.com",
            "data:text/html,<h1>Hi</h1>",
            "velja://open?url=https://example.com",
            URL(string: "file:///tmp/a.txt")!,
            12345,
            NSNull()
        ]
        for raw in invalidInputs {
            XCTAssertNil(GlobalLinkPickerPolicy.extractEligibleWebURL(from: raw, sanitize: true))
        }
    }

    // MARK: - AX Prewarm Bundle Classification & Role Guards

    func testAXPrewarmModeClassifiesChromiumElectronGeckoAndNativeApps() {
        let chromiumAndElectronIDs = [
            "com.google.Chrome",
            "com.google.Chrome.canary",
            "org.chromium.chromium",
            "company.thebrowser.Browser",
            "com.microsoft.edgemac",
            "com.microsoft.edgemac.Beta",
            "com.brave.Browser",
            "com.vivaldi.Vivaldi",
            "com.operasoftware.Opera",
            "com.tinyspeck.slackmacgap",
            "com.hnc.Discord",
            "com.hnc.DiscordPTB",
            "com.microsoft.VSCode",
            "com.microsoft.VSCodeInsiders",
            "notion.id",
            "com.linear",
            "md.obsidian",
            "com.figma.Desktop",
            "com.electron.lark"
        ]
        for bundleID in chromiumAndElectronIDs {
            let mode = GlobalLinkPickerPolicy.axPrewarmMode(for: bundleID)
            XCTAssertEqual(mode, .chromiumAndElectron, "Expected chromiumAndElectron for \(bundleID)")
            XCTAssertTrue(mode.enablesEnhancedUserInterface)
            XCTAssertTrue(mode.enablesManualAccessibility)
        }

        let geckoIDs = [
            "app.zen-browser.zen",
            "app.zen-browser.twilight",
            "org.mozilla.firefox",
            "org.mozilla.firefoxdeveloperedition"
        ]
        for bundleID in geckoIDs {
            let mode = GlobalLinkPickerPolicy.axPrewarmMode(for: bundleID)
            XCTAssertEqual(mode, .enhancedUserInterfaceOnly, "Expected enhancedUserInterfaceOnly for \(bundleID)")
            XCTAssertTrue(mode.enablesEnhancedUserInterface)
            XCTAssertFalse(mode.enablesManualAccessibility)
        }

        let nativeIDs: [String?] = [
            nil,
            "",
            "com.apple.Safari",
            "com.apple.mail",
            "com.apple.Notes",
            "com.apple.TextEdit",
            "com.linear-other.app"
        ]
        for bundleID in nativeIDs {
            let mode = GlobalLinkPickerPolicy.axPrewarmMode(for: bundleID)
            XCTAssertEqual(mode, .none, "Expected none for \(String(describing: bundleID))")
            XCTAssertFalse(mode.enablesEnhancedUserInterface)
            XCTAssertFalse(mode.enablesManualAccessibility)
        }
    }

    func testRoleBoundaryAndFallbackGuardsPreventImageOrPageURLFalsePositives() {
        XCTAssertTrue(GlobalLinkPickerPolicy.shouldStopAncestorWalk(atRole: "AXWebArea"))
        XCTAssertTrue(GlobalLinkPickerPolicy.shouldStopAncestorWalk(atRole: "AXWindow"))
        XCTAssertTrue(GlobalLinkPickerPolicy.shouldStopAncestorWalk(atRole: "AXScrollArea"))
        XCTAssertFalse(GlobalLinkPickerPolicy.shouldStopAncestorWalk(atRole: "AXLink"))
        XCTAssertFalse(GlobalLinkPickerPolicy.shouldStopAncestorWalk(atRole: "AXStaticText"))

        XCTAssertFalse(GlobalLinkPickerPolicy.canUseDirectURLFallback(forRole: "AXImage"))
        XCTAssertFalse(GlobalLinkPickerPolicy.canUseDirectURLFallback(forRole: "AXWebArea"))
        XCTAssertFalse(GlobalLinkPickerPolicy.canUseDirectURLFallback(forRole: "AXTextField"))
        XCTAssertFalse(GlobalLinkPickerPolicy.canUseDirectURLFallback(forRole: nil))
        XCTAssertTrue(GlobalLinkPickerPolicy.canUseDirectURLFallback(forRole: "AXStaticText"))
        XCTAssertTrue(GlobalLinkPickerPolicy.canUseDirectURLFallback(forRole: "AXButton"))
    }

    // MARK: - Intent Grace Window Policy

    func testNormalizedIntentGraceSecondsAndClickIntentActiveBoundaries() {
        XCTAssertEqual(GlobalLinkPickerPolicy.normalizedIntentGraceSeconds(-1.0), 0.0)
        XCTAssertEqual(GlobalLinkPickerPolicy.normalizedIntentGraceSeconds(0.0), 0.0)
        XCTAssertEqual(GlobalLinkPickerPolicy.normalizedIntentGraceSeconds(.nan), 0.0)
        XCTAssertEqual(GlobalLinkPickerPolicy.normalizedIntentGraceSeconds(.infinity), 0.0)
        XCTAssertEqual(GlobalLinkPickerPolicy.normalizedIntentGraceSeconds(-.infinity), 0.0)
        XCTAssertEqual(GlobalLinkPickerPolicy.normalizedIntentGraceSeconds(3.0), 3.0)
        XCTAssertEqual(GlobalLinkPickerPolicy.normalizedIntentGraceSeconds(1.5), 1.5)

        // Active inside [0, graceSeconds]
        XCTAssertTrue(GlobalLinkPickerPolicy.isClickIntentActive(elapsed: .zero, graceSeconds: 3.0))
        XCTAssertTrue(GlobalLinkPickerPolicy.isClickIntentActive(elapsed: .milliseconds(1500), graceSeconds: 3.0))
        XCTAssertTrue(GlobalLinkPickerPolicy.isClickIntentActive(elapsed: .seconds(3), graceSeconds: 3.0))

        // Inactive past boundary, negative elapsed, or disabled/invalid grace window
        XCTAssertFalse(GlobalLinkPickerPolicy.isClickIntentActive(elapsed: .milliseconds(3001), graceSeconds: 3.0))
        XCTAssertFalse(GlobalLinkPickerPolicy.isClickIntentActive(elapsed: .milliseconds(-1), graceSeconds: 3.0))
        XCTAssertFalse(GlobalLinkPickerPolicy.isClickIntentActive(elapsed: .zero, graceSeconds: 0.0))
        XCTAssertFalse(GlobalLinkPickerPolicy.isClickIntentActive(elapsed: .zero, graceSeconds: -2.0))
        XCTAssertFalse(GlobalLinkPickerPolicy.isClickIntentActive(elapsed: .milliseconds(500), graceSeconds: .nan))
        XCTAssertFalse(GlobalLinkPickerPolicy.isClickIntentActive(elapsed: .milliseconds(500), graceSeconds: .infinity))
    }
}
