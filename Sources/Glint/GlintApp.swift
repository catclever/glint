import AppKit
import CoreServices
import Foundation
import GlintCore

@MainActor
final class GlintAppDelegate: NSObject, NSApplicationDelegate {
    private let router = URLRouter()
    private let handoff = BrowserHandoff.shared
    private let zenPinnedStore = ZenPinnedStore.shared

    /*
     * [Bug Fix — Lazy Controller Allocation After `NSApplication` Initialization]
     * 1. Problem Fixed: Eagerly initializing `PeekWindowController` or `ToolWindowController` as
     *    stored properties allocates `NSPanel` and `NSVisualEffectView` before `NSApplication.shared`
     *    finishes setting up its WindowServer connection.
     * 2. Resolution Logic: Keep `peekController` and `toolWindowController` as `lazy var` and wire
     *    Mode A <-> Mode B coordination callbacks inside their lazy getters.
     * 3. Caveats for Subsequent Development: Keep all AppKit window/panel controllers `lazy` or
     *    instantiate them inside `applicationWillFinishLaunching` / `applicationDidFinishLaunching`.
     */
    private var isPeekControllerInitialized = false
    private lazy var peekController: PeekWindowController = {
        isPeekControllerInitialized = true
        let controller = PeekWindowController()
        controller.onReturnFocusToModeBIfVisible = { [weak self] in
            guard let self, self.isToolControllerInitialized else { return false }
            return self.toolWindowController.focusIfVisible()
        }
        controller.isAnySiblingWindowVisible = { [weak self] in
            guard let self, self.isToolControllerInitialized else { return false }
            return self.toolWindowController.isVisible
        }
        return controller
    }()

    private var isToolControllerInitialized = false
    private lazy var toolWindowController: ToolWindowController = {
        isToolControllerInitialized = true
        let controller = ToolWindowController()
        controller.onOpenInPeek = { [weak self] url, authenticated in
            self?.peekController.present(url: url, useSharedPersistentStore: authenticated)
        }
        controller.isAnySiblingWindowVisible = { [weak self] in
            guard let self, self.isPeekControllerInitialized else { return false }
            return self.peekController.isVisible
        }
        return controller
    }()

    private var isGlobalLinkPickerInitialized = false
    private lazy var globalLinkPickerMonitor: GlobalLinkPickerMonitor = {
        isGlobalLinkPickerInitialized = true
        return GlobalLinkPickerMonitor()
    }()

    private var didReceiveExternalLaunchURL = false
    private var lastRoutedRawURL: URL?
    private var lastRoutedTimestamp: ContinuousClock.Instant?
    private var lastReopenTimestamp: ContinuousClock.Instant?

    /*
     * [Bug Fix — Cold-Launch `kAEGetURL` & `kAEReopenApplication` AppleEvent Registration]
     * 1. Problem Fixed: When cold-launched via `open -a Glint.app "https://..."` or `glint://peek?...`,
     *    LaunchServices dispatches `kInternetEventClass` / `kAEGetURL` asynchronously near launch,
     *    while launching Glint without a URL from Alfred/Finder sends `kAEReopenApplication` on warm reopen.
     * 2. Resolution Logic: Register both `kAEGetURL` and `kAEReopenApplication` inside
     *    `applicationWillFinishLaunching(_:)`, flag `didReceiveExternalLaunchURL` on any external URL
     *    delivery, and wait 80ms in `applicationDidFinishLaunching(_:)` before presenting Mode B if no
     *    external URL arrived.
     * 3. Caveats for Subsequent Development: Never pop Mode B unconditionally in `applicationDidFinishLaunching`
     *    without the `didReceiveExternalLaunchURL` guard, otherwise cold-launch Mode A links also pop Mode B.
     */
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        Self.installStandardMainMenuIfNeeded()

        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleReopenEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEReopenApplication)
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keep Glint out of the Dock & Cmd-Tab switcher even when launched directly via CLI.
        NSApp.setActivationPolicy(.accessory)
        Self.installStandardMainMenuIfNeeded()

        let launchConfig = GlintConfig.load()
        globalLinkPickerMonitor.start(config: launchConfig.globalLinkPicker)

        let cliURLs = Self.extractLaunchURLs(from: CommandLine.arguments)
        if !cliURLs.isEmpty {
            didReceiveExternalLaunchURL = true
            routeIncomingURLs(cliURLs)
        } else {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(80))
                guard let self, !self.didReceiveExternalLaunchURL else { return }
                self.toolWindowController.presentFromLauncher()
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        globalLinkPickerMonitor.reload(config: GlintConfig.load().globalLinkPicker)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if !urls.isEmpty {
            didReceiveExternalLaunchURL = true
        }
        routeIncomingURLs(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        presentModeBFromReopen()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if isGlobalLinkPickerInitialized {
            globalLinkPickerMonitor.stop()
        }
        if isPeekControllerInitialized {
            peekController.shutdown()
        }
        if isToolControllerInitialized {
            toolWindowController.shutdown()
        }
    }

    @objc nonisolated private func handleGetURLEvent(
        _ event: NSAppleEventDescriptor,
        withReplyEvent replyEvent: NSAppleEventDescriptor
    ) {
        guard let rawURLString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !rawURLString.isEmpty,
              let url = URL(string: rawURLString) else {
            return
        }

        MainActor.assumeIsolated {
            self.didReceiveExternalLaunchURL = true
            self.routeIncomingURLs([url])
        }
    }

    @objc nonisolated private func handleReopenEvent(
        _ event: NSAppleEventDescriptor,
        withReplyEvent replyEvent: NSAppleEventDescriptor
    ) {
        MainActor.assumeIsolated {
            self.presentModeBFromReopen()
        }
    }

    // MARK: - Routing & CLI Parsing

    private func presentModeBFromReopen() {
        let now = ContinuousClock.now
        if let lastTime = lastReopenTimestamp,
           lastTime.duration(to: now) < .milliseconds(150) {
            return
        }
        lastReopenTimestamp = now
        globalLinkPickerMonitor.reload(config: GlintConfig.load().globalLinkPicker)
        toolWindowController.presentFromLauncher()
    }

    private func routeIncomingURLs(_ urls: [URL]) {
        let now = ContinuousClock.now

        for url in urls {
            // Coalesce back-to-back delivery if both `kAEGetURL` and `application(_:open:)` fire for one launch.
            if let lastURL = lastRoutedRawURL,
               let lastTime = lastRoutedTimestamp,
               lastURL == url,
               lastTime.duration(to: now) < .milliseconds(200) {
                continue
            }
            lastRoutedRawURL = url
            lastRoutedTimestamp = now

            switch router.route(url) {
            case .peek(let targetURL):
                let config = GlintConfig.load()
                if isGlobalLinkPickerInitialized {
                    globalLinkPickerMonitor.reload(config: config.globalLinkPicker)
                }
                let hadActiveIntent = isGlobalLinkPickerInitialized
                    && globalLinkPickerMonitor.consumeActiveClickIntent()
                let forcePeek = URLRouter.isForcePeekRequested(url)

                if !forcePeek && config.globalLinkPicker.enabled && hadActiveIntent {
                    let pickerURL = config.globalLinkPicker.sanitizeURL
                        ? URLRouter.sanitize(targetURL)
                        : targetURL
                    if case .opened = handoff.openInVeljaPrompt(pickerURL) {
                        continue
                    }
                }

                let zenEntries = (!forcePeek && config.routeZenPinnedToMainBrowser)
                    ? zenPinnedStore.pinnedEntries()
                    : []
                switch IncomingURLRoutingPolicy.decide(
                    targetURL: targetURL,
                    config: config,
                    zenPinnedEntries: zenEntries,
                    forcePeek: forcePeek
                ) {
                case .openInModeB(let toolID, let cleanURL):
                    toolWindowController.openExternalURL(cleanURL, inToolID: toolID)
                case .openInZenBrowser(let cleanURL):
                    handoff.openInMainBrowser(
                        cleanURL,
                        bundleIdentifier: BrowserHandoff.zenBrowserBundleID,
                        activate: true
                    )
                case .openInMainBrowser(let cleanURL):
                    handoff.openInMainBrowser(
                        cleanURL,
                        bundleIdentifier: config.mainBrowserBundleId,
                        activate: true
                    )
                case .openInPeek(let cleanURL, let authenticated):
                    peekController.present(url: cleanURL, useSharedPersistentStore: authenticated)
                }
            case .ignore:
                break
            }
        }
    }

    /// Extracts `--url <url>`, `--url=<url>`, or positional `http(s)://` / `glint://` URLs from CLI arguments.
    static func extractLaunchURLs(from arguments: [String]) -> [URL] {
        var resolved: [URL] = []
        var index = 1

        while index < arguments.count {
            let arg = arguments[index]

            if arg == "--url" {
                if index + 1 < arguments.count, let url = URL(string: arguments[index + 1]) {
                    resolved.append(url)
                }
                index += 2
                continue
            }

            if arg.hasPrefix("--url=") {
                let rawValue = String(arg.dropFirst("--url=".count))
                if !rawValue.isEmpty, let url = URL(string: rawValue) {
                    resolved.append(url)
                }
                index += 1
                continue
            }

            if !arg.hasPrefix("-"),
               let candidate = URL(string: arg),
               let scheme = candidate.scheme?.lowercased(),
               scheme == "http" || scheme == "https" || scheme == URLRouter.customScheme {
                resolved.append(candidate)
            }

            index += 1
        }

        return resolved
    }

    /// Configures a minimal standard macOS `Application` + `Edit` menu so `⌘C`/`⌘V`/`⌘X`/`⌘A`/`⌘Z`
    /// work natively inside `WKWebView` when running as an `LSUIElement` accessory app without a nib.
    static func installStandardMainMenuIfNeeded() {
        guard NSApp.mainMenu == nil else { return }

        let mainMenu = NSMenu()

        // 1. Application menu (`⌘Q`)
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit Glint",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. Standard Edit menu for WebKit responder chain editing commands
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")

        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)

        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }
}

/*
 * [Bug Fix — Strong `NSApplication.delegate` Retention Across `app.run()`]
 * 1. Problem Fixed: `NSApplication.delegate` is a `weak` property in AppKit. Assigning a local
 *    `let delegate = GlintAppDelegate()` allowed Swift 6 eager lexical ARC optimization to release
 *    `delegate` immediately before `app.run()`, leaving a headless zombie process with `delegate == nil`
 *    that silently dropped all incoming URL open requests.
 * 2. Resolution Logic: Instantiate `GlintAppDelegate` after `NSApplication.shared` is created, store
 *    it in `sharedDelegate`, and wrap `app.run()` in `withExtendedLifetime(delegate)`.
 * 3. Caveats for Subsequent Development: Never replace `app.delegate` with an unretained stack-local
 *    instance; both `peekController` and `toolWindowController` remain owned by `GlintAppDelegate`.
 */
@main
enum GlintApp {
    @MainActor
    private static var sharedDelegate: GlintAppDelegate?

    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        GlintAppDelegate.installStandardMainMenuIfNeeded()

        let delegate = GlintAppDelegate()
        sharedDelegate = delegate
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
