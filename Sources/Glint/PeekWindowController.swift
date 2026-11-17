import AppKit
import GlintCore
import WebKit

/// Orchestrates the Mode A (Little Arc) transient peek window lifecycle:
/// focus capture/restoration, screen placement & size persistence, pure ephemeral `WKWebView`
/// sandbox creation/teardown (with local proxy resolution), dynamic Carbon `Esc` interception,
/// local keyboard shortcuts, inline failure overlay, and main-browser handoff routing.
@MainActor
final class PeekWindowController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {

    // MARK: - Persistence Keys

    static let widthDefaultsKey = "glint.peek.width"
    static let heightDefaultsKey = "glint.peek.height"

    /// Safari 17.6-compatible User-Agent string so GitHub and other SPAs serve full-featured pages.
    private static let safariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"

    // MARK: - Dependencies & Views

    private let handoff: BrowserHandoff
    private let defaults: UserDefaults
    private let panel: PeekPanel
    private let headerView: PeekHeaderView
    private let webHostView = NSView()
    private let errorOverlayView = NSView()
    private let errorDetailLabel = NSTextField(wrappingLabelWithString: "")
    private let escapeHotKeyMonitor = EscapeHotKeyMonitor()

    // MARK: - Ephemeral Session State

    private var webView: WKWebView?
    private var currentURL: URL?
    private var previousApp: NSRunningApplication?

    private var urlObservation: NSKeyValueObservation?
    private var progressObservation: NSKeyValueObservation?
    private var titleObservation: NSKeyValueObservation?
    private var keyDownMonitor: Any?
    private var isProgrammaticFrameUpdate = false

    // MARK: - Initialization

    init(
        handoff: BrowserHandoff = .shared,
        defaults: UserDefaults = .standard
    ) {
        self.handoff = handoff
        self.defaults = defaults

        let initialRect = NSRect(origin: .zero, size: GlintTheme.defaultPeekSize)
        self.panel = PeekPanel(contentRect: initialRect)
        self.headerView = PeekHeaderView(frame: .zero)

        super.init()

        panel.delegate = self
        panel.onCancelOperation = { [weak self] in
            self?.dismiss(restoreFocus: true)
        }
        escapeHotKeyMonitor.onEscapePressed = { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.dismiss(restoreFocus: true)
        }

        setupContentLayout()
        setupErrorOverlay()
    }

    // MARK: - Presentation & Dismissal

    /// Presents `url` inside a fresh, non-persistent `WKWebView` on the screen under the mouse cursor.
    func present(url: URL) {
        let wasVisible = panel.isVisible

        // 1. Capture active host application before showing the panel so `Esc` returns focus cleanly.
        if !wasVisible {
            if let frontmost = NSWorkspace.shared.frontmostApplication,
               frontmost.bundleIdentifier?.caseInsensitiveCompare(BrowserHandoff.glintBundleID) != .orderedSame {
                previousApp = frontmost
            }
            positionPanelForPresentation()
        }

        // 2. Always tear down any prior preview so every external link runs in a clean ephemeral sandbox.
        teardownWebView()
        hideErrorOverlay()

        /*
         * [Bug Fix — Attach Resolved Local Proxy Configuration to Ephemeral `WKWebsiteDataStore`]
         * 1. Problem Fixed: `WKWebView` networking runs out-of-process and ignores shell `http_proxy` /
         *    `https_proxy` variables (`127.0.0.1:7898`) when macOS System Proxy (`scutil --proxy`) is off,
         *    causing `github.com` to stall or fail to load.
         * 2. Resolution Logic: Resolve `ProxySettings.resolveProxyConfiguration()` (honoring `config.json`,
         *    filtered env vars, or active local proxy port auto-discovery) and assign it to
         *    `dataStore.proxyConfigurations` before constructing `WKWebView`.
         * 3. Caveats for Subsequent Development: Apply the same `ProxySettings.resolveProxyConfiguration()`
         *    helper to persistent `WKWebsiteDataStore(forIdentifier:)` stores when implementing Mode B.
         */
        let dataStore = WKWebsiteDataStore.nonPersistent()
        if let proxyConfig = ProxySettings.resolveProxyConfiguration() {
            dataStore.proxyConfigurations = [proxyConfig]
        }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false

        // Explicitly enable JavaScript via defaultWebpagePreferences —
        // some complex SPAs (GitHub, GitLab) may render empty without this.
        let pagePrefs = WKWebpagePreferences()
        pagePrefs.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences = pagePrefs

        let freshWebView = WKWebView(frame: webHostView.bounds, configuration: configuration)
        freshWebView.navigationDelegate = self
        freshWebView.uiDelegate = self
        freshWebView.allowsBackForwardNavigationGestures = true
        freshWebView.translatesAutoresizingMaskIntoConstraints = false

        // Set a Safari-like User-Agent so sites don't serve degraded/unsupported-browser pages.
        freshWebView.customUserAgent = Self.safariUserAgent

        webHostView.addSubview(freshWebView, positioned: .below, relativeTo: errorOverlayView)
        NSLayoutConstraint.activate([
            freshWebView.leadingAnchor.constraint(equalTo: webHostView.leadingAnchor),
            freshWebView.trailingAnchor.constraint(equalTo: webHostView.trailingAnchor),
            freshWebView.topAnchor.constraint(equalTo: webHostView.topAnchor),
            freshWebView.bottomAnchor.constraint(equalTo: webHostView.bottomAnchor)
        ])

        self.webView = freshWebView
        self.currentURL = url

        headerView.updateURL(url)
        headerView.updateProgress(0.08)
        bindWebViewObservations(freshWebView)
        installKeyMonitorIfNeeded()
        escapeHotKeyMonitor.register()

        /*
         * [Bug Fix — Unconditional Panel Ordering & Immediate Keyboard Focus on macOS 14+]
         * 1. Problem Fixed: On macOS 14+, cooperative `NSApp.activate()` silently no-ops when invoked via
         *    CLI `open -a` or background URL routing without an explicit cooperative activation token,
         *    leaving `makeKeyAndOrderFront(nil)` queued behind active windows or without keyboard focus.
         * 2. Resolution Logic: Lay out the panel's surface subtree, call `panel.orderFrontRegardless()`
         *    followed by `panel.makeKeyAndOrderFront(nil)` so WindowServer maps the `.floating`
         *    `.fullScreenAuxiliary` panel onto the active Space immediately, and call
         *    `NSApp.activate(ignoringOtherApps: true)` so `Esc` / `⌘O` / `WKWebView` receive keystrokes
         *    right away without requiring a mouse click (while `.accessory` + `.fullScreenAuxiliary`
         *    prevents any macOS full-screen Space switch).
         * 3. Caveats for Subsequent Development: Always call `panel.orderFrontRegardless()` BEFORE
         *    activating `NSApp` so the panel is already attached to the current Space when activation occurs.
         */
        panel.surfaceView.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeFirstResponder(freshWebView)

        freshWebView.load(URLRequest(url: url))
    }

    /// Destroys the ephemeral `WKWebView` + underlying `WebContent` process, unregisters the `Esc` hotkey,
    /// hides the panel, and restores focus cleanly when Glint was the frontmost application.
    func dismiss(restoreFocus: Bool) {
        let glintWasFrontmost = NSApp.isActive ||
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier?
                .caseInsensitiveCompare(BrowserHandoff.glintBundleID) == .orderedSame

        escapeHotKeyMonitor.unregister()
        teardownWebView()
        hideErrorOverlay()
        headerView.resetTransientState()
        removeKeyMonitor()
        panel.orderOut(nil)

        // Only switch active app back to `previousApp` if Glint itself held focus; if the user already
        // clicked into another app and pressed `Esc` to clear the floating panel, keep their current app focused!
        if restoreFocus && glintWasFrontmost {
            if let prev = previousApp, !prev.isTerminated {
                if !prev.activate() {
                    NSApp.hide(nil)
                }
            } else {
                NSApp.hide(nil)
            }
        }
        previousApp = nil
    }

    /// Releases global Carbon resources prior to process exit.
    func shutdown() {
        escapeHotKeyMonitor.teardown()
        teardownWebView()
        removeKeyMonitor()
    }

    // MARK: - NSWindowDelegate

    func windowDidResize(_ notification: Notification) {
        guard !isProgrammaticFrameUpdate, panel.isVisible else { return }
        let size = panel.frame.size
        defaults.set(Double(size.width), forKey: Self.widthDefaultsKey)
        defaults.set(Double(size.height), forKey: Self.heightDefaultsKey)
    }

    func windowWillClose(_ notification: Notification) {
        escapeHotKeyMonitor.unregister()
        teardownWebView()
        hideErrorOverlay()
        removeKeyMonitor()
        previousApp = nil
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        // `⌘ + Left Click` on an http/https link -> open sanitized URL in Zen Browser in the background.
        let isCommandClick = navigationAction.modifierFlags.contains(.command)
        let isLinkOrPopup = navigationAction.navigationType == .linkActivated || navigationAction.targetFrame == nil

        if isCommandClick,
           isLinkOrPopup,
           let targetURL = navigationAction.request.url,
           isWebHTTPURL(targetURL) {
            let cleanURL = URLRouter.sanitize(targetURL)
            handoff.openInMainBrowser(cleanURL, activate: false)
            return .cancel
        }

        return .allow
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        hideErrorOverlay()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        hideErrorOverlay()
        if let activeURL = webView.url {
            currentURL = activeURL
            headerView.updateURL(activeURL)
        }
        headerView.updateProgress(1.0)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        headerView.updateProgress(1.0)
        presentErrorIfNeeded(error)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) {
        headerView.updateProgress(1.0)
        presentErrorIfNeeded(error)
    }

    /// Handles WebKit content process crashes — automatically reloads the current URL
    /// so heavy SPA pages like GitHub recover gracefully instead of showing a blank white page.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if let url = currentURL {
            webView.load(URLRequest(url: url))
        }
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard navigationAction.targetFrame == nil else {
            return nil
        }

        // Guard `⌘ + Click` on `target="_blank"` or `window.open` if it bypassed `decidePolicyFor`.
        if navigationAction.modifierFlags.contains(.command),
           let targetURL = navigationAction.request.url,
           isWebHTTPURL(targetURL) {
            let cleanURL = URLRouter.sanitize(targetURL)
            handoff.openInMainBrowser(cleanURL, activate: false)
            return nil
        }

        // Normal click on `target="_blank"` -> navigate in-place inside the current transient peek window.
        if let targetURL = navigationAction.request.url, isWebHTTPURL(targetURL) {
            webView.load(navigationAction.request)
        }
        return nil
    }

    // MARK: - Private Layout & Error Presentation

    private func setupContentLayout() {
        // Mount inside `contentContainerView` so `PeekSurfaceView`'s top-level `borderOverlayView`
        // remains cleanly above all content without overriding `NSView.addSubview(_:)`.
        let rootView = panel.surfaceView.contentContainerView

        headerView.translatesAutoresizingMaskIntoConstraints = false
        webHostView.wantsLayer = true
        webHostView.translatesAutoresizingMaskIntoConstraints = false

        rootView.addSubview(webHostView)
        rootView.addSubview(headerView)

        NSLayoutConstraint.activate([
            headerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            headerView.topAnchor.constraint(equalTo: rootView.topAnchor),
            headerView.heightAnchor.constraint(equalToConstant: GlintTheme.peekHeaderHeight),

            webHostView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            webHostView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            webHostView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            webHostView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
        ])
    }

    private func setupErrorOverlay() {
        errorOverlayView.appearance = NSAppearance(named: .darkAqua)
        errorOverlayView.wantsLayer = true
        errorOverlayView.layer?.backgroundColor = GlintTheme.obsidianSurface.withAlphaComponent(0.96).cgColor
        errorOverlayView.isHidden = true
        errorOverlayView.translatesAutoresizingMaskIntoConstraints = false
        webHostView.addSubview(errorOverlayView)

        let iconView = NSImageView()
        if let baseIcon = NSImage(systemSymbolName: "wifi.exclamationmark", accessibilityDescription: "Network Error") {
            let config = NSImage.SymbolConfiguration(pointSize: 26.0, weight: .medium)
            iconView.image = baseIcon.withSymbolConfiguration(config)
        }
        iconView.contentTintColor = GlintTheme.ionCyan.withAlphaComponent(0.85)

        let titleLabel = NSTextField(labelWithString: "Unable to Load Page")
        titleLabel.font = .systemFont(ofSize: 14.0, weight: .semibold)
        titleLabel.textColor = NSColor.white.withAlphaComponent(0.92)
        titleLabel.alignment = .center

        errorDetailLabel.font = .systemFont(ofSize: 12.0, weight: .regular)
        errorDetailLabel.textColor = NSColor.white.withAlphaComponent(0.65)
        errorDetailLabel.alignment = .center
        errorDetailLabel.maximumNumberOfLines = 3
        errorDetailLabel.preferredMaxLayoutWidth = 520.0

        let shortcutHintLabel = NSTextField(labelWithString: "⌘R Retry   ·   ⌘O Open in Zen   ·   Esc Close")
        shortcutHintLabel.font = .monospacedSystemFont(ofSize: 11.0, weight: .medium)
        shortcutHintLabel.textColor = GlintTheme.ionCyan.withAlphaComponent(0.88)
        shortcutHintLabel.alignment = .center

        let stack = NSStackView(views: [iconView, titleLabel, errorDetailLabel, shortcutHintLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10.0
        stack.setCustomSpacing(16.0, after: errorDetailLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        errorOverlayView.addSubview(stack)

        NSLayoutConstraint.activate([
            errorOverlayView.leadingAnchor.constraint(equalTo: webHostView.leadingAnchor),
            errorOverlayView.trailingAnchor.constraint(equalTo: webHostView.trailingAnchor),
            errorOverlayView.topAnchor.constraint(equalTo: webHostView.topAnchor),
            errorOverlayView.bottomAnchor.constraint(equalTo: webHostView.bottomAnchor),

            stack.centerXAnchor.constraint(equalTo: errorOverlayView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: errorOverlayView.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: errorOverlayView.leadingAnchor, constant: 32.0),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: errorOverlayView.trailingAnchor, constant: -32.0)
        ])
    }

    private func presentErrorIfNeeded(_ error: any Error) {
        let nsError = error as NSError
        // Ignore benign cancellation (-999) caused by rapid link switching or in-page redirects.
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        // Ignore WebKit frame load interrupted by policy change (code 102) when handing off via Cmd+Click.
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            return
        }

        let hostText = (webView?.url ?? currentURL).map { GlintTheme.displayHost(for: $0) } ?? ""
        if hostText.isEmpty {
            errorDetailLabel.stringValue = nsError.localizedDescription
        } else {
            errorDetailLabel.stringValue = "\(hostText) — \(nsError.localizedDescription)"
        }
        errorOverlayView.isHidden = false
    }

    private func hideErrorOverlay() {
        errorOverlayView.isHidden = true
    }

    private func positionPanelForPresentation() {
        let mouseLocation = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        let savedWidth = defaults.double(forKey: Self.widthDefaultsKey)
        let savedHeight = defaults.double(forKey: Self.heightDefaultsKey)
        let preferredSize: NSSize
        if savedWidth > 0, savedHeight > 0 {
            preferredSize = NSSize(width: savedWidth, height: savedHeight)
        } else {
            preferredSize = GlintTheme.defaultPeekSize
        }

        guard let screen = targetScreen else { return }
        let targetFrame = GlintTheme.initialPeekFrame(
            preferredSize: preferredSize,
            visibleFrame: screen.visibleFrame
        )

        isProgrammaticFrameUpdate = true
        panel.setFrame(targetFrame, display: true)
        isProgrammaticFrameUpdate = false
    }

    // MARK: - Private KVO & Teardown

    private func bindWebViewObservations(_ targetWebView: WKWebView) {
        urlObservation = targetWebView.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, let activeURL = self.webView?.url else { return }
                self.currentURL = activeURL
                self.headerView.updateURL(activeURL)
            }
        }

        progressObservation = targetWebView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, let activeWebView = self.webView else { return }
                self.headerView.updateProgress(activeWebView.estimatedProgress)
            }
        }

        titleObservation = targetWebView.observe(\.title, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, let title = self.webView?.title, !title.isEmpty else { return }
                self.panel.title = title
            }
        }
    }

    private func teardownWebView() {
        urlObservation?.invalidate()
        urlObservation = nil
        progressObservation?.invalidate()
        progressObservation = nil
        titleObservation?.invalidate()
        titleObservation = nil

        if let existingWebView = webView {
            existingWebView.stopLoading()
            existingWebView.navigationDelegate = nil
            existingWebView.uiDelegate = nil
            existingWebView.configuration.userContentController.removeAllUserScripts()
            existingWebView.removeFromSuperview()
        }

        webView = nil
        currentURL = nil
    }

    // MARK: - Private Keyboard Shortcut Monitor

    private func installKeyMonitorIfNeeded() {
        guard keyDownMonitor == nil else { return }
        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags
            let characters = event.charactersIgnoringModifiers
            let eventWindowNumber = event.windowNumber

            let consumed = MainActor.assumeIsolated {
                guard let self else { return false }
                return self.handleKeyDown(
                    keyCode: keyCode,
                    modifierFlags: modifiers,
                    charactersIgnoringModifiers: characters,
                    eventWindowNumber: eventWindowNumber
                )
            }
            return consumed ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyDownMonitor {
            NSEvent.removeMonitor(monitor)
            keyDownMonitor = nil
        }
    }

    private func handleKeyDown(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags,
        charactersIgnoringModifiers: String?,
        eventWindowNumber: Int
    ) -> Bool {
        guard panel.isVisible,
              eventWindowNumber == 0 || eventWindowNumber == panel.windowNumber else {
            return false
        }

        let chordModifiers = modifierFlags.intersection([.command, .option, .control, .shift])
        let keyChars = charactersIgnoringModifiers?.lowercased() ?? ""

        // 1. `Esc` (with no Cmd/Opt/Ctrl) or `⌘W` -> Burn after reading & restore focus.
        if keyCode == 53 && chordModifiers.intersection([.command, .option, .control]).isEmpty {
            dismiss(restoreFocus: true)
            return true
        }
        if chordModifiers == [.command] && keyChars == "w" {
            dismiss(restoreFocus: true)
            return true
        }

        // 2. `⌘O` or `⌘Return` (`keyCode == 36` Return / `76` Enter) -> Promote to Zen Browser & self-destruct.
        let isCommandO = chordModifiers == [.command] && keyChars == "o"
        let isCommandReturn = chordModifiers == [.command] && (keyCode == 36 || keyCode == 76)
        if isCommandO || isCommandReturn {
            if let targetURL = webView?.url ?? currentURL {
                handoff.openInMainBrowser(targetURL, activate: true)
            }
            dismiss(restoreFocus: false)
            return true
        }

        // 3. `⌘⇧C` -> Copy sanitized clean URL to pasteboard + flash Ion Cyan "Copied" badge.
        if chordModifiers == [.command, .shift] && keyChars == "c" {
            if let rawURL = webView?.url ?? currentURL {
                let cleanURL = URLRouter.sanitize(rawURL)
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(cleanURL.absoluteString, forType: .string)
                headerView.showCopiedFeedback()
            }
            return true
        }

        // 4. `⌘[` / `⌘]` / `⌘R` -> Back, Forward, Reload (reloads `currentURL` if initial provisional load failed).
        if chordModifiers == [.command] && (keyChars == "[" || keyCode == 33) {
            webView?.goBack()
            return true
        }
        if chordModifiers == [.command] && (keyChars == "]" || keyCode == 30) {
            webView?.goForward()
            return true
        }
        if chordModifiers == [.command] && keyChars == "r" {
            hideErrorOverlay()
            headerView.updateProgress(0.08)
            if let activeWebView = webView {
                if activeWebView.url != nil {
                    activeWebView.reload()
                } else if let fallbackURL = currentURL {
                    activeWebView.load(URLRequest(url: fallbackURL))
                }
            }
            return true
        }

        return false
    }

    private func isWebHTTPURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}
