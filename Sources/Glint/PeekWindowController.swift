import AppKit
import GlintCore
import WebKit

/// Orchestrates the Mode A (Little Arc) transient peek window lifecycle:
/// focus capture/restoration, screen placement & size persistence, ephemeral or shared-login `WKWebView`
/// sandbox creation/teardown (with local proxy resolution), dynamic Carbon `Esc` interception,
/// local keyboard shortcuts (`⌘⇧A` shared-login reload, `⌘⇧L` Bitwarden autofill, `⌘O`, `⌘⇧C`),
/// inline failure overlay, and main-browser handoff routing.
@MainActor
final class PeekWindowController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {

    // MARK: - Persistence Keys

    static let widthDefaultsKey = "glint.peek.width"
    static let heightDefaultsKey = "glint.peek.height"

    // MARK: - Dependencies & Views

    private let handoff: BrowserHandoff
    private let defaults: UserDefaults
    private let panel: PeekPanel
    private let headerView: PeekHeaderView
    private let webHostView = NSView()
    private let errorOverlayView = NSView()
    private let errorDetailLabel = NSTextField(wrappingLabelWithString: "")
    private let escapeHotKeyMonitor = EscapeHotKeyMonitor()

    // MARK: - Sibling Window Coordination Callbacks

    var onReturnFocusToModeBIfVisible: (@MainActor () -> Bool)?
    var isAnySiblingWindowVisible: (@MainActor () -> Bool)?

    // MARK: - Session State

    private var webView: WKWebView?
    private var currentURL: URL?
    private var previousApp: NSRunningApplication?
    private var isUsingSharedPersistentStore = false

    private var urlObservation: NSKeyValueObservation?
    private var progressObservation: NSKeyValueObservation?
    private var titleObservation: NSKeyValueObservation?
    private var keyDownMonitor: Any?
    private var isProgrammaticFrameUpdate = false

    var isVisible: Bool {
        panel.isVisible
    }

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
        panel.onPinchClose = { [weak self] in
            self?.dismiss(restoreFocus: true)
        }
        headerView.onDomainRegionClick = { [weak self] isFnPressed, anchorView in
            guard let self else { return }
            if isFnPressed {
                self.triggerBrowserPickerForCurrentPage(anchorView: anchorView)
            } else {
                self.promoteCurrentPageToMainBrowser()
            }
        }
        escapeHotKeyMonitor.onEscapePressed = { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.dismiss(restoreFocus: true)
        }

        setupContentLayout()
        setupErrorOverlay()
    }

    // MARK: - Presentation & Dismissal

    /// Presents `url` inside a fresh `WKWebView` on the screen under the mouse cursor,
    /// using either an ephemeral incognito store (default) or Glint's shared persistent login store.
    func present(url: URL, useSharedPersistentStore: Bool = false) {
        let wasVisible = panel.isVisible

        // 1. Capture active host application before showing the panel so `Esc` returns focus cleanly.
        if !wasVisible {
            if let frontmost = NSWorkspace.shared.frontmostApplication,
               frontmost.bundleIdentifier?.caseInsensitiveCompare(BrowserHandoff.glintBundleID) != .orderedSame {
                previousApp = frontmost
            }
            positionPanelForPresentation()
        }

        // 2. Tear down any prior preview so every presentation starts with the exact requested store isolation.
        teardownWebView()
        hideErrorOverlay()

        isUsingSharedPersistentStore = useSharedPersistentStore

        /*
         * [Bug Fix — Attach Resolved Local Proxy Configuration to Mode A `WKWebsiteDataStore`]
         * 1. Problem Fixed: `WKWebView` networking runs out-of-process and ignores shell `http_proxy` /
         *    `https_proxy` variables (`127.0.0.1:7898`) when macOS System Proxy (`scutil --proxy`) is off,
         *    causing `github.com` to stall or fail to load.
         * 2. Resolution Logic: Resolve `ProxySettings.resolveProxyConfiguration()` (honoring `config.json`,
         *    filtered env vars, or active local proxy port auto-discovery) and assign it to
         *    `dataStore.proxyConfigurations` before constructing `WKWebView`.
         * 3. Caveats for Subsequent Development: Apply the same `ProxySettings.resolveProxyConfiguration()`
         *    helper to both ephemeral and persistent `WKWebsiteDataStore(forIdentifier:)` stores.
         */
        /*
         * [Bug Fix — Clear Stale Shared DataStore Proxy Under TUN & Disable SafeBrowsing Overhead]
         * 1. Problem Fixed: When `useSharedPersistentStore` is true, `WKWebsiteDataStore(forIdentifier:)`
         *    persists previously attached `proxyConfigurations` across presentations; switching to TUN mode
         *    (`resolveProxyConfiguration() == nil`) left stale `127.0.0.1` proxies active. Additionally,
         *    WebKit's default `isFraudulentWebsiteWarningEnabled` triggers SafeBrowsing lookup latency.
         * 2. Resolution Logic: Explicitly clear `dataStore.proxyConfigurations = []` when
         *    `resolveProxyConfiguration()` returns `nil` on a shared persistent store with non-empty
         *    `proxyConfigurations`, and set `configuration.preferences.isFraudulentWebsiteWarningEnabled = false`.
         * 3. Caveats for Subsequent Development: Keep the clear guard scoped to `useSharedPersistentStore`
         *    so ephemeral `nonPersistent()` stores avoid redundant empty writes.
         */
        let dataStore: WKWebsiteDataStore = useSharedPersistentStore
            ? WKWebsiteDataStore(forIdentifier: GlintProfileStore.sharedDataStoreUUID)
            : WKWebsiteDataStore.nonPersistent()
        if let proxyConfig = ProxySettings.resolveProxyConfiguration() {
            dataStore.proxyConfigurations = [proxyConfig]
        } else if useSharedPersistentStore && !dataStore.proxyConfigurations.isEmpty {
            dataStore.proxyConfigurations = []
        }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isFraudulentWebsiteWarningEnabled = false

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

        // Set a live Safari User-Agent matching the host macOS Safari version so sites don't serve degraded pages.
        freshWebView.customUserAgent = GlintTheme.safariUserAgent

        TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: freshWebView)

        webHostView.addSubview(freshWebView, positioned: .below, relativeTo: errorOverlayView)
        NSLayoutConstraint.activate([
            freshWebView.leadingAnchor.constraint(equalTo: webHostView.leadingAnchor),
            freshWebView.trailingAnchor.constraint(equalTo: webHostView.trailingAnchor),
            freshWebView.topAnchor.constraint(equalTo: webHostView.topAnchor),
            freshWebView.bottomAnchor.constraint(equalTo: webHostView.bottomAnchor)
        ])

        self.webView = freshWebView
        self.currentURL = url

        headerView.setAuthenticatedMode(useSharedPersistentStore)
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
         *    followed by `panel.makeKeyAndOrderFront(nil)` so WindowServer maps the floating
         *    `.fullScreenAuxiliary` panel onto the active Space immediately, and call
         *    `NSApp.activate(ignoringOtherApps: true)` so `Esc` / `⌘O` / `WKWebView` receive keystrokes
         *    right away without requiring a mouse click (while `.accessory` + `.fullScreenAuxiliary`
         *    prevents any macOS full-screen Space switch).
         * 3. Caveats for Subsequent Development: Always call `panel.orderFrontRegardless()` BEFORE
         *    activating `NSApp` so the panel is already attached to the current Space when activation occurs.
         */
        panel.surfaceView.layoutSubtreeIfNeeded()
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.pinchMonitor.reset()
        panel.makeFirstResponder(freshWebView)

        freshWebView.load(URLRequest(url: url))
    }

    /// Destroys the active `WKWebView` + underlying `WebContent` process, unregisters the `Esc` hotkey,
    /// hides the panel, and restores focus cleanly to the prior host app or visible Mode B drawer.
    func dismiss(restoreFocus: Bool) {
        let glintWasFrontmost = NSApp.isActive ||
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier?
                .caseInsensitiveCompare(BrowserHandoff.glintBundleID) == .orderedSame

        escapeHotKeyMonitor.unregister()
        teardownWebView()
        hideErrorOverlay()
        isUsingSharedPersistentStore = false
        headerView.setAuthenticatedMode(false)
        headerView.resetTransientState()
        removeKeyMonitor()
        panel.pinchMonitor.reset()
        panel.orderOut(nil)

        // Only switch active app back to `previousApp` or Mode B if Glint itself held focus;
        // if the user already clicked into another app and pressed `Esc`, keep their current app focused.
        if restoreFocus && glintWasFrontmost {
            if let prev = previousApp, !prev.isTerminated {
                if !prev.activate(),
                   onReturnFocusToModeBIfVisible?() != true,
                   !(isAnySiblingWindowVisible?() ?? false) {
                    NSApp.hide(nil)
                }
            } else if onReturnFocusToModeBIfVisible?() == true {
                // Focus returned cleanly to the visible Mode B drawer.
            } else if !(isAnySiblingWindowVisible?() ?? false) {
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

    func windowDidBecomeKey(_ notification: Notification) {
        if panel.isVisible {
            escapeHotKeyMonitor.register()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        escapeHotKeyMonitor.unregister()
    }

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
        isUsingSharedPersistentStore = false
        headerView.setAuthenticatedMode(false)
        removeKeyMonitor()
        panel.pinchMonitor.reset()
        previousApp = nil
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        if navigationAction.shouldPerformDownload {
            return .download
        }

        // `Fn + Left Click` on an http/https link -> open Velja interactive browser picker while keeping Mode A open.
        // `⌘ + Left Click` on an http/https link -> open sanitized URL in configured main browser in the background.
        let isCommandClick = navigationAction.modifierFlags.contains(.command)
        let isFnClick = !isCommandClick && isFnModifierActive(for: navigationAction)
        let isLinkOrPopup = navigationAction.navigationType == .linkActivated || navigationAction.targetFrame == nil

        if isFnClick,
           isLinkOrPopup,
           let targetURL = navigationAction.request.url,
           isWebHTTPURL(targetURL) {
            let cleanURL = URLRouter.sanitize(targetURL)
            triggerBrowserPicker(
                for: cleanURL,
                anchorView: headerView.browserPickerAnchorView,
                dismissOnOpen: false
            )
            return .cancel
        }

        if isCommandClick,
           isLinkOrPopup,
           let targetURL = navigationAction.request.url,
           isWebHTTPURL(targetURL) {
            let cleanURL = URLRouter.sanitize(targetURL)
            handoff.openInMainBrowser(
                cleanURL,
                bundleIdentifier: resolveMainBrowserBundleID(),
                activate: false
            )
            return .cancel
        }

        return .allow
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        let http = navigationResponse.response as? HTTPURLResponse
        let contentDisposition = http?.value(forHTTPHeaderField: "Content-Disposition")
        if DownloadPolicy.shouldDownloadResponse(
            canShowMIMEType: navigationResponse.canShowMIMEType,
            contentDispositionHeader: contentDisposition,
            mimeType: navigationResponse.response.mimeType
        ) {
            return .download
        }
        return .allow
    }

    func webView(
        _ webView: WKWebView,
        navigationAction: WKNavigationAction,
        didBecome download: WKDownload
    ) {
        attachDownload(download)
    }

    func webView(
        _ webView: WKWebView,
        navigationResponse: WKNavigationResponse,
        didBecome download: WKDownload
    ) {
        attachDownload(download)
    }

    private func attachDownload(_ download: WKDownload) {
        GlintDownloadManager.shared.attach(
            download,
            onStarted: { [weak self] filename in
                self?.headerView.showDownloadProgress(
                    DownloadProgressSnapshot(
                        filename: filename,
                        completedBytes: 0,
                        totalBytes: -1,
                        activeCount: GlintDownloadManager.shared.activeDownloadCount
                    )
                )
            },
            onProgress: { [weak self] snapshot in
                self?.headerView.showDownloadProgress(snapshot)
            },
            onFinished: { [weak self] fileURL, filename in
                self?.headerView.updateProgress(1.0)
                self?.headerView.showTransientStatus(
                    "✓ 已下载 · 点击显示",
                    accent: GlintTheme.ionCyan,
                    durationSeconds: 5.0,
                    tooltip: "\(filename)\n点击在访达中显示"
                ) {
                    GlintDownloadManager.shared.revealInFinder(fileURL)
                }
            },
            onFailed: { [weak self] filename, reason in
                self?.headerView.updateProgress(1.0)
                let short = DownloadPolicy.truncatedFilenameForDisplay(filename, maxChars: 14)
                self?.headerView.showTransientStatus(
                    "下载失败：\(short)",
                    accent: GlintTheme.signalCoral,
                    durationSeconds: 3.5,
                    tooltip: "\(filename)\n\(reason)"
                )
            }
        )
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        hideErrorOverlay()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: webView)
        hideErrorOverlay()
        if let activeURL = webView.url {
            currentURL = activeURL
            headerView.updateURL(activeURL)
        }
        if !headerView.isShowingActiveDownload {
            headerView.updateProgress(1.0)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        if !headerView.isShowingActiveDownload {
            headerView.updateProgress(1.0)
        }
        presentErrorIfNeeded(error)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) {
        if !headerView.isShowingActiveDownload {
            headerView.updateProgress(1.0)
        }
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

        // Guard `Fn + Click` on `target="_blank"` or `window.open` if it bypassed `decidePolicyFor`.
        if !navigationAction.modifierFlags.contains(.command),
           isFnModifierActive(for: navigationAction),
           let targetURL = navigationAction.request.url,
           isWebHTTPURL(targetURL) {
            let cleanURL = URLRouter.sanitize(targetURL)
            triggerBrowserPicker(
                for: cleanURL,
                anchorView: headerView.browserPickerAnchorView,
                dismissOnOpen: false
            )
            return nil
        }

        // Guard `⌘ + Click` on `target="_blank"` or `window.open` if it bypassed `decidePolicyFor`.
        if navigationAction.modifierFlags.contains(.command),
           let targetURL = navigationAction.request.url,
           isWebHTTPURL(targetURL) {
            let cleanURL = URLRouter.sanitize(targetURL)
            handoff.openInMainBrowser(
                cleanURL,
                bundleIdentifier: resolveMainBrowserBundleID(),
                activate: false
            )
            return nil
        }

        // Normal click on `target="_blank"` -> navigate in-place inside the current transient peek window.
        if let targetURL = navigationAction.request.url, isWebHTTPURL(targetURL) {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor ([URL]?) -> Void
    ) {
        GlintFilePicker.presentOpenPanel(
            parameters: parameters,
            anchorWindow: panel,
            completionHandler: completionHandler
        )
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

        let shortcutHintLabel = NSTextField(labelWithString: "⌘R Retry   ·   ⌘O Open in Browser   ·   Esc Close")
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
                if activeWebView.isLoading || !self.headerView.isShowingActiveDownload {
                    self.headerView.updateProgress(activeWebView.estimatedProgress)
                }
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

        // 2. `⌘O` or `⌘Return` (`keyCode == 36` Return / `76` Enter) -> Promote to configured main browser & self-destruct.
        let isCommandO = chordModifiers == [.command] && keyChars == "o"
        let isCommandReturn = chordModifiers == [.command] && (keyCode == 36 || keyCode == 76)
        if isCommandO || isCommandReturn {
            promoteCurrentPageToMainBrowser()
            return true
        }

        // 2b. `⌥⌘O` -> Open current page in Velja's interactive browser picker & self-destruct.
        if chordModifiers == [.command, .option] && keyChars == "o" {
            triggerBrowserPickerForCurrentPage(anchorView: headerView.browserPickerAnchorView)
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

        // 4. `⌘⇧A` -> Reload current URL in Mode A with Glint's shared persistent login store.
        if chordModifiers == [.command, .shift] && keyChars == "a" {
            if let targetURL = webView?.url ?? currentURL {
                if !isUsingSharedPersistentStore {
                    present(url: targetURL, useSharedPersistentStore: true)
                    headerView.showTransientStatus("已切换登录态", accent: GlintTheme.pulseAmber)
                } else {
                    headerView.showTransientStatus("已处于共享登录态", accent: GlintTheme.pulseAmber)
                }
            }
            return true
        }

        // 5. `⌘⇧L` -> Trigger Bitwarden autofill inside Mode A Peek.
        if chordModifiers == [.command, .shift] && keyChars == "l" {
            if let activeWebView = webView {
                BitwardenService.shared.triggerAutofill(
                    in: activeWebView,
                    anchorWindow: panel,
                    statusToast: { [weak self] msg in
                        self?.headerView.showTransientStatus(msg, accent: GlintTheme.ionCyan)
                    }
                )
            }
            return true
        }

        // 6. `⌘[` / `⌘]` / `⌘R` -> Back, Forward, Reload (reloads `currentURL` if initial provisional load failed).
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

    private func resolveMainBrowserBundleID() -> String {
        GlintConfig.load().mainBrowserBundleId
    }

    private func isFnModifierActive(for navigationAction: WKNavigationAction) -> Bool {
        navigationAction.modifierFlags.contains(.function)
            || NSEvent.modifierFlags.contains(.function)
            || CGEventSource.flagsState(.combinedSessionState).contains(.maskSecondaryFn)
    }

    // MARK: - Main Browser Promote & Velja Picker

    private func promoteCurrentPageToMainBrowser() {
        if let targetURL = webView?.url ?? currentURL {
            handoff.openInMainBrowser(
                targetURL,
                bundleIdentifier: resolveMainBrowserBundleID(),
                activate: true
            )
        }
        dismiss(restoreFocus: false)
    }

    private func triggerBrowserPickerForCurrentPage(anchorView: NSView) {
        guard let targetURL = webView?.url ?? currentURL else { return }
        triggerBrowserPicker(for: targetURL, anchorView: anchorView, dismissOnOpen: true)
    }

    private func triggerBrowserPicker(for targetURL: URL, anchorView: NSView, dismissOnOpen: Bool) {
        guard isWebHTTPURL(targetURL) else {
            headerView.showTransientStatus("当前页面不支持浏览器打开", accent: GlintTheme.signalCoral)
            return
        }

        switch handoff.openInVeljaPrompt(targetURL) {
        case .opened:
            if dismissOnOpen {
                dismiss(restoreFocus: false)
            }
        case .unavailable:
            presentFallbackBrowserMenu(for: targetURL, anchorView: anchorView, dismissOnOpen: dismissOnOpen)
        }
    }

    private func presentFallbackBrowserMenu(for targetURL: URL, anchorView: NSView, dismissOnOpen: Bool) {
        let browsers = handoff.availableExternalBrowsers(for: targetURL)
        guard !browsers.isEmpty else {
            headerView.showTransientStatus("未找到可用浏览器", accent: GlintTheme.signalCoral)
            return
        }

        let menu = NSMenu(title: "选择浏览器打开")
        for appURL in browsers {
            let title = FileManager.default.displayName(atPath: appURL.path)
            let item = NSMenuItem(
                title: title,
                action: #selector(handleFallbackBrowserMenuItem(_:)),
                keyEquivalent: ""
            )
            item.target = self
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            icon.size = NSSize(width: 16.0, height: 16.0)
            item.image = icon
            item.representedObject = FallbackBrowserChoice(
                targetURL: targetURL,
                applicationURL: appURL,
                dismissOnOpen: dismissOnOpen
            )
            menu.addItem(item)
        }

        menu.popUp(positioning: nil, at: NSPoint(x: 0.0, y: -4.0), in: anchorView)
    }

    @objc private func handleFallbackBrowserMenuItem(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? FallbackBrowserChoice else { return }
        handoff.openInBrowser(choice.targetURL, applicationURL: choice.applicationURL, activate: true)
        if choice.dismissOnOpen {
            dismiss(restoreFocus: false)
        }
    }
}

@MainActor
private final class FallbackBrowserChoice: NSObject {
    let targetURL: URL
    let applicationURL: URL
    let dismissOnOpen: Bool

    init(targetURL: URL, applicationURL: URL, dismissOnOpen: Bool) {
        self.targetURL = targetURL
        self.applicationURL = applicationURL
        self.dismissOnOpen = dismissOnOpen
    }
}
