import AppKit
import GlintCore

/// Non-interactive 1pt Pulse Amber border overlay pinned above subviews so opaque `WKWebView`
/// compositing layers never occlude the 14pt continuous glowing border of Mode B.
@MainActor
private final class PulseAmberBorderOverlayView: NSView {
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

/// Root rounded clipping container for `ToolWindowPanel`.
/// Uses the sibling z-order pattern (`contentContainerView` mounted first, `borderOverlayView` second)
/// rather than overriding `NSView.addSubview(_:)` to avoid AppKit mutual-recursion stack overflows.
@MainActor
final class ToolWindowSurfaceView: NSView {
    let contentContainerView = NSView(frame: .zero)
    private let borderOverlayView = PulseAmberBorderOverlayView(frame: .zero)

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

/// Persistent floating drawer `NSPanel` for Mode B (Tool / Mail Deck).
/// Intentionally leaves `Esc` (`cancelOperation(_:)`) unbound so email compose popups & modals handle `Esc`.
@MainActor
final class ToolWindowPanel: NSPanel {
    let surfaceView: ToolWindowSurfaceView
    let pinchMonitor = TrackpadPinchMonitor()
    var onPinchClose: (@MainActor () -> Void)?

    init(contentRect: NSRect) {
        self.surfaceView = ToolWindowSurfaceView(frame: NSRect(origin: .zero, size: contentRect.size))

        /*
         * [Bug Fix — Restore Key Focus & Trackpad Gesture Routing on Click-Back]
         * 1. Problem Fixed: Including `.nonactivatingPanel` on `ToolWindowPanel` caused clicks on custom
         *    `NSView` controls (Deck headers, tool cards, rail icons) to leave Glint inactive and
         *    `isKeyWindow == false` after switching back from another app, causing macOS to drop
         *    indirect trackpad `.gesture` events (breaking 3-finger tap dismissal).
         * 2. Resolution Logic: Remove `.nonactivatingPanel` from `ToolWindowPanel`'s `styleMask` while
         *    keeping `.accessory` app activation policy + `[.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]`
         *    for full-screen Space overlay support, and explicitly activate + `makeKeyAndOrderFront` on
         *    left/right mouse down in `sendEvent(_:)` whenever Glint is inactive or the panel is not key.
         * 3. Caveats for Subsequent Development: Do not re-add `.nonactivatingPanel` to `ToolWindowPanel`,
         *    and keep `becomesKeyOnlyIfNeeded = false` so clicking any pixel of Mode B immediately focuses Glint.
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
        minSize = GlintTheme.minToolWindowSize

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
        TrackpadPinchMonitor.enableIndirectTouchesRecursively(on: surfaceView)
        pinchMonitor.onPinchClose = { [weak self] in
            self?.onPinchClose?()
        }
    }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        true
    }

    /// Intentionally a no-op so pressing `Esc` inside Mode B lets the webpage close compose popups/modals.
    override func cancelOperation(_ sender: Any?) {}

    override func sendEvent(_ event: NSEvent) {
        if (event.type == .leftMouseDown || event.type == .rightMouseDown),
           (!NSApp.isActive || !isKeyWindow) {
            NSApp.activate(ignoringOtherApps: true)
            makeKeyAndOrderFront(nil)
        }
        pinchMonitor.handle(event: event, isPanelKey: isKeyWindow && isVisible, panelLabel: "ModeB")
        super.sendEvent(event)
    }
}
