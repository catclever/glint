import AppKit
import CoreServices
import Foundation
import GlintCore

@MainActor
final class GlintAppDelegate: NSObject, NSApplicationDelegate {
    private let router = URLRouter()
    /*
     * [Bug Fix — Lazy `PeekWindowController` Allocation After `NSApplication` Initialization]
     * 1. Problem Fixed: Eagerly initializing `PeekWindowController` as a stored property allocated
     *    `NSPanel` and `NSVisualEffectView` before `NSApplication.shared` finished setting up its
     *    WindowServer connection.
     * 2. Resolution Logic: Declare `peekController` as `lazy var` and instantiate `GlintAppDelegate`
     *    only after `NSApplication.shared` has been initialized in `GlintApp.main()`.
     * 3. Caveats for Subsequent Development: Keep all AppKit window/panel controllers `lazy` or
     *    instantiate them inside `applicationWillFinishLaunching` / `applicationDidFinishLaunching`.
     */
    private var isPeekControllerInitialized = false
    private lazy var peekController: PeekWindowController = {
        isPeekControllerInitialized = true
        return PeekWindowController()
    }()

    private var lastRoutedRawURL: URL?
    private var lastRoutedTimestamp: ContinuousClock.Instant?

    /*
     * [Bug Fix — Cold-Launch `kAEGetURL` AppleEvent Registration]
     * 1. Problem Fixed: When cold-launched via `open -a Glint.app "https://..."` or `glint://peek?...`,
     *    LaunchServices dispatches `kInternetEventClass` / `kAEGetURL` before `applicationDidFinishLaunching`
     *    completes, causing URL events to be missed if not explicitly registered early in launch.
     * 2. Resolution Logic: Register an explicit `NSAppleEventManager` handler for `kInternetEventClass` /
     *    `kAEGetURL` inside `applicationWillFinishLaunching(_:)` alongside `application(_:open:)` and CLI
     *    argument fallback, coalescing duplicate deliveries of the same URL within a 200ms window.
     * 3. Caveats for Subsequent Development: Keep `handleGetURLEvent(_:withReplyEvent:)` `nonisolated`
     *    bridging via `MainActor.assumeIsolated` for Swift 6 `@objc` concurrency safety, and ensure any
     *    new custom URL scheme actions added to `URLRouter` route through `routeIncomingURLs(_:)`.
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
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keep Glint out of the Dock & Cmd-Tab switcher even when launched directly via CLI.
        NSApp.setActivationPolicy(.accessory)
        Self.installStandardMainMenuIfNeeded()

        let cliURLs = Self.extractLaunchURLs(from: CommandLine.arguments)
        if !cliURLs.isEmpty {
            routeIncomingURLs(cliURLs)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        routeIncomingURLs(urls)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if isPeekControllerInitialized {
            peekController.shutdown()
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
            self.routeIncomingURLs([url])
        }
    }

    // MARK: - Routing & CLI Parsing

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
                peekController.present(url: targetURL)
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
 *    instance; any Mode B drawer controller added later should be owned by `GlintAppDelegate`.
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
