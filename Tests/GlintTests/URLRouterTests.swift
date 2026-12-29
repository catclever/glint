import Foundation
import XCTest
@testable import GlintCore

final class URLRouterTests: XCTestCase {

    // MARK: - Direct HTTP/HTTPS Routing & Tracking Sanitization

    func testDirectHTTPSStripsTrackingParamsAndPreservesNormalQueryAndAnchor() throws {
        let raw = try XCTUnwrap(URL(
            string: "https://example.com/articles/swift-6?id=42&utm_source=telegram&utm_medium=social&lang=zh-CN&spm=a2c6h.12873639&fbclid=IwAR99&igshid=MzRl&gclid=EAIaIQ&mc_cid=c1&mc_eid=e2#concurrency"
        ))

        let action = URLRouter.route(raw, stripTrackingParams: true)
        let expected = try XCTUnwrap(URL(
            string: "https://example.com/articles/swift-6?id=42&lang=zh-CN#concurrency"
        ))

        XCTAssertEqual(action, .peek(expected))
    }

    func testAllTrackingParamsRemovedLeavesNoTrailingQuestionMark() throws {
        let raw = try XCTUnwrap(URL(
            string: "http://blog.example.org/post?UTM_CAMPAIGN=launch&fbclid=abc123#top"
        ))

        let action = URLRouter.route(raw, stripTrackingParams: true)
        let expected = try XCTUnwrap(URL(string: "http://blog.example.org/post#top"))

        XCTAssertEqual(action, .peek(expected))
    }

    func testStripTrackingParamsDisabledPreservesOriginalQueryString() throws {
        let rawString = "https://example.com/watch?v=abc&utm_source= slack&spm=1001.2014#t=10s".replacingOccurrences(of: " ", with: "")
        let raw = try XCTUnwrap(URL(string: rawString))

        let router = URLRouter(stripTrackingParams: false)
        let action = router.route(raw)

        XCTAssertEqual(action, .peek(raw))
    }

    // MARK: - Custom Scheme glint://peek?url=...

    func testGlintPeekUnwrapsPercentEncodedURLAndSanitizesNestedQuery() throws {
        let inner = "https://news.ycombinator.com/item?id=40000000&utm_source=rss&igshid=xyz987#comment-1"
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=?+#")
        let encodedInner = try XCTUnwrap(inner.addingPercentEncoding(withAllowedCharacters: allowed))

        let glintURL = try XCTUnwrap(URL(string: "glint://peek?url=\(encodedInner)"))
        let action = URLRouter.route(glintURL, stripTrackingParams: true)
        let expected = try XCTUnwrap(URL(
            string: "https://news.ycombinator.com/item?id=40000000#comment-1"
        ))

        XCTAssertEqual(action, .peek(expected))
    }

    func testGlintPeekRespectsStripTrackingParamsFalse() throws {
        let encodedInner = "https%3A%2F%2Fexample.com%2Fdoc%3Fref%3Dkeep%26utm_medium%3Demail"
        let glintURL = try XCTUnwrap(URL(string: "glint://peek?url=\(encodedInner)"))

        let action = URLRouter.route(glintURL, stripTrackingParams: false)
        let expected = try XCTUnwrap(URL(string: "https://example.com/doc?ref=keep&utm_medium=email"))

        XCTAssertEqual(action, .peek(expected))
    }

    // MARK: - Malformed & Disallowed Payloads

    func testRejectsDisallowedSchemesAndMalformedPayloads() throws {
        let invalidInputs = [
            "javascript:alert(1)",
            "file:///etc/passwd",
            "mailto:user@example.com",
            "glint://peek?url=javascript%3Aalert(1)",
            "glint://peek?url=file%3A%2F%2F%2Fetc%2Fpasswd",
            "glint://peek?url=glint%3A%2F%2Fpeek%3Furl%3Dhttps%3A%2F%2Fexample.com",
            "glint://peek",
            "glint://peek?url=",
            "glint://other?url=https%3A%2F%2Fexample.com",
            "https://"
        ]

        for raw in invalidInputs {
            guard let url = URL(string: raw) else { continue }
            let action = URLRouter.route(url)
            if case .peek(let unexpectedURL) = action {
                XCTFail("Expected '\(raw)' to be ignored, got .peek(\(unexpectedURL))")
            }
        }
    }

    // MARK: - BrowserHandoff Verification

    @MainActor
    func testBrowserHandoffOpensZenBrowserInForegroundForPromote() throws {
        let zenURL = URL(fileURLWithPath: "/Applications/Zen.app")
        let mock = MockWorkspaceBrowserOpener(
            appsByBundleID: ["app.zen-browser.zen": zenURL]
        )
        let handoff = BrowserHandoff(workspace: mock)
        let target = try XCTUnwrap(URL(string: "https://example.com/promote"))

        let outcome = handoff.openInMainBrowser(target, activate: true)

        XCTAssertEqual(
            outcome,
            .opened(
                applicationURL: zenURL,
                bundleIdentifier: "app.zen-browser.zen",
                activated: true,
                usedFallback: false
            )
        )
        XCTAssertEqual(mock.openCalls.count, 1)
        XCTAssertEqual(mock.openCalls.first?.urls, [target])
        XCTAssertEqual(mock.openCalls.first?.applicationURL, zenURL)
        XCTAssertEqual(mock.openCalls.first?.activates, true)
    }

    @MainActor
    func testBrowserHandoffOpensZenBrowserInBackgroundForCommandClick() throws {
        let zenURL = URL(fileURLWithPath: "/Applications/Zen.app")
        let mock = MockWorkspaceBrowserOpener(
            appsByBundleID: ["app.zen-browser.zen": zenURL]
        )
        let handoff = BrowserHandoff(workspace: mock)
        let target = try XCTUnwrap(URL(string: "https://example.com/background"))

        let outcome = handoff.openInMainBrowser(target, activate: false)

        XCTAssertEqual(
            outcome,
            .opened(
                applicationURL: zenURL,
                bundleIdentifier: "app.zen-browser.zen",
                activated: false,
                usedFallback: false
            )
        )
        XCTAssertEqual(mock.openCalls.count, 1)
        XCTAssertEqual(mock.openCalls.first?.activates, false)
    }

    @MainActor
    func testBrowserHandoffFallsBackToDefaultBrowserWhenNotGlint() throws {
        let arcURL = URL(fileURLWithPath: "/Applications/Arc.app")
        let mock = MockWorkspaceBrowserOpener(
            appsByBundleID: [:],
            defaultHandlerURL: arcURL,
            bundleIDsByAppURL: [arcURL: "company.thebrowser.Browser"]
        )
        let handoff = BrowserHandoff(workspace: mock)
        let target = try XCTUnwrap(URL(string: "https://example.com/fallback"))

        let outcome = handoff.openInMainBrowser(target, activate: true)

        XCTAssertEqual(
            outcome,
            .opened(
                applicationURL: arcURL,
                bundleIdentifier: "company.thebrowser.Browser",
                activated: true,
                usedFallback: true
            )
        )
        XCTAssertEqual(mock.openCalls.count, 1)
        XCTAssertEqual(mock.openCalls.first?.applicationURL, arcURL)
    }

    @MainActor
    func testBrowserHandoffAvoidsSelfRecursionWhenDefaultBrowserIsGlint() throws {
        let glintAppURL = URL(fileURLWithPath: "/Applications/Glint.app")
        let safariAppURL = URL(fileURLWithPath: "/System/Applications/Safari.app")
        let mock = MockWorkspaceBrowserOpener(
            appsByBundleID: [
                "dev.local.glint": glintAppURL,
                "com.apple.Safari": safariAppURL
            ],
            defaultHandlerURL: glintAppURL,
            bundleIDsByAppURL: [
                glintAppURL: "dev.local.glint",
                safariAppURL: "com.apple.Safari"
            ]
        )
        let handoff = BrowserHandoff(workspace: mock)
        let target = try XCTUnwrap(URL(string: "https://example.com/no-self-loop"))

        // Case 1: Zen Browser missing and default browser is Glint -> must skip Glint and open Safari.
        let fallbackOutcome = handoff.openInMainBrowser(target, activate: true)
        XCTAssertEqual(
            fallbackOutcome,
            .opened(
                applicationURL: safariAppURL,
                bundleIdentifier: "com.apple.Safari",
                activated: true,
                usedFallback: true
            )
        )

        // Case 2: Misconfigured explicit bundleIdentifier == "dev.local.glint" -> must still skip Glint and open Safari.
        let misconfiguredOutcome = handoff.openInMainBrowser(
            target,
            bundleIdentifier: "dev.local.glint",
            activate: false
        )
        XCTAssertEqual(
            misconfiguredOutcome,
            .opened(
                applicationURL: safariAppURL,
                bundleIdentifier: "com.apple.Safari",
                activated: false,
                usedFallback: true
            )
        )

        XCTAssertEqual(mock.openCalls.count, 2)
        XCTAssertTrue(mock.openCalls.allSatisfy { $0.applicationURL == safariAppURL })
    }

    func testVeljaPromptURLBuildsEncodedDeepLinkAndRejectsNonWebURLs() throws {
        let target = try XCTUnwrap(URL(
            string: "https://example.com/search?q=swift%206&a=1+2&b=foo#section-1"
        ))
        let promptURL = try XCTUnwrap(BrowserHandoff.veljaPromptURL(for: target))

        XCTAssertEqual(promptURL.scheme, "velja")
        XCTAssertEqual(promptURL.host, "open")

        let components = try XCTUnwrap(URLComponents(url: promptURL, resolvingAgainstBaseURL: false))
        let queryItems = components.queryItems ?? []
        XCTAssertEqual(queryItems.first(where: { $0.name == "url" })?.value, target.absoluteString)
        XCTAssertTrue(queryItems.contains(where: { $0.name == "prompt" && $0.value == nil }))

        // Raw percent-encoded query must preserve `%26` / `%3D` / `%23` / `%2520` inside `url=`.
        let rawQuery = components.percentEncodedQuery ?? ""
        XCTAssertTrue(rawQuery.contains("swift%25206"))
        XCTAssertTrue(rawQuery.contains("%26a%3D1%2B2"))
        XCTAssertTrue(rawQuery.contains("%23section-1"))
        XCTAssertTrue(rawQuery.hasSuffix("&prompt"))

        XCTAssertNil(BrowserHandoff.veljaPromptURL(for: try XCTUnwrap(URL(string: "file:///tmp/test.html"))))
        XCTAssertNil(BrowserHandoff.veljaPromptURL(for: try XCTUnwrap(URL(string: "glint://peek?url=https%3A%2F%2Fexample.com"))))
        XCTAssertNil(BrowserHandoff.veljaPromptURL(for: try XCTUnwrap(URL(string: "https://"))))
    }

    @MainActor
    func testOpenInVeljaPromptLaunchesVeljaWhenInstalledAndReturnsUnavailableWhenMissing() throws {
        let veljaURL = URL(fileURLWithPath: "/Applications/Velja.app")
        let target = try XCTUnwrap(URL(string: "https://news.ycombinator.com/item?id=42&ref=glint#top"))
        let expectedPromptURL = try XCTUnwrap(BrowserHandoff.veljaPromptURL(for: target))

        let installedMock = MockWorkspaceBrowserOpener(
            appsByBundleID: [BrowserHandoff.veljaBundleID: veljaURL]
        )
        let installedHandoff = BrowserHandoff(workspace: installedMock)
        XCTAssertTrue(installedHandoff.isVeljaInstalled())

        let outcome = installedHandoff.openInVeljaPrompt(target)
        XCTAssertEqual(
            outcome,
            .opened(
                applicationURL: veljaURL,
                bundleIdentifier: BrowserHandoff.veljaBundleID,
                activated: true,
                usedFallback: false
            )
        )
        XCTAssertEqual(installedMock.openCalls.count, 1)
        XCTAssertEqual(installedMock.openCalls.first?.urls, [expectedPromptURL])
        XCTAssertEqual(installedMock.openCalls.first?.applicationURL, veljaURL)
        XCTAssertEqual(installedMock.openCalls.first?.activates, true)

        let missingMock = MockWorkspaceBrowserOpener(appsByBundleID: [:])
        let missingHandoff = BrowserHandoff(workspace: missingMock)
        XCTAssertFalse(missingHandoff.isVeljaInstalled())
        XCTAssertEqual(missingHandoff.openInVeljaPrompt(target), .unavailable)
        XCTAssertTrue(missingMock.openCalls.isEmpty)
    }

    @MainActor
    func testOpenInBrowserOpensTargetBrowserAndRejectsGlintSelf() throws {
        let glintAppURL = URL(fileURLWithPath: "/Applications/Glint.app")
        let safariAppURL = URL(fileURLWithPath: "/System/Applications/Safari.app")
        let mock = MockWorkspaceBrowserOpener(
            appsByBundleID: [:],
            bundleIDsByAppURL: [
                glintAppURL: BrowserHandoff.glintBundleID,
                safariAppURL: BrowserHandoff.safariBundleID
            ]
        )
        let handoff = BrowserHandoff(workspace: mock)
        let target = try XCTUnwrap(URL(string: "https://example.com/choose"))

        XCTAssertEqual(handoff.openInBrowser(target, applicationURL: glintAppURL, activate: true), .unavailable)
        XCTAssertTrue(mock.openCalls.isEmpty)

        let outcome = handoff.openInBrowser(target, applicationURL: safariAppURL, activate: true)
        XCTAssertEqual(
            outcome,
            .opened(
                applicationURL: safariAppURL,
                bundleIdentifier: BrowserHandoff.safariBundleID,
                activated: true,
                usedFallback: false
            )
        )
        XCTAssertEqual(mock.openCalls.count, 1)
        XCTAssertEqual(mock.openCalls.first?.urls, [target])
        XCTAssertEqual(mock.openCalls.first?.applicationURL, safariAppURL)
        XCTAssertEqual(mock.openCalls.first?.activates, true)
    }

    @MainActor
    func testAvailableExternalBrowsersFiltersGlintAndVeljaAndDeduplicates() throws {
        let glintAppURL = URL(fileURLWithPath: "/Applications/Glint.app")
        let veljaAppURL = URL(fileURLWithPath: "/Applications/Velja.app")
        let safariAppURL = URL(fileURLWithPath: "/System/Applications/Safari.app")
        let duplicateSafariURL = URL(fileURLWithPath: "/Applications/Safari.app")
        let zenAppURL = URL(fileURLWithPath: "/Applications/Zen.app")

        let mock = MockWorkspaceBrowserOpener(
            appsByBundleID: [:],
            bundleIDsByAppURL: [
                glintAppURL: BrowserHandoff.glintBundleID,
                veljaAppURL: BrowserHandoff.veljaBundleID,
                safariAppURL: BrowserHandoff.safariBundleID,
                duplicateSafariURL: BrowserHandoff.safariBundleID,
                zenAppURL: BrowserHandoff.defaultMainBrowserBundleID
            ],
            externalHandlerURLs: [glintAppURL, veljaAppURL, safariAppURL, duplicateSafariURL, zenAppURL]
        )
        let handoff = BrowserHandoff(workspace: mock)
        let target = try XCTUnwrap(URL(string: "https://example.com"))

        XCTAssertEqual(handoff.availableExternalBrowsers(for: target), [safariAppURL, zenAppURL])
    }

    @MainActor
    func testBrowserHandoffOpensChromeInBackgroundWhenConfiguredAsMainBrowser() throws {
        let chromeBundleID = "com.google.Chrome"
        let chromeURL = URL(fileURLWithPath: "/Applications/Google Chrome.app")
        let mock = MockWorkspaceBrowserOpener(
            appsByBundleID: [chromeBundleID: chromeURL]
        )
        let handoff = BrowserHandoff(workspace: mock)
        let target = try XCTUnwrap(URL(string: "https://example.com/chrome-bg"))

        let outcome = handoff.openInMainBrowser(target, bundleIdentifier: chromeBundleID, activate: false)

        XCTAssertEqual(
            outcome,
            .opened(
                applicationURL: chromeURL,
                bundleIdentifier: chromeBundleID,
                activated: false,
                usedFallback: false
            )
        )
        XCTAssertEqual(mock.openCalls.count, 1)
        XCTAssertEqual(mock.openCalls.first?.urls, [target])
        XCTAssertEqual(mock.openCalls.first?.applicationURL, chromeURL)
        XCTAssertEqual(mock.openCalls.first?.activates, false)
    }
}

// MARK: - Test Double

@MainActor
private final class MockWorkspaceBrowserOpener: WorkspaceBrowserOpening {
    struct OpenCall: Equatable {
        let urls: [URL]
        let applicationURL: URL
        let activates: Bool
    }

    private let appsByBundleID: [String: URL]
    private let defaultHandlerURL: URL?
    private let bundleIDsByAppURL: [URL: String]
    private let externalHandlerURLs: [URL]
    private(set) var openCalls: [OpenCall] = []

    init(
        appsByBundleID: [String: URL],
        defaultHandlerURL: URL? = nil,
        bundleIDsByAppURL: [URL: String] = [:],
        externalHandlerURLs: [URL] = []
    ) {
        self.appsByBundleID = appsByBundleID
        self.defaultHandlerURL = defaultHandlerURL
        self.bundleIDsByAppURL = bundleIDsByAppURL
        self.externalHandlerURLs = externalHandlerURLs
    }

    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? {
        appsByBundleID[bundleIdentifier]
    }

    func urlForApplication(toOpen url: URL) -> URL? {
        defaultHandlerURL
    }

    func bundleIdentifier(forApplicationAt applicationURL: URL) -> String? {
        bundleIDsByAppURL[applicationURL]
    }

    func urlsForApplications(toOpen url: URL) -> [URL] {
        externalHandlerURLs
    }

    func open(_ urls: [URL], withApplicationAt applicationURL: URL, activates: Bool) {
        openCalls.append(OpenCall(urls: urls, applicationURL: applicationURL, activates: activates))
    }
}
