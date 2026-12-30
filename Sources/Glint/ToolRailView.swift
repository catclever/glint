import AppKit
import CFNetwork
import Foundation
import GlintCore

// MARK: - Async Favicon Fetcher & Disk Cache

/// Asynchronous `@MainActor` favicon loader and disk cache routed through `ProxySettings.resolve()`.
@MainActor
final class ToolFaviconLoader {
    private var memoryCache: [String: NSImage] = [:]
    private var inFlightToolIDs: Set<String> = []
    private let session: URLSession
    private let cacheDirectoryURL: URL?

    var onFaviconLoaded: (@MainActor (_ toolID: String, _ image: NSImage) -> Void)?

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4.0
        config.timeoutIntervalForResource = 4.0
        config.requestCachePolicy = .returnCacheDataElseLoad
        if let proxyDict = Self.buildConnectionProxyDictionary(from: ProxySettings.resolve()) {
            config.connectionProxyDictionary = proxyDict
        }
        self.session = URLSession(configuration: config)

        if let baseCaches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let dir = baseCaches
                .appendingPathComponent("dev.local.glint", isDirectory: true)
                .appendingPathComponent("favicons", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.cacheDirectoryURL = dir
        } else {
            self.cacheDirectoryURL = nil
        }
    }

    /// Returns a cached `NSImage` immediately (memory or disk) or schedules an asynchronous background fetch.
    func image(for tool: GlintToolConfig) -> NSImage? {
        if let cached = memoryCache[tool.id] {
            return cached
        }

        if let diskURL = cacheFileURL(for: tool.id),
           FileManager.default.fileExists(atPath: diskURL.path),
           let diskImage = NSImage(contentsOf: diskURL),
           diskImage.size.width >= 1,
           diskImage.size.height >= 1 {
            memoryCache[tool.id] = diskImage
            return diskImage
        }

        requestFaviconIfNeeded(for: tool)
        return nil
    }

    /// Prefetches favicons for all tools in `tools` without blocking UI layout.
    func prefetch(tools: [GlintToolConfig]) {
        for tool in tools {
            _ = image(for: tool)
        }
    }

    private func requestFaviconIfNeeded(for tool: GlintToolConfig) {
        guard !inFlightToolIDs.contains(tool.id),
              let resolvedURL = tool.resolvedURL,
              let host = resolvedURL.host,
              !host.isEmpty else {
            return
        }

        inFlightToolIDs.insert(tool.id)
        let candidateURLs = Self.candidateFaviconURLs(forHost: host)
        let session = self.session
        let toolID = tool.id

        Task { [weak self] in
            let imageData = await Self.fetchFirstValidImageData(candidates: candidateURLs, using: session)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.inFlightToolIDs.remove(toolID)
                guard let data = imageData,
                      let loadedImage = NSImage(data: data),
                      loadedImage.size.width >= 1,
                      loadedImage.size.height >= 1 else {
                    return
                }

                self.memoryCache[toolID] = loadedImage
                if let diskURL = self.cacheFileURL(for: toolID) {
                    if let tiffData = loadedImage.tiffRepresentation,
                       let bitmap = NSBitmapImageRep(data: tiffData),
                       let pngData = bitmap.representation(using: .png, properties: [:]) {
                        try? pngData.write(to: diskURL, options: .atomic)
                    } else {
                        try? data.write(to: diskURL, options: .atomic)
                    }
                }
                self.onFaviconLoaded?(toolID, loadedImage)
            }
        }
    }

    private func cacheFileURL(for toolID: String) -> URL? {
        guard let dir = cacheDirectoryURL else { return nil }
        let safeID = toolID.map { ch -> Character in
            (ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_")) ? ch : "_"
        }
        return dir.appendingPathComponent("\(String(safeID)).png", isDirectory: false)
    }

    nonisolated private static func candidateFaviconURLs(forHost host: String) -> [URL] {
        var candidates: [URL] = []
        if let directICO = URL(string: "https://\(host)/favicon.ico") {
            candidates.append(directICO)
        }
        if let appleTouch = URL(string: "https://\(host)/apple-touch-icon.png") {
            candidates.append(appleTouch)
        }
        var googleComponents = URLComponents(string: "https://www.google.com/s2/favicons")
        googleComponents?.queryItems = [
            URLQueryItem(name: "sz", value: "64"),
            URLQueryItem(name: "domain", value: host)
        ]
        if let googleFavicon = googleComponents?.url {
            candidates.append(googleFavicon)
        }
        return candidates
    }

    nonisolated private static func fetchFirstValidImageData(
        candidates: [URL],
        using session: URLSession
    ) async -> Data? {
        for url in candidates {
            var request = URLRequest(url: url, timeoutInterval: 4.0)
            request.setValue("image/png,image/x-icon,image/*;q=0.8", forHTTPHeaderField: "Accept")
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse,
                      (200..<400).contains(http.statusCode),
                      !data.isEmpty else {
                    continue
                }
                if let mime = http.mimeType?.lowercased(),
                   mime.contains("text/html") || mime.contains("application/json") {
                    continue
                }
                if looksLikeSupportedImageHeader(data) {
                    return data
                }
            } catch {
                continue
            }
        }
        return nil
    }

    nonisolated private static func looksLikeSupportedImageHeader(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let bytes = [UInt8](data.prefix(8))
        // PNG
        if bytes.count >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 {
            return true
        }
        // ICO / CUR
        if bytes[0] == 0x00 && bytes[1] == 0x00 && (bytes[2] == 0x01 || bytes[2] == 0x02) && bytes[3] == 0x00 {
            return true
        }
        // JPEG
        if bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF {
            return true
        }
        // GIF
        if bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 {
            return true
        }
        // WebP (RIFF)
        if bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 {
            return true
        }
        // Fallback: reject obvious HTML/XML documents
        if let prefix = String(data: data.prefix(32), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           prefix.hasPrefix("<html") || prefix.hasPrefix("<!doctype") {
            return false
        }
        return true
    }

    private static func buildConnectionProxyDictionary(from resolution: ProxyResolution) -> [AnyHashable: Any]? {
        guard case .proxy(let endpoint) = resolution else {
            return nil
        }

        var dict: [AnyHashable: Any] = [
            kCFNetworkProxiesExceptionsList as String: endpoint.excludedDomains
        ]
        switch endpoint.scheme {
        case .http, .https:
            dict[kCFNetworkProxiesHTTPEnable as String] = 1
            dict[kCFNetworkProxiesHTTPProxy as String] = endpoint.host
            dict[kCFNetworkProxiesHTTPPort as String] = Int(endpoint.port)
            dict[kCFNetworkProxiesHTTPSEnable as String] = 1
            dict[kCFNetworkProxiesHTTPSProxy as String] = endpoint.host
            dict[kCFNetworkProxiesHTTPSPort as String] = Int(endpoint.port)
        case .socks5:
            dict[kCFNetworkProxiesSOCKSEnable as String] = 1
            dict[kCFNetworkProxiesSOCKSProxy as String] = endpoint.host
            dict[kCFNetworkProxiesSOCKSPort as String] = Int(endpoint.port)
        }
        return dict
    }
}

// MARK: - Shared Tool Icon Badge View

/// Reusable rounded icon container displaying a loaded favicon or deterministic monogram fallback,
/// lifecycle dimming treatment, and optional Pulse Amber pin badge.
@MainActor
final class ToolIconBadgeView: NSView {
    private let boxSize: CGFloat
    private let iconDimension: CGFloat
    private let iconContainer = NSView()
    private let imageView = NSImageView()
    private let initialLabel = NSTextField(labelWithString: "")
    private let pinBadgeView = NSView()
    private let pinSymbolView = NSImageView()

    private static let fallbackPalette: [NSColor] = [
        NSColor(srgbRed: 245.0 / 255.0, green: 158.0 / 255.0, blue: 11.0 / 255.0, alpha: 0.22),
        NSColor(srgbRed: 45.0 / 255.0, green: 212.0 / 255.0, blue: 191.0 / 255.0, alpha: 0.22),
        NSColor(srgbRed: 99.0 / 255.0, green: 102.0 / 255.0, blue: 241.0 / 255.0, alpha: 0.24),
        NSColor(srgbRed: 239.0 / 255.0, green: 68.0 / 255.0, blue: 68.0 / 255.0, alpha: 0.22),
        NSColor(srgbRed: 56.0 / 255.0, green: 189.0 / 255.0, blue: 248.0 / 255.0, alpha: 0.22)
    ]

    init(boxSize: CGFloat = 28.0, iconDimension: CGFloat = 18.0) {
        self.boxSize = boxSize
        self.iconDimension = iconDimension
        super.init(frame: NSRect(x: 0, y: 0, width: boxSize, height: boxSize))
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func configure(
        tool: GlintToolConfig,
        favicon: NSImage?,
        isSelected: Bool,
        isHovered: Bool,
        lifecycleAlpha: CGFloat,
        isPinned: Bool
    ) {
        iconContainer.alphaValue = lifecycleAlpha
        initialLabel.stringValue = Self.monogram(for: tool.name)

        if let favicon {
            imageView.image = favicon
            imageView.isHidden = false
            initialLabel.isHidden = true
            let bgAlpha: CGFloat = isSelected ? 0.14 : (isHovered ? 0.09 : 0.05)
            iconContainer.layer?.backgroundColor = NSColor.white.withAlphaComponent(bgAlpha).cgColor
        } else {
            imageView.image = nil
            imageView.isHidden = true
            initialLabel.isHidden = false
            iconContainer.layer?.backgroundColor = Self.fallbackTint(for: tool.id).cgColor
        }

        if isSelected {
            iconContainer.layer?.borderColor = GlintTheme.pulseAmber.withAlphaComponent(0.55).cgColor
        } else {
            iconContainer.layer?.borderColor = NSColor.white.withAlphaComponent(isHovered ? 0.16 : 0.08).cgColor
        }

        pinBadgeView.isHidden = !isPinned
    }

    private func setupViews() {
        translatesAutoresizingMaskIntoConstraints = false

        iconContainer.wantsLayer = true
        iconContainer.layer?.cornerRadius = 8.0
        iconContainer.layer?.cornerCurve = .continuous
        iconContainer.layer?.borderWidth = 1.0
        iconContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconContainer)

        imageView.imageScaling = .scaleProportionallyDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.addSubview(imageView)

        initialLabel.font = .systemFont(ofSize: round(boxSize * 0.44), weight: .semibold)
        initialLabel.textColor = NSColor.white.withAlphaComponent(0.92)
        initialLabel.alignment = .center
        initialLabel.isEditable = false
        initialLabel.isSelectable = false
        initialLabel.isBezeled = false
        initialLabel.drawsBackground = false
        initialLabel.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.addSubview(initialLabel)

        pinBadgeView.wantsLayer = true
        pinBadgeView.layer?.cornerRadius = 5.5
        pinBadgeView.layer?.backgroundColor = NSColor(srgbRed: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0, alpha: 0.96).cgColor
        pinBadgeView.layer?.borderWidth = 0.75
        pinBadgeView.layer?.borderColor = GlintTheme.pulseAmber.withAlphaComponent(0.70).cgColor
        pinBadgeView.isHidden = true
        pinBadgeView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pinBadgeView)

        if let symbol = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned") {
            let symConfig = NSImage.SymbolConfiguration(pointSize: 6.5, weight: .bold)
            pinSymbolView.image = symbol.withSymbolConfiguration(symConfig)
        }
        pinSymbolView.contentTintColor = GlintTheme.pulseAmber
        pinSymbolView.imageScaling = .scaleProportionallyDown
        pinSymbolView.translatesAutoresizingMaskIntoConstraints = false
        pinBadgeView.addSubview(pinSymbolView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: boxSize),
            heightAnchor.constraint(equalToConstant: boxSize),

            iconContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            iconContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            iconContainer.topAnchor.constraint(equalTo: topAnchor),
            iconContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            imageView.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: iconDimension),
            imageView.heightAnchor.constraint(equalToConstant: iconDimension),

            initialLabel.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
            initialLabel.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),

            pinBadgeView.widthAnchor.constraint(equalToConstant: 11.0),
            pinBadgeView.heightAnchor.constraint(equalToConstant: 11.0),
            pinBadgeView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 2.0),
            pinBadgeView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 2.0),

            pinSymbolView.centerXAnchor.constraint(equalTo: pinBadgeView.centerXAnchor),
            pinSymbolView.centerYAnchor.constraint(equalTo: pinBadgeView.centerYAnchor),
            pinSymbolView.widthAnchor.constraint(equalToConstant: 7.5),
            pinSymbolView.heightAnchor.constraint(equalToConstant: 7.5)
        ])
    }

    private static func monogram(for name: String) -> String {
        for ch in name where !ch.isWhitespace {
            return String(ch).uppercased()
        }
        return "?"
    }

    private static func fallbackTint(for toolID: String) -> NSColor {
        var hash: UInt64 = 14695981039346656037
        for byte in toolID.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return fallbackPalette[Int(hash % UInt64(fallbackPalette.count))]
    }
}

// MARK: - Rail Item Row

@MainActor
private final class ToolRailItemView: NSView {
    let toolID: String
    private let indicatorBar = NSView()
    private let badgeView = ToolIconBadgeView(boxSize: 28.0, iconDimension: 18.0)

    private var currentTool: GlintToolConfig
    private var currentFavicon: NSImage?
    private var currentSelected: Bool = false
    private var currentState: ToolLifecycleState = .unloaded
    private var currentSettings: EffectiveToolSettings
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
        self.currentTool = tool
        self.currentSettings = settings
        self.currentState = state
        self.currentFavicon = favicon
        self.currentSelected = isSelected
        super.init(frame: NSRect(x: 0, y: 0, width: GlintTheme.toolRailWidth, height: 44.0))
        setupViews()
        updateAppearance()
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
        self.currentTool = tool
        self.currentSettings = settings
        self.currentState = state
        self.currentFavicon = favicon
        self.currentSelected = isSelected
        updateAppearance()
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
        alphaValue = 0.78
    }

    override func mouseUp(with event: NSEvent) {
        alphaValue = 1.0
        let localPoint = convert(event.locationInWindow, from: nil)
        if bounds.contains(localPoint) {
            onSelectTool?(toolID)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onBuildContextMenu?(toolID)
    }

    private func setupViews() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        indicatorBar.wantsLayer = true
        indicatorBar.layer?.cornerRadius = 1.5
        indicatorBar.layer?.backgroundColor = GlintTheme.pulseAmber.cgColor
        indicatorBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(indicatorBar)

        addSubview(badgeView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: GlintTheme.toolRailWidth),
            heightAnchor.constraint(equalToConstant: 44.0),

            indicatorBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2.0),
            indicatorBar.centerYAnchor.constraint(equalTo: centerYAnchor),
            indicatorBar.widthAnchor.constraint(equalToConstant: 3.0),
            indicatorBar.heightAnchor.constraint(equalToConstant: 20.0),

            badgeView.centerXAnchor.constraint(equalTo: centerXAnchor),
            badgeView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    private func updateAppearance() {
        indicatorBar.isHidden = !currentSelected
        let lifecycleAlpha: CGFloat = (currentState == .active) ? 1.0 : 0.48
        badgeView.configure(
            tool: currentTool,
            favicon: currentFavicon,
            isSelected: currentSelected,
            isHovered: isHovered,
            lifecycleAlpha: lifecycleAlpha,
            isPinned: currentSettings.pinned
        )

        let statusText: String
        switch currentState {
        case .active:
            statusText = currentSettings.pinned ? "活跃 · 钉住常驻" : "活跃"
        case .hibernated:
            let minutesLabel = currentSettings.hibernateAfterMinutes > 0
                ? " (\(currentSettings.hibernateAfterMinutes)m)"
                : ""
            statusText = "已休眠\(minutesLabel)"
        case .unloaded:
            statusText = "未加载"
        }
        toolTip = "\(currentTool.name) · \(statusText) · \(currentSettings.profileDisplayLabel)"
    }
}

// MARK: - Top Fixed Rail Icon Button

/*
 * [Bug Fix — Make Top Rail Icon Buttons Clickable Across the Top 32pt Titlebar Band]
 * 1. Problem Fixed: `ToolRailView.closeButton` (`28×28` pinned at `topAnchor + 10pt`, spanning
 *    `y = 10..38pt` from top) overlaps the top `32pt` titlebar exclusion zone of `ToolWindowPanel`
 *    by `22pt`. Because `RailIconButton` inherited `mouseDownCanMoveWindow == true`,
 *    `acceptsFirstResponder == false`, `acceptsFirstMouse(for:) == false`, and lacked `hitTest(_:)`,
 *    clicks on its upper `22pt` / center icon landed on `NSImageView` and were dropped/swallowed on
 *    macOS 27.2.1 while `window.isMovable == true`.
 * 2. Resolution Logic: Override `mouseDownCanMoveWindow = false`, `acceptsFirstResponder = true`,
 *    `focusRingType = .none`, `acceptsFirstMouse(for:) = true`, and deterministic `hitTest(_:)`
 *    returning `self` for visible points in `bounds`; gate `mouseUp(with:)` on `isPressed` to prevent
 *    stray mouse-ups from triggering `onClick`. (Also benefits `deckButton` directly below.)
 * 3. Caveats for Subsequent Development: Do not revert `acceptsFirstResponder` to `false` or set
 *    `mouseDownCanMoveWindow = true` on `RailIconButton` while `closeButton` overlaps the top `32pt`
 *    titlebar band.
 */
@MainActor
private final class RailIconButton: NSView {
    private let pillView = NSView()
    private let iconView = NSImageView()
    private var isHovered = false
    private var isPressed = false
    private var isActiveHighlight = false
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

    init(symbolName: String, pointSize: CGFloat, accessibilityLabel: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        setupViews()
        setSymbol(symbolName, pointSize: pointSize, accessibilityLabel: accessibilityLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSymbol(_ symbolName: String, pointSize: CGFloat, accessibilityLabel: String) {
        if let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityLabel) {
            let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
            iconView.image = base.withSymbolConfiguration(cfg)
        }
    }

    func setActiveHighlight(_ active: Bool) {
        isActiveHighlight = active
        updateAppearance()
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

        pillView.wantsLayer = true
        pillView.layer?.cornerRadius = 8.0
        pillView.layer?.cornerCurve = .continuous
        pillView.layer?.borderWidth = 1.0
        pillView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pillView)

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        pillView.addSubview(iconView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 28.0),
            heightAnchor.constraint(equalToConstant: 28.0),

            pillView.leadingAnchor.constraint(equalTo: leadingAnchor),
            pillView.trailingAnchor.constraint(equalTo: trailingAnchor),
            pillView.topAnchor.constraint(equalTo: topAnchor),
            pillView.bottomAnchor.constraint(equalTo: bottomAnchor),

            iconView.centerXAnchor.constraint(equalTo: pillView.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: pillView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 15.0),
            iconView.heightAnchor.constraint(equalToConstant: 15.0)
        ])

        updateAppearance()
    }

    private func updateAppearance() {
        if isActiveHighlight {
            pillView.layer?.backgroundColor = GlintTheme.pulseAmber.withAlphaComponent(0.18).cgColor
            pillView.layer?.borderColor = GlintTheme.pulseAmber.withAlphaComponent(0.55).cgColor
            iconView.contentTintColor = GlintTheme.pulseAmber
        } else if isHovered {
            pillView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.11).cgColor
            pillView.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
            iconView.contentTintColor = NSColor.white.withAlphaComponent(0.92)
        } else {
            pillView.layer?.backgroundColor = NSColor.clear.cgColor
            pillView.layer?.borderColor = NSColor.clear.cgColor
            iconView.contentTintColor = NSColor.white.withAlphaComponent(0.68)
        }
    }
}

// MARK: - Flipped Scroll Document View

@MainActor
private final class FlippedRailDocumentView: NSView {
    override var isFlipped: Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

// MARK: - ToolRailView

/// `44pt` frosted HUD glass sidebar for Mode B holding top close/deck controls and a vertically
/// scrollable list of tool slots.
@MainActor
final class ToolRailView: NSView {
    private let visualEffectView = NSVisualEffectView()
    private let obsidianTintView = NSView()
    private let trailingHairlineView = NSView()

    private let closeButton = RailIconButton(
        symbolName: "xmark",
        pointSize: 11.0,
        accessibilityLabel: "Close Tool Drawer"
    )
    private let deckButton = RailIconButton(
        symbolName: "envelope.fill",
        pointSize: 13.0,
        accessibilityLabel: "Toggle Deck Switcher"
    )
    private let topDividerView = NSView()

    private let scrollView = NSScrollView()
    private let documentView = FlippedRailDocumentView()
    private let toolStackView = NSStackView()

    private var itemViewsByToolID: [String: ToolRailItemView] = [:]

    var onCloseRequested: (@MainActor () -> Void)?
    var onToggleDeckSwitcher: (@MainActor () -> Void)?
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
        obsidianTintView.layer?.backgroundColor = GlintTheme.obsidianSurface.cgColor
    }

    /// Refreshes the rail's top deck icon, active highlight, and scrollable tool items.
    func update(
        deck: GlintDeckConfig,
        isDeckSwitcherVisible: Bool,
        selectedToolID: String?,
        states: [String: ToolLifecycleState],
        settingsProvider: (GlintToolConfig) -> EffectiveToolSettings,
        faviconProvider: (GlintToolConfig) -> NSImage?
    ) {
        deckButton.setSymbol(deck.icon, pointSize: 13.0, accessibilityLabel: deck.name)
        deckButton.toolTip = "切换工具集 · \(deck.name)"
        deckButton.setActiveHighlight(isDeckSwitcherVisible)

        let existingOrder = toolStackView.arrangedSubviews.compactMap { ($0 as? ToolRailItemView)?.toolID }
        let incomingOrder = deck.tools.map(\.id)

        if existingOrder != incomingOrder {
            for view in toolStackView.arrangedSubviews {
                toolStackView.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            itemViewsByToolID.removeAll()

            for tool in deck.tools {
                let itemView = ToolRailItemView(
                    tool: tool,
                    settings: settingsProvider(tool),
                    state: states[tool.id] ?? .unloaded,
                    favicon: faviconProvider(tool),
                    isSelected: tool.id == selectedToolID && !isDeckSwitcherVisible
                )
                itemView.onSelectTool = { [weak self] id in
                    self?.onSelectTool?(id)
                }
                itemView.onBuildContextMenu = { [weak self] id in
                    self?.onBuildContextMenu?(id)
                }
                toolStackView.addArrangedSubview(itemView)
                itemViewsByToolID[tool.id] = itemView
            }
        } else {
            for tool in deck.tools {
                itemViewsByToolID[tool.id]?.update(
                    tool: tool,
                    settings: settingsProvider(tool),
                    state: states[tool.id] ?? .unloaded,
                    favicon: faviconProvider(tool),
                    isSelected: tool.id == selectedToolID && !isDeckSwitcherVisible
                )
            }
        }

        /*
         * [Bug Fix — Enable Indirect Trackpad Touches on Dynamically Created Rail Items]
         * 1. Problem Fixed: `ToolRailItemView` rows created dynamically in `update(...)` did not opt in
         *    to `.indirect` trackpad touches, which could cause 3-finger taps performed while hovering over
         *    the `44pt` rail to be missed.
         * 2. Resolution Logic: Re-apply `TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: self)`
         *    at the end of `update(...)` and `setupViews()`.
         * 3. Caveats for Subsequent Development: Keep this call after any dynamic subview insertion in `ToolRailView`.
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
        obsidianTintView.layer?.backgroundColor = GlintTheme.obsidianSurface.cgColor
        obsidianTintView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(obsidianTintView)

        trailingHairlineView.wantsLayer = true
        trailingHairlineView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        trailingHairlineView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(trailingHairlineView)

        closeButton.toolTip = "关闭 (⌘W)"
        closeButton.onClick = { [weak self] in
            self?.onCloseRequested?()
        }
        addSubview(closeButton)

        deckButton.toolTip = "切换工具集"
        deckButton.onClick = { [weak self] in
            self?.onToggleDeckSwitcher?()
        }
        addSubview(deckButton)

        topDividerView.wantsLayer = true
        topDividerView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        topDividerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(topDividerView)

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

        toolStackView.orientation = .vertical
        toolStackView.alignment = .centerX
        toolStackView.spacing = 2.0
        toolStackView.edgeInsets = NSEdgeInsets(top: 4.0, left: 0.0, bottom: 8.0, right: 0.0)
        toolStackView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(toolStackView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: GlintTheme.toolRailWidth),

            visualEffectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            visualEffectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            visualEffectView.topAnchor.constraint(equalTo: topAnchor),
            visualEffectView.bottomAnchor.constraint(equalTo: bottomAnchor),

            obsidianTintView.leadingAnchor.constraint(equalTo: leadingAnchor),
            obsidianTintView.trailingAnchor.constraint(equalTo: trailingAnchor),
            obsidianTintView.topAnchor.constraint(equalTo: topAnchor),
            obsidianTintView.bottomAnchor.constraint(equalTo: bottomAnchor),

            trailingHairlineView.topAnchor.constraint(equalTo: topAnchor),
            trailingHairlineView.bottomAnchor.constraint(equalTo: bottomAnchor),
            trailingHairlineView.trailingAnchor.constraint(equalTo: trailingAnchor),
            trailingHairlineView.widthAnchor.constraint(equalToConstant: 0.5),

            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 10.0),
            closeButton.centerXAnchor.constraint(equalTo: centerXAnchor),

            deckButton.topAnchor.constraint(equalTo: closeButton.bottomAnchor, constant: 6.0),
            deckButton.centerXAnchor.constraint(equalTo: centerXAnchor),

            topDividerView.topAnchor.constraint(equalTo: deckButton.bottomAnchor, constant: 8.0),
            topDividerView.centerXAnchor.constraint(equalTo: centerXAnchor),
            topDividerView.widthAnchor.constraint(equalToConstant: 24.0),
            topDividerView.heightAnchor.constraint(equalToConstant: 0.5),

            scrollView.topAnchor.constraint(equalTo: topDividerView.bottomAnchor, constant: 4.0),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            toolStackView.topAnchor.constraint(equalTo: documentView.topAnchor),
            toolStackView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            toolStackView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            toolStackView.bottomAnchor.constraint(equalTo: documentView.bottomAnchor)
        ])

        TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: self)
    }
}
