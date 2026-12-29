import AppKit
import GlintCore

/// Clickable centered domain pill inside the `28pt` Mode A header bar.
/// Defaults to an invisible chrome-free region matching the minimalist titlebar, reveals a subtle
/// Ion Cyan pill on hover with a pointing-hand cursor, triggers Velja on tap, and hands off
/// drags (`>= 4pt`) to move the host window.
@MainActor
private final class PeekHeaderDomainRegionView: NSView {
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?
    private var mouseDownWindowPoint: NSPoint?
    private var didStartWindowDrag = false

    var onClick: (@MainActor (_ isFnPressed: Bool) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 6.0
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.5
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

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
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
        mouseDownWindowPoint = event.locationInWindow
        didStartWindowDrag = false
        alphaValue = 0.78
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartWindowDrag, let startPoint = mouseDownWindowPoint else { return }
        let dx = event.locationInWindow.x - startPoint.x
        let dy = event.locationInWindow.y - startPoint.y
        if hypot(dx, dy) >= 4.0 {
            didStartWindowDrag = true
            alphaValue = 1.0
            window?.performDrag(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        alphaValue = 1.0
        defer {
            mouseDownWindowPoint = nil
            didStartWindowDrag = false
        }
        guard !didStartWindowDrag else { return }
        let localPoint = convert(event.locationInWindow, from: nil)
        if bounds.contains(localPoint) {
            let isFnPressed = event.modifierFlags.contains(.function)
                || NSEvent.modifierFlags.contains(.function)
                || CGEventSource.flagsState(.combinedSessionState).contains(.maskSecondaryFn)
            onClick?(isFnPressed)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        if isHovered {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
            layer?.borderColor = GlintTheme.ionCyan.withAlphaComponent(0.32).cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderColor = NSColor.clear.cgColor
        }
    }
}

/// Minimal `28pt` frosted-glass top bar for Mode A displaying optional shared-login badge,
/// clickable centered domain region (triggers Velja browser picker on tap, drags on `>= 4pt`),
/// full-URL hover tooltip, transient status capsule (`"Copied"`, Bitwarden autofill / auth-mode toast),
/// window drag support, and `1.5pt` progress line.
@MainActor
final class PeekHeaderView: NSView {
    private let visualEffectView = NSVisualEffectView()
    private let obsidianTintView = NSView()
    private let bottomHairlineView = NSView()
    private let progressBarView = NSView()

    private let authBadgeContainer = NSView()
    private let authBadgeLabel = NSTextField(labelWithString: "共享登录态")

    private let domainRegionView = PeekHeaderDomainRegionView(frame: .zero)
    private let centerStack = NSStackView()
    private let securityIconView = NSImageView()
    private let domainLabel = NSTextField(labelWithString: "")

    private let statusBadgeContainer = NSView()
    private let statusBadgeLabel = NSTextField(labelWithString: "Copied")

    var onDomainRegionClick: (@MainActor (_ isFnPressed: Bool, _ anchorView: NSView) -> Void)?
    var browserPickerAnchorView: NSView {
        domainRegionView
    }

    private var centerLeadingStandardConstraint: NSLayoutConstraint?
    private var centerLeadingAuthConstraint: NSLayoutConstraint?

    private var currentStatusAccent: NSColor = GlintTheme.ionCyan
    private var currentProgress: Double = 0.0
    private var isProgressVisible: Bool = false
    private var statusDismissTask: Task<Void, Never>?
    private var progressFadeTask: Task<Void, Never>?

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

    /// Cancels any pending transient header animations when tearing down a preview session.
    func resetTransientState() {
        statusDismissTask?.cancel()
        statusDismissTask = nil
        progressFadeTask?.cancel()
        progressFadeTask = nil
        statusBadgeContainer.alphaValue = 0.0
        progressBarView.alphaValue = 0.0
        isProgressVisible = false
        currentProgress = 0.0
    }

    // MARK: - Public Updates

    /// Toggles the leading Pulse Amber `"共享登录态"` capsule badge when Mode A runs on the shared login store.
    func setAuthenticatedMode(_ authenticated: Bool) {
        authBadgeContainer.isHidden = !authenticated
        centerLeadingStandardConstraint?.isActive = !authenticated
        centerLeadingAuthConstraint?.isActive = authenticated
    }

    /// Updates the security lock icon, centered clean domain label, and full-URL hover tooltip.
    func updateURL(_ url: URL) {
        domainLabel.stringValue = GlintTheme.displayHost(for: url)
        let fullURLString = url.absoluteString
        toolTip = fullURLString
        domainLabel.toolTip = nil
        domainRegionView.toolTip = "\(fullURLString)\n点击用主力浏览器打开 (⌘O) · Fn+点击通过 Velja 选择浏览器 (⌥⌘O)"

        let symbolName: String
        let symbolColor: NSColor
        if GlintTheme.isSecureHTTPS(url) {
            symbolName = "lock.fill"
            symbolColor = NSColor.white.withAlphaComponent(0.72)
        } else if url.scheme?.lowercased() == "http" {
            symbolName = "lock.slash"
            symbolColor = GlintTheme.pulseAmber.withAlphaComponent(0.90)
        } else {
            symbolName = "globe"
            symbolColor = NSColor.white.withAlphaComponent(0.72)
        }

        if let baseImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: symbolName) {
            let config = NSImage.SymbolConfiguration(pointSize: 10.0, weight: .semibold)
            securityIconView.image = baseImage.withSymbolConfiguration(config)
        }
        securityIconView.contentTintColor = symbolColor
    }

    /// Updates the `1.5pt` Ion Cyan bottom progress line (`0.0 ... 1.0`) and smoothly fades out on completion.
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
            currentProgress = max(clamped, 0.05)
            isProgressVisible = true
            progressBarView.alphaValue = 1.0
            needsLayout = true
        }
    }

    /// Displays a transient status capsule on the trailing edge of the header bar and auto-fades it out.
    func showTransientStatus(_ text: String, accent: NSColor = GlintTheme.ionCyan) {
        statusDismissTask?.cancel()

        currentStatusAccent = accent
        statusBadgeLabel.stringValue = text
        statusBadgeLabel.textColor = accent
        statusBadgeContainer.layer?.backgroundColor = accent.withAlphaComponent(0.16).cgColor
        statusBadgeContainer.layer?.borderColor = accent.withAlphaComponent(0.45).cgColor

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            statusBadgeContainer.animator().alphaValue = 1.0
        }

        let holdDurationNanoseconds: UInt64 = (text == "Copied") ? 1_200_000_000 : 2_200_000_000
        statusDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: holdDurationNanoseconds)
            guard let self, !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.statusBadgeContainer.animator().alphaValue = 0.0
            }
        }
    }

    /// Flashes the transient `"Copied"` badge in Ion Cyan (`#2DD4BF`) and fades it back out after ~1.2s.
    func showCopiedFeedback() {
        showTransientStatus("Copied", accent: GlintTheme.ionCyan)
    }

    // MARK: - Window Drag & Layout

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Allow centered domain region to receive hover/click/tooltip/drag disambiguation while
        // keeping the rest of the 28pt bar directly draggable with the full-URL tooltip.
        guard let hit = super.hitTest(point) else { return nil }
        if hit === domainRegionView || hit.isDescendant(of: domainRegionView) {
            return domainRegionView
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func layout() {
        super.layout()
        let targetWidth = isProgressVisible ? bounds.width * CGFloat(currentProgress) : 0.0
        progressBarView.frame = NSRect(
            x: 0.0,
            y: 0.0,
            width: targetWidth,
            height: GlintTheme.progressBarHeight
        )
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        obsidianTintView.layer?.backgroundColor = GlintTheme.obsidianSurface.cgColor
        progressBarView.layer?.backgroundColor = GlintTheme.ionCyan.cgColor
        authBadgeContainer.layer?.backgroundColor = GlintTheme.pulseAmber.withAlphaComponent(0.16).cgColor
        authBadgeContainer.layer?.borderColor = GlintTheme.pulseAmber.withAlphaComponent(0.48).cgColor
        statusBadgeContainer.layer?.backgroundColor = currentStatusAccent.withAlphaComponent(0.16).cgColor
        statusBadgeContainer.layer?.borderColor = currentStatusAccent.withAlphaComponent(0.45).cgColor
    }

    // MARK: - Private Setup

    private func setupViews() {
        // 1. Frosted HUD glass backdrop
        visualEffectView.material = .hudWindow
        visualEffectView.blendingMode = .behindWindow
        visualEffectView.state = .active
        visualEffectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(visualEffectView)

        // 2. Obsidian Glass (#0F172A @ 78%) tint layer
        obsidianTintView.wantsLayer = true
        obsidianTintView.layer?.backgroundColor = GlintTheme.obsidianSurface.cgColor
        obsidianTintView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(obsidianTintView)

        // 3. Subtle bottom hairline divider
        bottomHairlineView.wantsLayer = true
        bottomHairlineView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        bottomHairlineView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomHairlineView)

        // 4. Leading Pulse Amber "共享登录态" capsule (hidden in incognito Mode A)
        authBadgeContainer.wantsLayer = true
        authBadgeContainer.isHidden = true
        authBadgeContainer.layer?.cornerRadius = 8.0
        authBadgeContainer.layer?.cornerCurve = .continuous
        authBadgeContainer.layer?.backgroundColor = GlintTheme.pulseAmber.withAlphaComponent(0.16).cgColor
        authBadgeContainer.layer?.borderWidth = 0.5
        authBadgeContainer.layer?.borderColor = GlintTheme.pulseAmber.withAlphaComponent(0.48).cgColor
        authBadgeContainer.translatesAutoresizingMaskIntoConstraints = false

        authBadgeLabel.font = .systemFont(ofSize: 10.0, weight: .semibold)
        authBadgeLabel.textColor = GlintTheme.pulseAmber
        authBadgeLabel.isEditable = false
        authBadgeLabel.isSelectable = false
        authBadgeLabel.isBezeled = false
        authBadgeLabel.drawsBackground = false
        authBadgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        authBadgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        authBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        authBadgeContainer.addSubview(authBadgeLabel)
        addSubview(authBadgeContainer)

        // 5. Centered security icon + primary domain label
        securityIconView.imageScaling = .scaleProportionallyDown
        securityIconView.setContentHuggingPriority(.required, for: .horizontal)
        securityIconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        domainLabel.font = .systemFont(ofSize: 12.0, weight: .medium)
        domainLabel.textColor = NSColor.white.withAlphaComponent(0.90)
        domainLabel.lineBreakMode = .byTruncatingMiddle
        domainLabel.maximumNumberOfLines = 1
        domainLabel.usesSingleLineMode = true
        domainLabel.isEditable = false
        domainLabel.isSelectable = false
        domainLabel.isBezeled = false
        domainLabel.drawsBackground = false
        domainLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        centerStack.orientation = .horizontal
        centerStack.alignment = .centerY
        centerStack.spacing = 5.0
        centerStack.translatesAutoresizingMaskIntoConstraints = false
        centerStack.addArrangedSubview(securityIconView)
        centerStack.addArrangedSubview(domainLabel)

        domainRegionView.onClick = { [weak self] isFnPressed in
            guard let self else { return }
            self.onDomainRegionClick?(isFnPressed, self.domainRegionView)
        }
        domainRegionView.addSubview(centerStack)
        addSubview(domainRegionView)

        // 6. Transient status / "Copied" capsule badge on trailing side
        statusBadgeContainer.wantsLayer = true
        statusBadgeContainer.alphaValue = 0.0
        statusBadgeContainer.layer?.cornerRadius = 8.0
        statusBadgeContainer.layer?.cornerCurve = .continuous
        statusBadgeContainer.layer?.backgroundColor = GlintTheme.ionCyan.withAlphaComponent(0.16).cgColor
        statusBadgeContainer.layer?.borderWidth = 0.5
        statusBadgeContainer.layer?.borderColor = GlintTheme.ionCyan.withAlphaComponent(0.45).cgColor
        statusBadgeContainer.translatesAutoresizingMaskIntoConstraints = false

        statusBadgeLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        statusBadgeLabel.textColor = GlintTheme.ionCyan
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

        // 7. Bottom 1.5pt Ion Cyan loading progress line (frame managed in `layout()`)
        progressBarView.wantsLayer = true
        progressBarView.alphaValue = 0.0
        progressBarView.layer?.backgroundColor = GlintTheme.ionCyan.cgColor
        addSubview(progressBarView)

        let centerXConstraint = domainRegionView.centerXAnchor.constraint(equalTo: centerXAnchor)
        centerXConstraint.priority = .defaultHigh

        let leadingStandard = domainRegionView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12.0)
        let leadingAuth = domainRegionView.leadingAnchor.constraint(
            greaterThanOrEqualTo: authBadgeContainer.trailingAnchor,
            constant: 8.0
        )
        leadingAuth.isActive = false
        self.centerLeadingStandardConstraint = leadingStandard
        self.centerLeadingAuthConstraint = leadingAuth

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

            authBadgeContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10.0),
            authBadgeContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            authBadgeContainer.heightAnchor.constraint(equalToConstant: 17.0),

            authBadgeLabel.leadingAnchor.constraint(equalTo: authBadgeContainer.leadingAnchor, constant: 6.0),
            authBadgeLabel.trailingAnchor.constraint(equalTo: authBadgeContainer.trailingAnchor, constant: -6.0),
            authBadgeLabel.centerYAnchor.constraint(equalTo: authBadgeContainer.centerYAnchor),

            centerXConstraint,
            domainRegionView.centerYAnchor.constraint(equalTo: centerYAnchor),
            domainRegionView.heightAnchor.constraint(equalToConstant: 20.0),
            leadingStandard,
            domainRegionView.trailingAnchor.constraint(lessThanOrEqualTo: statusBadgeContainer.leadingAnchor, constant: -8.0),

            centerStack.leadingAnchor.constraint(equalTo: domainRegionView.leadingAnchor, constant: 8.0),
            centerStack.trailingAnchor.constraint(equalTo: domainRegionView.trailingAnchor, constant: -8.0),
            centerStack.centerYAnchor.constraint(equalTo: domainRegionView.centerYAnchor),

            statusBadgeContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10.0),
            statusBadgeContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusBadgeContainer.heightAnchor.constraint(equalToConstant: 17.0),
            statusBadgeContainer.widthAnchor.constraint(lessThanOrEqualToConstant: 240.0),

            statusBadgeLabel.leadingAnchor.constraint(equalTo: statusBadgeContainer.leadingAnchor, constant: 6.5),
            statusBadgeLabel.trailingAnchor.constraint(equalTo: statusBadgeContainer.trailingAnchor, constant: -6.5),
            statusBadgeLabel.centerYAnchor.constraint(equalTo: statusBadgeContainer.centerYAnchor)
        ])

        TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: self)
    }
}
