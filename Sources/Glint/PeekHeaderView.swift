import AppKit
import GlintCore

/// Minimal `28pt` frosted-glass top bar for Mode A displaying security status, clean domain,
/// full-URL hover tooltip, `"Copied"` Ion Cyan flash badge, window drag support, and `1.5pt` progress line.
@MainActor
final class PeekHeaderView: NSView {
    private let visualEffectView = NSVisualEffectView()
    private let obsidianTintView = NSView()
    private let bottomHairlineView = NSView()
    private let progressBarView = NSView()

    private let centerStack = NSStackView()
    private let securityIconView = NSImageView()
    private let domainLabel = NSTextField(labelWithString: "")

    private let copiedBadgeContainer = NSView()
    private let copiedBadgeLabel = NSTextField(labelWithString: "Copied")

    private var currentProgress: Double = 0.0
    private var isProgressVisible: Bool = false
    private var copiedDismissTask: Task<Void, Never>?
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
        copiedDismissTask?.cancel()
        copiedDismissTask = nil
        progressFadeTask?.cancel()
        progressFadeTask = nil
        copiedBadgeContainer.alphaValue = 0.0
        progressBarView.alphaValue = 0.0
        isProgressVisible = false
        currentProgress = 0.0
    }

    // MARK: - Public Updates

    /// Updates the security lock icon, centered clean domain label, and full-URL hover tooltip.
    func updateURL(_ url: URL) {
        domainLabel.stringValue = GlintTheme.displayHost(for: url)
        let fullURLString = url.absoluteString
        toolTip = fullURLString
        domainLabel.toolTip = fullURLString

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

    /// Flashes the transient `"Copied"` badge in Ion Cyan (`#2DD4BF`) and fades it back out after ~1.2s.
    func showCopiedFeedback() {
        copiedDismissTask?.cancel()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            copiedBadgeContainer.animator().alphaValue = 1.0
        }

        copiedDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self, !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.copiedBadgeContainer.animator().alphaValue = 0.0
            }
        }
    }

    // MARK: - Window Drag & Layout

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Route all pointer hover (tooltip) and drag interactions inside the 28pt bar directly to `self`.
        super.hitTest(point) != nil ? self : nil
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
        copiedBadgeContainer.layer?.backgroundColor = GlintTheme.ionCyan.withAlphaComponent(0.16).cgColor
        copiedBadgeContainer.layer?.borderColor = GlintTheme.ionCyan.withAlphaComponent(0.45).cgColor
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

        // 4. Centered security icon + primary domain label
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
        addSubview(centerStack)

        // 5. Transient Ion Cyan "Copied" capsule badge on trailing side
        copiedBadgeContainer.wantsLayer = true
        copiedBadgeContainer.alphaValue = 0.0
        copiedBadgeContainer.layer?.cornerRadius = 8.0
        copiedBadgeContainer.layer?.cornerCurve = .continuous
        copiedBadgeContainer.layer?.backgroundColor = GlintTheme.ionCyan.withAlphaComponent(0.16).cgColor
        copiedBadgeContainer.layer?.borderWidth = 0.5
        copiedBadgeContainer.layer?.borderColor = GlintTheme.ionCyan.withAlphaComponent(0.45).cgColor
        copiedBadgeContainer.translatesAutoresizingMaskIntoConstraints = false

        copiedBadgeLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        copiedBadgeLabel.textColor = GlintTheme.ionCyan
        copiedBadgeLabel.isEditable = false
        copiedBadgeLabel.isSelectable = false
        copiedBadgeLabel.isBezeled = false
        copiedBadgeLabel.drawsBackground = false
        copiedBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        copiedBadgeContainer.addSubview(copiedBadgeLabel)
        addSubview(copiedBadgeContainer)

        // 6. Bottom 1.5pt Ion Cyan loading progress line (frame managed in `layout()`)
        progressBarView.wantsLayer = true
        progressBarView.alphaValue = 0.0
        progressBarView.layer?.backgroundColor = GlintTheme.ionCyan.cgColor
        addSubview(progressBarView)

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

            centerStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            centerStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            centerStack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16.0),
            centerStack.trailingAnchor.constraint(lessThanOrEqualTo: copiedBadgeContainer.leadingAnchor, constant: -8.0),

            copiedBadgeContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10.0),
            copiedBadgeContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            copiedBadgeContainer.heightAnchor.constraint(equalToConstant: 17.0),

            copiedBadgeLabel.leadingAnchor.constraint(equalTo: copiedBadgeContainer.leadingAnchor, constant: 6.5),
            copiedBadgeLabel.trailingAnchor.constraint(equalTo: copiedBadgeContainer.trailingAnchor, constant: -6.5),
            copiedBadgeLabel.centerYAnchor.constraint(equalTo: copiedBadgeContainer.centerYAnchor)
        ])
    }
}
