import AppKit
import GlintCore
import WebKit

// MARK: - Top Window Drag Strip

/// Subtle `10pt` draggable strip pinned along the top of the right content pane when the sub-tab bar
/// is collapsed, so the borderless Mode B drawer can be dragged smoothly without covering webpage headers.
@MainActor
private final class TopDragStripView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

// MARK: - Toast Capsule View (Click-Through by Default, Interactive When Clickable)

@MainActor
private final class ToastCapsuleView: NSView {
    var onClick: (@MainActor () -> Void)?

    private let progressFillView = NSView()
    private var progressFraction: Double?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        progressFillView.wantsLayer = true
        progressFillView.isHidden = true
        progressFillView.layer?.backgroundColor = GlintTheme.ionCyan.withAlphaComponent(0.88).cgColor
        addSubview(progressFillView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setProgress(_ fraction: Double?) {
        progressFraction = fraction.map { min(max($0, 0.0), 1.0) }
        progressFillView.isHidden = (progressFraction == nil)
        needsLayout = true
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
            height: 2.0
        )
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        progressFillView.layer?.backgroundColor = GlintTheme.ionCyan.withAlphaComponent(0.88).cgColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard onClick != nil, alphaValue > 0.05 else {
            return nil
        }
        return super.hitTest(point) != nil ? self : nil
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if onClick != nil {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard onClick != nil else {
            super.mouseDown(with: event)
            return
        }
        alphaValue = 0.85
    }

    override func mouseUp(with event: NSEvent) {
        guard let action = onClick else {
            super.mouseUp(with: event)
            return
        }
        alphaValue = 1.0
        let localPoint = convert(event.locationInWindow, from: nil)
        if bounds.contains(localPoint) {
            action()
        }
    }
}

// MARK: - NSMenu Action Target Helper

@MainActor
private final class MenuActionBox: NSObject {
    let handler: @MainActor () -> Void

    init(_ handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }
}

// MARK: - Per-Tool Web Tab Model

@MainActor
private final class ToolWebTab {
    let id = UUID()
    let isMain: Bool
    let webView: WKWebView
    var title: String
    var url: URL?
    var errorMessage: String?
    var observations: [NSKeyValueObservation] = []

    init(isMain: Bool, webView: WKWebView, title: String, url: URL?) {
        self.isMain = isMain
        self.webView = webView
        self.title = title
        self.url = url
    }
}

// MARK: - Deck Switcher Accordion Views

@MainActor
private final class DeckToolCardView: NSView {
    let toolID: String
    private let cardView = NSView()
    private let badgeView = ToolIconBadgeView(boxSize: 32.0, iconDimension: 20.0)
    private let nameLabel = NSTextField(labelWithString: "")
    private let hostLabel = NSTextField(labelWithString: "")
    private let statusDotView = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let profilePill = NSView()
    private let profileLabel = NSTextField(labelWithString: "")

    private var isSelectedTool: Bool = false
    private var isHovered: Bool = false
    private var trackingAreaRef: NSTrackingArea?

    var onSelectTool: (@MainActor (String) -> Void)?
    var onBuildContextMenu: (@MainActor (String) -> NSMenu?)?

    init(
        tool: GlintToolConfig,
        settings: EffectiveToolSettings,
        state: ToolLifecycleState,
        favicon: NSImage?,
        isSelected: Bool
    ) {
        self.toolID = tool.id
        super.init(frame: .zero)
        setupViews()
        update(tool: tool, settings: settings, state: state, favicon: favicon, isSelected: isSelected)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(
        tool: GlintToolConfig,
        settings: EffectiveToolSettings,
        state: ToolLifecycleState,
        favicon: NSImage?,
        isSelected: Bool
    ) {
        self.isSelectedTool = isSelected

        nameLabel.stringValue = tool.name
        if let resolved = tool.resolvedURL {
            if resolved.scheme?.lowercased() == "data" {
                hostLabel.stringValue = "本地 HTML 工具"
            } else {
                hostLabel.stringValue = GlintTheme.displayHost(for: resolved)
            }
        } else {
            hostLabel.stringValue = tool.url
        }

        badgeView.configure(
            tool: tool,
            favicon: favicon,
            isSelected: isSelected,
            isHovered: isHovered,
            lifecycleAlpha: 1.0,
            isPinned: settings.pinned
        )

        switch state {
        case .active:
            statusDotView.layer?.backgroundColor = GlintTheme.pulseAmber.cgColor
            statusLabel.stringValue = settings.pinned ? "活跃 · 常驻" : "活跃"
            statusLabel.textColor = GlintTheme.pulseAmber.withAlphaComponent(0.95)
        case .hibernated:
            statusDotView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.35).cgColor
            statusLabel.stringValue = "已休眠"
            statusLabel.textColor = NSColor.white.withAlphaComponent(0.55)
        case .unloaded:
            statusDotView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.24).cgColor
            statusLabel.stringValue = "未加载"
            statusLabel.textColor = NSColor.white.withAlphaComponent(0.48)
        }

        if let profile = settings.resolvedProfileName {
            profileLabel.stringValue = "沙盒: \(profile)"
            profileLabel.textColor = GlintTheme.ionCyan.withAlphaComponent(0.92)
            profilePill.layer?.backgroundColor = GlintTheme.ionCyan.withAlphaComponent(0.12).cgColor
            profilePill.layer?.borderColor = GlintTheme.ionCyan.withAlphaComponent(0.30).cgColor
        } else {
            profileLabel.stringValue = settings.profileDisplayLabel
            profileLabel.textColor = NSColor.white.withAlphaComponent(0.45)
            profilePill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.05).cgColor
            profilePill.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        }

        updateCardChrome()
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
        updateCardChrome()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateCardChrome()
    }

    override func mouseDown(with event: NSEvent) {
        alphaValue = 0.80
    }

    override func mouseUp(with event: NSEvent) {
        alphaValue = 1.0
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onSelectTool?(toolID)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onBuildContextMenu?(toolID)
    }

    private func setupViews() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = 11.0
        cardView.layer?.cornerCurve = .continuous
        cardView.layer?.borderWidth = 1.0
        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)

        nameLabel.font = .systemFont(ofSize: 13.0, weight: .semibold)
        nameLabel.textColor = NSColor.white.withAlphaComponent(0.94)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 1
        nameLabel.isEditable = false
        nameLabel.isSelectable = false
        nameLabel.isBezeled = false
        nameLabel.drawsBackground = false

        hostLabel.font = .systemFont(ofSize: 11.0, weight: .regular)
        hostLabel.textColor = NSColor.white.withAlphaComponent(0.50)
        hostLabel.lineBreakMode = .byTruncatingMiddle
        hostLabel.maximumNumberOfLines = 1
        hostLabel.isEditable = false
        hostLabel.isSelectable = false
        hostLabel.isBezeled = false
        hostLabel.drawsBackground = false

        let textStack = NSStackView(views: [nameLabel, hostLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2.0

        let topRow = NSStackView(views: [badgeView, textStack])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 10.0

        statusDotView.wantsLayer = true
        statusDotView.layer?.cornerRadius = 3.0
        statusDotView.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
        statusLabel.isEditable = false
        statusLabel.isSelectable = false
        statusLabel.isBezeled = false
        statusLabel.drawsBackground = false

        let statusGroup = NSStackView(views: [statusDotView, statusLabel])
        statusGroup.orientation = .horizontal
        statusGroup.alignment = .centerY
        statusGroup.spacing = 5.0

        profilePill.wantsLayer = true
        profilePill.layer?.cornerRadius = 6.0
        profilePill.layer?.cornerCurve = .continuous
        profilePill.layer?.borderWidth = 0.5
        profilePill.translatesAutoresizingMaskIntoConstraints = false

        profileLabel.font = .systemFont(ofSize: 10.0, weight: .medium)
        profileLabel.lineBreakMode = .byTruncatingTail
        profileLabel.isEditable = false
        profileLabel.isSelectable = false
        profileLabel.isBezeled = false
        profileLabel.drawsBackground = false
        profileLabel.translatesAutoresizingMaskIntoConstraints = false
        profilePill.addSubview(profileLabel)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let bottomRow = NSStackView(views: [statusGroup, spacer, profilePill])
        bottomRow.orientation = .horizontal
        bottomRow.alignment = .centerY
        bottomRow.spacing = 6.0

        let outerStack = NSStackView(views: [topRow, bottomRow])
        outerStack.orientation = .vertical
        outerStack.alignment = .leading
        outerStack.spacing = 10.0
        outerStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(outerStack)

        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: trailingAnchor),
            cardView.topAnchor.constraint(equalTo: topAnchor),
            cardView.bottomAnchor.constraint(equalTo: bottomAnchor),

            statusDotView.widthAnchor.constraint(equalToConstant: 6.0),
            statusDotView.heightAnchor.constraint(equalToConstant: 6.0),

            profilePill.heightAnchor.constraint(equalToConstant: 18.0),
            profileLabel.leadingAnchor.constraint(equalTo: profilePill.leadingAnchor, constant: 6.0),
            profileLabel.trailingAnchor.constraint(equalTo: profilePill.trailingAnchor, constant: -6.0),
            profileLabel.centerYAnchor.constraint(equalTo: profilePill.centerYAnchor),

            outerStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12.0),
            outerStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12.0),
            outerStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 11.0),
            outerStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -11.0),

            topRow.widthAnchor.constraint(equalTo: outerStack.widthAnchor),
            bottomRow.widthAnchor.constraint(equalTo: outerStack.widthAnchor)
        ])
    }

    private func updateCardChrome() {
        if isSelectedTool {
            cardView.layer?.backgroundColor = GlintTheme.pulseAmber.withAlphaComponent(0.11).cgColor
            cardView.layer?.borderColor = GlintTheme.pulseAmber.withAlphaComponent(isHovered ? 0.65 : 0.45).cgColor
        } else if isHovered {
            cardView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
            cardView.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        } else {
            cardView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.045).cgColor
            cardView.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        }
    }
}

@MainActor
private final class FlippedDeckGridDocumentView: NSView {
    override var isFlipped: Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

@MainActor
private final class DeckAccordionHeaderView: NSView {
    let deckID: String
    private let cardView = NSView()
    private let iconBox = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let countCapsule = NSView()
    private let liveDotView = NSView()
    private let countLabel = NSTextField(labelWithString: "")
    private let previewStack = NSStackView()
    private let chevronView = NSImageView()

    private var isExpanded: Bool = false
    private var hasActiveTool: Bool = false
    private var isHovered: Bool = false
    private var trackingAreaRef: NSTrackingArea?

    var onToggle: (@MainActor (String) -> Void)?

    init(
        deck: GlintDeckConfig,
        isExpanded: Bool,
        hasActiveTool: Bool,
        faviconsByToolID: [String: NSImage]
    ) {
        self.deckID = deck.id
        self.isExpanded = isExpanded
        self.hasActiveTool = hasActiveTool
        super.init(frame: .zero)
        setupViews(deck: deck, faviconsByToolID: faviconsByToolID)
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) != nil ? self : nil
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
        alphaValue = 0.80
    }

    override func mouseUp(with event: NSEvent) {
        alphaValue = 1.0
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            onToggle?(deckID)
        }
    }

    private func setupViews(deck: GlintDeckConfig, faviconsByToolID: [String: NSImage]) {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = 11.0
        cardView.layer?.cornerCurve = .continuous
        cardView.layer?.borderWidth = 1.0
        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)

        iconBox.wantsLayer = true
        iconBox.layer?.cornerRadius = 7.0
        iconBox.layer?.cornerCurve = .continuous
        iconBox.layer?.borderWidth = 0.75
        iconBox.translatesAutoresizingMaskIntoConstraints = false

        let symbolImage = NSImage(systemSymbolName: deck.icon, accessibilityDescription: deck.name)
            ?? NSImage(systemSymbolName: "tray.full.fill", accessibilityDescription: deck.name)
        if let base = symbolImage {
            let cfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
            iconView.image = base.withSymbolConfiguration(cfg)
        }
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBox.addSubview(iconView)

        titleLabel.stringValue = deck.name
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.usesSingleLineMode = true
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        countCapsule.wantsLayer = true
        countCapsule.layer?.cornerRadius = 9.0
        countCapsule.layer?.cornerCurve = .continuous
        countCapsule.layer?.borderWidth = 0.5
        countCapsule.translatesAutoresizingMaskIntoConstraints = false
        countCapsule.setContentHuggingPriority(.required, for: .horizontal)
        countCapsule.setContentCompressionResistancePriority(.required, for: .horizontal)

        liveDotView.wantsLayer = true
        liveDotView.layer?.cornerRadius = 2.75
        liveDotView.layer?.backgroundColor = GlintTheme.pulseAmber.cgColor
        liveDotView.isHidden = !hasActiveTool
        liveDotView.translatesAutoresizingMaskIntoConstraints = false

        countLabel.stringValue = "\(deck.tools.count)"
        countLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        countLabel.isEditable = false
        countLabel.isSelectable = false
        countLabel.isBezeled = false
        countLabel.drawsBackground = false
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let capsuleStack = NSStackView(views: [liveDotView, countLabel])
        capsuleStack.orientation = .horizontal
        capsuleStack.alignment = .centerY
        capsuleStack.spacing = 4.0
        capsuleStack.detachesHiddenViews = true
        capsuleStack.translatesAutoresizingMaskIntoConstraints = false
        countCapsule.addSubview(capsuleStack)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        previewStack.orientation = .horizontal
        previewStack.alignment = .centerY
        previewStack.spacing = 4.0
        previewStack.detachesHiddenViews = true
        previewStack.setContentHuggingPriority(.required, for: .horizontal)
        previewStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        previewStack.isHidden = isExpanded || deck.tools.isEmpty

        if !isExpanded {
            for tool in deck.tools.prefix(4) {
                let miniBadge = ToolIconBadgeView(boxSize: 18.0, iconDimension: 12.0)
                miniBadge.configure(
                    tool: tool,
                    favicon: faviconsByToolID[tool.id],
                    isSelected: false,
                    isHovered: false,
                    lifecycleAlpha: 0.90,
                    isPinned: false
                )
                previewStack.addArrangedSubview(miniBadge)
            }
        }

        let chevronSymbol = isExpanded ? "chevron.down" : "chevron.right"
        if let base = NSImage(systemSymbolName: chevronSymbol, accessibilityDescription: isExpanded ? "收起" : "展开") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11.0, weight: .semibold)
            chevronView.image = base.withSymbolConfiguration(cfg)
        }
        chevronView.imageScaling = .scaleProportionallyDown
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)

        let rowStack = NSStackView(views: [iconBox, titleLabel, countCapsule, spacer, previewStack, chevronView])
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 9.0
        rowStack.detachesHiddenViews = true
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(rowStack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 44.0),

            cardView.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: trailingAnchor),
            cardView.topAnchor.constraint(equalTo: topAnchor),
            cardView.bottomAnchor.constraint(equalTo: bottomAnchor),

            iconBox.widthAnchor.constraint(equalToConstant: 26.0),
            iconBox.heightAnchor.constraint(equalToConstant: 26.0),

            iconView.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 15.0),
            iconView.heightAnchor.constraint(equalToConstant: 15.0),

            liveDotView.widthAnchor.constraint(equalToConstant: 5.5),
            liveDotView.heightAnchor.constraint(equalToConstant: 5.5),

            countCapsule.heightAnchor.constraint(equalToConstant: 18.0),
            capsuleStack.leadingAnchor.constraint(equalTo: countCapsule.leadingAnchor, constant: 7.0),
            capsuleStack.trailingAnchor.constraint(equalTo: countCapsule.trailingAnchor, constant: -7.0),
            capsuleStack.centerYAnchor.constraint(equalTo: countCapsule.centerYAnchor),

            chevronView.widthAnchor.constraint(equalToConstant: 13.0),
            chevronView.heightAnchor.constraint(equalToConstant: 13.0),

            rowStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12.0),
            rowStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12.0),
            rowStack.centerYAnchor.constraint(equalTo: cardView.centerYAnchor)
        ])

        toolTip = isExpanded
            ? "\(deck.name)（\(deck.tools.count) 个工具 · 点击收起）"
            : "\(deck.name)（\(deck.tools.count) 个工具 · 点击展开）"
    }

    private func updateAppearance() {
        if isExpanded {
            cardView.layer?.backgroundColor = GlintTheme.pulseAmber.withAlphaComponent(isHovered ? 0.16 : 0.12).cgColor
            cardView.layer?.borderColor = GlintTheme.pulseAmber.withAlphaComponent(isHovered ? 0.64 : 0.50).cgColor
            iconBox.layer?.backgroundColor = GlintTheme.pulseAmber.withAlphaComponent(0.18).cgColor
            iconBox.layer?.borderColor = GlintTheme.pulseAmber.withAlphaComponent(0.36).cgColor
            iconView.contentTintColor = GlintTheme.pulseAmber
            titleLabel.textColor = NSColor(
                srgbRed: 254.0 / 255.0,
                green: 243.0 / 255.0,
                blue: 199.0 / 255.0,
                alpha: 0.98
            )
            chevronView.contentTintColor = GlintTheme.pulseAmber.withAlphaComponent(0.92)
        } else if isHovered {
            cardView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
            cardView.layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
            iconBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.11).cgColor
            iconBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
            iconView.contentTintColor = NSColor.white.withAlphaComponent(0.94)
            titleLabel.textColor = NSColor.white.withAlphaComponent(0.96)
            chevronView.contentTintColor = NSColor.white.withAlphaComponent(0.76)
        } else {
            cardView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.05).cgColor
            cardView.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
            iconBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
            iconBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
            iconView.contentTintColor = NSColor.white.withAlphaComponent(0.82)
            titleLabel.textColor = NSColor.white.withAlphaComponent(0.90)
            chevronView.contentTintColor = NSColor.white.withAlphaComponent(0.48)
        }

        if hasActiveTool {
            countCapsule.layer?.backgroundColor = GlintTheme.pulseAmber.withAlphaComponent(0.14).cgColor
            countCapsule.layer?.borderColor = GlintTheme.pulseAmber.withAlphaComponent(0.38).cgColor
            countLabel.textColor = GlintTheme.pulseAmber.withAlphaComponent(0.95)
        } else {
            countCapsule.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
            countCapsule.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
            countLabel.textColor = NSColor.white.withAlphaComponent(0.62)
        }
    }
}

@MainActor
private final class DeckAccordionSectionView: NSView {
    let deckID: String
    private let headerView: DeckAccordionHeaderView

    var onToggleDeck: (@MainActor (String) -> Void)?
    var onSelectTool: (@MainActor (String) -> Void)?
    var onBuildContextMenu: (@MainActor (String) -> NSMenu?)?

    init(
        deck: GlintDeckConfig,
        isExpanded: Bool,
        columnCount: Int,
        selectedToolID: String?,
        states: [String: ToolLifecycleState],
        settingsByToolID: [String: EffectiveToolSettings],
        faviconsByToolID: [String: NSImage]
    ) {
        self.deckID = deck.id
        let hasActiveTool = deck.tools.contains { states[$0.id] == .active }
        self.headerView = DeckAccordionHeaderView(
            deck: deck,
            isExpanded: isExpanded,
            hasActiveTool: hasActiveTool,
            faviconsByToolID: faviconsByToolID
        )
        super.init(frame: .zero)
        setupViews(
            deck: deck,
            isExpanded: isExpanded,
            columnCount: columnCount,
            selectedToolID: selectedToolID,
            states: states,
            settingsByToolID: settingsByToolID,
            faviconsByToolID: faviconsByToolID
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews(
        deck: GlintDeckConfig,
        isExpanded: Bool,
        columnCount: Int,
        selectedToolID: String?,
        states: [String: ToolLifecycleState],
        settingsByToolID: [String: EffectiveToolSettings],
        faviconsByToolID: [String: NSImage]
    ) {
        translatesAutoresizingMaskIntoConstraints = false

        headerView.onToggle = { [weak self] id in
            self?.onToggleDeck?(id)
        }
        addSubview(headerView)

        var constraints: [NSLayoutConstraint] = [
            headerView.topAnchor.constraint(equalTo: topAnchor),
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ]

        if isExpanded && !deck.tools.isEmpty {
            let gridStack = NSStackView()
            gridStack.orientation = .vertical
            gridStack.alignment = .leading
            gridStack.spacing = 10.0
            gridStack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(gridStack)

            let columns = max(columnCount, 1)
            let tools = deck.tools
            var index = 0
            while index < tools.count {
                let rowStack = NSStackView()
                rowStack.orientation = .horizontal
                rowStack.alignment = .top
                rowStack.distribution = .fillEqually
                rowStack.spacing = 10.0
                rowStack.translatesAutoresizingMaskIntoConstraints = false

                for col in 0..<columns {
                    let toolIndex = index + col
                    if toolIndex < tools.count {
                        let tool = tools[toolIndex]
                        let settings = settingsByToolID[tool.id] ?? ToolOverridePreferences().effectiveSettings(for: tool)
                        let state = states[tool.id] ?? .unloaded
                        let card = DeckToolCardView(
                            tool: tool,
                            settings: settings,
                            state: state,
                            favicon: faviconsByToolID[tool.id],
                            isSelected: tool.id == selectedToolID
                        )
                        card.onSelectTool = { [weak self] id in
                            self?.onSelectTool?(id)
                        }
                        card.onBuildContextMenu = { [weak self] id in
                            self?.onBuildContextMenu?(id)
                        }
                        rowStack.addArrangedSubview(card)
                    } else {
                        let spacer = NSView()
                        spacer.translatesAutoresizingMaskIntoConstraints = false
                        rowStack.addArrangedSubview(spacer)
                    }
                }

                gridStack.addArrangedSubview(rowStack)
                rowStack.widthAnchor.constraint(equalTo: gridStack.widthAnchor).isActive = true
                index += columns
            }

            constraints.append(contentsOf: [
                gridStack.topAnchor.constraint(equalTo: headerView.bottomAnchor, constant: 8.0),
                gridStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2.0),
                gridStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2.0),
                gridStack.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        } else {
            constraints.append(headerView.bottomAnchor.constraint(equalTo: bottomAnchor))
        }

        NSLayoutConstraint.activate(constraints)
    }
}

@MainActor
private final class DeckSwitcherOverlayView: NSView {
    private let visualEffectView = NSVisualEffectView()
    private let obsidianTintView = NSView()
    private let titleLabel = NSTextField(labelWithString: "Glint · 分组与工具")
    private let hintLabel = NSTextField(labelWithString: "展开任意分组选择工具 · 三指轻拍或 ⌘W 收起 · ⌘⇧L Bitwarden 填充")
    private let dividerView = NSView()
    private let scrollView = NSScrollView()
    private let documentView = FlippedDeckGridDocumentView()
    private let sectionsStack = NSStackView()

    private var currentColumnCount: Int = 2
    private var pendingColumnRebuildTask: Task<Void, Never>?
    private var sectionViewsByDeckID: [String: DeckAccordionSectionView] = [:]

    private var lastRenderedDecks: [GlintDeckConfig] = []
    private var lastExpandedDeckID: String?
    private var lastSelectedToolID: String?
    private var lastStates: [String: ToolLifecycleState] = [:]
    private var lastSettingsByToolID: [String: EffectiveToolSettings] = [:]
    private var lastFaviconsByToolID: [String: NSImage] = [:]

    var onToggleDeck: (@MainActor (String) -> Void)?
    var onSelectDeck: (@MainActor (String) -> Void)?
    var onSelectTool: (@MainActor (String) -> Void)?
    var onBuildContextMenu: (@MainActor (String) -> NSMenu?)?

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
        obsidianTintView.layer?.backgroundColor = GlintTheme.obsidianSurface.withAlphaComponent(0.95).cgColor
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0.0 else { return }
        let desiredColumns = bounds.width >= 440.0 ? 2 : 1
        if desiredColumns != currentColumnCount {
            currentColumnCount = desiredColumns
            pendingColumnRebuildTask?.cancel()
            pendingColumnRebuildTask = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled, !self.isHidden else { return }
                self.rebuildSections()
            }
        }
    }

    func update(
        decks: [GlintDeckConfig],
        expandedDeckID: String?,
        selectedToolID: String?,
        states: [String: ToolLifecycleState],
        settingsProvider: (GlintToolConfig) -> EffectiveToolSettings,
        faviconProvider: (GlintToolConfig) -> NSImage?
    ) {
        if bounds.width > 0.0 {
            currentColumnCount = bounds.width >= 440.0 ? 2 : 1
        }
        self.lastRenderedDecks = decks
        self.lastExpandedDeckID = expandedDeckID
        self.lastSelectedToolID = selectedToolID
        self.lastStates = states

        var settingsMap: [String: EffectiveToolSettings] = [:]
        var faviconMap: [String: NSImage] = [:]
        for deck in decks {
            for tool in deck.tools {
                settingsMap[tool.id] = settingsProvider(tool)
                if let img = faviconProvider(tool) {
                    faviconMap[tool.id] = img
                }
            }
        }
        self.lastSettingsByToolID = settingsMap
        self.lastFaviconsByToolID = faviconMap

        rebuildSections()
    }

    func scrollSectionToVisible(deckID: String) {
        guard let section = sectionViewsByDeckID[deckID] else { return }
        Task { @MainActor [weak self, weak section] in
            guard let self, let section, section.superview != nil else { return }
            self.scrollView.layoutSubtreeIfNeeded()
            let rectInDoc = self.documentView.convert(section.bounds, from: section)
            self.documentView.scrollToVisible(rectInDoc.insetBy(dx: 0.0, dy: -8.0))
        }
    }

    private func rebuildSections() {
        for view in sectionsStack.arrangedSubviews {
            sectionsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        sectionViewsByDeckID.removeAll()

        for deck in lastRenderedDecks {
            let isExpanded = (deck.id == lastExpandedDeckID)
            let section = DeckAccordionSectionView(
                deck: deck,
                isExpanded: isExpanded,
                columnCount: currentColumnCount,
                selectedToolID: lastSelectedToolID,
                states: lastStates,
                settingsByToolID: lastSettingsByToolID,
                faviconsByToolID: lastFaviconsByToolID
            )
            section.onToggleDeck = { [weak self] deckID in
                self?.onToggleDeck?(deckID)
            }
            section.onSelectTool = { [weak self] toolID in
                self?.onSelectTool?(toolID)
            }
            section.onBuildContextMenu = { [weak self] toolID in
                self?.onBuildContextMenu?(toolID)
            }
            sectionsStack.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: sectionsStack.widthAnchor).isActive = true
            sectionViewsByDeckID[deck.id] = section
        }

        TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: sectionsStack)
    }

    private func setupViews() {
        visualEffectView.material = .hudWindow
        visualEffectView.blendingMode = .behindWindow
        visualEffectView.state = .active
        visualEffectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(visualEffectView)

        obsidianTintView.wantsLayer = true
        obsidianTintView.layer?.backgroundColor = GlintTheme.obsidianSurface.withAlphaComponent(0.95).cgColor
        obsidianTintView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(obsidianTintView)

        titleLabel.font = .systemFont(ofSize: 16.0, weight: .semibold)
        titleLabel.textColor = NSColor.white.withAlphaComponent(0.94)
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        hintLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        hintLabel.textColor = NSColor.white.withAlphaComponent(0.55)
        hintLabel.lineBreakMode = .byTruncatingTail
        hintLabel.isEditable = false
        hintLabel.isSelectable = false
        hintLabel.isBezeled = false
        hintLabel.drawsBackground = false
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hintLabel)

        dividerView.wantsLayer = true
        dividerView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dividerView)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        sectionsStack.orientation = .vertical
        sectionsStack.alignment = .leading
        sectionsStack.spacing = 10.0
        sectionsStack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(sectionsStack)

        NSLayoutConstraint.activate([
            visualEffectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            visualEffectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            visualEffectView.topAnchor.constraint(equalTo: topAnchor),
            visualEffectView.bottomAnchor.constraint(equalTo: bottomAnchor),

            obsidianTintView.leadingAnchor.constraint(equalTo: leadingAnchor),
            obsidianTintView.trailingAnchor.constraint(equalTo: trailingAnchor),
            obsidianTintView.topAnchor.constraint(equalTo: topAnchor),
            obsidianTintView.bottomAnchor.constraint(equalTo: bottomAnchor),

            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 18.0),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20.0),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20.0),

            hintLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4.0),
            hintLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20.0),
            hintLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20.0),

            dividerView.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: 12.0),
            dividerView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20.0),
            dividerView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20.0),
            dividerView.heightAnchor.constraint(equalToConstant: 0.5),

            scrollView.topAnchor.constraint(equalTo: dividerView.bottomAnchor, constant: 12.0),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20.0),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20.0),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16.0),

            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            sectionsStack.topAnchor.constraint(equalTo: documentView.topAnchor),
            sectionsStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            sectionsStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            sectionsStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -4.0)
        ])
    }
}

// MARK: - ToolWindowController

/// Orchestrates Mode B (Persistent Mail & Tool Drawer):
/// `44pt` frosted rail, scrollable Deck Switcher, per-tool sub-tab stack with dynamic `28pt` tab strip,
/// OAuth popup support preserving `window.opener`, Bitwarden `⌘⇧L` autofill with toast feedback,
/// zero-reload view-tree residency for `.active` tools, persistent `WKWebsiteDataStore` profile isolation,
/// inactivity hibernation + App Nap management, and `DrawerLinkPolicy` link routing to Mode A / Zen Browser.
@MainActor
final class ToolWindowController: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {

    // MARK: - Constants & Persistence Keys

    static let windowFrameDefaultsKey = "glint.modeB.windowFrame.v2"
    static let selectedDeckDefaultsKey = "glint.modeB.selectedDeckID"

    // MARK: - Dependencies & Views

    private var config: GlintConfig
    private let preferences: ToolOverridePreferences
    private let handoff: BrowserHandoff
    private let zenPinnedStore: ZenPinnedStore
    private let defaults: UserDefaults

    private let panel: ToolWindowPanel
    private let toolRailView = ToolRailView()
    private let faviconLoader = ToolFaviconLoader()
    private let contentPaneView = NSView()
    private let subTabBarView = ToolSubTabBarView()
    private var subTabBarHeightConstraint: NSLayoutConstraint?
    private let webViewportContainer = NSView()
    private let deckSwitcherView = DeckSwitcherOverlayView()
    private let topDragStripView = TopDragStripView()
    private let progressBarView = NSView()
    private var progressWidthConstraint: NSLayoutConstraint?

    private let errorOverlayView = NSView()
    private let errorDetailLabel = NSTextField(wrappingLabelWithString: "")

    private let toastContainer = ToastCapsuleView()
    private let toastLabel = NSTextField(labelWithString: "")
    private var toastDismissTask: Task<Void, Never>?

    // MARK: - Callbacks

    var onOpenInPeek: (@MainActor (_ url: URL, _ authenticated: Bool) -> Void)?
    var isAnySiblingWindowVisible: (@MainActor () -> Bool)?

    // MARK: - Runtime State

    private var selectedDeckID: String
    private var expandedDeckID: String?
    private var selectedToolID: String?
    private var isDeckSwitcherVisible: Bool = true

    private var toolTabsByToolID: [String: [ToolWebTab]] = [:]
    private var selectedTabIDByToolID: [String: UUID] = [:]
    private var lifecycleStates: [String: ToolLifecycleState] = [:]
    private var idleSinceByToolID: [String: Date] = [:]
    private var lastURLByToolID: [String: URL] = [:]
    private var bootErrorTextByToolID: [String: String] = [:]
    private var activeOAuthPopups: [OAuthPopupController] = []

    private var hibernationTimer: Timer?
    private var appNapActivity: (any NSObjectProtocol)?
    private var keyDownMonitor: Any?
    private var isProgrammaticFrameUpdate = false
    private var currentProgress: Double = 0.0
    private var progressFadeTask: Task<Void, Never>?

    private var dataStoresByUUID: [UUID: WKWebsiteDataStore] = [:]
    private var appliedProxyResolutionByUUID: [UUID: ProxyResolution] = [:]
    private var lastResolvedProxyResolution: ProxyResolution?
    private var lastProxyResolutionTimestamp: TimeInterval = 0

    var isVisible: Bool {
        panel.isVisible
    }

    // MARK: - Initialization

    init(
        config: GlintConfig = GlintConfig.load(),
        preferences: ToolOverridePreferences = ToolOverridePreferences(),
        handoff: BrowserHandoff = .shared,
        zenPinnedStore: ZenPinnedStore = .shared,
        defaults: UserDefaults = .standard
    ) {
        self.config = config
        self.preferences = preferences
        self.handoff = handoff
        self.zenPinnedStore = zenPinnedStore
        self.defaults = defaults
        if let savedDeckID = defaults.string(forKey: Self.selectedDeckDefaultsKey),
           config.decks.contains(where: { $0.id == savedDeckID }) {
            self.selectedDeckID = savedDeckID
        } else {
            self.selectedDeckID = config.decks.first?.id ?? GlintConfig.defaultMailDeck.id
        }
        self.expandedDeckID = self.selectedDeckID

        let initialRect = NSRect(
            origin: .zero,
            size: NSSize(
                width: GlintTheme.defaultToolWindowWidth,
                height: GlintTheme.defaultToolWindowHeight
            )
        )
        self.panel = ToolWindowPanel(contentRect: initialRect)

        super.init()

        panel.delegate = self
        panel.onPinchClose = { [weak self] in
            self?.dismiss()
        }

        faviconLoader.onFaviconLoaded = { [weak self] _, _ in
            self?.refreshUIState()
        }

        setupContentLayout()
        setupErrorOverlay()
        setupToastOverlay()
        wireCallbacks()
    }

    // MARK: - Presentation & Dismissal

    /// Opens Mode B from Alfred / Spotlight / Reopen, resuming the active tool if still live or
    /// showing the Deck Switcher alongside the `44pt` rail.
    func presentFromLauncher() {
        let freshConfig = GlintConfig.load()
        reloadConfigPreservingLiveSessions(freshConfig)
        refreshAllCachedDataStoreProxiesIfNeeded(force: true)

        positionPanelForPresentation()

        let resumedActiveTab: (toolID: String, tab: ToolWebTab)?
        if let toolID = selectedToolID,
           findToolAndDeck(id: toolID) != nil,
           lifecycleStates[toolID] == .active,
           let active = activeTab(for: toolID) {
            resumedActiveTab = (toolID, active)
        } else {
            resumedActiveTab = nil
        }

        if let resumed = resumedActiveTab {
            idleSinceByToolID[resumed.toolID] = nil
            setDeckSwitcherVisible(false)
            for (tabToolID, tabs) in toolTabsByToolID {
                for tab in tabs {
                    tab.webView.isHidden = (tabToolID != resumed.toolID) || (tab.id != resumed.tab.id)
                }
            }
            if let errorMessage = resumed.tab.errorMessage {
                showErrorOverlay(message: errorMessage)
            } else {
                hideErrorOverlay()
            }
            if resumed.tab.webView.isLoading {
                updateProgress(max(resumed.tab.webView.estimatedProgress, 0.08))
            } else {
                progressBarView.alphaValue = 0.0
            }
            if !resumed.tab.title.isEmpty {
                panel.title = resumed.tab.title
            }
        } else {
            expandedDeckID = selectedDeckID
            setDeckSwitcherVisible(true)
            hideErrorOverlay()
            progressBarView.alphaValue = 0.0
        }

        panel.surfaceView.layoutSubtreeIfNeeded()
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.pinchMonitor.reset()

        if let resumed = resumedActiveTab {
            TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: resumed.tab.webView)
            panel.makeFirstResponder(resumed.tab.webView)
        }

        installKeyMonitorIfNeeded()
        startHibernationTimerIfNeeded()
        evaluateHibernationAndAppNap()
        faviconLoader.prefetch(tools: allConfiguredTools())
        refreshUIState()
    }

    /// Brings an already-visible Mode B panel back to key focus (e.g., after dismissing Mode A Peek).
    @discardableResult
    func focusIfVisible() -> Bool {
        guard panel.isVisible else {
            return false
        }

        refreshAllCachedDataStoreProxiesIfNeeded()
        panel.surfaceView.layoutSubtreeIfNeeded()
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.pinchMonitor.reset()
        installKeyMonitorIfNeeded()

        if !isDeckSwitcherVisible,
           let toolID = selectedToolID,
           let webView = activeTab(for: toolID)?.webView {
            panel.makeFirstResponder(webView)
        }
        return true
    }

    /// Hides the Mode B drawer window WITHOUT tearing down live `.active` WebViews.
    func dismiss() {
        let glintWasFrontmost = NSApp.isActive ||
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier?
                .caseInsensitiveCompare(BrowserHandoff.glintBundleID) == .orderedSame

        if let currentID = selectedToolID, lifecycleStates[currentID] == .active {
            idleSinceByToolID[currentID] = Date()
        }
        removeKeyMonitor()
        panel.pinchMonitor.reset()
        panel.orderOut(nil)
        evaluateHibernationAndAppNap()

        if glintWasFrontmost && !(isAnySiblingWindowVisible?() ?? false) {
            NSApp.hide(nil)
        }
    }

    /// Releases timers, App Nap assertions, OAuth popups, event monitors, and all WebViews before process exit.
    func shutdown() {
        hibernationTimer?.invalidate()
        hibernationTimer = nil
        progressFadeTask?.cancel()
        progressFadeTask = nil
        toastDismissTask?.cancel()
        toastDismissTask = nil
        removeKeyMonitor()

        let popups = activeOAuthPopups
        activeOAuthPopups.removeAll()
        for popup in popups {
            popup.closePopup(restoreParentFocus: false)
        }

        if let activity = appNapActivity {
            ProcessInfo.processInfo.endActivity(activity)
            appNapActivity = nil
        }

        for toolID in Array(toolTabsByToolID.keys) {
            destroyWebView(for: toolID, newState: .unloaded)
        }
    }

    /// Wakes Mode B directly onto the registered tool matching `toolID` and opens `url`
    /// (reusing an equivalent tab, opening a deep-link sub-tab for an already-active tool,
    /// or booting directly onto `url` when unloaded/hibernated).
    func openExternalURL(_ url: URL, inToolID toolID: String) {
        let freshConfig = GlintConfig.load()
        reloadConfigPreservingLiveSessions(freshConfig)
        refreshAllCachedDataStoreProxiesIfNeeded(force: true)

        guard let match = findToolAndDeck(id: toolID) else {
            let authenticated = url.host.map {
                DrawerLinkPolicy.host($0, matchesDomainList: config.authenticatedDomains)
            } ?? false
            onOpenInPeek?(url, authenticated)
            return
        }

        if !panel.isVisible {
            positionPanelForPresentation()
        }

        let wasActive = !(toolTabsByToolID[toolID]?.isEmpty ?? true)
        if wasActive {
            selectTool(id: toolID)
            let tabs = toolTabsByToolID[toolID] ?? []
            if let existingTab = tabs.first(where: { tab in
                guard let tabURL = tab.webView.url ?? tab.url else { return false }
                return IncomingURLRoutingPolicy.areURLsEquivalent(tabURL, url)
            }) {
                selectSubTab(toolID: toolID, tabID: existingTab.id)
            } else {
                let mainTab = tabs.first(where: { $0.isMain }) ?? tabs.first
                let currentMainURL = mainTab?.webView.url ?? mainTab?.url
                if IncomingURLRoutingPolicy.shouldOpenDeepLinkInSubTab(
                    incoming: url,
                    toolHome: match.tool.resolvedURL,
                    currentMainTabURL: currentMainURL
                ) {
                    let subConfig = buildBaseWebViewConfiguration(for: match.tool)
                    _ = createSubTab(
                        for: toolID,
                        configuration: subConfig,
                        initialURL: url,
                        shouldLoadManually: true
                    )
                } else if let mainTab {
                    selectSubTab(toolID: toolID, tabID: mainTab.id)
                }
            }
        } else {
            selectTool(id: toolID, initialURLOverride: url)
        }

        panel.surfaceView.layoutSubtreeIfNeeded()
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
        }
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.pinchMonitor.reset()

        if let activeWebView = activeTab(for: toolID)?.webView {
            TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: activeWebView)
            panel.makeFirstResponder(activeWebView)
        }

        installKeyMonitorIfNeeded()
        startHibernationTimerIfNeeded()
        evaluateHibernationAndAppNap()
        faviconLoader.prefetch(tools: allConfiguredTools())
        refreshUIState()
    }

    // MARK: - Tool Selection, Sub-Tab Stack & Lifecycle

    func selectTool(id toolID: String, initialURLOverride: URL? = nil) {
        guard let match = findToolAndDeck(id: toolID) else { return }
        let tool = match.tool
        selectedDeckID = match.deck.id
        expandedDeckID = match.deck.id
        persistSelectedDeckID()

        if let oldID = selectedToolID, oldID != toolID {
            if lifecycleStates[oldID] == .active {
                idleSinceByToolID[oldID] = Date()
            }
            for tab in toolTabsByToolID[oldID] ?? [] {
                tab.webView.isHidden = true
            }
        }

        selectedToolID = toolID
        idleSinceByToolID[toolID] = nil
        setDeckSwitcherVisible(false)

        if let active = activeTab(for: toolID) {
            for tab in toolTabsByToolID[toolID] ?? [] {
                tab.webView.isHidden = (tab.id != active.id)
            }
            TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: active.webView)
            panel.makeFirstResponder(active.webView)
            if active.webView.isLoading {
                updateProgress(max(active.webView.estimatedProgress, 0.08))
            } else {
                progressBarView.alphaValue = 0.0
            }
            if !active.title.isEmpty {
                panel.title = active.title
            }
            if let errorMessage = active.errorMessage {
                showErrorOverlay(message: errorMessage)
            } else {
                hideErrorOverlay()
            }
        } else {
            bootWebView(for: tool, initialURLOverride: initialURLOverride)
        }

        updateSubTabBarState()
        evaluateHibernationAndAppNap()
        refreshUIState()
    }

    private func bootWebView(for tool: GlintToolConfig, initialURLOverride: URL? = nil) {
        guard let initialURL = initialURLOverride ?? lastURLByToolID[tool.id] ?? tool.resolvedURL else {
            let message = "无效的工具 URL: \(tool.url)"
            bootErrorTextByToolID[tool.id] = message
            showErrorOverlay(message: message)
            return
        }

        hideErrorOverlay()
        bootErrorTextByToolID[tool.id] = nil
        updateProgress(0.08)

        let configuration = buildBaseWebViewConfiguration(for: tool)
        let freshWebView = makeConfiguredWebView(configuration: configuration)
        mountWebViewInViewport(freshWebView)

        let mainTab = ToolWebTab(
            isMain: true,
            webView: freshWebView,
            title: tool.name,
            url: initialURL
        )

        toolTabsByToolID[tool.id] = [mainTab]
        selectedTabIDByToolID[tool.id] = mainTab.id
        lifecycleStates[tool.id] = .active
        idleSinceByToolID[tool.id] = nil

        bindObservations(for: mainTab, toolID: tool.id)
        panel.makeFirstResponder(freshWebView)
        freshWebView.load(URLRequest(url: initialURL))
    }

    private func createSubTab(
        for toolID: String,
        configuration: WKWebViewConfiguration,
        initialURL: URL?,
        shouldLoadManually: Bool
    ) -> ToolWebTab {
        let subWebView = makeConfiguredWebView(configuration: configuration)
        mountWebViewInViewport(subWebView)

        let initialTitle: String
        if let url = initialURL {
            initialTitle = url.scheme?.lowercased() == "data"
                ? "本地页面"
                : GlintTheme.displayHost(for: url)
        } else {
            initialTitle = "新标签页"
        }

        let subTab = ToolWebTab(
            isMain: false,
            webView: subWebView,
            title: initialTitle,
            url: initialURL
        )

        var tabs = toolTabsByToolID[toolID] ?? []
        tabs.append(subTab)
        toolTabsByToolID[toolID] = tabs
        selectedTabIDByToolID[toolID] = subTab.id
        bindObservations(for: subTab, toolID: toolID)

        let isVisibleTool = (selectedToolID == toolID && !isDeckSwitcherVisible)
        for tab in tabs {
            tab.webView.isHidden = !isVisibleTool || (tab.id != subTab.id)
        }

        if isVisibleTool {
            hideErrorOverlay()
            updateProgress(0.08)
            panel.makeFirstResponder(subWebView)
        }

        updateSubTabBarState()

        if shouldLoadManually, let initialURL {
            subWebView.load(URLRequest(url: initialURL))
        }

        return subTab
    }

    private func selectSubTab(toolID: String, tabID: UUID) {
        guard let tabs = toolTabsByToolID[toolID],
              let targetTab = tabs.first(where: { $0.id == tabID }) else {
            return
        }

        selectedTabIDByToolID[toolID] = targetTab.id

        if selectedToolID == toolID && !isDeckSwitcherVisible {
            for tab in tabs {
                tab.webView.isHidden = (tab.id != targetTab.id)
            }
            TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: targetTab.webView)
            panel.makeFirstResponder(targetTab.webView)

            if targetTab.webView.isLoading {
                updateProgress(max(targetTab.webView.estimatedProgress, 0.08))
            } else {
                progressBarView.alphaValue = 0.0
            }

            if !targetTab.title.isEmpty {
                panel.title = targetTab.title
            }

            if let errorMessage = targetTab.errorMessage {
                showErrorOverlay(message: errorMessage)
            } else {
                hideErrorOverlay()
            }
        }

        updateSubTabBarState()
    }

    private func closeSubTab(toolID: String, tabID: UUID) {
        guard var tabs = toolTabsByToolID[toolID],
              let index = tabs.firstIndex(where: { $0.id == tabID }) else {
            return
        }

        let targetTab = tabs[index]
        guard !targetTab.isMain else { return }

        teardownTab(targetTab)
        tabs.remove(at: index)
        toolTabsByToolID[toolID] = tabs

        if selectedTabIDByToolID[toolID] == tabID {
            let fallbackIndex = max(0, min(index - 1, tabs.count - 1))
            if tabs.indices.contains(fallbackIndex) {
                selectSubTab(toolID: toolID, tabID: tabs[fallbackIndex].id)
                return
            }
        }

        updateSubTabBarState()
    }

    private func hibernateTool(id toolID: String) {
        guard toolTabsByToolID[toolID] != nil else { return }
        destroyWebView(for: toolID, newState: .hibernated)
        if selectedToolID == toolID && isDeckSwitcherVisible {
            progressBarView.alphaValue = 0.0
        }
        refreshUIState()
    }

    private func destroyWebView(for toolID: String, newState: ToolLifecycleState) {
        if let tabs = toolTabsByToolID.removeValue(forKey: toolID) {
            if let mainTab = tabs.first(where: { $0.isMain }),
               let activeURL = mainTab.webView.url ?? mainTab.url {
                lastURLByToolID[toolID] = activeURL
            }
            for tab in tabs {
                teardownTab(tab)
            }
        }
        selectedTabIDByToolID.removeValue(forKey: toolID)
        lifecycleStates[toolID] = newState
        idleSinceByToolID[toolID] = nil
        bootErrorTextByToolID[toolID] = nil

        if selectedToolID == toolID {
            updateSubTabBarState()
        }
    }

    private func teardownTab(_ tab: ToolWebTab) {
        for obs in tab.observations {
            obs.invalidate()
        }
        tab.observations.removeAll()
        tab.webView.stopLoading()
        tab.webView.navigationDelegate = nil
        tab.webView.uiDelegate = nil
        tab.webView.configuration.userContentController.removeAllUserScripts()
        tab.webView.removeFromSuperview()
    }

    private func reloadTool(id toolID: String) {
        guard let tool = findToolAndDeck(id: toolID)?.tool else { return }
        bootErrorTextByToolID[toolID] = nil
        if toolID == selectedToolID {
            hideErrorOverlay()
        }

        if let tab = activeTab(for: toolID) {
            tab.errorMessage = nil
            if toolID == selectedToolID && !isDeckSwitcherVisible {
                updateProgress(0.08)
            }
            if tab.webView.url != nil {
                tab.webView.reload()
            } else if let targetURL = tab.url ?? (tab.isMain ? (lastURLByToolID[toolID] ?? tool.resolvedURL) : nil) {
                tab.webView.load(URLRequest(url: targetURL))
            }
        } else {
            selectTool(id: toolID)
        }
    }

    // MARK: - WebView Factory Helpers

    /*
     * [Bug Fix — Cached WKWebsiteDataStore Reuse, Throttled Proxy Sync & SafeBrowsing Latency Reduction]
     * 1. Problem Fixed: Calling `WKWebsiteDataStore(forIdentifier:)` and `ProxySettings.resolveProxyConfiguration()`
     *    fresh on every tab/sub-tab/OAuth popup build repeatedly ran socket probes, mutated `proxyConfigurations`
     *    over WebKit XPC, and left stale proxy configs behind when switching to TUN mode. Additionally,
     *    `isFraudulentWebsiteWarningEnabled = true` (WebKit default) triggers SafeBrowsing lookup overhead on
     *    heavy webmail/SPA loads.
     * 2. Resolution Logic:
     *    - Cache `WKWebsiteDataStore(forIdentifier:)` instances in `dataStoresByUUID`.
     *    - Throttle `ProxySettings.resolve()` to at most once every 3.0 seconds (unless `forceProxyRefresh` or
     *      first creation) and update `dataStore.proxyConfigurations` only when created or changed (clearing
     *      `dataStore.proxyConfigurations = []` when resolved to `.direct`).
     *    - Refresh cached stores via `refreshAllCachedDataStoreProxiesIfNeeded(force:)` on drawer reveal.
     *    - Disable `isFraudulentWebsiteWarningEnabled` in `buildBaseWebViewConfiguration(for:)`.
     * 3. Caveats for Subsequent Development: Keep `appliedProxyResolutionByUUID` synchronized with
     *    `dataStoresByUUID` so toggling TUN/proxy at runtime cleanly updates already-warmed tool profiles.
     */
    private func resolvedProxyResolution(forceRefresh: Bool = false) -> ProxyResolution {
        let now = ProcessInfo.processInfo.systemUptime
        if !forceRefresh,
           let cached = lastResolvedProxyResolution,
           (now - lastProxyResolutionTimestamp) < 3.0 {
            return cached
        }
        let resolution = ProxySettings.resolve()
        lastResolvedProxyResolution = resolution
        lastProxyResolutionTimestamp = now
        return resolution
    }

    private func applyProxyResolution(
        _ resolution: ProxyResolution,
        to dataStore: WKWebsiteDataStore,
        uuid: UUID
    ) {
        if appliedProxyResolutionByUUID[uuid] == resolution {
            if case .direct = resolution, !dataStore.proxyConfigurations.isEmpty {
                dataStore.proxyConfigurations = []
            }
            return
        }

        switch resolution {
        case .proxy(let endpoint):
            dataStore.proxyConfigurations = ProxySettings.buildProxyConfiguration(from: endpoint).map { [$0] } ?? []
        case .direct:
            if !dataStore.proxyConfigurations.isEmpty {
                dataStore.proxyConfigurations = []
            }
        }
        appliedProxyResolutionByUUID[uuid] = resolution
    }

    private func configuredDataStore(for uuid: UUID, forceProxyRefresh: Bool = false) -> WKWebsiteDataStore {
        let isNewlyCreated: Bool
        let dataStore: WKWebsiteDataStore
        if let cached = dataStoresByUUID[uuid] {
            dataStore = cached
            isNewlyCreated = false
        } else {
            dataStore = WKWebsiteDataStore(forIdentifier: uuid)
            dataStoresByUUID[uuid] = dataStore
            isNewlyCreated = true
        }

        let resolution = resolvedProxyResolution(forceRefresh: forceProxyRefresh || isNewlyCreated)
        applyProxyResolution(resolution, to: dataStore, uuid: uuid)
        return dataStore
    }

    private func refreshAllCachedDataStoreProxiesIfNeeded(force: Bool = false) {
        if dataStoresByUUID.isEmpty {
            if force {
                lastResolvedProxyResolution = nil
                lastProxyResolutionTimestamp = 0
            }
            return
        }
        let resolution = resolvedProxyResolution(forceRefresh: force)
        for (uuid, dataStore) in dataStoresByUUID {
            applyProxyResolution(resolution, to: dataStore, uuid: uuid)
        }
    }

    private func buildBaseWebViewConfiguration(for tool: GlintToolConfig) -> WKWebViewConfiguration {
        let settings = preferences.effectiveSettings(for: tool)
        let dataStore = configuredDataStore(for: settings.dataStoreUUID)

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isFraudulentWebsiteWarningEnabled = false

        let pagePrefs = WKWebpagePreferences()
        pagePrefs.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences = pagePrefs
        return configuration
    }

    private func makeConfiguredWebView(configuration: WKWebViewConfiguration) -> WKWebView {
        let webView = WKWebView(frame: webViewportContainer.bounds, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = GlintTheme.safariUserAgent
        webView.translatesAutoresizingMaskIntoConstraints = false
        TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: webView)
        return webView
    }

    private func mountWebViewInViewport(_ webView: WKWebView) {
        webViewportContainer.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: webViewportContainer.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: webViewportContainer.trailingAnchor),
            webView.topAnchor.constraint(equalTo: webViewportContainer.topAnchor),
            webView.bottomAnchor.constraint(equalTo: webViewportContainer.bottomAnchor)
        ])
    }

    // MARK: - Hibernation & App Nap

    private func startHibernationTimerIfNeeded() {
        guard hibernationTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateHibernationAndAppNap()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        hibernationTimer = timer
    }

    private func evaluateHibernationAndAppNap() {
        let snapshots = buildActivitySnapshots()
        let toHibernate = HibernationPolicy.toolsToHibernate(
            snapshots: snapshots,
            now: Date(),
            idleSecondsOverride: hibernationIdleSecondsOverride()
        )
        for toolID in toHibernate {
            hibernateTool(id: toolID)
        }

        let updatedSnapshots = toHibernate.isEmpty ? snapshots : buildActivitySnapshots()
        let needsSuppression = HibernationPolicy.requiresAppNapSuppression(snapshots: updatedSnapshots)
        updateAppNapAssertion(shouldSuppress: needsSuppression)
    }

    private func buildActivitySnapshots() -> [ToolActivitySnapshot] {
        uniqueConfiguredTools().map { tool in
            let effective = preferences.effectiveSettings(for: tool)
            let state = lifecycleStates[tool.id] ?? .unloaded
            let isVisibleOnScreen = panel.isVisible && !isDeckSwitcherVisible && selectedToolID == tool.id
            return ToolActivitySnapshot(
                toolID: tool.id,
                state: state,
                isCurrentlyVisibleOnScreen: isVisibleOnScreen,
                pinned: effective.pinned,
                hibernateAfterMinutes: effective.hibernateAfterMinutes,
                idleSince: idleSinceByToolID[tool.id]
            )
        }
    }

    private func updateAppNapAssertion(shouldSuppress: Bool) {
        if shouldSuppress {
            if appNapActivity == nil {
                appNapActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiatedAllowingIdleSystemSleep],
                    reason: "Glint Keep-Alive Active WebViews"
                )
            }
        } else if let existing = appNapActivity {
            ProcessInfo.processInfo.endActivity(existing)
            appNapActivity = nil
        }
    }

    private func hibernationIdleSecondsOverride() -> TimeInterval? {
        guard let raw = ProcessInfo.processInfo.environment["GLINT_HIBERNATE_SECONDS_OVERRIDE"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              let seconds = Double(raw),
              seconds > 0 else {
            return nil
        }
        return seconds
    }

    // MARK: - Context Menu & Profile Isolation

    private func buildContextMenu(for toolID: String) -> NSMenu? {
        guard let tool = findToolAndDeck(id: toolID)?.tool else { return nil }
        let effective = preferences.effectiveSettings(for: tool)
        let state = lifecycleStates[tool.id] ?? .unloaded

        let stateText: String
        switch state {
        case .active:
            stateText = effective.pinned ? "活跃 · 常驻" : "活跃"
        case .hibernated:
            stateText = "已休眠"
        case .unloaded:
            stateText = "未加载"
        }

        let menu = NSMenu()

        let headerItem = NSMenuItem(
            title: "\(tool.name)（\(stateText) · \(effective.profileDisplayLabel)）",
            action: nil,
            keyEquivalent: ""
        )
        headerItem.isEnabled = false
        menu.addItem(headerItem)
        menu.addItem(.separator())

        let pinItem = makeMenuItem(title: "钉住常驻（永不休眠）") { [weak self] in
            guard let self else { return }
            let nextPinned = !effective.pinned
            self.preferences.setPinned(nextPinned, for: tool.id)
            self.evaluateHibernationAndAppNap()
            self.refreshUIState()
        }
        pinItem.state = effective.pinned ? .on : .off
        menu.addItem(pinItem)

        let hibernateSubmenuItem = NSMenuItem(title: "自动休眠时间", action: nil, keyEquivalent: "")
        let hibernateSubmenu = NSMenu()
        for minutes in HibernationPolicy.presetMinutes {
            let label: String = switch minutes {
            case 5: "5 分钟（默认）"
            case 0: "永不休眠"
            default: "\(minutes) 分钟"
            }
            let item = makeMenuItem(title: label) { [weak self] in
                guard let self else { return }
                self.preferences.setHibernateAfterMinutes(minutes, for: tool.id)
                self.evaluateHibernationAndAppNap()
                self.refreshUIState()
            }
            let isMatching = (minutes <= 0 && effective.hibernateAfterMinutes <= 0)
                || (effective.hibernateAfterMinutes == minutes)
            item.state = isMatching ? .on : .off
            hibernateSubmenu.addItem(item)
        }
        hibernateSubmenuItem.submenu = hibernateSubmenu
        menu.addItem(hibernateSubmenuItem)

        let hibernateNowItem = makeMenuItem(title: "立即休眠释放内存") { [weak self] in
            guard let self else { return }
            if self.selectedToolID == tool.id && !self.isDeckSwitcherVisible {
                self.selectedToolID = nil
                self.expandedDeckID = self.selectedDeckID
                self.setDeckSwitcherVisible(true)
            }
            self.hibernateTool(id: tool.id)
            self.evaluateHibernationAndAppNap()
        }
        hibernateNowItem.isEnabled = (state == .active)
        menu.addItem(hibernateNowItem)

        let reloadItem = makeMenuItem(title: "重新加载") { [weak self] in
            self?.reloadTool(id: tool.id)
        }
        menu.addItem(reloadItem)

        let autofillItem = makeMenuItem(title: "使用 Bitwarden 自动填充 (⌘⇧L)") { [weak self] in
            guard let self,
                  let activeWebView = self.activeTab(for: tool.id)?.webView else {
                return
            }
            BitwardenService.shared.triggerAutofill(
                in: activeWebView,
                anchorWindow: self.panel,
                statusToast: { [weak self] msg in
                    self?.showToast(msg)
                }
            )
        }
        autofillItem.isEnabled = (state == .active
            && panel.isVisible
            && !isDeckSwitcherVisible
            && selectedToolID == tool.id)
        menu.addItem(autofillItem)

        menu.addItem(.separator())

        let profileSubmenuItem = NSMenuItem(title: "登录沙盒（DataStore）", action: nil, keyEquivalent: "")
        let profileSubmenu = NSMenu()

        let sharedItem = makeMenuItem(title: "默认共享沙盒") { [weak self] in
            self?.applyProfileOverride(.shared, for: tool.id)
        }
        sharedItem.state = (effective.resolvedProfileName == nil) ? .on : .off
        profileSubmenu.addItem(sharedItem)

        let dedicatedItem = makeMenuItem(title: "独立专属沙盒 (\(tool.id))") { [weak self] in
            self?.applyProfileOverride(.isolated(tool.id), for: tool.id)
        }
        dedicatedItem.state = (effective.resolvedProfileName?.caseInsensitiveCompare(tool.id) == .orderedSame)
            ? .on
            : .off
        profileSubmenu.addItem(dedicatedItem)

        let otherProfiles = preferences.availableProfileNames(config: config).filter {
            $0.caseInsensitiveCompare(tool.id) != .orderedSame
        }
        for profileName in otherProfiles {
            let customItem = makeMenuItem(title: profileName) { [weak self] in
                self?.applyProfileOverride(.isolated(profileName), for: tool.id)
            }
            customItem.state = (effective.resolvedProfileName?.caseInsensitiveCompare(profileName) == .orderedSame)
                ? .on
                : .off
            profileSubmenu.addItem(customItem)
        }

        profileSubmenu.addItem(.separator())
        let newProfileItem = makeMenuItem(title: "新建隔离沙盒...") { [weak self] in
            self?.promptForNewProfile(for: tool)
        }
        profileSubmenu.addItem(newProfileItem)

        profileSubmenuItem.submenu = profileSubmenu
        menu.addItem(profileSubmenuItem)

        return menu
    }

    private func applyProfileOverride(_ override: ProfileOverride, for toolID: String) {
        guard let tool = findToolAndDeck(id: toolID)?.tool else { return }
        let oldUUID = preferences.effectiveSettings(for: tool).dataStoreUUID
        preferences.setProfileOverride(override, for: toolID)
        let newUUID = preferences.effectiveSettings(for: tool).dataStoreUUID

        guard oldUUID != newUUID else {
            refreshUIState()
            return
        }

        lastURLByToolID[toolID] = nil
        let wasVisibleSelected = (selectedToolID == toolID && !isDeckSwitcherVisible && panel.isVisible)
        destroyWebView(for: toolID, newState: .unloaded)

        if wasVisibleSelected {
            selectTool(id: toolID)
        } else {
            evaluateHibernationAndAppNap()
            refreshUIState()
        }
    }

    private func promptForNewProfile(for tool: GlintToolConfig) {
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "新建隔离沙盒"
        alert.informativeText = "为「\(tool.name)」输入新的隔离沙盒名称（独立 Cookie 与登录会话）："
        alert.alertStyle = .informational
        alert.addButton(withTitle: "创建并切换")
        alert.addButton(withTitle: "取消")

        let inputField = NSTextField(frame: NSRect(x: 0.0, y: 0.0, width: 240.0, height: 24.0))
        inputField.placeholderString = "例如: work-account"
        alert.accessoryView = inputField
        alert.window.initialFirstResponder = inputField

        alert.beginSheetModal(for: panel) { [weak self] response in
            Task { @MainActor [weak self] in
                guard let self, response == .alertFirstButtonReturn else { return }
                guard let normalized = GlintProfileStore.normalizedProfileName(inputField.stringValue) else {
                    return
                }
                self.preferences.addCustomProfile(normalized)
                self.applyProfileOverride(.isolated(normalized), for: tool.id)
            }
        }
    }

    private func makeMenuItem(title: String, action: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(handleMenuItemAction(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = MenuActionBox(action)
        return item
    }

    @objc private func handleMenuItemAction(_ sender: NSMenuItem) {
        (sender.representedObject as? MenuActionBox)?.handler()
    }

    // MARK: - NSWindowDelegate

    func windowDidResize(_ notification: Notification) {
        persistWindowFrameIfNeeded()
        if currentProgress > 0.0 && currentProgress < 1.0 {
            let paneWidth = max(contentPaneView.bounds.width, 1.0)
            progressWidthConstraint?.constant = paneWidth * CGFloat(currentProgress)
        }
    }

    func windowDidMove(_ notification: Notification) {
        persistWindowFrameIfNeeded()
    }

    func windowWillClose(_ notification: Notification) {
        if let currentID = selectedToolID, lifecycleStates[currentID] == .active {
            idleSinceByToolID[currentID] = Date()
        }
        removeKeyMonitor()
        panel.pinchMonitor.reset()
        evaluateHibernationAndAppNap()
    }

    private func persistWindowFrameIfNeeded() {
        guard !isProgrammaticFrameUpdate, panel.isVisible else { return }
        defaults.set(NSStringFromRect(panel.frame), forKey: Self.windowFrameDefaultsKey)
    }

    // MARK: - WKNavigationDelegate

    /*
     * [Bug Fix — Native WebKit Downloads & Attachment Handling in Mode B]
     * 1. Problem Fixed: Clicking email attachment download buttons (Gmail, 163, QQ, PKU, Aliyun, Feishu)
     *    or `<a download>` / `blob:` exports (Excalidraw, Icon Fetcher Pro) silently did nothing because
     *    Mode B lacked `shouldPerformDownload`, `decidePolicyFor navigationResponse`, and `WKDownloadDelegate`
     *    handling.
     * 2. Resolution Logic:
     *    - Check `navigationAction.shouldPerformDownload` FIRST in `decidePolicyFor navigationAction`
     *      (before `DrawerLinkPolicy.decide`) so `<a download>` and `blob:` exports immediately become
     *      `WKDownload` instances.
     *    - Implement `decidePolicyFor navigationResponse` delegating to `DownloadPolicy.shouldDownloadResponse`
     *      so `Content-Disposition: attachment`, non-renderable MIME types, and binary octet-streams convert
     *      into `WKDownload` transfers into `~/Downloads` via `GlintDownloadManager.shared`.
     *    - When a download starts inside a transient blank non-main sub-tab, switch focus back to the main
     *      tab immediately without destroying the sub-tab's `WKWebView` until the transfer finishes/fails,
     *      then close the blank sub-tab cleanly.
     * 3. Caveats for Subsequent Development:
     *    - Always keep `navigationAction.shouldPerformDownload` ahead of `DrawerLinkPolicy.decide` so
     *      `<a download target="_blank">` never spawns an unnecessary Mode A Peek window or blank sub-tab.
     *    - Never tear down a transient sub-tab `WKWebView` while its `WKDownload` is still in flight;
     *      wait for `onFinished` or `onFailed` before calling `closeSubTab`.
     */

    /*
     * [Bug Fix — Fast-Path Non-Link & Subframe Navigations in decidePolicyFor navigationAction]
     * 1. Problem Fixed: Webmail SPAs (Gmail, 163, QQ, PKU) trigger high-frequency iframe/redirect/programmatic
     *    `navigationAction` callbacks; running `ownerInfo(for: webView)` and `DrawerLinkPolicy.decide(...)`
     *    on every subframe or non-link navigation adds avoidable main-thread policy latency.
     * 2. Resolution Logic: Compute `isMainFrame`, `isPopupWindow`, `isUserLinkActivation`, and `isCommandClick`
     *    first and immediately return `.allow` when `!isPopupWindow && !isCommandClick && (!isMainFrame || !isUserLinkActivation)`.
     * 3. Caveats for Subsequent Development: Keep `navigationAction.shouldPerformDownload` and this fast-path
     *    before `ownerInfo(for:)` and `DrawerLinkPolicy.decide(...)`, and ensure `DrawerLinkPolicy` continues to
     *    treat non-popup non-main-frame / non-link-activated actions as `.allowInPlace`.
     */
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        if navigationAction.shouldPerformDownload {
            return .download
        }

        guard let targetURL = navigationAction.request.url else {
            return .allow
        }

        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        let isPopupWindow = navigationAction.targetFrame == nil
        let isUserLinkActivation = navigationAction.navigationType == .linkActivated
        let isCommandClick = navigationAction.modifierFlags.contains(.command)
        let isFnClick = !isCommandClick && isFnModifierActive(for: navigationAction)

        // `Fn + Left Click` on an http/https link -> open Velja interactive browser picker (or fallback menu).
        if isFnClick,
           isUserLinkActivation || isPopupWindow,
           isEligibleBrowserPickerURL(targetURL) {
            let cleanURL = URLRouter.sanitize(targetURL)
            triggerBrowserPicker(for: cleanURL, in: webView)
            return .cancel
        }

        if !isPopupWindow && !isCommandClick && (!isMainFrame || !isUserLinkActivation) {
            return .allow
        }

        let owner = ownerInfo(for: webView)
        let zenEntries = (isPopupWindow && config.routeZenPinnedToMainBrowser)
            ? zenPinnedStore.pinnedEntries()
            : []

        let disposition = DrawerLinkPolicy.decide(
            targetURL: targetURL,
            toolHomeURL: owner?.config.resolvedURL,
            currentWebViewURL: webView.url,
            isMainFrame: isMainFrame,
            isUserLinkActivation: isUserLinkActivation,
            isPopupWindow: isPopupWindow,
            isCommandClick: isCommandClick,
            directToMainBrowserDomains: config.directToMainBrowserDomains,
            authenticatedDomains: config.authenticatedDomains,
            currentToolID: owner?.toolID,
            registeredTools: uniqueConfiguredTools(),
            zenPinnedEntries: zenEntries,
            routeRegisteredToolsToModeB: config.routeRegisteredToolsToModeB,
            routeZenPinnedToMainBrowser: config.routeZenPinnedToMainBrowser
        )

        switch disposition {
        case .allowInPlace:
            return .allow
        case .openInSubTab(let url):
            if isPopupWindow {
                // Return `.allow` so WebKit immediately invokes `createWebViewWith` with linked configuration.
                return .allow
            }
            if let owner {
                let fallbackConfig = buildBaseWebViewConfiguration(for: owner.config)
                _ = createSubTab(
                    for: owner.toolID,
                    configuration: fallbackConfig,
                    initialURL: url,
                    shouldLoadManually: true
                )
                return .cancel
            }
            return .allow
        case .openInOAuthPopup:
            // Return `.allow` so WebKit invokes `createWebViewWith` preserving `window.opener`.
            return .allow
        case .openInTool(let targetToolID, let cleanURL):
            openExternalURL(cleanURL, inToolID: targetToolID)
            return .cancel
        case .openInPeek(let cleanURL, let authenticated):
            onOpenInPeek?(cleanURL, authenticated)
            return .cancel
        case .openInZenBrowser(let cleanURL, let activate):
            handoff.openInMainBrowser(
                cleanURL,
                bundleIdentifier: BrowserHandoff.zenBrowserBundleID,
                activate: activate
            )
            return .cancel
        case .openInMainBrowser(let cleanURL, let activate):
            handoff.openInMainBrowser(
                cleanURL,
                bundleIdentifier: config.mainBrowserBundleId,
                activate: activate
            )
            return .cancel
        }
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
        attachDownload(download, from: webView)
    }

    func webView(
        _ webView: WKWebView,
        navigationResponse: WKNavigationResponse,
        didBecome download: WKDownload
    ) {
        attachDownload(download, from: webView)
    }

    private func attachDownload(_ download: WKDownload, from webView: WKWebView) {
        let transientSubTab: (toolID: String, tabID: UUID)? = {
            guard let owner = ownerInfo(for: webView), !owner.tab.isMain else {
                return nil
            }
            let currentURLString = webView.url?.absoluteString
            if currentURLString == nil || currentURLString == "about:blank" {
                return (owner.toolID, owner.tab.id)
            }
            return nil
        }()

        GlintDownloadManager.shared.attach(
            download,
            onStarted: { [weak self] filename in
                guard let self else { return }
                let initialSnapshot = DownloadProgressSnapshot(
                    filename: filename,
                    completedBytes: 0,
                    totalBytes: -1,
                    activeCount: GlintDownloadManager.shared.activeDownloadCount
                )
                self.showPersistentProgressToast(
                    DownloadPolicy.formatProgressBadge(initialSnapshot, compact: false),
                    progressFraction: nil,
                    tooltip: filename
                )
                if let transient = transientSubTab,
                   let tabs = self.toolTabsByToolID[transient.toolID],
                   self.selectedTabIDByToolID[transient.toolID] == transient.tabID,
                   let mainTab = tabs.first(where: { $0.isMain }) ?? tabs.first,
                   mainTab.id != transient.tabID {
                    self.selectSubTab(toolID: transient.toolID, tabID: mainTab.id)
                }
            },
            onProgress: { [weak self] snapshot in
                guard let self else { return }
                self.showPersistentProgressToast(
                    DownloadPolicy.formatProgressBadge(snapshot, compact: false),
                    progressFraction: snapshot.fractionCompleted,
                    tooltip: DownloadPolicy.formatProgressTooltip(snapshot)
                )
            },
            onFinished: { [weak self] fileURL, filename in
                guard let self else { return }
                let short = DownloadPolicy.truncatedFilenameForDisplay(filename, maxChars: 24)
                self.showToast("已下载：\(short) · 点击在访达中显示", durationSeconds: 5.0) {
                    GlintDownloadManager.shared.revealInFinder(fileURL)
                }
                self.closeTransientBlankSubTabIfNeeded(transientSubTab)
            },
            onFailed: { [weak self] filename, _ in
                guard let self else { return }
                let short = DownloadPolicy.truncatedFilenameForDisplay(filename, maxChars: 24)
                self.showToast("下载失败：\(short)", durationSeconds: 3.5)
                self.closeTransientBlankSubTabIfNeeded(transientSubTab)
            }
        )
    }

    private func closeTransientBlankSubTabIfNeeded(_ transientSubTab: (toolID: String, tabID: UUID)?) {
        guard let transient = transientSubTab,
              let tab = toolTabsByToolID[transient.toolID]?.first(where: { $0.id == transient.tabID }),
              !tab.isMain else {
            return
        }
        let currentURLString = tab.webView.url?.absoluteString
        if currentURLString == nil || currentURLString == "about:blank" {
            closeSubTab(toolID: transient.toolID, tabID: transient.tabID)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard let owner = ownerInfo(for: webView) else { return }
        owner.tab.errorMessage = nil
        if owner.toolID == selectedToolID,
           !isDeckSwitcherVisible,
           activeTab(for: owner.toolID)?.id == owner.tab.id {
            hideErrorOverlay()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: webView)
        guard let owner = ownerInfo(for: webView) else { return }
        if let activeURL = webView.url {
            owner.tab.url = activeURL
            if owner.tab.isMain {
                lastURLByToolID[owner.toolID] = activeURL
            }
        }
        if let title = webView.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            owner.tab.title = title
        }
        owner.tab.errorMessage = nil

        if owner.toolID == selectedToolID && !isDeckSwitcherVisible {
            if activeTab(for: owner.toolID)?.id == owner.tab.id {
                hideErrorOverlay()
                updateProgress(1.0)
                if !owner.tab.title.isEmpty {
                    panel.title = owner.tab.title
                }
            }
            updateSubTabBarState()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        handleNavigationFailure(error, webView: webView)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) {
        handleNavigationFailure(error, webView: webView)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let owner = ownerInfo(for: webView) else { return }
        let isCurrentlyDisplayed = panel.isVisible
            && owner.toolID == selectedToolID
            && !isDeckSwitcherVisible
            && activeTab(for: owner.toolID)?.id == owner.tab.id

        if isCurrentlyDisplayed {
            if webView.url != nil {
                webView.reload()
            } else if let fallbackURL = owner.tab.url ?? (owner.tab.isMain ? (lastURLByToolID[owner.toolID] ?? owner.config.resolvedURL) : nil) {
                webView.load(URLRequest(url: fallbackURL))
            }
        } else if !owner.tab.isMain {
            closeSubTab(toolID: owner.toolID, tabID: owner.tab.id)
        } else {
            hibernateTool(id: owner.toolID)
        }
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard navigationAction.targetFrame == nil,
              let targetURL = navigationAction.request.url else {
            return nil
        }

        let owner = ownerInfo(for: webView)
        let isCommandClick = navigationAction.modifierFlags.contains(.command)
        let isFnClick = !isCommandClick && isFnModifierActive(for: navigationAction)

        // Guard `Fn + Click` on `target="_blank"` or `window.open` if it bypassed `decidePolicyFor`.
        if isFnClick,
           isEligibleBrowserPickerURL(targetURL) {
            let cleanURL = URLRouter.sanitize(targetURL)
            triggerBrowserPicker(for: cleanURL, in: webView)
            return nil
        }

        let zenEntries = config.routeZenPinnedToMainBrowser
            ? zenPinnedStore.pinnedEntries()
            : []

        let disposition = DrawerLinkPolicy.decide(
            targetURL: targetURL,
            toolHomeURL: owner?.config.resolvedURL,
            currentWebViewURL: webView.url,
            isMainFrame: false,
            isUserLinkActivation: navigationAction.navigationType == .linkActivated,
            isPopupWindow: true,
            isCommandClick: isCommandClick,
            directToMainBrowserDomains: config.directToMainBrowserDomains,
            authenticatedDomains: config.authenticatedDomains,
            currentToolID: owner?.toolID,
            registeredTools: uniqueConfiguredTools(),
            zenPinnedEntries: zenEntries,
            routeRegisteredToolsToModeB: config.routeRegisteredToolsToModeB,
            routeZenPinnedToMainBrowser: config.routeZenPinnedToMainBrowser
        )

        switch disposition {
        case .openInOAuthPopup(let url):
            let popup = OAuthPopupController(
                configuration: configuration,
                initialURL: url,
                parentWindow: panel
            ) { [weak self] closedPopup in
                self?.activeOAuthPopups.removeAll { $0 === closedPopup }
            }
            activeOAuthPopups.append(popup)
            popup.present()
            return popup.webView

        case .openInSubTab(let url):
            guard let owner else {
                if isWebHTTPURL(url) {
                    webView.load(navigationAction.request)
                }
                return nil
            }
            let subTab = createSubTab(
                for: owner.toolID,
                configuration: configuration,
                initialURL: url,
                shouldLoadManually: false
            )
            return subTab.webView

        case .allowInPlace:
            // First-party `target="_blank"` login/landing flows (e.g., workspace.google.com -> accounts.google.com
            // or accounts.google.com -> mail.google.com) stay inside the current main window instead of spawning popups.
            if isWebHTTPURL(targetURL) {
                webView.load(navigationAction.request)
            }
            return nil

        case .openInTool(let targetToolID, let cleanURL):
            openExternalURL(cleanURL, inToolID: targetToolID)
            return nil

        case .openInPeek(let cleanURL, let authenticated):
            onOpenInPeek?(cleanURL, authenticated)
            return nil

        case .openInZenBrowser(let cleanURL, let activate):
            handoff.openInMainBrowser(
                cleanURL,
                bundleIdentifier: BrowserHandoff.zenBrowserBundleID,
                activate: activate
            )
            return nil

        case .openInMainBrowser(let cleanURL, let activate):
            handoff.openInMainBrowser(
                cleanURL,
                bundleIdentifier: config.mainBrowserBundleId,
                activate: activate
            )
            return nil
        }
    }

    func webViewDidClose(_ webView: WKWebView) {
        guard let owner = ownerInfo(for: webView), !owner.tab.isMain else {
            return
        }
        closeSubTab(toolID: owner.toolID, tabID: owner.tab.id)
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

    // MARK: - Private Setup & Layout

    private func setupContentLayout() {
        let rootView = panel.surfaceView.contentContainerView

        toolRailView.translatesAutoresizingMaskIntoConstraints = false
        contentPaneView.wantsLayer = true
        contentPaneView.translatesAutoresizingMaskIntoConstraints = false

        rootView.addSubview(toolRailView)
        rootView.addSubview(contentPaneView)

        subTabBarView.isHidden = true
        subTabBarView.translatesAutoresizingMaskIntoConstraints = false
        contentPaneView.addSubview(subTabBarView)

        webViewportContainer.wantsLayer = true
        webViewportContainer.translatesAutoresizingMaskIntoConstraints = false
        contentPaneView.addSubview(webViewportContainer)

        errorOverlayView.translatesAutoresizingMaskIntoConstraints = false
        contentPaneView.addSubview(errorOverlayView)

        deckSwitcherView.translatesAutoresizingMaskIntoConstraints = false
        contentPaneView.addSubview(deckSwitcherView)

        topDragStripView.translatesAutoresizingMaskIntoConstraints = false
        contentPaneView.addSubview(topDragStripView)

        progressBarView.wantsLayer = true
        progressBarView.alphaValue = 0.0
        progressBarView.layer?.backgroundColor = GlintTheme.pulseAmber.cgColor
        progressBarView.translatesAutoresizingMaskIntoConstraints = false
        contentPaneView.addSubview(progressBarView)

        let subTabHeight = subTabBarView.heightAnchor.constraint(equalToConstant: 0.0)
        self.subTabBarHeightConstraint = subTabHeight

        let widthConstraint = progressBarView.widthAnchor.constraint(equalToConstant: 0.0)
        self.progressWidthConstraint = widthConstraint

        NSLayoutConstraint.activate([
            toolRailView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            toolRailView.topAnchor.constraint(equalTo: rootView.topAnchor),
            toolRailView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            contentPaneView.leadingAnchor.constraint(equalTo: toolRailView.trailingAnchor),
            contentPaneView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            contentPaneView.topAnchor.constraint(equalTo: rootView.topAnchor),
            contentPaneView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            subTabBarView.leadingAnchor.constraint(equalTo: contentPaneView.leadingAnchor),
            subTabBarView.trailingAnchor.constraint(equalTo: contentPaneView.trailingAnchor),
            subTabBarView.topAnchor.constraint(equalTo: contentPaneView.topAnchor),
            subTabHeight,

            webViewportContainer.leadingAnchor.constraint(equalTo: contentPaneView.leadingAnchor),
            webViewportContainer.trailingAnchor.constraint(equalTo: contentPaneView.trailingAnchor),
            webViewportContainer.topAnchor.constraint(equalTo: subTabBarView.bottomAnchor),
            webViewportContainer.bottomAnchor.constraint(equalTo: contentPaneView.bottomAnchor),

            errorOverlayView.leadingAnchor.constraint(equalTo: webViewportContainer.leadingAnchor),
            errorOverlayView.trailingAnchor.constraint(equalTo: webViewportContainer.trailingAnchor),
            errorOverlayView.topAnchor.constraint(equalTo: webViewportContainer.topAnchor),
            errorOverlayView.bottomAnchor.constraint(equalTo: webViewportContainer.bottomAnchor),

            deckSwitcherView.leadingAnchor.constraint(equalTo: contentPaneView.leadingAnchor),
            deckSwitcherView.trailingAnchor.constraint(equalTo: contentPaneView.trailingAnchor),
            deckSwitcherView.topAnchor.constraint(equalTo: contentPaneView.topAnchor),
            deckSwitcherView.bottomAnchor.constraint(equalTo: contentPaneView.bottomAnchor),

            topDragStripView.leadingAnchor.constraint(equalTo: contentPaneView.leadingAnchor),
            topDragStripView.trailingAnchor.constraint(equalTo: contentPaneView.trailingAnchor),
            topDragStripView.topAnchor.constraint(equalTo: contentPaneView.topAnchor),
            topDragStripView.heightAnchor.constraint(equalToConstant: 10.0),

            progressBarView.leadingAnchor.constraint(equalTo: contentPaneView.leadingAnchor),
            progressBarView.topAnchor.constraint(equalTo: webViewportContainer.topAnchor),
            progressBarView.heightAnchor.constraint(equalToConstant: GlintTheme.progressBarHeight),
            widthConstraint
        ])

        TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: rootView)
    }

    private func setupErrorOverlay() {
        errorOverlayView.appearance = NSAppearance(named: .darkAqua)
        errorOverlayView.wantsLayer = true
        errorOverlayView.layer?.backgroundColor = GlintTheme.obsidianSurface.withAlphaComponent(0.95).cgColor
        errorOverlayView.isHidden = true

        let iconView = NSImageView()
        if let baseIcon = NSImage(systemSymbolName: "wifi.exclamationmark", accessibilityDescription: "Network Error") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 26.0, weight: .medium)
            iconView.image = baseIcon.withSymbolConfiguration(cfg)
        }
        iconView.contentTintColor = GlintTheme.pulseAmber.withAlphaComponent(0.88)

        let titleLabel = NSTextField(labelWithString: "页面加载失败")
        titleLabel.font = .systemFont(ofSize: 14.0, weight: .semibold)
        titleLabel.textColor = NSColor.white.withAlphaComponent(0.92)
        titleLabel.alignment = .center

        errorDetailLabel.font = .systemFont(ofSize: 12.0, weight: .regular)
        errorDetailLabel.textColor = NSColor.white.withAlphaComponent(0.65)
        errorDetailLabel.alignment = .center
        errorDetailLabel.maximumNumberOfLines = 3
        errorDetailLabel.preferredMaxLayoutWidth = 420.0

        let retryButton = NSButton(title: "重新加载 (⌘R)", target: self, action: #selector(handleRetryErrorButtonClicked))
        retryButton.bezelStyle = .rounded

        let stack = NSStackView(views: [iconView, titleLabel, errorDetailLabel, retryButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10.0
        stack.setCustomSpacing(14.0, after: errorDetailLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        errorOverlayView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: errorOverlayView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: errorOverlayView.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: errorOverlayView.leadingAnchor, constant: 28.0),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: errorOverlayView.trailingAnchor, constant: -28.0)
        ])
    }

    private func setupToastOverlay() {
        toastContainer.appearance = NSAppearance(named: .darkAqua)
        toastContainer.wantsLayer = true
        toastContainer.alphaValue = 0.0
        toastContainer.layer?.cornerRadius = 11.0
        toastContainer.layer?.cornerCurve = .continuous
        toastContainer.layer?.masksToBounds = true
        toastContainer.layer?.backgroundColor = NSColor(
            srgbRed: 15.0 / 255.0,
            green: 23.0 / 255.0,
            blue: 42.0 / 255.0,
            alpha: 0.94
        ).cgColor
        toastContainer.layer?.borderWidth = 0.75
        toastContainer.layer?.borderColor = GlintTheme.pulseAmber.withAlphaComponent(0.55).cgColor
        toastContainer.layer?.zPosition = 500
        toastContainer.translatesAutoresizingMaskIntoConstraints = false

        toastLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        toastLabel.textColor = NSColor.white.withAlphaComponent(0.95)
        toastLabel.lineBreakMode = .byTruncatingTail
        toastLabel.maximumNumberOfLines = 1
        toastLabel.usesSingleLineMode = true
        toastLabel.isEditable = false
        toastLabel.isSelectable = false
        toastLabel.isBezeled = false
        toastLabel.drawsBackground = false
        toastLabel.translatesAutoresizingMaskIntoConstraints = false

        toastContainer.addSubview(toastLabel)
        contentPaneView.addSubview(toastContainer)

        NSLayoutConstraint.activate([
            toastContainer.topAnchor.constraint(equalTo: subTabBarView.bottomAnchor, constant: 10.0),
            toastContainer.trailingAnchor.constraint(equalTo: contentPaneView.trailingAnchor, constant: -14.0),
            toastContainer.leadingAnchor.constraint(greaterThanOrEqualTo: contentPaneView.leadingAnchor, constant: 14.0),
            toastContainer.heightAnchor.constraint(equalToConstant: 26.0),

            toastLabel.leadingAnchor.constraint(equalTo: toastContainer.leadingAnchor, constant: 11.0),
            toastLabel.trailingAnchor.constraint(equalTo: toastContainer.trailingAnchor, constant: -11.0),
            toastLabel.centerYAnchor.constraint(equalTo: toastContainer.centerYAnchor)
        ])
    }

    private func showPersistentProgressToast(
        _ message: String,
        progressFraction: Double?,
        tooltip: String? = nil
    ) {
        toastDismissTask?.cancel()
        toastDismissTask = nil
        toastLabel.stringValue = message
        toastContainer.onClick = nil
        toastContainer.toolTip = tooltip
        toastContainer.setProgress(progressFraction)
        toastContainer.layer?.borderColor = GlintTheme.ionCyan.withAlphaComponent(0.60).cgColor
        toastContainer.window?.invalidateCursorRects(for: toastContainer)

        if toastContainer.alphaValue < 0.99 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                toastContainer.animator().alphaValue = 1.0
            }
        }
    }

    private func showToast(
        _ message: String,
        durationSeconds: Double = 2.2,
        onClick: (@MainActor () -> Void)? = nil
    ) {
        toastDismissTask?.cancel()
        toastContainer.setProgress(nil)
        toastLabel.stringValue = message
        toastContainer.onClick = onClick
        toastContainer.toolTip = (onClick != nil) ? "点击在访达中显示" : nil
        toastContainer.layer?.borderColor = (onClick != nil ? GlintTheme.ionCyan : GlintTheme.pulseAmber)
            .withAlphaComponent(0.55).cgColor
        toastContainer.window?.invalidateCursorRects(for: toastContainer)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            toastContainer.animator().alphaValue = 1.0
        }

        let holdNanoseconds = UInt64(max(durationSeconds, 0.2) * 1_000_000_000.0)
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: holdNanoseconds)
            guard let self, !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                self.toastContainer.animator().alphaValue = 0.0
            }
            guard !Task.isCancelled else { return }
            self.toastContainer.onClick = nil
            self.toastContainer.toolTip = nil
            self.toastContainer.window?.invalidateCursorRects(for: self.toastContainer)
        }
    }

    @objc private func handleRetryErrorButtonClicked() {
        guard let toolID = selectedToolID else { return }
        reloadTool(id: toolID)
    }

    private func wireCallbacks() {
        toolRailView.onCloseRequested = { [weak self] in
            self?.dismiss()
        }
        toolRailView.onToggleDeckSwitcher = { [weak self] in
            guard let self else { return }
            if self.isDeckSwitcherVisible {
                if self.selectedToolID != nil {
                    self.setDeckSwitcherVisible(false)
                    if let currentID = self.selectedToolID {
                        self.idleSinceByToolID[currentID] = nil
                        if let webView = self.activeTab(for: currentID)?.webView {
                            self.panel.makeFirstResponder(webView)
                        }
                    }
                    self.updateSubTabBarState()
                    self.refreshUIState()
                }
            } else {
                if let currentID = self.selectedToolID, self.lifecycleStates[currentID] == .active {
                    self.idleSinceByToolID[currentID] = Date()
                }
                self.expandedDeckID = self.selectedDeckID
                self.setDeckSwitcherVisible(true)
                self.updateSubTabBarState()
                self.refreshUIState()
            }
        }
        toolRailView.onSelectTool = { [weak self] toolID in
            self?.selectTool(id: toolID)
        }
        toolRailView.onBuildContextMenu = { [weak self] toolID in
            self?.buildContextMenu(for: toolID)
        }

        deckSwitcherView.onSelectDeck = { [weak self] deckID in
            guard let self else { return }
            self.selectedDeckID = deckID
            self.persistSelectedDeckID()
            self.refreshUIState()
        }
        deckSwitcherView.onToggleDeck = { [weak self] deckID in
            guard let self else { return }
            if self.expandedDeckID == deckID {
                self.expandedDeckID = nil
                self.refreshUIState()
            } else {
                self.expandedDeckID = deckID
                self.deckSwitcherView.onSelectDeck?(deckID)
                self.deckSwitcherView.scrollSectionToVisible(deckID: deckID)
            }
        }
        deckSwitcherView.onSelectTool = { [weak self] toolID in
            self?.selectTool(id: toolID)
        }
        deckSwitcherView.onBuildContextMenu = { [weak self] toolID in
            self?.buildContextMenu(for: toolID)
        }

        subTabBarView.onSelectTab = { [weak self] tabID in
            guard let self, let toolID = self.selectedToolID else { return }
            self.selectSubTab(toolID: toolID, tabID: tabID)
        }
        subTabBarView.onCloseTab = { [weak self] tabID in
            guard let self, let toolID = self.selectedToolID else { return }
            self.closeSubTab(toolID: toolID, tabID: tabID)
        }
    }

    // MARK: - Private Helpers

    private func setDeckSwitcherVisible(_ visible: Bool) {
        isDeckSwitcherVisible = visible
        deckSwitcherView.isHidden = !visible
        if visible {
            progressBarView.alphaValue = 0.0
        }
        updateSubTabBarState()
    }

    private func updateSubTabBarState() {
        guard !isDeckSwitcherVisible,
              let toolID = selectedToolID,
              let tabs = toolTabsByToolID[toolID],
              tabs.count > 1 else {
            subTabBarView.isHidden = true
            subTabBarHeightConstraint?.constant = 0.0
            topDragStripView.isHidden = false
            return
        }

        let toolConfig = findToolAndDeck(id: toolID)?.tool
        let currentTabID = activeTab(for: toolID)?.id
        let descriptors = tabs.map { tab in
            ToolSubTabDescriptor(
                id: tab.id,
                title: displayTitle(for: tab, tool: toolConfig),
                isMain: tab.isMain,
                isSelected: tab.id == currentTabID
            )
        }

        subTabBarView.isHidden = false
        subTabBarHeightConstraint?.constant = ToolSubTabBarView.barHeight
        topDragStripView.isHidden = true
        subTabBarView.update(tabs: descriptors)
    }

    private func displayTitle(for tab: ToolWebTab, tool: GlintToolConfig?) -> String {
        let trimmed = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        if let url = tab.url {
            if url.scheme?.lowercased() == "data" {
                return tool?.name ?? "本地 HTML 工具"
            }
            return GlintTheme.displayHost(for: url)
        }
        if tab.isMain, let toolName = tool?.name, !toolName.isEmpty {
            return toolName
        }
        return "新标签页"
    }

    private func persistSelectedDeckID() {
        defaults.set(selectedDeckID, forKey: Self.selectedDeckDefaultsKey)
    }

    private func refreshUIState() {
        let activeDeck = config.decks.first(where: { $0.id == selectedDeckID })
            ?? config.decks.first
            ?? GlintConfig.defaultMailDeck
        selectedDeckID = activeDeck.id

        toolRailView.update(
            deck: activeDeck,
            isDeckSwitcherVisible: isDeckSwitcherVisible,
            selectedToolID: selectedToolID,
            states: lifecycleStates,
            settingsProvider: { [preferences] tool in
                preferences.effectiveSettings(for: tool)
            },
            faviconProvider: { [faviconLoader] tool in
                faviconLoader.image(for: tool)
            }
        )

        if isDeckSwitcherVisible {
            deckSwitcherView.update(
                decks: config.decks,
                expandedDeckID: expandedDeckID,
                selectedToolID: selectedToolID,
                states: lifecycleStates,
                settingsProvider: { [preferences] tool in
                    preferences.effectiveSettings(for: tool)
                },
                faviconProvider: { [faviconLoader] tool in
                    faviconLoader.image(for: tool)
                }
            )
        }
    }

    private func reloadConfigPreservingLiveSessions(_ freshConfig: GlintConfig) {
        self.config = freshConfig
        let validToolIDs = Set(freshConfig.decks.flatMap { $0.tools.map(\.id) })

        for activeID in Array(toolTabsByToolID.keys) where !validToolIDs.contains(activeID) {
            destroyWebView(for: activeID, newState: .unloaded)
        }

        if let currentToolID = selectedToolID, !validToolIDs.contains(currentToolID) {
            selectedToolID = nil
        }

        if !freshConfig.decks.contains(where: { $0.id == selectedDeckID }) {
            if let savedDeckID = defaults.string(forKey: Self.selectedDeckDefaultsKey),
               freshConfig.decks.contains(where: { $0.id == savedDeckID }) {
                selectedDeckID = savedDeckID
            } else {
                selectedDeckID = freshConfig.decks.first?.id ?? GlintConfig.defaultMailDeck.id
                persistSelectedDeckID()
            }
        }

        if let currentExpanded = expandedDeckID,
           !freshConfig.decks.contains(where: { $0.id == currentExpanded }) {
            expandedDeckID = selectedDeckID
        }
    }

    private func positionPanelForPresentation() {
        let mouseLocation = NSEvent.mouseLocation
        let cursorScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        let targetFrame: NSRect
        if let rawSaved = defaults.string(forKey: Self.windowFrameDefaultsKey) {
            let savedRect = NSRectFromString(rawSaved)
            if savedRect.width > 0.0, savedRect.height > 0.0 {
                let savedCenter = NSPoint(x: savedRect.midX, y: savedRect.midY)
                let matchingScreen = NSScreen.screens.first(where: { NSMouseInRect(savedCenter, $0.frame, false) })
                    ?? cursorScreen
                if let screen = matchingScreen {
                    targetFrame = GlintTheme.clampedToolWindowFrame(savedRect, visibleFrame: screen.visibleFrame)
                } else {
                    targetFrame = savedRect
                }
            } else if let screen = cursorScreen {
                targetFrame = GlintTheme.initialToolWindowFrame(
                    visibleFrame: screen.visibleFrame,
                    edge: config.drawerEdge
                )
            } else {
                return
            }
        } else if let screen = cursorScreen {
            targetFrame = GlintTheme.initialToolWindowFrame(
                visibleFrame: screen.visibleFrame,
                edge: config.drawerEdge
            )
        } else {
            return
        }

        isProgrammaticFrameUpdate = true
        panel.setFrame(targetFrame, display: true)
        isProgrammaticFrameUpdate = false
    }

    private func bindObservations(for tab: ToolWebTab, toolID: String) {
        let tabID = tab.id

        let progressObs = tab.webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.selectedToolID == toolID,
                      !self.isDeckSwitcherVisible,
                      let active = self.activeTab(for: toolID),
                      active.id == tabID else {
                    return
                }
                self.updateProgress(active.webView.estimatedProgress)
            }
        }

        let urlObs = tab.webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      let targetTab = self.toolTabsByToolID[toolID]?.first(where: { $0.id == tabID }),
                      let activeURL = targetTab.webView.url else {
                    return
                }
                targetTab.url = activeURL
                if targetTab.isMain {
                    self.lastURLByToolID[toolID] = activeURL
                }
                if self.selectedToolID == toolID,
                   !self.isDeckSwitcherVisible,
                   (self.toolTabsByToolID[toolID]?.count ?? 0) > 1 {
                    self.updateSubTabBarState()
                }
            }
        }

        let titleObs = tab.webView.observe(\.title, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      let targetTab = self.toolTabsByToolID[toolID]?.first(where: { $0.id == tabID }),
                      let rawTitle = targetTab.webView.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawTitle.isEmpty else {
                    return
                }
                targetTab.title = rawTitle
                if self.selectedToolID == toolID && !self.isDeckSwitcherVisible {
                    if self.activeTab(for: toolID)?.id == tabID {
                        self.panel.title = rawTitle
                    }
                    if (self.toolTabsByToolID[toolID]?.count ?? 0) > 1 {
                        self.updateSubTabBarState()
                    }
                }
            }
        }

        tab.observations = [progressObs, urlObs, titleObs]
    }

    private func updateProgress(_ estimatedProgress: Double) {
        let clamped = min(max(estimatedProgress, 0.0), 1.0)
        progressFadeTask?.cancel()

        let paneWidth = max(contentPaneView.bounds.width, 1.0)
        if clamped >= 1.0 {
            currentProgress = 1.0
            progressWidthConstraint?.constant = paneWidth
            progressBarView.alphaValue = 1.0

            progressFadeTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 140_000_000)
                guard let self, !Task.isCancelled else { return }
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.25
                    self.progressBarView.animator().alphaValue = 0.0
                }
                guard !Task.isCancelled, self.currentProgress >= 1.0 else { return }
                self.currentProgress = 0.0
                self.progressWidthConstraint?.constant = 0.0
            }
        } else {
            currentProgress = max(clamped, 0.05)
            progressWidthConstraint?.constant = paneWidth * CGFloat(currentProgress)
            progressBarView.alphaValue = 1.0
        }
    }

    private func handleNavigationFailure(_ error: any Error, webView: WKWebView) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            return
        }
        guard let owner = ownerInfo(for: webView) else { return }
        let isActiveVisibleTab = (owner.toolID == selectedToolID
            && !isDeckSwitcherVisible
            && activeTab(for: owner.toolID)?.id == owner.tab.id)

        // Only cover the viewport with the error screen when no committed page is currently visible.
        if webView.url != nil {
            if isActiveVisibleTab {
                updateProgress(1.0)
            }
            return
        }

        let fallbackURL = owner.tab.url ?? (owner.tab.isMain ? (lastURLByToolID[owner.toolID] ?? owner.config.resolvedURL) : nil)
        let hostText = fallbackURL.map { GlintTheme.displayHost(for: $0) } ?? ""
        let message = hostText.isEmpty ? nsError.localizedDescription : "\(hostText) — \(nsError.localizedDescription)"
        owner.tab.errorMessage = message

        if isActiveVisibleTab {
            updateProgress(1.0)
            showErrorOverlay(message: message)
        }
    }

    private func showErrorOverlay(message: String) {
        errorDetailLabel.stringValue = message
        errorOverlayView.isHidden = false
    }

    private func hideErrorOverlay() {
        errorOverlayView.isHidden = true
    }

    private func allConfiguredTools() -> [GlintToolConfig] {
        config.decks.flatMap(\.tools)
    }

    private func uniqueConfiguredTools() -> [GlintToolConfig] {
        var seen: Set<String> = []
        var unique: [GlintToolConfig] = []
        for tool in allConfiguredTools() where seen.insert(tool.id).inserted {
            unique.append(tool)
        }
        return unique
    }

    private func findToolAndDeck(id toolID: String) -> (tool: GlintToolConfig, deck: GlintDeckConfig)? {
        // Check the currently active deck FIRST so tools shared across multiple decks (e.g. `Excalidraw`)
        // keep the user inside their active deck while sharing the same live WebView and sub-tabs.
        if let activeDeck = config.decks.first(where: { $0.id == selectedDeckID }),
           let tool = activeDeck.tools.first(where: { $0.id == toolID }) {
            return (tool, activeDeck)
        }
        for deck in config.decks {
            if let tool = deck.tools.first(where: { $0.id == toolID }) {
                return (tool, deck)
            }
        }
        return nil
    }

    private func activeTab(for toolID: String) -> ToolWebTab? {
        guard let tabs = toolTabsByToolID[toolID], !tabs.isEmpty else {
            return nil
        }
        if let selectedID = selectedTabIDByToolID[toolID],
           let matching = tabs.first(where: { $0.id == selectedID }) {
            return matching
        }
        return tabs.first
    }

    private func ownerInfo(for webView: WKWebView) -> (toolID: String, tab: ToolWebTab, config: GlintToolConfig)? {
        for (toolID, tabs) in toolTabsByToolID {
            if let tab = tabs.first(where: { $0.webView === webView }),
               let match = findToolAndDeck(id: toolID) {
                return (toolID, tab, match.tool)
            }
        }
        return nil
    }

    private func isWebHTTPURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    private func isEligibleBrowserPickerURL(_ url: URL) -> Bool {
        guard isWebHTTPURL(url),
              let host = url.host?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return !host.isEmpty
    }

    private func isFnModifierActive(for navigationAction: WKNavigationAction) -> Bool {
        navigationAction.modifierFlags.contains(.function)
            || NSEvent.modifierFlags.contains(.function)
            || CGEventSource.flagsState(.combinedSessionState).contains(.maskSecondaryFn)
    }

    private func triggerBrowserPicker(for targetURL: URL, in webView: WKWebView) {
        guard isEligibleBrowserPickerURL(targetURL) else {
            showToast("当前链接不支持浏览器打开")
            return
        }

        switch handoff.openInVeljaPrompt(targetURL) {
        case .opened:
            break
        case .unavailable:
            presentFallbackBrowserMenu(for: targetURL, in: webView)
        }
    }

    private func presentFallbackBrowserMenu(for targetURL: URL, in webView: WKWebView) {
        let browsers = handoff.availableExternalBrowsers(for: targetURL)
        guard !browsers.isEmpty else {
            showToast("未找到可用浏览器")
            return
        }

        let menu = NSMenu(title: "选择浏览器打开")
        for appURL in browsers {
            let title = FileManager.default.displayName(atPath: appURL.path)
            let item = makeMenuItem(title: title) { [weak self] in
                self?.handoff.openInBrowser(targetURL, applicationURL: appURL, activate: true)
            }
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            icon.size = NSSize(width: 16.0, height: 16.0)
            item.image = icon
            menu.addItem(item)
        }

        let anchorView: NSView = (webView.window === panel) ? webView : contentPaneView
        let windowPoint = panel.convertPoint(fromScreen: NSEvent.mouseLocation)
        var localPoint = anchorView.convert(windowPoint, from: nil)
        if !anchorView.bounds.contains(localPoint) {
            localPoint = NSPoint(x: anchorView.bounds.midX, y: anchorView.bounds.midY)
        }
        menu.popUp(positioning: nil, at: localPoint, in: anchorView)
    }

    // MARK: - Local Keyboard Shortcuts (Esc intentionally left to webpage)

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

        // Smart `⌘W`: close the active sub-tab when viewing a secondary tab; otherwise hide Mode B drawer.
        if chordModifiers == [.command] && keyChars == "w" {
            if !isDeckSwitcherVisible,
               let toolID = selectedToolID,
               let currentTab = activeTab(for: toolID),
               !currentTab.isMain {
                closeSubTab(toolID: toolID, tabID: currentTab.id)
            } else {
                dismiss()
            }
            return true
        }

        guard !isDeckSwitcherVisible, let toolID = selectedToolID else {
            return false
        }

        // `⌘⇧L` -> Trigger Bitwarden autofill on the currently active tab.
        if chordModifiers == [.command, .shift] && keyChars == "l" {
            if let activeWebView = activeTab(for: toolID)?.webView {
                BitwardenService.shared.triggerAutofill(
                    in: activeWebView,
                    anchorWindow: panel,
                    statusToast: { [weak self] msg in
                        self?.showToast(msg)
                    }
                )
            }
            return true
        }

        if chordModifiers == [.command] && keyChars == "r" {
            reloadTool(id: toolID)
            return true
        }

        if chordModifiers == [.command] && (keyChars == "[" || keyCode == 33) {
            activeTab(for: toolID)?.webView.goBack()
            return true
        }

        if chordModifiers == [.command] && (keyChars == "]" || keyCode == 30) {
            activeTab(for: toolID)?.webView.goForward()
            return true
        }

        return false
    }
}
