import AppKit
import Foundation
import XCTest
@testable import GlintCore

final class GlintThemeTests: XCTestCase {

    // MARK: - Design Token Constants

    func testDesignTokenMetricsMatchSpecification() {
        XCTAssertEqual(GlintTheme.cornerRadius, 14.0)
        XCTAssertEqual(GlintTheme.peekHeaderHeight, 28.0)
        XCTAssertEqual(GlintTheme.progressBarHeight, 1.5)
        XCTAssertEqual(GlintTheme.defaultPeekSize, NSSize(width: 800.0, height: 540.0))
        XCTAssertEqual(GlintTheme.minPeekSize, NSSize(width: 520.0, height: 380.0))

        // Mode B right-anchored desktop landscape tokens
        XCTAssertEqual(GlintTheme.toolRailWidth, 44.0)
        XCTAssertEqual(GlintTheme.defaultToolWebWidth, 1036.0)
        XCTAssertEqual(GlintTheme.defaultToolWindowWidth, 1080.0)
        XCTAssertEqual(GlintTheme.defaultToolWindowHeight, 820.0)
        XCTAssertEqual(GlintTheme.toolRailWidth + GlintTheme.defaultToolWebWidth, GlintTheme.defaultToolWindowWidth)
        XCTAssertEqual(GlintTheme.toolWindowHeightRatio, 0.88)
        XCTAssertEqual(GlintTheme.toolWindowEdgeMargin, 12.0)
    }

    // MARK: - HTTPS Detection

    func testIsSecureHTTPSRecognizesSchemeCaseInsensitively() throws {
        XCTAssertTrue(GlintTheme.isSecureHTTPS(try XCTUnwrap(URL(string: "https://example.com/path"))))
        XCTAssertTrue(GlintTheme.isSecureHTTPS(try XCTUnwrap(URL(string: "HTTPS://docs.swift.org"))))

        XCTAssertFalse(GlintTheme.isSecureHTTPS(try XCTUnwrap(URL(string: "http://example.com/path"))))
        XCTAssertFalse(GlintTheme.isSecureHTTPS(try XCTUnwrap(URL(string: "glint://peek?url=https%3A%2F%2Fexample.com"))))
        XCTAssertFalse(GlintTheme.isSecureHTTPS(try XCTUnwrap(URL(string: "file:///tmp/index.html"))))
    }

    // MARK: - Display Host Formatting

    func testDisplayHostStripsLeadingWWWAndNormalizesCase() throws {
        let wwwURL = try XCTUnwrap(URL(string: "https://WWW.GitHub.com/apple/swift"))
        XCTAssertEqual(GlintTheme.displayHost(for: wwwURL), "github.com")

        let subdomainURL = try XCTUnwrap(URL(string: "https://news.ycombinator.com/item?id=42"))
        XCTAssertEqual(GlintTheme.displayHost(for: subdomainURL), "news.ycombinator.com")
    }

    func testDisplayHostPreservesNonDefaultPortAndOmitsStandardPorts() throws {
        let localDevURL = try XCTUnwrap(URL(string: "http://localhost:5173/docs/intro"))
        XCTAssertEqual(GlintTheme.displayHost(for: localDevURL), "localhost:5173")

        let defaultHTTPSPortURL = try XCTUnwrap(URL(string: "https://www.example.com:443/secure"))
        XCTAssertEqual(GlintTheme.displayHost(for: defaultHTTPSPortURL), "example.com")

        let defaultHTTPPortURL = try XCTUnwrap(URL(string: "http://example.com:80/plain"))
        XCTAssertEqual(GlintTheme.displayHost(for: defaultHTTPPortURL), "example.com")
    }

    // MARK: - Initial Peek Frame Geometry (Mode A)

    func testInitialPeekFrameBiasesUpperRightCorner() {
        let visibleFrame = NSRect(x: 0.0, y: 25.0, width: 1512.0, height: 920.0)
        let frame = GlintTheme.initialPeekFrame(
            preferredSize: GlintTheme.defaultPeekSize,
            visibleFrame: visibleFrame
        )

        XCTAssertEqual(frame.size.width, GlintTheme.defaultPeekSize.width, accuracy: 1.0)
        XCTAssertEqual(frame.size.height, GlintTheme.defaultPeekSize.height, accuracy: 1.0)
        XCTAssertTrue(visibleFrame.contains(frame))
        // Right-biased: panel center should be well right of screen center
        XCTAssertGreaterThan(frame.midX, visibleFrame.midX)
        // Upper-biased: panel center should be well above screen center
        XCTAssertGreaterThan(frame.midY, visibleFrame.midY)
    }

    func testInitialPeekFrameRespectsSecondaryScreenNonZeroOrigin() {
        let secondaryVisibleFrame = NSRect(x: 1512.0, y: 40.0, width: 1920.0, height: 1040.0)
        let frame = GlintTheme.initialPeekFrame(
            preferredSize: NSSize(width: 1000.0, height: 760.0),
            visibleFrame: secondaryVisibleFrame
        )

        XCTAssertEqual(frame.size, NSSize(width: 1000.0, height: 760.0))
        XCTAssertTrue(secondaryVisibleFrame.contains(frame))
        XCTAssertGreaterThan(frame.midX, secondaryVisibleFrame.midX)
        XCTAssertGreaterThan(frame.midY, secondaryVisibleFrame.midY)
    }

    func testInitialPeekFrameClampsOversizedWindowToSmallVisibleFrameWithMargins() {
        let smallScreen = NSRect(x: 0.0, y: 0.0, width: 800.0, height: 600.0)
        let frame = GlintTheme.initialPeekFrame(
            preferredSize: NSSize(width: 1400.0, height: 1000.0),
            visibleFrame: smallScreen
        )

        XCTAssertTrue(smallScreen.contains(frame))
        XCTAssertEqual(frame.width, 800.0 - GlintTheme.peekScreenMargin * 2.0, accuracy: 1.0)
        XCTAssertEqual(frame.height, 600.0 - GlintTheme.peekScreenMargin * 2.0, accuracy: 1.0)
    }

    func testInitialPeekFrameEnforcesMinPeekSizeAndStillClampsOnTinyScreens() {
        let roomyScreen = NSRect(x: 0.0, y: 0.0, width: 1440.0, height: 900.0)
        let enforcedMinFrame = GlintTheme.initialPeekFrame(
            preferredSize: NSSize(width: 200.0, height: 150.0),
            visibleFrame: roomyScreen
        )
        XCTAssertEqual(enforcedMinFrame.size, GlintTheme.minPeekSize)

        let tinyScreen = NSRect(x: 0.0, y: 0.0, width: 480.0, height: 320.0)
        let tinyClampedFrame = GlintTheme.initialPeekFrame(
            preferredSize: GlintTheme.defaultPeekSize,
            visibleFrame: tinyScreen
        )
        XCTAssertTrue(tinyScreen.contains(tinyClampedFrame))
    }

    // MARK: - Mode B Right-Anchored Desktop Landscape Geometry

    func testInitialToolWindowFrameUsesRightAnchoredLandscapeDefaultOnLargeDisplay() {
        let largeDisplay = NSRect(x: 0.0, y: 0.0, width: 2056.0, height: 1290.0)
        let usableFrame = largeDisplay.insetBy(dx: GlintTheme.toolWindowEdgeMargin, dy: GlintTheme.toolWindowEdgeMargin)

        let frame = GlintTheme.initialToolWindowFrame(visibleFrame: largeDisplay, edge: .right)

        XCTAssertEqual(frame.width, 1080.0)
        XCTAssertEqual(frame.height, 820.0)
        XCTAssertEqual(frame.maxX, largeDisplay.maxX - 12.0, accuracy: 1.0)
        XCTAssertEqual(frame.midY, usableFrame.midY, accuracy: 1.0)
        XCTAssertTrue(usableFrame.contains(frame))
    }

    func testInitialToolWindowFrameSupportsLeftEdgeAnchoringAndClampsOnSmallerDisplays() {
        let largeDisplay = NSRect(x: 0.0, y: 25.0, width: 2056.0, height: 1265.0)
        let leftFrame = GlintTheme.initialToolWindowFrame(visibleFrame: largeDisplay, edge: .left)

        XCTAssertEqual(leftFrame.size, NSSize(width: 1080.0, height: 820.0))
        XCTAssertEqual(leftFrame.minX, largeDisplay.minX + 12.0, accuracy: 1.0)
        XCTAssertEqual(leftFrame.midY, largeDisplay.midY, accuracy: 1.0)

        // Smaller display (1440 x 800): width stays 1080, height clamps to 88% of 800 = 704
        let compactDisplay = NSRect(x: 0.0, y: 0.0, width: 1440.0, height: 800.0)
        let compactUsable = compactDisplay.insetBy(dx: 12.0, dy: 12.0)
        let compactFrame = GlintTheme.initialToolWindowFrame(visibleFrame: compactDisplay, edge: .right)

        XCTAssertEqual(compactFrame.width, 1080.0)
        XCTAssertEqual(compactFrame.height, (800.0 * GlintTheme.toolWindowHeightRatio).rounded())
        XCTAssertEqual(compactFrame.maxX, compactUsable.maxX, accuracy: 1.0)
        XCTAssertEqual(compactFrame.midY, compactUsable.midY, accuracy: 1.0)
        XCTAssertTrue(compactUsable.contains(compactFrame))

        // Narrow display (1000 x 700): clamps both width (1000 - 24 = 976) and height (700 * 0.88 = 616)
        let narrowDisplay = NSRect(x: 0.0, y: 0.0, width: 1000.0, height: 700.0)
        let narrowUsable = narrowDisplay.insetBy(dx: 12.0, dy: 12.0)
        let narrowFrame = GlintTheme.initialToolWindowFrame(visibleFrame: narrowDisplay, edge: .right)

        XCTAssertEqual(narrowFrame.width, narrowUsable.width)
        XCTAssertEqual(narrowFrame.height, (700.0 * GlintTheme.toolWindowHeightRatio).rounded())
        XCTAssertTrue(narrowUsable.contains(narrowFrame))

        // Zero-frame fallback uses landscape default (1080 x 820)
        let zeroFrame = NSRect(x: 40.0, y: 20.0, width: 0.0, height: 0.0)
        let fallback = GlintTheme.initialToolWindowFrame(visibleFrame: zeroFrame, edge: .right)
        XCTAssertEqual(fallback.origin, zeroFrame.origin)
        XCTAssertEqual(fallback.size, NSSize(width: 1080.0, height: 820.0))
    }

    // MARK: - Dynamic Live Safari User-Agent

    func testBuildSafariUserAgentValidatesDottedNumericVersionsAndFallsBackSafely() {
        let prefix = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/"
        let suffix = " Safari/605.1.15"

        XCTAssertEqual(
            GlintTheme.buildSafariUserAgent(safariShortVersion: "27.0"),
            "\(prefix)27.0\(suffix)"
        )
        XCTAssertEqual(
            GlintTheme.buildSafariUserAgent(safariShortVersion: "26.4.1"),
            "\(prefix)26.4.1\(suffix)"
        )
        XCTAssertEqual(
            GlintTheme.buildSafariUserAgent(safariShortVersion: "  27.1 \n"),
            "\(prefix)27.1\(suffix)"
        )

        let expectedFallback = "\(prefix)\(GlintTheme.fallbackSafariVersion)\(suffix)"
        for invalid in [nil, "", "   ", "invalid", ".27.0", "27.0.", "27..0", "27.0 beta", "v27.0"] as [String?] {
            XCTAssertEqual(
                GlintTheme.buildSafariUserAgent(safariShortVersion: invalid),
                expectedFallback,
                "Expected fallback UA for input: \(String(describing: invalid))"
            )
        }
    }

    func testDetectInstalledSafariVersionReadsPlistAndLiveUserAgentIsModernSafariFormat() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("glint-safari-ua-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let validPlistURL = tempDir.appendingPathComponent("Info.plist")
        let plistData = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": "27.0"],
            format: .xml,
            options: 0
        )
        try plistData.write(to: validPlistURL)
        XCTAssertEqual(GlintTheme.detectInstalledSafariVersion(plistPath: validPlistURL.path), "27.0")

        let missingPlistURL = tempDir.appendingPathComponent("Missing.plist")
        XCTAssertNil(GlintTheme.detectInstalledSafariVersion(plistPath: missingPlistURL.path))

        // Live `GlintTheme.safariUserAgent` works both inside restricted sandboxes (fallback "26.0")
        // and on live macOS hosts (e.g., Safari "27.0"), and never regresses to hardcoded "Version/17.6".
        let liveUA = GlintTheme.safariUserAgent
        let expectedPrefix = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/"
        let expectedSuffix = " Safari/605.1.15"

        XCTAssertTrue(liveUA.hasPrefix(expectedPrefix), "Unexpected UA prefix: \(liveUA)")
        XCTAssertTrue(liveUA.hasSuffix(expectedSuffix), "Unexpected UA suffix: \(liveUA)")
        XCTAssertFalse(liveUA.contains("Version/17.6"), "Live UA must not use hardcoded stale Safari 17.6: \(liveUA)")

        let versionStart = liveUA.index(liveUA.startIndex, offsetBy: expectedPrefix.count)
        let versionEnd = liveUA.index(liveUA.endIndex, offsetBy: -expectedSuffix.count)
        let resolvedVersion = String(liveUA[versionStart..<versionEnd])
        XCTAssertFalse(resolvedVersion.isEmpty)
        XCTAssertTrue(
            resolvedVersion.unicodeScalars.allSatisfy { ($0.value >= 48 && $0.value <= 57) || $0 == "." },
            "Resolved Safari version must be dotted ASCII digits, got: \(resolvedVersion)"
        )
    }
}
