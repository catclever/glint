import Foundation
import XCTest
@testable import GlintCore

final class SmartRoutingTests: XCTestCase {

    // MARK: - MozLZ4 Decompression

    func testMozLZ4DecompressesLiteralOnlyAndOverlappingRLEReferenceStreams() throws {
        // 1. Literal-only stream: "Hello, Zen!" (11 bytes)
        let literalPayload = Array("Hello, Zen!".utf8)
        var literalStream = Data(MozLZ4.magicHeader)
        literalStream.append(contentsOf: [UInt8(literalPayload.count), 0, 0, 0])
        literalStream.append(UInt8(literalPayload.count << 4))
        literalStream.append(contentsOf: literalPayload)

        let decodedLiteral = try XCTUnwrap(MozLZ4.decompress(literalStream))
        XCTAssertEqual(String(data: decodedLiteral, encoding: .utf8), "Hello, Zen!")

        // 2. Overlapping RLE back-reference stream: "ab" + 8x 'b' (offset 1) = "abbbbbbbbb" (10 bytes)
        var rleStream = Data(MozLZ4.magicHeader)
        rleStream.append(contentsOf: [10, 0, 0, 0])
        rleStream.append(contentsOf: [0x24, 0x61, 0x62, 0x01, 0x00])

        let decodedRLE = try XCTUnwrap(MozLZ4.decompress(rleStream))
        XCTAssertEqual(String(data: decodedRLE, encoding: .utf8), "abbbbbbbbb")

        // 3. Extended literal length (>= 15 bytes) via helper
        let longText = String(repeating: "glint-zen-routing-", count: 25)
        let compressedLong = makeMozLZ4LiteralFrame(Data(longText.utf8))
        let decodedLong = try XCTUnwrap(MozLZ4.decompress(compressedLong))
        XCTAssertEqual(String(data: decodedLong, encoding: .utf8), longText)
    }

    func testMozLZ4RejectsMalformedTruncatedAndOversizedPayloads() {
        // Bad magic header
        XCTAssertNil(MozLZ4.decompress(Data("notMozLz\u{05}\u{00}\u{00}\u{00}\u{50}hello".utf8)))

        // Too short header
        XCTAssertNil(MozLZ4.decompress(Data("mozLz40\0".utf8)))

        // Oversized uncompressed size header (> 64 MiB)
        var oversized = Data(MozLZ4.magicHeader)
        oversized.append(contentsOf: [0x00, 0x00, 0x00, 0x10, 0x10, 0x41])
        XCTAssertNil(MozLZ4.decompress(oversized))

        // Truncated literal payload (claims 5 bytes, only 2 provided)
        var truncated = Data(MozLZ4.magicHeader)
        truncated.append(contentsOf: [5, 0, 0, 0, 0x50, 0x61, 0x62])
        XCTAssertNil(MozLZ4.decompress(truncated))

        // Invalid back-reference offset (offset == 0 or offset > output.count)
        var badOffset = Data(MozLZ4.magicHeader)
        badOffset.append(contentsOf: [6, 0, 0, 0, 0x20, 0x61, 0x62, 0x05, 0x00])
        XCTAssertNil(MozLZ4.decompress(badOffset))
    }

    // MARK: - ZenPinnedStore Profile Discovery, Session Parsing & Caching

    func testZenProfileDiscoveryPrioritizesInstallSectionOverEmptyDefaultProfile() throws {
        let tempRoot = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let emptyDefaultDir = tempRoot.appendingPathComponent("Profiles/empty.default", isDirectory: true)
        let activeReleaseDir = tempRoot.appendingPathComponent("Profiles/active.release", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyDefaultDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: activeReleaseDir, withIntermediateDirectories: true)

        // Put a session file ONLY in active.release (and even if empty.default existed, [Install*] wins)
        let dummySession = makeMozLZ4LiteralFrame(Data(#"{"tabs":[]}"#.utf8))
        try dummySession.write(to: activeReleaseDir.appendingPathComponent("zen-sessions.jsonlz4"))

        let profilesINI = """
        [General]
        StartWithLastProfile=1
        Version=2

        [Profile0]
        Name=Default (release)
        IsRelative=1
        Path=Profiles/active.release

        [Profile1]
        Name=Default Profile
        IsRelative=1
        Path=Profiles/empty.default
        Default=1

        [Install6ED35B3CA1B5D3AF]
        Default=Profiles/active.release
        Locked=1
        """
        try profilesINI.write(to: tempRoot.appendingPathComponent("profiles.ini"), atomically: true, encoding: .utf8)

        let discovered = ZenPinnedStore.discoverProfileDirectories(in: tempRoot)
        XCTAssertEqual(discovered, [activeReleaseDir.standardizedFileURL])

        // Test fallback when profiles.ini has no [Install*] and no session in Default=1 -> scans Profiles/*
        try FileManager.default.removeItem(at: tempRoot.appendingPathComponent("profiles.ini"))
        let installsINI = """
        [6ED35B3CA1B5D3AF]
        Default=Profiles/active.release
        Locked=1
        """
        try installsINI.write(to: tempRoot.appendingPathComponent("installs.ini"), atomically: true, encoding: .utf8)
        XCTAssertEqual(ZenPinnedStore.discoverProfileDirectories(in: tempRoot), [activeReleaseDir.standardizedFileURL])

        try FileManager.default.removeItem(at: tempRoot.appendingPathComponent("installs.ini"))
        XCTAssertEqual(ZenPinnedStore.discoverProfileDirectories(in: tempRoot), [activeReleaseDir.standardizedFileURL])
    }

    func testZenSessionJSONParsingExtractsPinnedEssentialsInitialStateAndFiltersAuthHosts() {
        let sessionJSON = Data("""
        {
          "tabs": [
            {
              "pinned": true,
              "zenEssential": true,
              "zenIsEmpty": false,
              "index": 1,
              "entries": [
                { "url": "https://diaroapp.com/?page=1&sort=desc" },
                { "url": "https://diaroapp.com/old" }
              ]
            },
            {
              "pinned": true,
              "zenEssential": false,
              "zenIsEmpty": true,
              "entries": [{ "url": "about:blank" }]
            },
            {
              "pinned": true,
              "zenEssential": false,
              "zenIsEmpty": false,
              "index": 1,
              "entries": [{ "url": "https://console.tailscale.com/admin/machines" }],
              "_zenPinnedInitialState": {
                "entry": { "url": "https://login.tailscale.com/admin/machines" }
              }
            },
            {
              "pinned": true,
              "zenEssential": false,
              "zenIsEmpty": false,
              "entries": [{ "url": "https://signin.aliyun.com/login.htm" }]
            },
            {
              "pinned": true,
              "zenEssential": false,
              "zenIsEmpty": false,
              "entries": [{ "url": "https://colab.research.google.com/drive/123" }],
              "_zenPinnedInitialState": {
                "entry": { "url": "https://colab.research.google.com/" }
              }
            },
            {
              "pinned": false,
              "zenEssential": false,
              "entries": [{ "url": "https://unpinned.example.org/news" }]
            }
          ]
        }
        """.utf8)

        let entries = ZenPinnedStore.parseSessionJSON(sessionJSON)
        let urls = entries.map(\.url.absoluteString)

        XCTAssertTrue(urls.contains("https://diaroapp.com/?page=1&sort=desc"))
        XCTAssertFalse(urls.contains("https://diaroapp.com/old")) // index=1 selects first entry
        XCTAssertTrue(entries.first(where: { $0.url.host == "diaroapp.com" })?.isEssential == true)

        XCTAssertTrue(urls.contains("https://console.tailscale.com/admin/machines"))
        XCTAssertFalse(urls.contains("https://login.tailscale.com/admin/machines")) // auth host filtered
        XCTAssertFalse(urls.contains("https://signin.aliyun.com/login.htm")) // auth host filtered
        XCTAssertFalse(urls.contains("about:blank"))
        XCTAssertFalse(urls.contains("https://unpinned.example.org/news"))

        XCTAssertTrue(urls.contains("https://colab.research.google.com/drive/123"))
        XCTAssertTrue(urls.contains("https://colab.research.google.com/"))
    }

    func testZenPinnedStoreReadsRecoveryAndInvalidatesCacheWhenSessionFileChanges() throws {
        let tempRoot = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let profileDir = tempRoot.appendingPathComponent("Profiles/main.release", isDirectory: true)
        let backupDir = profileDir.appendingPathComponent("sessionstore-backups", isDirectory: true)
        try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)

        try "[InstallABC]\nDefault=Profiles/main.release\n"
            .write(to: tempRoot.appendingPathComponent("profiles.ini"), atomically: true, encoding: .utf8)

        let zenSessions1 = Data(#"{"tabs":[{"pinned":true,"zenEssential":true,"entries":[{"url":"https://diaroapp.com/"}]}]}"#.utf8)
        let recovery1 = Data(#"{"windows":[{"tabs":[{"pinned":true,"entries":[{"url":"https://openrouter.ai/"}]}]}]}"#.utf8)

        let zenFile = profileDir.appendingPathComponent("zen-sessions.jsonlz4")
        let recFile = backupDir.appendingPathComponent("recovery.jsonlz4")
        try makeMozLZ4LiteralFrame(zenSessions1).write(to: zenFile)
        try makeMozLZ4LiteralFrame(recovery1).write(to: recFile)

        let store = ZenPinnedStore(zenSupportDirectory: tempRoot)
        let initialURLs = Set(store.pinnedEntries().map(\.url.absoluteString))
        XCTAssertEqual(initialURLs, ["https://diaroapp.com/", "https://openrouter.ai/"])

        // Update zen-sessions.jsonlz4 with a new pinned URL and bump modification date to force cache invalidation
        let zenSessions2 = Data(#"{"tabs":[{"pinned":true,"entries":[{"url":"https://alist.cathouse.host/"}]}]}"#.utf8)
        try makeMozLZ4LiteralFrame(zenSessions2).write(to: zenFile)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(5)],
            ofItemAtPath: zenFile.path
        )

        let updatedURLs = Set(store.pinnedEntries().map(\.url.absoluteString))
        XCTAssertEqual(updatedURLs, ["https://alist.cathouse.host/", "https://openrouter.ai/"])
    }

    // MARK: - IncomingURLRoutingPolicy

    func testIncomingPolicyRoutesRegisteredModeBToolsZenPinnedSpecificityAndFallbacks() throws {
        let config = GlintConfig(
            mainBrowserBundleId: "app.zen-browser.zen",
            directToMainBrowserDomains: ["github.com", "linear.app"],
            authenticatedDomains: ["feishu.cn"],
            routeZenPinnedToMainBrowser: true,
            routeRegisteredToolsToModeB: true,
            decks: [
                GlintDeckConfig(
                    id: "daily",
                    name: "Daily",
                    tools: [
                        GlintToolConfig(id: "deepl", name: "DeepL", url: "https://www.deepl.com/translator"),
                        GlintToolConfig(id: "gmail", name: "Gmail", url: "https://mail.google.com"),
                        GlintToolConfig(id: "zhipu", name: "智谱", url: "https://bigmodel.cn"),
                        GlintToolConfig(
                            id: "feishu-daily",
                            name: "工作日报",
                            url: "https://rcnf8k82h6b1.feishu.cn/wiki/Zqqbw87UbiHl3akIm9PcSPlhnNc?table=1"
                        ),
                        GlintToolConfig(id: "google-tuner", name: "Tuner", url: "https://share.google/pEf3Dh96tCyu6gJum"),
                        GlintToolConfig(id: "icon-fetcher", name: "Icon Fetcher", url: "data:text/html;charset=utf-8,<h1>Hi</h1>")
                    ]
                )
            ]
        )

        let zenPinned: [ZenPinnedEntry] = [
            ZenPinnedEntry(url: try XCTUnwrap(URL(string: "https://diaroapp.com/?page=1")), isEssential: true),
            ZenPinnedEntry(url: try XCTUnwrap(URL(string: "https://172.16.51.100:8006/")), isEssential: false),
            ZenPinnedEntry(url: try XCTUnwrap(URL(string: "https://drive.google.com/drive/home")), isEssential: false),
            ZenPinnedEntry(url: try XCTUnwrap(URL(string: "https://rcnf8k82h6b1.feishu.cn/drive/home/")), isEssential: false),
            ZenPinnedEntry(url: try XCTUnwrap(URL(string: "https://bigmodel.cn/console/overview")), isEssential: false)
        ]

        // 1. Registered Mode B tool (including www. normalization) -> Mode B
        let deeplURL = try XCTUnwrap(URL(string: "https://deepl.com/translator?text=hello"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: deeplURL, config: config, zenPinnedEntries: zenPinned),
            .openInModeB(toolID: "deepl", url: deeplURL)
        )

        // 2. Subdomain isolation: mail.google.com -> Mode B; drive.google.com -> Zen; www.google.com -> Mode A Peek
        let gmailDeepLink = try XCTUnwrap(URL(string: "https://mail.google.com/mail/u/0/#inbox/abc"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: gmailDeepLink, config: config, zenPinnedEntries: zenPinned),
            .openInModeB(toolID: "gmail", url: gmailDeepLink)
        )
        let driveURL = try XCTUnwrap(URL(string: "https://drive.google.com/drive/folders/123"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: driveURL, config: config, zenPinnedEntries: zenPinned),
            .openInZenBrowser(driveURL)
        )
        let googleSearchURL = try XCTUnwrap(URL(string: "https://www.google.com/search?q=swift"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: googleSearchURL, config: config, zenPinnedEntries: zenPinned),
            .openInPeek(googleSearchURL, authenticated: false)
        )

        // 3. IP + non-default port must distinguish ports
        let pveURL = try XCTUnwrap(URL(string: "https://172.16.51.100:8006/#node"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: pveURL, config: config, zenPinnedEntries: zenPinned),
            .openInZenBrowser(pveURL)
        )
        let otherPortURL = try XCTUnwrap(URL(string: "https://172.16.51.100:9000/"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: otherPortURL, config: config, zenPinnedEntries: zenPinned),
            .openInPeek(otherPortURL, authenticated: false)
        )

        // 4. Same-host path specificity collision:
        //    - rcnf8k82h6b1.feishu.cn/drive/home/... matches Zen pinned path -> Zen Browser
        //    - rcnf8k82h6b1.feishu.cn/wiki/Zqqbw87UbiHl3akIm9PcSPlhnNc -> Mode B feishu-daily
        //    - rcnf8k82h6b1.feishu.cn/docx/other -> tie on host (both score 1), Mode B wins
        let feishuDrive = try XCTUnwrap(URL(string: "https://rcnf8k82h6b1.feishu.cn/drive/home/folder1"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: feishuDrive, config: config, zenPinnedEntries: zenPinned),
            .openInZenBrowser(feishuDrive)
        )
        let feishuWiki = try XCTUnwrap(URL(string: "https://rcnf8k82h6b1.feishu.cn/wiki/Zqqbw87UbiHl3akIm9PcSPlhnNc"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: feishuWiki, config: config, zenPinnedEntries: zenPinned),
            .openInModeB(toolID: "feishu-daily", url: feishuWiki)
        )
        let zhipuConsole = try XCTUnwrap(URL(string: "https://bigmodel.cn/console/overview/billing"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: zhipuConsole, config: config, zenPinnedEntries: zenPinned),
            .openInZenBrowser(zhipuConsole)
        )
        let zhipuHome = try XCTUnwrap(URL(string: "https://bigmodel.cn/pricing"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: zhipuHome, config: config, zenPinnedEntries: zenPinned),
            .openInModeB(toolID: "zhipu", url: zhipuHome)
        )

        // 5. Generic shortlink host pathStrictHosts ("share.google") only matches exact prefix
        let tunerURL = try XCTUnwrap(URL(string: "https://share.google/pEf3Dh96tCyu6gJum"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: tunerURL, config: config, zenPinnedEntries: zenPinned),
            .openInModeB(toolID: "google-tuner", url: tunerURL)
        )
        let unrelatedShareGoogle = try XCTUnwrap(URL(string: "https://share.google/otherRandomId"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: unrelatedShareGoogle, config: config, zenPinnedEntries: zenPinned),
            .openInPeek(unrelatedShareGoogle, authenticated: false)
        )

        // 6. directToMainBrowserDomains -> Main Browser
        let githubURL = try XCTUnwrap(URL(string: "https://github.com/apple/swift"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: githubURL, config: config, zenPinnedEntries: zenPinned),
            .openInMainBrowser(githubURL)
        )

        // 7. authenticatedDomains -> authenticated Mode A Peek
        let otherFeishuTenant = try XCTUnwrap(URL(string: "https://otherteam.feishu.cn/docx/123"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: otherFeishuTenant, config: config, zenPinnedEntries: zenPinned),
            .openInPeek(otherFeishuTenant, authenticated: true)
        )

        // 8. forcePeek bypasses Mode B & Zen pinned routing, preserving authenticatedDomains
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(
                targetURL: feishuDrive,
                config: config,
                zenPinnedEntries: zenPinned,
                forcePeek: true
            ),
            .openInPeek(feishuDrive, authenticated: true)
        )
        XCTAssertTrue(URLRouter.isForcePeekRequested(try XCTUnwrap(URL(string: "glint://peek?url=https%3A%2F%2Fdiaroapp.com&force=peek"))))
        XCTAssertTrue(URLRouter.isForcePeekRequested(try XCTUnwrap(URL(string: "glint://peek?url=https%3A%2F%2Fdiaroapp.com&force=1"))))
        XCTAssertFalse(URLRouter.isForcePeekRequested(try XCTUnwrap(URL(string: "glint://peek?url=https%3A%2F%2Fdiaroapp.com"))))

        // 9. Toggles disabled -> falls back to Mode A Peek
        let disabledConfig = GlintConfig(
            directToMainBrowserDomains: [],
            authenticatedDomains: ["feishu.cn"],
            routeZenPinnedToMainBrowser: false,
            routeRegisteredToolsToModeB: false,
            decks: config.decks
        )
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: deeplURL, config: disabledConfig, zenPinnedEntries: zenPinned),
            .openInPeek(deeplURL, authenticated: false)
        )
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: driveURL, config: disabledConfig, zenPinnedEntries: zenPinned),
            .openInPeek(driveURL, authenticated: false)
        )
    }

    func testSubTabAndEquivalenceHelpersForActiveModeBTools() throws {
        let home = try XCTUnwrap(URL(string: "https://www.deepl.com/translator/"))
        let normalizedHome = try XCTUnwrap(URL(string: "https://deepl.com/translator"))
        let deepLink = try XCTUnwrap(URL(string: "https://www.deepl.com/translator#en/zh/hello"))

        XCTAssertTrue(IncomingURLRoutingPolicy.areURLsEquivalent(home, normalizedHome))
        XCTAssertFalse(IncomingURLRoutingPolicy.shouldOpenDeepLinkInSubTab(
            incoming: normalizedHome,
            toolHome: home,
            currentMainTabURL: home
        ))
        XCTAssertTrue(IncomingURLRoutingPolicy.shouldOpenDeepLinkInSubTab(
            incoming: deepLink,
            toolHome: home,
            currentMainTabURL: home
        ))

        let rootHome = try XCTUnwrap(URL(string: "https://bigmodel.cn/"))
        let rootBare = try XCTUnwrap(URL(string: "https://bigmodel.cn"))
        XCTAssertFalse(IncomingURLRoutingPolicy.shouldOpenDeepLinkInSubTab(
            incoming: rootBare,
            toolHome: rootHome,
            currentMainTabURL: try XCTUnwrap(URL(string: "https://bigmodel.cn/usercenter"))
        ))
    }

    // MARK: - DrawerLinkPolicy Cross-Tool & Zen Pinned Popups

    func testDrawerLinkPolicyRoutesCrossToolPopupsAndZenPinnedWhileKeepingSameTabInPlace() throws {
        let gmailTool = GlintToolConfig(id: "gmail", name: "Gmail", url: "https://mail.google.com")
        let deeplTool = GlintToolConfig(id: "deepl", name: "DeepL", url: "https://www.deepl.com/translator")
        let zhipuTool = GlintToolConfig(id: "zhipu", name: "智谱", url: "https://bigmodel.cn")
        let tools = [gmailTool, deeplTool, zhipuTool]

        let zenPinned = [
            ZenPinnedEntry(url: try XCTUnwrap(URL(string: "https://diaroapp.com/")), isEssential: true),
            ZenPinnedEntry(url: try XCTUnwrap(URL(string: "https://bigmodel.cn/console/overview")), isEssential: false)
        ]

        // 1. Cross-tool popup from Gmail -> DeepL -> .openInTool("deepl", sanitized)
        let deeplTarget = try XCTUnwrap(URL(string: "https://deepl.com/translator?utm_source=gmail#en/zh/hi"))
        let cleanDeepL = try XCTUnwrap(URL(string: "https://deepl.com/translator#en/zh/hi"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: deeplTarget,
                toolHomeURL: gmailTool.resolvedURL,
                currentWebViewURL: gmailTool.resolvedURL,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: [],
                currentToolID: gmailTool.id,
                registeredTools: tools,
                zenPinnedEntries: zenPinned
            ),
            .openInTool(toolID: "deepl", cleanDeepL)
        )

        // 2. Popup from Gmail -> Zen Essential -> .openInZenBrowser
        let diaroLink = try XCTUnwrap(URL(string: "https://diaroapp.com/entry/42?utm_medium=mail"))
        let cleanDiaro = try XCTUnwrap(URL(string: "https://diaroapp.com/entry/42"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: diaroLink,
                toolHomeURL: gmailTool.resolvedURL,
                currentWebViewURL: gmailTool.resolvedURL,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: [],
                currentToolID: gmailTool.id,
                registeredTools: tools,
                zenPinnedEntries: zenPinned
            ),
            .openInZenBrowser(cleanDiaro, activate: true)
        )

        // 3. Same-tab navigation inside Zhipu (bigmodel.cn -> bigmodel.cn/console/overview) MUST stay .allowInPlace
        let zhipuConsole = try XCTUnwrap(URL(string: "https://bigmodel.cn/console/overview"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: zhipuConsole,
                toolHomeURL: zhipuTool.resolvedURL,
                currentWebViewURL: zhipuTool.resolvedURL,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: false,
                isCommandClick: false,
                directToMainBrowserDomains: [],
                currentToolID: zhipuTool.id,
                registeredTools: tools,
                zenPinnedEntries: zenPinned
            ),
            .allowInPlace
        )
    }

    func testSplitZenPinnedTargetPreservesConfiguredChromeMainBrowser() throws {
        XCTAssertEqual(BrowserHandoff.zenBrowserBundleID, "app.zen-browser.zen")
        XCTAssertEqual(BrowserHandoff.defaultMainBrowserBundleID, BrowserHandoff.zenBrowserBundleID)

        let chromeConfig = GlintConfig(
            mainBrowserBundleId: "com.google.Chrome",
            directToMainBrowserDomains: ["github.com", "linear.app"],
            authenticatedDomains: [],
            routeZenPinnedToMainBrowser: true,
            routeRegisteredToolsToModeB: true,
            decks: [
                GlintDeckConfig(
                    id: "daily",
                    name: "Daily",
                    tools: [
                        GlintToolConfig(id: "gmail", name: "Gmail", url: "https://mail.google.com"),
                        GlintToolConfig(id: "zhipu", name: "智谱", url: "https://bigmodel.cn")
                    ]
                )
            ]
        )
        let tools = chromeConfig.decks.flatMap(\.tools)
        let zenPinned: [ZenPinnedEntry] = [
            ZenPinnedEntry(url: try XCTUnwrap(URL(string: "https://diaroapp.com/")), isEssential: true),
            ZenPinnedEntry(url: try XCTUnwrap(URL(string: "https://github.com/myorg/pinned-repo")), isEssential: false),
            ZenPinnedEntry(url: try XCTUnwrap(URL(string: "https://bigmodel.cn/")), isEssential: false),
            ZenPinnedEntry(url: try XCTUnwrap(URL(string: "https://bigmodel.cn/console/overview")), isEssential: false)
        ]

        // 1. Zen pinned URL routes to Zen Browser even when mainBrowserBundleId is Chrome.
        let diaroURL = try XCTUnwrap(URL(string: "https://diaroapp.com/entry/99"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: diaroURL, config: chromeConfig, zenPinnedEntries: zenPinned),
            .openInZenBrowser(diaroURL)
        )

        // 2. directToMainBrowserDomains URL still routes to configured main browser (Chrome).
        let linearURL = try XCTUnwrap(URL(string: "https://linear.app/team/issue-1"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: linearURL, config: chromeConfig, zenPinnedEntries: zenPinned),
            .openInMainBrowser(linearURL)
        )

        // 3. URL matching BOTH a Zen pinned tab and directToMainBrowserDomains routes to Zen Browser.
        let pinnedGitHubRepo = try XCTUnwrap(URL(string: "https://github.com/myorg/pinned-repo/issues/7"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: pinnedGitHubRepo, config: chromeConfig, zenPinnedEntries: zenPinned),
            .openInZenBrowser(pinnedGitHubRepo)
        )
        let otherGitHubRepo = try XCTUnwrap(URL(string: "https://github.com/apple/swift"))
        // On non-pathStrictHosts, matchScore returns 1 for host+port matches even with a different path,
        // so any pinned github.com entry makes zenScore non-nil across github.com.
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: otherGitHubRepo, config: chromeConfig, zenPinnedEntries: zenPinned),
            .openInZenBrowser(otherGitHubRepo)
        )

        // 4. Mode B tie / higher-specificity precedence remains intact.
        let zhipuPricing = try XCTUnwrap(URL(string: "https://bigmodel.cn/pricing"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: zhipuPricing, config: chromeConfig, zenPinnedEntries: zenPinned),
            .openInModeB(toolID: "zhipu", url: zhipuPricing)
        )
        let zhipuConsole = try XCTUnwrap(URL(string: "https://bigmodel.cn/console/overview/keys"))
        XCTAssertEqual(
            IncomingURLRoutingPolicy.decide(targetURL: zhipuConsole, config: chromeConfig, zenPinnedEntries: zenPinned),
            .openInZenBrowser(zhipuConsole)
        )

        // 5. DrawerLinkPolicy popup mirrors split target: Zen pinned wins over directToMainBrowserDomains;
        //    Cmd+Click and same-tab directToMainBrowserDomains stay on .openInMainBrowser.
        let gmailHome = try XCTUnwrap(URL(string: "https://mail.google.com"))
        let dirtyPinnedGitHub = try XCTUnwrap(URL(string: "https://github.com/myorg/pinned-repo/issues/7?utm_source=mail"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: dirtyPinnedGitHub,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailHome,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: chromeConfig.directToMainBrowserDomains,
                currentToolID: "gmail",
                registeredTools: tools,
                zenPinnedEntries: zenPinned
            ),
            .openInZenBrowser(pinnedGitHubRepo, activate: true)
        )
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: otherGitHubRepo,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailHome,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: chromeConfig.directToMainBrowserDomains,
                currentToolID: "gmail",
                registeredTools: tools,
                zenPinnedEntries: zenPinned
            ),
            .openInZenBrowser(otherGitHubRepo, activate: true)
        )
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: linearURL,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailHome,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: chromeConfig.directToMainBrowserDomains,
                currentToolID: "gmail",
                registeredTools: tools,
                zenPinnedEntries: zenPinned
            ),
            .openInMainBrowser(linearURL, activate: true)
        )
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: pinnedGitHubRepo,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: false,
                isCommandClick: true,
                directToMainBrowserDomains: chromeConfig.directToMainBrowserDomains,
                currentToolID: "gmail",
                registeredTools: tools,
                zenPinnedEntries: zenPinned
            ),
            .openInMainBrowser(pinnedGitHubRepo, activate: false)
        )
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: pinnedGitHubRepo,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: false,
                isCommandClick: false,
                directToMainBrowserDomains: chromeConfig.directToMainBrowserDomains,
                currentToolID: "gmail",
                registeredTools: tools,
                zenPinnedEntries: zenPinned
            ),
            .openInMainBrowser(pinnedGitHubRepo, activate: true)
        )
    }

    // MARK: - Helpers

    private func makeTemporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("glint-smart-routing-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Encodes `payload` into a valid `mozLz40\0` stream using pure literal runs.
    private func makeMozLZ4LiteralFrame(_ payload: Data) -> Data {
        var out = Data(MozLZ4.magicHeader)
        let size = UInt32(payload.count)
        out.append(UInt8(size & 0xFF))
        out.append(UInt8((size >> 8) & 0xFF))
        out.append(UInt8((size >> 16) & 0xFF))
        out.append(UInt8((size >> 24) & 0xFF))

        if payload.isEmpty {
            return out
        }

        if payload.count < 15 {
            out.append(UInt8(payload.count << 4))
        } else {
            out.append(0xF0)
            var remaining = payload.count - 15
            while remaining >= 255 {
                out.append(255)
                remaining -= 255
            }
            out.append(UInt8(remaining))
        }
        out.append(payload)
        return out
    }
}
