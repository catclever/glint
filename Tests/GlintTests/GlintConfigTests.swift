import AppKit
import Foundation
import XCTest
@testable import GlintCore

final class GlintConfigTests: XCTestCase {

    // MARK: - Mode B GlintTheme Tokens & Frame Helpers

    func testModeBDesignTokensMatchSpecification() {
        XCTAssertEqual(GlintTheme.toolRailWidth, 44.0)
        XCTAssertEqual(GlintTheme.defaultToolWebWidth, 1036.0)
        XCTAssertEqual(GlintTheme.defaultToolWindowWidth, 1080.0)
        XCTAssertEqual(GlintTheme.defaultToolWindowHeight, 820.0)
        XCTAssertEqual(GlintTheme.minToolWindowSize, NSSize(width: 460.0, height: 420.0))
        XCTAssertEqual(GlintTheme.toolWindowHeightRatio, 0.88)
        XCTAssertEqual(GlintTheme.toolWindowEdgeMargin, 12.0)

        let amberBorder = GlintTheme.pulseAmberBorder.usingColorSpace(.sRGB)
        XCTAssertNotNil(amberBorder)
        XCTAssertEqual(amberBorder?.redComponent ?? 0.0, 245.0 / 255.0, accuracy: 0.002)
        XCTAssertEqual(amberBorder?.greenComponent ?? 0.0, 158.0 / 255.0, accuracy: 0.002)
        XCTAssertEqual(amberBorder?.blueComponent ?? 0.0, 11.0 / 255.0, accuracy: 0.002)
        XCTAssertEqual(amberBorder?.alphaComponent ?? 0.0, 0.38, accuracy: 0.002)
    }

    func testInitialToolWindowFrameDocksRightAndLeftWithVerticalCentering() {
        let visibleFrame = NSRect(x: 1512.0, y: 40.0, width: 1920.0, height: 1000.0)
        let usableFrame = visibleFrame.insetBy(dx: 12.0, dy: 12.0)

        let rightFrame = GlintTheme.initialToolWindowFrame(visibleFrame: visibleFrame, edge: .right)
        XCTAssertEqual(rightFrame.width, GlintTheme.defaultToolWindowWidth)
        XCTAssertEqual(rightFrame.height, GlintTheme.defaultToolWindowHeight)
        XCTAssertEqual(rightFrame.maxX, usableFrame.maxX, accuracy: 1.0)
        XCTAssertEqual(rightFrame.midY, usableFrame.midY, accuracy: 1.0)
        XCTAssertTrue(usableFrame.contains(rightFrame))

        let leftFrame = GlintTheme.initialToolWindowFrame(
            preferredSize: NSSize(width: 500.0, height: 600.0),
            visibleFrame: visibleFrame,
            edge: .left
        )
        XCTAssertEqual(leftFrame.size, NSSize(width: 500.0, height: 600.0))
        XCTAssertEqual(leftFrame.minX, usableFrame.minX, accuracy: 1.0)
        XCTAssertEqual(leftFrame.midY, usableFrame.midY, accuracy: 1.0)
        XCTAssertTrue(usableFrame.contains(leftFrame))
    }

    func testInitialToolWindowFrameEnforcesMinAndClampsOnSmallOrEmptyScreens() {
        let normalFrame = NSRect(x: 0.0, y: 0.0, width: 1440.0, height: 900.0)
        let tooSmallPreferred = GlintTheme.initialToolWindowFrame(
            preferredSize: NSSize(width: 200.0, height: 150.0),
            visibleFrame: normalFrame,
            edge: .right
        )
        XCTAssertEqual(tooSmallPreferred.size, GlintTheme.minToolWindowSize)

        let tinyScreen = NSRect(x: 0.0, y: 0.0, width: 420.0, height: 380.0)
        let tinyClamped = GlintTheme.initialToolWindowFrame(visibleFrame: tinyScreen, edge: .left)
        XCTAssertTrue(tinyScreen.insetBy(dx: 12.0, dy: 12.0).contains(tinyClamped))

        let zeroScreen = NSRect(x: 100.0, y: 50.0, width: 0.0, height: 0.0)
        let fallback = GlintTheme.initialToolWindowFrame(visibleFrame: zeroScreen)
        XCTAssertEqual(fallback.origin, zeroScreen.origin)
        XCTAssertEqual(
            fallback.size,
            NSSize(width: GlintTheme.defaultToolWindowWidth, height: GlintTheme.defaultToolWindowHeight)
        )
    }

    func testClampedToolWindowFramePullsOffscreenRectInsideUsableFrame() {
        let visibleFrame = NSRect(x: 0.0, y: 25.0, width: 1512.0, height: 920.0)
        let usableFrame = visibleFrame.insetBy(dx: 12.0, dy: 12.0)

        let offscreenOversized = NSRect(x: -400.0, y: 1200.0, width: 2000.0, height: 2000.0)
        let clampedBig = GlintTheme.clampedToolWindowFrame(offscreenOversized, visibleFrame: visibleFrame)
        XCTAssertEqual(clampedBig.size, usableFrame.size)
        XCTAssertEqual(clampedBig.origin, usableFrame.origin)

        let undersizedOffscreen = NSRect(x: 3000.0, y: -100.0, width: 100.0, height: 100.0)
        let clampedSmall = GlintTheme.clampedToolWindowFrame(undersizedOffscreen, visibleFrame: visibleFrame)
        XCTAssertEqual(clampedSmall.size, GlintTheme.minToolWindowSize)
        XCTAssertTrue(usableFrame.contains(clampedSmall))
        XCTAssertEqual(clampedSmall.maxX, usableFrame.maxX, accuracy: 1.0)
        XCTAssertEqual(clampedSmall.minY, usableFrame.minY, accuracy: 1.0)
    }

    // MARK: - GlintConfig Decoding & Compatibility

    func testPartialConfigWithOnlyProxyUrlPreservesProxyAndFallsBackToDefaultMailDeck() throws {
        let json = Data(#"{"proxyUrl": "http://127.0.0.1:7898"}"#.utf8)
        let config = try GlintConfig.decode(from: json)

        XCTAssertEqual(config.proxyUrl, "http://127.0.0.1:7898")
        XCTAssertEqual(config.mainBrowserBundleId, BrowserHandoff.defaultMainBrowserBundleID)
        XCTAssertEqual(config.drawerEdge, .right)
        XCTAssertEqual(config.directToMainBrowserDomains, ["github.com", "linear.app"])
        XCTAssertEqual(config.authenticatedDomains, [])
        XCTAssertTrue(config.routeZenPinnedToMainBrowser)
        XCTAssertTrue(config.routeRegisteredToolsToModeB)
        XCTAssertEqual(config.globalLinkPicker, GlobalLinkPickerConfig())
        XCTAssertEqual(config.decks, [GlintConfig.defaultMailDeck])
        XCTAssertEqual(config.decks.first?.tools.map(\.id), ["gmail", "163vip", "163", "qqmail", "aliyun"])
    }

    func testConfigSupportsNestedDrawerWindowEdgeEmptyDecksFallbackAndToolDefaults() throws {
        let json = Data("""
        {
          "drawerWindow": { "edge": "left" },
          "decks": []
        }
        """.utf8)

        let config = try GlintConfig.decode(from: json)
        XCTAssertEqual(config.drawerEdge, .left)
        XCTAssertEqual(config.authenticatedDomains, [])
        XCTAssertEqual(config.decks, [GlintConfig.defaultMailDeck])

        let customDeckJSON = Data("""
        {
          "mainBrowserBundleId": "com.apple.Safari",
          "drawerEdge": "left",
          "directToMainBrowserDomains": ["github.com", "notion.so"],
          "authenticatedDomains": [" feishu.cn ", "", "  volcengine.com\\n"],
          "decks": [
            {
              "id": "work",
              "name": "办公",
              "tools": [
                {
                  "id": "slack",
                  "name": "Slack",
                  "url": "https://app.slack.com"
                }
              ]
            }
          ]
        }
        """.utf8)

        let customConfig = try GlintConfig.decode(from: customDeckJSON)
        XCTAssertEqual(customConfig.mainBrowserBundleId, "com.apple.Safari")
        XCTAssertEqual(customConfig.drawerEdge, .left)
        XCTAssertEqual(customConfig.directToMainBrowserDomains, ["github.com", "notion.so"])
        XCTAssertEqual(customConfig.authenticatedDomains, ["feishu.cn", "volcengine.com"])
        XCTAssertEqual(customConfig.decks.count, 1)
        XCTAssertEqual(customConfig.decks[0].icon, "tray.full.fill")
        XCTAssertEqual(customConfig.decks[0].tools[0].pinned, false)
        XCTAssertEqual(customConfig.decks[0].tools[0].hibernateAfterMinutes, 5)
    }

    func testConfigLoadPreservesProxyUrlEvenWhenDecksAreMalformedAndCompatibleWithProxySettings() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("glint-config-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let missingURL = tempDir.appendingPathComponent("nonexistent.json")
        XCTAssertEqual(GlintConfig.load(from: missingURL), GlintConfig.default)

        let brokenDecksURL = tempDir.appendingPathComponent("broken-decks.json")
        try #"{"proxyUrl": "socks5://127.0.0.1:7899", "authenticatedDomains": [" feishu.cn ", "  "], "decks": "not-an-array"}"#
            .write(to: brokenDecksURL, atomically: true, encoding: .utf8)
        let recovered = GlintConfig.load(from: brokenDecksURL)
        XCTAssertEqual(recovered.proxyUrl, "socks5://127.0.0.1:7899")
        XCTAssertEqual(recovered.authenticatedDomains, ["feishu.cn"])
        XCTAssertEqual(recovered.decks, [GlintConfig.defaultMailDeck])

        let validFullURL = tempDir.appendingPathComponent("config.json")
        try """
        {
          "proxyUrl": "http://127.0.0.1:7898",
          "drawerEdge": "left",
          "authenticatedDomains": ["pku.edu.cn", "feishu.cn"],
          "decks": [
            {
              "id": "mail",
              "name": "Mail",
              "tools": [
                { "id": "gmail", "name": "Gmail", "url": "https://mail.google.com", "pinned": true }
              ]
            }
          ]
        }
        """.write(to: validFullURL, atomically: true, encoding: .utf8)

        let loadedFull = GlintConfig.load(from: validFullURL)
        XCTAssertEqual(loadedFull.proxyUrl, "http://127.0.0.1:7898")
        XCTAssertEqual(loadedFull.drawerEdge, .left)
        XCTAssertEqual(loadedFull.authenticatedDomains, ["pku.edu.cn", "feishu.cn"])
        XCTAssertEqual(loadedFull.decks[0].tools[0].pinned, true)

        let proxyResolution = ProxySettings.resolve(
            configFileURL: validFullURL,
            environment: [:],
            isSystemProxyEnabled: { false },
            isLoopbackPortOpen: { _, port in port == 7898 }
        )
        XCTAssertEqual(
            proxyResolution,
            .proxy(ResolvedProxyEndpoint(scheme: .http, host: "127.0.0.1", port: 7898))
        )
    }

    func testAuthenticatedDomainsRoundTripEncodingAndDefaultBehavior() throws {
        let original = GlintConfig(
            proxyUrl: "http://127.0.0.1:7898",
            mainBrowserBundleId: "app.zen-browser.zen",
            drawerEdge: .left,
            directToMainBrowserDomains: ["github.com"],
            authenticatedDomains: ["feishu.cn", "pku.edu.cn", "docs.google.com"],
            routeZenPinnedToMainBrowser: false,
            routeRegisteredToolsToModeB: false,
            decks: [GlintConfig.defaultMailDeck]
        )

        let encoded = try JSONEncoder().encode(original)
        let decoded = try GlintConfig.decode(from: encoded)
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.authenticatedDomains, ["feishu.cn", "pku.edu.cn", "docs.google.com"])
        XCTAssertFalse(decoded.routeZenPinnedToMainBrowser)
        XCTAssertFalse(decoded.routeRegisteredToolsToModeB)
        XCTAssertEqual(GlintConfig.default.authenticatedDomains, [])
        XCTAssertTrue(GlintConfig.default.routeZenPinnedToMainBrowser)
        XCTAssertTrue(GlintConfig.default.routeRegisteredToolsToModeB)
    }

    // MARK: - Markdown Link Unwrapping & Data URLs

    func testToolResolvedURLUnwrapsMarkdownAndRejectsUnsafeSchemes() {
        let plain = GlintToolConfig(id: "g", name: "Gmail", url: "  https://mail.google.com/mail  ")
        XCTAssertEqual(plain.resolvedURL?.absoluteString, "https://mail.google.com/mail")

        let markdown = GlintToolConfig(id: "m", name: "Wiki", url: "[Swift]( https://en.wikipedia.org/wiki/Swift_(programming_language) )")
        XCTAssertEqual(markdown.resolvedURL?.absoluteString, "https://en.wikipedia.org/wiki/Swift_(programming_language)")

        let angleBracket = GlintToolConfig(id: "a", name: "Angle", url: "[Mail](<https://vip.163.com>)")
        XCTAssertEqual(angleBracket.resolvedURL?.absoluteString, "https://vip.163.com")

        let invalidURLs = [
            "javascript:alert(1)",
            "file:///etc/passwd",
            "[Bad](javascript:alert(1))",
            "https://",
            "   "
        ]
        for raw in invalidURLs {
            let tool = GlintToolConfig(id: "bad", name: "Bad", url: raw)
            XCTAssertNil(tool.resolvedURL, "Expected nil for invalid URL '\(raw)'")
        }
    }

    func testToolResolvedURLSupportsDataURLsForBespokeHTMLTools() {
        let iconFetcherRaw = "data:text/html;charset=utf-8,%3C!DOCTYPE%20html%3E%3Ctitle%3EIcon%20Fetcher%20Pro%3C%2Ftitle%3E"
        let iconFetcher = GlintToolConfig(id: "icon-fetcher", name: "Icon Fetcher Pro", url: "  \(iconFetcherRaw)  ")
        XCTAssertEqual(iconFetcher.resolvedURL?.scheme?.lowercased(), "data")
        XCTAssertEqual(iconFetcher.resolvedURL?.absoluteString, iconFetcherRaw)

        let base64Tool = GlintToolConfig(
            id: "b64",
            name: "Base64 HTML",
            url: "DATA:text/html;base64,PGgxPkljb24gRmV0Y2hlciBQcm88L2gxPg=="
        )
        XCTAssertEqual(base64Tool.resolvedURL?.scheme?.lowercased(), "data")

        let markdownWrappedData = GlintToolConfig(
            id: "md-data",
            name: "Icon Fetcher MD",
            url: "[Icon Fetcher Pro](data:text/html;charset=utf-8,%3Ch1%3EPro%3C%2Fh1%3E)"
        )
        XCTAssertEqual(
            markdownWrappedData.resolvedURL?.absoluteString,
            "data:text/html;charset=utf-8,%3Ch1%3EPro%3C%2Fh1%3E"
        )

        let invalidDataURLs = [
            "data:",
            "data:   ",
            "data:text/html",
            "data:,",
            "data:text/html;charset=utf-8,",
            "[Broken](data:text/html)"
        ]
        for raw in invalidDataURLs {
            let tool = GlintToolConfig(id: "bad-data", name: "Bad Data", url: raw)
            XCTAssertNil(tool.resolvedURL, "Expected nil for malformed data URL '\(raw)'")
        }
    }

    // MARK: - GlintProfileStore Deterministic UUIDs

    func testProfileStoreNormalizationAndDeterministicRFC4122Version5UUIDs() {
        XCTAssertNil(GlintProfileStore.normalizedProfileName(nil))
        XCTAssertNil(GlintProfileStore.normalizedProfileName("   \n "))
        XCTAssertNil(GlintProfileStore.normalizedProfileName("default"))
        XCTAssertNil(GlintProfileStore.normalizedProfileName("SHARED"))
        XCTAssertEqual(GlintProfileStore.normalizedProfileName("  Work "), "Work")

        XCTAssertEqual(GlintProfileStore.dataStoreUUID(forProfile: nil), GlintProfileStore.sharedDataStoreUUID)
        XCTAssertEqual(GlintProfileStore.dataStoreUUID(forProfile: "Default"), GlintProfileStore.sharedDataStoreUUID)
        XCTAssertEqual(GlintProfileStore.dataStoreUUID(forProfile: "shared"), GlintProfileStore.sharedDataStoreUUID)

        let work1 = GlintProfileStore.dataStoreUUID(forProfile: "Work")
        let work2 = GlintProfileStore.dataStoreUUID(forProfile: "  work\n")
        let personal = GlintProfileStore.dataStoreUUID(forProfile: "Personal")

        XCTAssertEqual(work1, work2)
        XCTAssertNotEqual(work1, personal)
        XCTAssertNotEqual(work1, GlintProfileStore.sharedDataStoreUUID)

        // Verify RFC 4122 version 5 (byte[6] high nibble == 0x5) & variant (byte[8] top 2 bits == 0b10)
        let bytes = work1.uuid
        XCTAssertEqual(bytes.6 & 0xF0, 0x50)
        XCTAssertEqual(bytes.8 & 0xC0, 0x80)
    }

    // MARK: - ToolOverridePreferences

    func testToolOverridePreferencesPrecedenceAndProfileUnion() {
        let suiteName = "dev.local.glint.tests.overrides.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = ToolOverridePreferences(userDefaults: defaults)
        let workTool = GlintToolConfig(
            id: "work-mail",
            name: "Work Mail",
            url: "https://mail.google.com",
            profile: "Work",
            pinned: false,
            hibernateAfterMinutes: 15
        )
        let sharedTool = GlintToolConfig(
            id: "qqmail",
            name: "QQ Mail",
            url: "https://mail.qq.com",
            profile: nil,
            pinned: false,
            hibernateAfterMinutes: 5
        )
        let config = GlintConfig(decks: [
            GlintDeckConfig(id: "mail", name: "Mail", tools: [workTool, sharedTool])
        ])

        // 1. Inherit baseline
        let baselineWork = prefs.effectiveSettings(for: workTool)
        XCTAssertFalse(baselineWork.pinned)
        XCTAssertEqual(baselineWork.hibernateAfterMinutes, 15)
        XCTAssertEqual(baselineWork.resolvedProfileName, "Work")
        XCTAssertEqual(baselineWork.dataStoreUUID, GlintProfileStore.dataStoreUUID(forProfile: "Work"))
        XCTAssertEqual(baselineWork.profileDisplayLabel, "Work")

        let baselineShared = prefs.effectiveSettings(for: sharedTool)
        XCTAssertNil(baselineShared.resolvedProfileName)
        XCTAssertEqual(baselineShared.dataStoreUUID, GlintProfileStore.sharedDataStoreUUID)
        XCTAssertEqual(baselineShared.profileDisplayLabel, "默认共享")

        // 2. Apply runtime overrides
        prefs.setPinned(true, for: "work-mail")
        prefs.setHibernateAfterMinutes(0, for: "work-mail")
        prefs.setProfileOverride(.shared, for: "work-mail")
        prefs.setProfileOverride(.isolated("ClientA"), for: "qqmail")
        prefs.addCustomProfile("Sandbox")

        let overriddenWork = prefs.effectiveSettings(for: workTool)
        XCTAssertTrue(overriddenWork.pinned)
        XCTAssertEqual(overriddenWork.hibernateAfterMinutes, 0)
        XCTAssertNil(overriddenWork.resolvedProfileName)
        XCTAssertEqual(overriddenWork.dataStoreUUID, GlintProfileStore.sharedDataStoreUUID)
        XCTAssertEqual(overriddenWork.profileDisplayLabel, "默认共享")

        let overriddenQQ = prefs.effectiveSettings(for: sharedTool)
        XCTAssertEqual(overriddenQQ.resolvedProfileName, "ClientA")
        XCTAssertEqual(overriddenQQ.dataStoreUUID, GlintProfileStore.dataStoreUUID(forProfile: "ClientA"))
        XCTAssertEqual(overriddenQQ.profileDisplayLabel, "ClientA")

        // Verify union of config profiles + isolated overrides + custom profiles
        XCTAssertEqual(prefs.availableProfileNames(config: config), ["ClientA", "Sandbox", "Work"])

        // 3. Revert back to inherit
        prefs.setPinned(nil, for: "work-mail")
        prefs.setHibernateAfterMinutes(nil, for: "work-mail")
        prefs.setProfileOverride(.inherit, for: "work-mail")
        let revertedWork = prefs.effectiveSettings(for: workTool)
        XCTAssertEqual(revertedWork, baselineWork)
    }

    // MARK: - GlobalLinkPickerConfig Decoding & Fallbacks

    func testGlobalLinkPickerConfigDefaultsPartialDecodeRoundTripAndBrokenDecksRecovery() throws {
        let defaultPicker = GlintConfig.default.globalLinkPicker
        XCTAssertTrue(defaultPicker.enabled)
        XCTAssertEqual(defaultPicker.modifier, "fn")
        XCTAssertTrue(defaultPicker.sanitizeURL)
        XCTAssertTrue(defaultPicker.promptAccessibilityOnLaunch)
        XCTAssertEqual(defaultPicker.intentGraceSeconds, GlobalLinkPickerConfig.defaultIntentGraceSeconds)
        XCTAssertEqual(defaultPicker.intentGraceSeconds, 3.0)

        // Partial nested globalLinkPicker object fills omitted keys with defaults and normalizes blank modifier
        let partialJSON = Data("""
        {
          "globalLinkPicker": {
            "enabled": false,
            "modifier": "   "
          }
        }
        """.utf8)
        let partialDecoded = try GlintConfig.decode(from: partialJSON)
        XCTAssertFalse(partialDecoded.globalLinkPicker.enabled)
        XCTAssertEqual(partialDecoded.globalLinkPicker.modifier, "fn")
        XCTAssertTrue(partialDecoded.globalLinkPicker.sanitizeURL)
        XCTAssertTrue(partialDecoded.globalLinkPicker.promptAccessibilityOnLaunch)
        XCTAssertEqual(partialDecoded.globalLinkPicker.intentGraceSeconds, 3.0)

        // Full custom round-trip
        let customPicker = GlobalLinkPickerConfig(
            enabled: true,
            modifier: "  option+shift ",
            sanitizeURL: false,
            promptAccessibilityOnLaunch: false,
            intentGraceSeconds: 5.0
        )
        XCTAssertEqual(customPicker.modifier, "option+shift")
        XCTAssertEqual(customPicker.intentGraceSeconds, 5.0)

        let customConfig = GlintConfig(
            proxyUrl: "http://127.0.0.1:7898",
            globalLinkPicker: customPicker,
            decks: [GlintConfig.defaultMailDeck]
        )
        let encoded = try JSONEncoder().encode(customConfig)
        let roundTripped = try GlintConfig.decode(from: encoded)
        XCTAssertEqual(roundTripped, customConfig)
        XCTAssertEqual(roundTripped.globalLinkPicker, customPicker)

        // PartialProxyFallback preserves globalLinkPicker even when decks are malformed
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("glint-picker-config-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let brokenDecksURL = tempDir.appendingPathComponent("broken-decks-picker.json")
        try """
        {
          "proxyUrl": "http://127.0.0.1:7898",
          "globalLinkPicker": {
            "enabled": true,
            "modifier": "ctrl+option",
            "sanitizeURL": false,
            "promptAccessibilityOnLaunch": false,
            "intentGraceSeconds": 4.5
          },
          "decks": "malformed"
        }
        """.write(to: brokenDecksURL, atomically: true, encoding: .utf8)

        let recovered = GlintConfig.load(from: brokenDecksURL)
        XCTAssertEqual(recovered.proxyUrl, "http://127.0.0.1:7898")
        XCTAssertEqual(
            recovered.globalLinkPicker,
            GlobalLinkPickerConfig(
                enabled: true,
                modifier: "ctrl+option",
                sanitizeURL: false,
                promptAccessibilityOnLaunch: false,
                intentGraceSeconds: 4.5
            )
        )
        XCTAssertEqual(recovered.decks, [GlintConfig.defaultMailDeck])
    }

    func testGlobalLinkPickerIntentGraceSecondsDecodingAndNormalization() throws {
        // Explicit custom value
        let customJSON = Data(#"{"globalLinkPicker": {"intentGraceSeconds": 5.0}}"#.utf8)
        XCTAssertEqual(try GlintConfig.decode(from: customJSON).globalLinkPicker.intentGraceSeconds, 5.0)

        // Explicit 0 disables grace window and survives round-trip
        let disabledJSON = Data(#"{"globalLinkPicker": {"intentGraceSeconds": 0}}"#.utf8)
        let disabledConfig = try GlintConfig.decode(from: disabledJSON)
        XCTAssertEqual(disabledConfig.globalLinkPicker.intentGraceSeconds, 0.0)
        let disabledRoundTrip = try GlintConfig.decode(from: JSONEncoder().encode(disabledConfig))
        XCTAssertEqual(disabledRoundTrip.globalLinkPicker.intentGraceSeconds, 0.0)

        // Negative value normalizes to 0.0
        let negativeJSON = Data(#"{"globalLinkPicker": {"intentGraceSeconds": -2.5}}"#.utf8)
        XCTAssertEqual(try GlintConfig.decode(from: negativeJSON).globalLinkPicker.intentGraceSeconds, 0.0)

        // Explicit null falls back to default 3.0
        let nullJSON = Data(#"{"globalLinkPicker": {"intentGraceSeconds": null}}"#.utf8)
        XCTAssertEqual(try GlintConfig.decode(from: nullJSON).globalLinkPicker.intentGraceSeconds, 3.0)

        // Omitted globalLinkPicker falls back to default 3.0
        let omittedJSON = Data(#"{}"#.utf8)
        XCTAssertEqual(try GlintConfig.decode(from: omittedJSON).globalLinkPicker.intentGraceSeconds, 3.0)

        // Direct initializer normalizes negative / NaN / infinite values to 0.0
        XCTAssertEqual(GlobalLinkPickerConfig(intentGraceSeconds: -1.0).intentGraceSeconds, 0.0)
        XCTAssertEqual(GlobalLinkPickerConfig(intentGraceSeconds: .nan).intentGraceSeconds, 0.0)
        XCTAssertEqual(GlobalLinkPickerConfig(intentGraceSeconds: .infinity).intentGraceSeconds, 0.0)
        XCTAssertEqual(GlobalLinkPickerConfig(intentGraceSeconds: -.infinity).intentGraceSeconds, 0.0)
        XCTAssertEqual(GlobalLinkPickerConfig(intentGraceSeconds: 1.5).intentGraceSeconds, 1.5)
    }
}
