import AppKit
import Foundation
import GlintCore
import WebKit

// MARK: - OAuth Popup Border & Surface (Safe Sibling Pattern — No `override addSubview`)

@MainActor
private final class OAuthBorderOverlayView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = GlintTheme.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1.0
        layer?.borderColor = GlintTheme.pulseAmberBorder.cgColor
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.borderColor = GlintTheme.pulseAmberBorder.cgColor
    }
}

@MainActor
private final class OAuthPopupSurfaceView: NSView {
    let contentContainerView = NSView(frame: .zero)
    private let borderOverlayView = OAuthBorderOverlayView(frame: .zero)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = GlintTheme.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1.0
        layer?.borderColor = GlintTheme.pulseAmberBorder.cgColor
        layer?.backgroundColor = GlintTheme.obsidianSurface.cgColor

        contentContainerView.wantsLayer = true
        contentContainerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentContainerView)

        borderOverlayView.translatesAutoresizingMaskIntoConstraints = false
        borderOverlayView.layer?.zPosition = 1_000
        addSubview(borderOverlayView)

        NSLayoutConstraint.activate([
            contentContainerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentContainerView.topAnchor.constraint(equalTo: topAnchor),
            contentContainerView.bottomAnchor.constraint(equalTo: bottomAnchor),

            borderOverlayView.leadingAnchor.constraint(equalTo: leadingAnchor),
            borderOverlayView.trailingAnchor.constraint(equalTo: trailingAnchor),
            borderOverlayView.topAnchor.constraint(equalTo: topAnchor),
            borderOverlayView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.borderColor = GlintTheme.pulseAmberBorder.cgColor
        layer?.backgroundColor = GlintTheme.obsidianSurface.cgColor
    }
}

// MARK: - OAuth Floating Panel

@MainActor
private final class OAuthPopupPanel: NSPanel {
    let surfaceView: OAuthPopupSurfaceView
    var onCancelOperation: (@MainActor () -> Void)?

    init(contentRect: NSRect) {
        self.surfaceView = OAuthPopupSurfaceView(frame: NSRect(origin: .zero, size: contentRect.size))

        /*
         * [Bug Fix — Restore Key Focus & Click-Back Activation on OAuth Popup Panel]
         * 1. Problem Fixed: Including `.nonactivatingPanel` on `OAuthPopupPanel` prevented mouse clicks
         *    from reliably activating Glint and making the OAuth panel key when returning from another
         *    app (e.g., password manager or MFA authenticator), breaking text entry and `⌘⇧L` autofill.
         * 2. Resolution Logic: Remove `.nonactivatingPanel` from `styleMask` (consistent with `ToolWindowPanel`)
         *    while preserving `.accessory` app activation + `[.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]`,
         *    and explicitly activate Glint + `makeKeyAndOrderFront(nil)` on left/right mouse down in `sendEvent(_:)`.
         * 3. Caveats for Subsequent Development: Do not re-add `.nonactivatingPanel` to `OAuthPopupPanel`, and
         *    keep `becomesKeyOnlyIfNeeded = false` so clicking login inputs immediately focuses the popup.
         */
        super.init(
            contentRect: contentRect,
            styleMask: [
                .titled,
                .fullSizeContentView,
                .closable,
                .resizable
            ],
            backing: .buffered,
            defer: false
        )

        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovable = true
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        minSize = NSSize(width: 380.0, height: 420.0)

        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        isOpaque = false
        backgroundColor = .clear
        hasShadow = true

        isFloatingPanel = false
        becomesKeyOnlyIfNeeded = false
        level = .normal
        hidesOnDeactivate = false
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle
        ]

        contentView = surfaceView
    }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        true
    }

    override func cancelOperation(_ sender: Any?) {
        onCancelOperation?()
    }

    override func sendEvent(_ event: NSEvent) {
        if (event.type == .leftMouseDown || event.type == .rightMouseDown),
           (!NSApp.isActive || !isKeyWindow) {
            NSApp.activate(ignoringOtherApps: true)
            makeKeyAndOrderFront(nil)
        }
        super.sendEvent(event)
    }
}

// MARK: - OAuth Header Close Button

/*
 * [Bug Fix — Make OAuth Header Close Button Clickable Inside the Top 32pt Titlebar Band]
 * 1. Problem Fixed: Inside `OAuthPopupPanel` (`.titled + .fullSizeContentView`, `isMovable = true`)
 *    on macOS 27.2.1, `OAuthHeaderCloseButton` failed to receive clicks (`oauthCloses=0`, routed to
 *    `NSImageView` and window drag) because it inherited `mouseDownCanMoveWindow == true`,
 *    `acceptsFirstResponder == false` (dropped inside the top `32pt` titlebar band),
 *    `acceptsFirstMouse(for:) == false`, and lacked `hitTest(_:)`.
 * 2. Resolution Logic: Override `mouseDownCanMoveWindow = false`, `acceptsFirstResponder = true`,
 *    `focusRingType = .none`, `acceptsFirstMouse(for:) = true`, and deterministic `hitTest(_:)`;
 *    gate `mouseUp(with:)` on `isPressed` to prevent stray mouse-ups from closing the popup.
 * 3. Caveats for Subsequent Development: Do not revert `acceptsFirstResponder` to `false` or set
 *    `mouseDownCanMoveWindow = true` on interactive controls inside `OAuthPopupHeaderView`.
 */
@MainActor
private final class OAuthHeaderCloseButton: NSView {
    private let bgView = NSView()
    private let iconView = NSImageView()
    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    var onClick: (@MainActor () -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let localPoint = convert(point, from: superview)
        return bounds.contains(localPoint) ? self : nil
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        alphaValue = 0.72
    }

    override func mouseUp(with event: NSEvent) {
        defer { isPressed = false }
        alphaValue = 1.0
        guard isPressed else { return }
        let localPoint = convert(event.locationInWindow, from: nil)
        if bounds.contains(localPoint) {
            onClick?()
        }
    }

    private func setupViews() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = "关闭授权窗口 (Esc / ⌘W)"

        bgView.wantsLayer = true
        bgView.layer?.cornerRadius = 5.0
        bgView.layer?.cornerCurve = .continuous
        bgView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bgView)

        if let symbol = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
            iconView.image = symbol.withSymbolConfiguration(cfg)
        }
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        bgView.addSubview(iconView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 20.0),
            heightAnchor.constraint(equalToConstant: 20.0),

            bgView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bgView.trailingAnchor.constraint(equalTo: trailingAnchor),
            bgView.topAnchor.constraint(equalTo: topAnchor),
            bgView.bottomAnchor.constraint(equalTo: bottomAnchor),

            iconView.centerXAnchor.constraint(equalTo: bgView.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: bgView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 10.5),
            iconView.heightAnchor.constraint(equalToConstant: 10.5)
        ])
    }

    private func updateAppearance() {
        if isHovered {
            bgView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
            iconView.contentTintColor = NSColor.white.withAlphaComponent(0.95)
        } else {
            bgView.layer?.backgroundColor = NSColor.clear.cgColor
            iconView.contentTintColor = NSColor.white.withAlphaComponent(0.65)
        }
    }
}

// MARK: - OAuth Minimal 28pt Header View

@MainActor
private final class OAuthPopupHeaderView: NSView {
    static let barHeight: CGFloat = 28.0

    private let visualEffectView = NSVisualEffectView()
    private let obsidianTintView = NSView()
    private let bottomHairlineView = NSView()
    private let progressBarView = NSView()

    private let centerStack = NSStackView()
    private let lockIconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "授权登录")

    private let statusBadgeContainer = NSView()
    private let statusBadgeLabel = NSTextField(labelWithString: "")
    private let closeButton = OAuthHeaderCloseButton(frame: .zero)

    private var currentProgress: Double = 0.0
    private var isProgressVisible = false
    private var progressFadeTask: Task<Void, Never>?
    private var statusDismissTask: Task<Void, Never>?

    var onCloseRequested: (@MainActor () -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Route close-button hits directly to `closeButton` and keep the rest of the 28pt bar draggable.
        guard let hit = super.hitTest(point) else { return nil }
        if hit === closeButton || hit.isDescendant(of: closeButton) {
            return closeButton
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func layout() {
        super.layout()
        let width = isProgressVisible ? bounds.width * CGFloat(currentProgress) : 0.0
        progressBarView.frame = NSRect(x: 0.0, y: 0.0, width: width, height: GlintTheme.progressBarHeight)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        obsidianTintView.layer?.backgroundColor = GlintTheme.obsidianSurface.withAlphaComponent(0.92).cgColor
        progressBarView.layer?.backgroundColor = GlintTheme.pulseAmber.cgColor
        statusBadgeContainer.layer?.backgroundColor = GlintTheme.pulseAmber.withAlphaComponent(0.16).cgColor
        statusBadgeContainer.layer?.borderColor = GlintTheme.pulseAmber.withAlphaComponent(0.45).cgColor
    }

    func update(url: URL?, title: String?) {
        let hostText = url.map { GlintTheme.displayHost(for: $0) } ?? ""
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !hostText.isEmpty && !cleanTitle.isEmpty && !cleanTitle.localizedCaseInsensitiveContains(hostText) {
            titleLabel.stringValue = "\(hostText) · \(cleanTitle)"
        } else if !hostText.isEmpty {
            titleLabel.stringValue = hostText
        } else if !cleanTitle.isEmpty {
            titleLabel.stringValue = cleanTitle
        }

        if let url {
            let fullString = url.absoluteString
            toolTip = fullString
            titleLabel.toolTip = fullString

            let symbolName: String
            let tint: NSColor
            if GlintTheme.isSecureHTTPS(url) {
                symbolName = "lock.fill"
                tint = GlintTheme.pulseAmber.withAlphaComponent(0.90)
            } else if url.scheme?.lowercased() == "http" {
                symbolName = "lock.slash"
                tint = GlintTheme.signalCoral.withAlphaComponent(0.90)
            } else {
                symbolName = "globe"
                tint = NSColor.white.withAlphaComponent(0.72)
            }
            if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: symbolName) {
                let cfg = NSImage.SymbolConfiguration(pointSize: 10.0, weight: .semibold)
                lockIconView.image = img.withSymbolConfiguration(cfg)
            }
            lockIconView.contentTintColor = tint
        }
    }

    func updateProgress(_ estimatedProgress: Double) {
        let clamped = min(max(estimatedProgress, 0.0), 1.0)
        progressFadeTask?.cancel()

        if clamped >= 1.0 {
            currentProgress = 1.0
            isProgressVisible = true
            needsLayout = true
            layoutSubtreeIfNeeded()

            progressFadeTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 140_000_000)
                guard let self, !Task.isCancelled else { return }
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.25
                    self.progressBarView.animator().alphaValue = 0.0
                }
                guard !Task.isCancelled, self.currentProgress >= 1.0 else { return }
                self.isProgressVisible = false
                self.currentProgress = 0.0
                self.needsLayout = true
            }
        } else {
            currentProgress = max(clamped, 0.06)
            isProgressVisible = true
            progressBarView.alphaValue = 1.0
            needsLayout = true
        }
    }

    func showPersistentStatus(_ text: String) {
        statusDismissTask?.cancel()
        statusDismissTask = nil
        statusBadgeLabel.stringValue = text

        if statusBadgeContainer.alphaValue < 0.99 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                statusBadgeContainer.animator().alphaValue = 1.0
            }
        }
    }

    func showTransientStatus(_ text: String) {
        statusDismissTask?.cancel()
        statusBadgeLabel.stringValue = text

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            statusBadgeContainer.animator().alphaValue = 1.0
        }

        statusDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard let self, !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.statusBadgeContainer.animator().alphaValue = 0.0
            }
        }
    }

    func cancelTasks() {
        progressFadeTask?.cancel()
        progressFadeTask = nil
        statusDismissTask?.cancel()
        statusDismissTask = nil
    }

    private func setupViews() {
        visualEffectView.material = .hudWindow
        visualEffectView.blendingMode = .behindWindow
        visualEffectView.state = .active
        visualEffectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(visualEffectView)

        obsidianTintView.wantsLayer = true
        obsidianTintView.layer?.backgroundColor = GlintTheme.obsidianSurface.withAlphaComponent(0.92).cgColor
        obsidianTintView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(obsidianTintView)

        bottomHairlineView.wantsLayer = true
        bottomHairlineView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        bottomHairlineView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomHairlineView)

        lockIconView.imageScaling = .scaleProportionallyDown
        lockIconView.setContentHuggingPriority(.required, for: .horizontal)
        lockIconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.textColor = NSColor.white.withAlphaComponent(0.90)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.usesSingleLineMode = true
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        centerStack.orientation = .horizontal
        centerStack.alignment = .centerY
        centerStack.spacing = 5.0
        centerStack.translatesAutoresizingMaskIntoConstraints = false
        centerStack.addArrangedSubview(lockIconView)
        centerStack.addArrangedSubview(titleLabel)
        addSubview(centerStack)

        statusBadgeContainer.wantsLayer = true
        statusBadgeContainer.alphaValue = 0.0
        statusBadgeContainer.layer?.cornerRadius = 7.5
        statusBadgeContainer.layer?.cornerCurve = .continuous
        statusBadgeContainer.layer?.backgroundColor = GlintTheme.pulseAmber.withAlphaComponent(0.16).cgColor
        statusBadgeContainer.layer?.borderWidth = 0.5
        statusBadgeContainer.layer?.borderColor = GlintTheme.pulseAmber.withAlphaComponent(0.45).cgColor
        statusBadgeContainer.translatesAutoresizingMaskIntoConstraints = false

        statusBadgeLabel.font = .systemFont(ofSize: 10.0, weight: .semibold)
        statusBadgeLabel.textColor = GlintTheme.pulseAmber
        statusBadgeLabel.lineBreakMode = .byTruncatingTail
        statusBadgeLabel.maximumNumberOfLines = 1
        statusBadgeLabel.usesSingleLineMode = true
        statusBadgeLabel.isEditable = false
        statusBadgeLabel.isSelectable = false
        statusBadgeLabel.isBezeled = false
        statusBadgeLabel.drawsBackground = false
        statusBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        statusBadgeContainer.addSubview(statusBadgeLabel)
        addSubview(statusBadgeContainer)

        closeButton.onClick = { [weak self] in
            self?.onCloseRequested?()
        }
        addSubview(closeButton)

        progressBarView.wantsLayer = true
        progressBarView.alphaValue = 0.0
        progressBarView.layer?.backgroundColor = GlintTheme.pulseAmber.cgColor
        addSubview(progressBarView)

        let centerXConstraint = centerStack.centerXAnchor.constraint(equalTo: centerXAnchor)
        centerXConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            visualEffectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            visualEffectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            visualEffectView.topAnchor.constraint(equalTo: topAnchor),
            visualEffectView.bottomAnchor.constraint(equalTo: bottomAnchor),

            obsidianTintView.leadingAnchor.constraint(equalTo: leadingAnchor),
            obsidianTintView.trailingAnchor.constraint(equalTo: trailingAnchor),
            obsidianTintView.topAnchor.constraint(equalTo: topAnchor),
            obsidianTintView.bottomAnchor.constraint(equalTo: bottomAnchor),

            bottomHairlineView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomHairlineView.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomHairlineView.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomHairlineView.heightAnchor.constraint(equalToConstant: 0.5),

            centerXConstraint,
            centerStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            centerStack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12.0),
            centerStack.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -8.0),

            statusBadgeContainer.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -6.0),
            statusBadgeContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusBadgeContainer.heightAnchor.constraint(equalToConstant: 17.0),
            statusBadgeContainer.widthAnchor.constraint(lessThanOrEqualToConstant: 210.0),

            statusBadgeLabel.leadingAnchor.constraint(equalTo: statusBadgeContainer.leadingAnchor, constant: 6.0),
            statusBadgeLabel.trailingAnchor.constraint(equalTo: statusBadgeContainer.trailingAnchor, constant: -6.0),
            statusBadgeLabel.centerYAnchor.constraint(equalTo: statusBadgeContainer.centerYAnchor),

            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6.0),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
}

// MARK: - OAuthPopupController

/// Floating `520 × 680` popup controller hosting a linked WebKit `WKWebView` created via
/// `WKUIDelegate.webView(_:createWebViewWith:for:windowFeatures:)`. Preserves both the parent
/// tool's `WKWebsiteDataStore` and `window.opener` so OAuth/SSO callbacks (`postMessage` +
/// `window.close()`) complete seamlessly.
@MainActor
final class OAuthPopupController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    private static let popupSize = NSSize(width: 520.0, height: 680.0)

    private let panel: OAuthPopupPanel
    private let headerView = OAuthPopupHeaderView(frame: .zero)
    private weak var parentWindow: NSWindow?
    private let onClosed: @MainActor (OAuthPopupController) -> Void

    let webView: WKWebView

    private var observations: [NSKeyValueObservation] = []
    private var keyDownMonitor: Any?
    private var isClosed = false

    /// Initializes the popup using the **exact** `configuration` provided by WebKit's `createWebViewWith`
    /// without manually issuing `webView.load(_:)` so WebKit attaches `window.opener` and loads the
    /// triggering OAuth navigation request itself.
    init(
        configuration: WKWebViewConfiguration,
        initialURL: URL?,
        parentWindow: NSWindow,
        onClosed: @escaping @MainActor (OAuthPopupController) -> Void
    ) {
        self.parentWindow = parentWindow
        self.onClosed = onClosed

        let targetFrame = Self.centeredFrame(over: parentWindow)
        self.panel = OAuthPopupPanel(contentRect: targetFrame)

        // CRITICAL: Construct `WKWebView` with WebKit's exact `configuration` (preserving `window.opener`
        // and the parent's `WKWebsiteDataStore`), and do NOT manually call `webView.load(...)`.
        let linkedWebView = WKWebView(frame: .zero, configuration: configuration)
        linkedWebView.customUserAgent = GlintTheme.safariUserAgent
        linkedWebView.allowsBackForwardNavigationGestures = true
        linkedWebView.translatesAutoresizingMaskIntoConstraints = false
        self.webView = linkedWebView

        super.init()

        linkedWebView.navigationDelegate = self
        linkedWebView.uiDelegate = self
        panel.delegate = self

        panel.onCancelOperation = { [weak self] in
            self?.closePopup()
        }
        headerView.onCloseRequested = { [weak self] in
            self?.closePopup()
        }

        setupContentLayout()
        headerView.update(url: initialURL, title: nil)
        bindObservations()
    }

    // MARK: - Presentation & Dismissal

    func present() {
        guard !isClosed else { return }
        installKeyMonitorIfNeeded()
        panel.surfaceView.layoutSubtreeIfNeeded()
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeFirstResponder(webView)
    }

    func closePopup(restoreParentFocus: Bool = true) {
        guard !isClosed else { return }
        isClosed = true

        removeKeyMonitor()
        headerView.cancelTasks()
        for obs in observations {
            obs.invalidate()
        }
        observations.removeAll()

        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()

        panel.delegate = nil
        panel.orderOut(nil)

        if restoreParentFocus, let parent = parentWindow, parent.isVisible {
            parent.makeKeyAndOrderFront(nil)
        }

        onClosed(self)
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        closePopup()
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        if navigationAction.shouldPerformDownload {
            return .download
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
                let initialSnapshot = DownloadProgressSnapshot(
                    filename: filename,
                    completedBytes: 0,
                    totalBytes: -1,
                    activeCount: GlintDownloadManager.shared.activeDownloadCount
                )
                self?.headerView.showPersistentStatus(
                    DownloadPolicy.formatProgressBadge(initialSnapshot, compact: true)
                )
            },
            onProgress: { [weak self] snapshot in
                self?.headerView.showPersistentStatus(
                    DownloadPolicy.formatProgressBadge(snapshot, compact: true)
                )
            },
            onFinished: { [weak self] _, filename in
                let short = DownloadPolicy.truncatedFilenameForDisplay(filename, maxChars: 16)
                self?.headerView.showTransientStatus("已下载：\(short)")
            },
            onFailed: { [weak self] filename, _ in
                let short = DownloadPolicy.truncatedFilenameForDisplay(filename, maxChars: 16)
                self?.headerView.showTransientStatus("下载失败：\(short)")
            }
        )
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        headerView.update(url: webView.url, title: webView.title)
        headerView.updateProgress(1.0)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        headerView.updateProgress(1.0)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) {
        headerView.updateProgress(1.0)
    }

    // MARK: - WKUIDelegate

    func webViewDidClose(_ webView: WKWebView) {
        closePopup()
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard navigationAction.targetFrame == nil,
              let url = navigationAction.request.url,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        webView.load(navigationAction.request)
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

    // MARK: - Private Layout & KVO

    private func setupContentLayout() {
        let rootView = panel.surfaceView.contentContainerView

        headerView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(webView)
        rootView.addSubview(headerView)

        NSLayoutConstraint.activate([
            headerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            headerView.topAnchor.constraint(equalTo: rootView.topAnchor),
            headerView.heightAnchor.constraint(equalToConstant: OAuthPopupHeaderView.barHeight),

            webView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            webView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            webView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
        ])
    }

    private func bindObservations() {
        let urlObs = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isClosed else { return }
                self.headerView.update(url: self.webView.url, title: self.webView.title)
            }
        }

        let titleObs = webView.observe(\.title, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isClosed else { return }
                self.headerView.update(url: self.webView.url, title: self.webView.title)
                if let title = self.webView.title, !title.isEmpty {
                    self.panel.title = title
                }
            }
        }

        let progressObs = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isClosed else { return }
                self.headerView.updateProgress(self.webView.estimatedProgress)
            }
        }

        observations = [urlObs, titleObs, progressObs]
    }

    // MARK: - Private Keyboard Monitor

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
        guard !isClosed,
              panel.isVisible,
              eventWindowNumber == 0 || eventWindowNumber == panel.windowNumber else {
            return false
        }

        let chordModifiers = modifierFlags.intersection([.command, .option, .control, .shift])
        let keyChars = charactersIgnoringModifiers?.lowercased() ?? ""

        // `Esc` or `⌘W` -> close OAuth popup cleanly.
        if keyCode == 53 && chordModifiers.intersection([.command, .option, .control]).isEmpty {
            closePopup()
            return true
        }
        if chordModifiers == [.command] && keyChars == "w" {
            closePopup()
            return true
        }

        // `⌘⇧L` -> trigger Bitwarden autofill directly inside the OAuth popup!
        if chordModifiers == [.command, .shift] && keyChars == "l" {
            BitwardenService.shared.triggerAutofill(
                in: webView,
                anchorWindow: panel,
                statusToast: { [weak self] msg in
                    self?.headerView.showTransientStatus(msg)
                }
            )
            return true
        }

        // Standard reload / back / forward convenience shortcuts.
        if chordModifiers == [.command] && keyChars == "r" {
            webView.reload()
            return true
        }
        if chordModifiers == [.command] && (keyChars == "[" || keyCode == 33) {
            webView.goBack()
            return true
        }
        if chordModifiers == [.command] && (keyChars == "]" || keyCode == 30) {
            webView.goForward()
            return true
        }

        return false
    }

    // MARK: - Window Frame Geometry

    private static func centeredFrame(over parentWindow: NSWindow) -> NSRect {
        let screen = parentWindow.screen ?? NSScreen.main ?? NSScreen.screens.first
        let parentFrame = parentWindow.frame

        guard let visibleFrame = screen?.visibleFrame,
              visibleFrame.width > 0,
              visibleFrame.height > 0 else {
            return NSRect(
                x: (parentFrame.midX - popupSize.width * 0.5).rounded(),
                y: (parentFrame.midY - popupSize.height * 0.5).rounded(),
                width: popupSize.width,
                height: popupSize.height
            )
        }

        let marginX = min(16.0, max((visibleFrame.width - 1.0) * 0.5, 0.0))
        let marginY = min(16.0, max((visibleFrame.height - 1.0) * 0.5, 0.0))
        let usableFrame = visibleFrame.insetBy(dx: marginX, dy: marginY)

        let width = min(popupSize.width, usableFrame.width).rounded()
        let height = min(popupSize.height, usableFrame.height).rounded()

        let rawX = parentFrame.midX - width * 0.5
        let rawY = parentFrame.midY - height * 0.5

        let maxOriginX = max(usableFrame.minX, usableFrame.maxX - width)
        let maxOriginY = max(usableFrame.minY, usableFrame.maxY - height)

        let originX = min(max(rawX, usableFrame.minX), maxOriginX).rounded()
        let originY = min(max(rawY, usableFrame.minY), maxOriginY).rounded()

        return NSRect(x: originX, y: originY, width: width, height: height)
    }
}
