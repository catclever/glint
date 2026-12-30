import AppKit
import GlintCore

/// Clickable centered domain pill inside the `28pt` Mode A header bar.
/// Defaults to an invisible chrome-free region matching the minimalist titlebar, reveals a subtle
/// Ion Cyan pill on hover with a pointing-hand cursor, triggers Velja on tap, and hands off
/// drags (`>= 4pt`) to move the host window.
/*
 * [Bug Fix — Make Mode A Domain Region Clickable Inside the Top 32pt Titlebar Band]
 * 1. Problem Fixed: Inside a `.titled + .fullSizeContentView` movable window on macOS 27.2.1,
 *    `PeekHeaderDomainRegionView` failed to receive clicks (`domainClicks=0`, routed to window drag)
 *    because it inherited `mouseDownCanMoveWindow == true`, `acceptsFirstResponder == false`
 *    (AppKit silently drops `leftMouseDown`/`leftMouseUp` inside the top `32pt` titlebar band while
 *    `window.isMovable == true`), `acceptsFirstMouse(for:) == false`, and lacked `hitTest(_:)`.
 * 2. Resolution Logic: Override `mouseDownCanMoveWindow = false`, `acceptsFirstResponder = true`,
 *    `focusRingType = .none`, `acceptsFirstMouse(for:) = true`, and deterministic `hitTest(_:)`.
 *    Gate `mouseUp(with:)` on `mouseDownWindowPoint != nil && !didStartWindowDrag` while preserving
 *    the `>= 4pt` `mouseDragged(with:)` handoff to `window?.performDrag(with: event)`.
 * 3. Caveats for Subsequent Development: Do not revert `acceptsFirstResponder` to `false` or set
 *    `mouseDownCanMoveWindow = true` on interactive views inside `PeekHeaderView`.
 */
@MainActor
private final class PeekHeaderDomainRegionView: NSView {
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?
    private var mouseDownWindowPoint: NSPoint?
    private var didStartWindowDrag = false

    var onClick: (@MainActor (_ isFnPressed: Bool) -> Void)?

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
        let hadMouseDown = (mouseDownWindowPoint != nil)
        defer {
            mouseDownWindowPoint = nil
            didStartWindowDrag = false
        }
        guard hadMouseDown, !didStartWindowDrag else { return }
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

/// Trailing capsule inside the `28pt` Mode A header bar supporting live download progress fill
/// (`progressFillView` behind the label, clipped inside the rounded capsule) and optional click-to-reveal
/// interaction (pointing-hand cursor + subtle hover brighten when `onClick != nil`, draggable otherwise).
/*
 * [Bug Fix — Make Clickable Status/Download Badge Receive Clicks Inside the Top 32pt Titlebar Band]
 * 1. Problem Fixed: When `onClick != nil` (e.g., reveal downloaded file in Finder), `PeekStatusBadgeView`
 *    failed to receive clicks inside the `28pt` Mode A header on macOS 27.2.1 because it inherited
 *    `mouseDownCanMoveWindow == true`, `acceptsFirstResponder == false`, `acceptsFirstMouse == false`,
 *    and lacked `hitTest(_:)`.
 * 2. Resolution Logic: Return `mouseDownCanMoveWindow = !isClickableAndVisible` and
 *    `acceptsFirstResponder = isClickableAndVisible` so clickable badges receive `mouseDown`/`mouseUp`
 *    while tooltip-only badges (e.g., active download progress) remain draggable. Return `nil` from
 *    `hitTest(_:)` when `!shouldReceivePointerEvents` (preserving click-through) and `self` otherwise.
 *    Gate `mouseUp(with:)` on `isPressed`.
 * 3. Caveats for Subsequent Development: Keep `isClickableAndVisible` consistent across `hitTest`,
 *    `mouseDownCanMoveWindow`, and `acceptsFirstResponder`; never leave `acceptsFirstResponder == false`
 *    when `onClick != nil`.
 */
@MainActor
private final class PeekStatusBadgeView: NSView {
    private let progressFillView = NSView()
    let label = NSTextField(labelWithString: "Copied")

    private var accentColor: NSColor = GlintTheme.ionCyan
    private var progressFraction: Double?
    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    var onClick: (@MainActor () -> Void)?

    var isClickableAndVisible: Bool {
        onClick != nil && alphaValue > 0.05 && !isHidden
    }

    var shouldReceivePointerEvents: Bool {
        alphaValue > 0.05 && !isHidden && (onClick != nil || (toolTip?.isEmpty == false))
    }

    override var mouseDownCanMoveWindow: Bool {
        !isClickableAndVisible
    }

    override var acceptsFirstResponder: Bool {
        isClickableAndVisible
    }

    override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard shouldReceivePointerEvents else { return nil }
        let localPoint = convert(point, from: superview)
        return bounds.contains(localPoint) ? self : nil
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        alphaValue = 0.0
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = 8.0
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5

        progressFillView.wantsLayer = true
        progressFillView.isHidden = true
        addSubview(progressFillView)

        label.font = .systemFont(ofSize: 10.5, weight: .semibold)
        label.textColor = GlintTheme.ionCyan
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.usesSingleLineMode = true
        label.isEditable = false
        label.isSelectable = false
        label.isBezeled = false
        label.drawsBackground = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6.5),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6.5),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyStyle(
        text: String,
        accent: NSColor,
        progressFraction: Double?,
        tooltip: String?,
        onClick: (@MainActor () -> Void)?
    ) {
        accentColor = accent
        label.stringValue = text
        self.progressFraction = progressFraction.map { min(max($0, 0.0), 1.0) }
        self.toolTip = tooltip
        self.onClick = onClick
        if onClick == nil {
            isHovered = false
        }
        progressFillView.isHidden = (self.progressFraction == nil)
        updateAppearance()
        needsLayout = true
        window?.invalidateCursorRects(for: self)
    }

    func clearInteraction() {
        onClick = nil
        toolTip = nil
        isHovered = false
        isPressed = false
        progressFraction = nil
        progressFillView.isHidden = true
        updateAppearance()
        needsLayout = true
        window?.invalidateCursorRects(for: self)
    }

    func reset() {
        alphaValue = 0.0
        clearInteraction()
    }

    func refreshAppearance() {
        updateAppearance()
    }

    override func layout() {
        super.layout()
        guard let fraction = progressFraction else {
            progressFillView.frame = .zero
            return
        }
        progressFillView.frame = NSRect(
            x: 0.0,
            y: 0.0,
            width: bounds.width * CGFloat(fraction),
            height: bounds.height
        )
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
        if isClickableAndVisible {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard isClickableAndVisible else { return }
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        if isHovered {
            isHovered = false
            updateAppearance()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isClickableAndVisible else {
            isPressed = false
            window?.performDrag(with: event)
            return
        }
        isPressed = true
        alphaValue = 0.80
    }

    override func mouseUp(with event: NSEvent) {
        defer { isPressed = false }
        guard isPressed, let action = onClick, alphaValue > 0.05 else {
            return
        }
        alphaValue = 1.0
        let localPoint = convert(event.locationInWindow, from: nil)
        if bounds.contains(localPoint) {
            action()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        label.textColor = accentColor
        progressFillView.layer?.backgroundColor = accentColor.withAlphaComponent(0.26).cgColor
        if isHovered && isClickableAndVisible {
            layer?.backgroundColor = accentColor.withAlphaComponent(0.28).cgColor
            layer?.borderColor = accentColor.withAlphaComponent(0.72).cgColor
        } else {
            layer?.backgroundColor = accentColor.withAlphaComponent(0.16).cgColor
            layer?.borderColor = accentColor.withAlphaComponent(0.45).cgColor
        }
    }
}

/// Minimal `28pt` frosted-glass top bar for Mode A displaying optional shared-login badge,
/// clickable centered domain region (triggers Velja browser picker on tap, drags on `>= 4pt`),
/// full-URL hover tooltip, live download progress / clickable status capsule,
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

    private let statusBadgeView = PeekStatusBadgeView(frame: .zero)

    var onDomainRegionClick: (@MainActor (_ isFnPressed: Bool, _ anchorView: NSView) -> Void)?
    var browserPickerAnchorView: NSView {
        domainRegionView
    }
    private(set) var isShowingActiveDownload: Bool = false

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
        isShowingActiveDownload = false
        statusBadgeView.reset()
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

    /// Displays a persistent live download progress capsule on the trailing edge of the Mode A header
    /// with an inner fill bar and drives the `1.5pt` bottom Ion Cyan progress line until completion/failure.
    func showDownloadProgress(_ snapshot: DownloadProgressSnapshot) {
        statusDismissTask?.cancel()
        statusDismissTask = nil

        isShowingActiveDownload = true
        currentStatusAccent = GlintTheme.ionCyan

        statusBadgeView.applyStyle(
            text: DownloadPolicy.formatProgressBadge(snapshot, compact: true),
            accent: GlintTheme.ionCyan,
            progressFraction: snapshot.fractionCompleted,
            tooltip: DownloadPolicy.formatProgressTooltip(snapshot),
            onClick: nil
        )

        if statusBadgeView.alphaValue < 0.99 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                statusBadgeView.animator().alphaValue = 1.0
            }
        }

        if let fraction = snapshot.fractionCompleted {
            updateProgress(min(max(fraction, 0.05), 0.99))
        } else {
            updateProgress(0.25)
        }
    }

    /// Displays a transient status capsule on the trailing edge of the header bar (optionally clickable
    /// with a custom tooltip and hold duration) and auto-fades it out.
    func showTransientStatus(
        _ text: String,
        accent: NSColor = GlintTheme.ionCyan,
        durationSeconds: Double? = nil,
        tooltip: String? = nil,
        onClick: (@MainActor () -> Void)? = nil
    ) {
        statusDismissTask?.cancel()
        isShowingActiveDownload = false
        currentStatusAccent = accent

        statusBadgeView.applyStyle(
            text: text,
            accent: accent,
            progressFraction: nil,
            tooltip: tooltip,
            onClick: onClick
        )

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            statusBadgeView.animator().alphaValue = 1.0
        }
        statusBadgeView.window?.invalidateCursorRects(for: statusBadgeView)

        let resolvedDuration = durationSeconds ?? ((text == "Copied") ? 1.2 : 2.2)
        let holdDurationNanoseconds = UInt64(max(resolvedDuration, 0.2) * 1_000_000_000.0)
        statusDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: holdDurationNanoseconds)
            guard let self, !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.statusBadgeView.animator().alphaValue = 0.0
            }
            guard !Task.isCancelled else { return }
            self.statusBadgeView.clearInteraction()
        }
    }

    /// Flashes the transient `"Copied"` badge in Ion Cyan (`#2DD4BF`) and fades it back out after ~1.2s.
    func showCopiedFeedback() {
        showTransientStatus("Copied", accent: GlintTheme.ionCyan)
    }

    // MARK: - Window Drag & Layout

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Allow centered domain region to receive hover/click/tooltip/drag disambiguation,
        // and allow the trailing status badge to receive clicks (e.g. reveal downloaded file in Finder)
        // or hover tooltips while keeping the rest of the 28pt bar directly draggable.
        guard let hit = super.hitTest(point) else { return nil }
        if hit === domainRegionView || hit.isDescendant(of: domainRegionView) {
            return domainRegionView
        }
        if statusBadgeView.shouldReceivePointerEvents,
           hit === statusBadgeView || hit.isDescendant(of: statusBadgeView) {
            return statusBadgeView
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
        statusBadgeView.refreshAppearance()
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

        // 6. Transient status / live download progress capsule badge on trailing side
        addSubview(statusBadgeView)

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
            domainRegionView.trailingAnchor.constraint(lessThanOrEqualTo: statusBadgeView.leadingAnchor, constant: -8.0),

            centerStack.leadingAnchor.constraint(equalTo: domainRegionView.leadingAnchor, constant: 8.0),
            centerStack.trailingAnchor.constraint(equalTo: domainRegionView.trailingAnchor, constant: -8.0),
            centerStack.centerYAnchor.constraint(equalTo: domainRegionView.centerYAnchor),

            statusBadgeView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10.0),
            statusBadgeView.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusBadgeView.heightAnchor.constraint(equalToConstant: 17.0),
            statusBadgeView.widthAnchor.constraint(lessThanOrEqualToConstant: 240.0)
        ])

        TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: self)
    }
}
