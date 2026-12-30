import AppKit
import Foundation
import GlintCore

/// Lightweight view-model describing a single tab inside `ToolSubTabBarView`.
struct ToolSubTabDescriptor: Equatable, Sendable {
    let id: UUID
    let title: String
    let isMain: Bool
    let isSelected: Bool
}

// MARK: - Sub-Tab Close Button

/*
 * [Bug Fix — Make Sub-Tab Close Button Clickable Inside the Top Titlebar Exclusion Zone]
 * 1. Problem Fixed: Inside a `.titled + .fullSizeContentView` movable window on macOS 27.2.1,
 *    `SubTabCloseButton` failed to receive clicks because (a) it inherited `mouseDownCanMoveWindow == true`
 *    (letting titlebar drag tracking swallow clicks), (b) `acceptsFirstResponder` defaulted to `false`
 *    (causing `NSWindow.sendEvent` to silently drop `leftMouseDown`/`leftMouseUp` inside the top `32pt`
 *    titlebar band even when `mouseDownCanMoveWindow == false`), (c) `acceptsFirstMouse(for:)` defaulted
 *    to `false`, and (d) it did not override `hitTest(_:)`, so clicks landed on the nested `NSImageView`.
 * 2. Resolution Logic: Override `mouseDownCanMoveWindow` to `false`, `acceptsFirstResponder` to `true`,
 *    `focusRingType` to `.none`, `acceptsFirstMouse(for:)` to `true`, and `hitTest(_:)` to return `self`
 *    for any visible point in `bounds`; also gate `mouseUp(with:)` on `isPressed` so stray mouse-ups
 *    cannot accidentally close a tab.
 * 3. Caveats for Subsequent Development: Do not revert `acceptsFirstResponder` to `false` or set
 *    `refusesFirstResponder = true` on interactive views placed inside the top `32pt` titlebar band of
 *    `ToolWindowPanel`; empirically, AppKit drops their `leftMouseDown`/`leftMouseUp` events while
 *    `window.isMovable == true`. Do not call `super.mouseDown(with:)` here so focus is not needlessly
 *    stolen from the active `WKWebView` when closing an inactive tab.
 */
@MainActor
private final class SubTabCloseButton: NSView {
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
        alphaValue = 0.70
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
        toolTip = "关闭子标签 (⌘W)"

        bgView.wantsLayer = true
        bgView.layer?.cornerRadius = 4.0
        bgView.layer?.cornerCurve = .continuous
        bgView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bgView)

        if let symbol = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold)
            iconView.image = symbol.withSymbolConfiguration(cfg)
        }
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        bgView.addSubview(iconView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 16.0),
            heightAnchor.constraint(equalToConstant: 16.0),

            bgView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bgView.trailingAnchor.constraint(equalTo: trailingAnchor),
            bgView.topAnchor.constraint(equalTo: topAnchor),
            bgView.bottomAnchor.constraint(equalTo: bottomAnchor),

            iconView.centerXAnchor.constraint(equalTo: bgView.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: bgView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 9.0),
            iconView.heightAnchor.constraint(equalToConstant: 9.0)
        ])
    }

    private func updateAppearance() {
        if isHovered {
            bgView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
            iconView.contentTintColor = NSColor.white.withAlphaComponent(0.95)
        } else {
            bgView.layer?.backgroundColor = NSColor.clear.cgColor
            iconView.contentTintColor = NSColor.white.withAlphaComponent(0.55)
        }
    }
}

// MARK: - Sub-Tab Pill View

/*
 * [Bug Fix — Make Sub-Tab Pills Deterministically Selectable Inside the Top Titlebar Band]
 * 1. Problem Fixed: Clicks on tab pills (especially their `titleLabel` `NSTextField` or padding) were
 *    dropped or treated as window drags inside the top `32pt` titlebar exclusion zone on macOS 27.2.1.
 * 2. Resolution Logic: Override `mouseDownCanMoveWindow` to `false`, `acceptsFirstResponder` to `true`,
 *    `focusRingType` to `.none`, and `acceptsFirstMouse(for:)` to `true`; route `hitTest(_:)` to
 *    `closeButton` for close-button hits on non-main tabs and to `self` everywhere else inside the pill.
 *    Track `isPressed` to guard `mouseUp(with:)` against stray mouse-ups.
 * 3. Caveats for Subsequent Development: Keep `closeButton` routing before returning `self` so close
 *    clicks never accidentally trigger `onSelect`. Preserve `acceptsFirstResponder == true` for the
 *    macOS 27.2.1 titlebar event-delivery gate documented on `SubTabCloseButton`.
 */
@MainActor
private final class ToolSubTabPillView: NSView {
    let tabID: UUID
    let isMain: Bool

    private let pillView = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let closeButton = SubTabCloseButton(frame: .zero)
    private let underlineView = NSView()

    private var isSelectedTab: Bool
    private var isHovered: Bool = false
    private var isPressed: Bool = false
    private var trackingAreaRef: NSTrackingArea?

    var onSelect: (@MainActor (UUID) -> Void)?
    var onClose: (@MainActor (UUID) -> Void)?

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
        guard let hit = super.hitTest(point) else { return nil }
        if !isMain, hit === closeButton || hit.isDescendant(of: closeButton) {
            return closeButton
        }
        return self
    }

    init(descriptor: ToolSubTabDescriptor) {
        self.tabID = descriptor.id
        self.isMain = descriptor.isMain
        self.isSelectedTab = descriptor.isSelected
        super.init(frame: .zero)
        setupViews(descriptor: descriptor)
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
        alphaValue = 0.80
    }

    override func mouseUp(with event: NSEvent) {
        defer { isPressed = false }
        alphaValue = 1.0
        guard isPressed else { return }
        let localPoint = convert(event.locationInWindow, from: nil)
        if bounds.contains(localPoint) {
            onSelect?(tabID)
        }
    }

    override func otherMouseUp(with event: NSEvent) {
        if !isMain, event.buttonNumber == 2 {
            let localPoint = convert(event.locationInWindow, from: nil)
            if bounds.contains(localPoint) {
                onClose?(tabID)
                return
            }
        }
        super.otherMouseUp(with: event)
    }

    private func setupViews(descriptor: ToolSubTabDescriptor) {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = descriptor.title
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        pillView.wantsLayer = true
        pillView.layer?.cornerRadius = 6.5
        pillView.layer?.cornerCurve = .continuous
        pillView.layer?.borderWidth = 0.5
        pillView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pillView)

        titleLabel.stringValue = descriptor.title
        titleLabel.font = .systemFont(ofSize: 11.5, weight: descriptor.isSelected ? .semibold : .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.usesSingleLineMode = true
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let innerViews: [NSView]
        if isMain {
            innerViews = [titleLabel]
        } else {
            closeButton.onClick = { [weak self] in
                guard let self else { return }
                self.onClose?(self.tabID)
            }
            innerViews = [titleLabel, closeButton]
        }

        let contentStack = NSStackView(views: innerViews)
        contentStack.orientation = .horizontal
        contentStack.alignment = .centerY
        contentStack.spacing = 5.0
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        pillView.addSubview(contentStack)

        underlineView.wantsLayer = true
        underlineView.layer?.cornerRadius = 1.0
        underlineView.layer?.backgroundColor = GlintTheme.pulseAmber.cgColor
        underlineView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(underlineView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: ToolSubTabBarView.barHeight),
            widthAnchor.constraint(lessThanOrEqualToConstant: 180.0),

            pillView.leadingAnchor.constraint(equalTo: leadingAnchor),
            pillView.trailingAnchor.constraint(equalTo: trailingAnchor),
            pillView.centerYAnchor.constraint(equalTo: centerYAnchor),
            pillView.heightAnchor.constraint(equalToConstant: 21.0),

            contentStack.leadingAnchor.constraint(equalTo: pillView.leadingAnchor, constant: 9.0),
            contentStack.trailingAnchor.constraint(equalTo: pillView.trailingAnchor, constant: isMain ? -9.0 : -5.0),
            contentStack.centerYAnchor.constraint(equalTo: pillView.centerYAnchor),

            underlineView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6.0),
            underlineView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6.0),
            underlineView.bottomAnchor.constraint(equalTo: bottomAnchor),
            underlineView.heightAnchor.constraint(equalToConstant: 2.0)
        ])
    }

    private func updateAppearance() {
        underlineView.isHidden = !isSelectedTab
        if isSelectedTab {
            pillView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.11).cgColor
            pillView.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
            titleLabel.textColor = NSColor.white.withAlphaComponent(0.95)
        } else if isHovered {
            pillView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
            pillView.layer?.borderColor = NSColor.white.withAlphaComponent(0.09).cgColor
            titleLabel.textColor = NSColor.white.withAlphaComponent(0.86)
        } else {
            pillView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.025).cgColor
            pillView.layer?.borderColor = NSColor.clear.cgColor
            titleLabel.textColor = NSColor.white.withAlphaComponent(0.66)
        }
    }
}

// MARK: - Horizontal Draggable Document View

@MainActor
private final class SubTabStripDocumentView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

// MARK: - ToolSubTabBarView

/// Dynamic `28pt` frosted Obsidian tab strip shown inside Mode B only when the currently visible tool
/// has more than one open tab (main tab + one or more in-tool sub-tabs).
@MainActor
final class ToolSubTabBarView: NSView {
    static let barHeight: CGFloat = 28.0

    private let visualEffectView = NSVisualEffectView()
    private let obsidianTintView = NSView()
    private let bottomHairlineView = NSView()
    private let scrollView = NSScrollView()
    private let documentView = SubTabStripDocumentView()
    private let tabsStack = NSStackView()

    private var lastDescriptors: [ToolSubTabDescriptor] = []

    var onSelectTab: (@MainActor (UUID) -> Void)?
    var onCloseTab: (@MainActor (UUID) -> Void)?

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

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        obsidianTintView.layer?.backgroundColor = GlintTheme.obsidianSurface.withAlphaComponent(0.92).cgColor
    }

    /// Rebuilds the horizontal strip of compact pill tabs when `tabs` changes.
    func update(tabs: [ToolSubTabDescriptor]) {
        guard tabs != lastDescriptors else { return }
        lastDescriptors = tabs

        for view in tabsStack.arrangedSubviews {
            tabsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        var selectedPillView: NSView?
        for descriptor in tabs {
            let pill = ToolSubTabPillView(descriptor: descriptor)
            pill.onSelect = { [weak self] tabID in
                self?.onSelectTab?(tabID)
            }
            pill.onClose = { [weak self] tabID in
                self?.onCloseTab?(tabID)
            }
            tabsStack.addArrangedSubview(pill)
            if descriptor.isSelected {
                selectedPillView = pill
            }
        }

        if let selectedPillView {
            layoutSubtreeIfNeeded()
            let rectInDocument = documentView.convert(selectedPillView.bounds, from: selectedPillView)
            documentView.scrollToVisible(rectInDocument.insetBy(dx: -8.0, dy: 0.0))
        }

        /*
         * [Bug Fix — Enable Indirect Trackpad Touches on Dynamically Created Sub-Tab Pills]
         * 1. Problem Fixed: Dynamically rebuilt `ToolSubTabPillView` items in `update(tabs:)` did not
         *    inherit `.indirect` touch opt-in, so 3-finger taps over the `28pt` sub-tab bar could be missed.
         * 2. Resolution Logic: Call `TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: self)` at the
         *    end of both `update(tabs:)` and `setupViews()`.
         * 3. Caveats for Subsequent Development: Keep this call after rebuilding `tabsStack`.
         */
        TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: self)
    }

    // MARK: - Private Setup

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

        /*
         * [Bug Fix — Prevent Titlebar Content Insets & Scroller Reservation Inside the 28pt Tab Strip]
         * 1. Problem Fixed: With `automaticallyAdjustsContentInsets = true` (default) inside a `.titled +
         *    .fullSizeContentView` window whose titlebar band is `32pt`, AppKit applied `contentInsets.top = 32pt`
         *    and `contentView.contentInsets = (top: 32, bottom: 4)` — shifting `documentView` up by `4pt` and
         *    causing `NSScrollView` to terminate `hitTest(_:)` for the entire `28pt` bar (routing every click
         *    to window drag). In addition, `hasHorizontalScroller = true` could downgrade to legacy scroller
         *    layout and reserve `17pt` vertically on overflow, collapsing `documentVisibleRect.height` to `11pt`.
         * 2. Resolution Logic: Disable `automaticallyAdjustsContentInsets`, zero both `contentInsets` and
         *    `scrollerInsets`, and set `hasHorizontalScroller = false` (trackpad/wheel horizontal scrolling
         *    and `documentView.scrollToVisible(_:)` continue to work with full `28pt` height).
         * 3. Caveats for Subsequent Development: Do not re-enable `automaticallyAdjustsContentInsets` or
         *    `hasHorizontalScroller` while `ToolSubTabBarView` sits inside the window's top titlebar zone.
         */
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
        scrollView.scrollerInsets = NSEdgeInsetsZero
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        tabsStack.orientation = .horizontal
        tabsStack.alignment = .centerY
        tabsStack.spacing = 4.0
        tabsStack.edgeInsets = NSEdgeInsets(top: 0.0, left: 6.0, bottom: 0.0, right: 6.0)
        tabsStack.setContentHuggingPriority(.required, for: .horizontal)
        tabsStack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(tabsStack)

        let hugTabsWidthConstraint = documentView.widthAnchor.constraint(equalTo: tabsStack.widthAnchor)
        hugTabsWidthConstraint.priority = .defaultLow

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

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.bottomAnchor.constraint(equalTo: scrollView.contentView.bottomAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor),
            documentView.widthAnchor.constraint(greaterThanOrEqualTo: scrollView.contentView.widthAnchor),
            hugTabsWidthConstraint,

            tabsStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            tabsStack.topAnchor.constraint(equalTo: documentView.topAnchor),
            tabsStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
            tabsStack.trailingAnchor.constraint(lessThanOrEqualTo: documentView.trailingAnchor)
        ])

        TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: self)
    }
}
