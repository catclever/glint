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

    // MARK: - Initial Peek Frame Geometry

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
        // When clamped to full usable width, there's zero slack so position doesn't matter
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
}
