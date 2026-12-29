import AppKit
import GlintCore

/// Non-interactive 1pt Ion Cyan border overlay pinned above subviews so opaque `WKWebView`
/// compositing layers never occlude the 14pt continuous glowing border.
@MainActor
private final class PeekBorderOverlayView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = GlintTheme.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1.0
        layer?.borderColor = GlintTheme.ionCyanBorder.cgColor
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
        layer?.borderColor = GlintTheme.ionCyanBorder.cgColor
    }
}

/*
 * [Bug Fix — Eliminate `NSView.addSubview(_:)` Mutual Recursion Stack Overflow]
 * 1. Problem Fixed: Overriding `PeekSurfaceView.addSubview(_:)` to call
 *    `super.addSubview(view, positioned: .below, relativeTo: borderOverlayView)` caused an immediate
 *    54,000-frame `SIGSEGV` stack overflow on startup because AppKit's
 *    `-[NSView addSubview:positioned:relativeTo:]` internally calls `[self addSubview:view]`,
 *    re-entering the overridden `@objc` `addSubview(_:)` infinitely.
 * 2. Resolution Logic: Remove `override func addSubview(_:)` completely. Expose a dedicated
 *    `contentContainerView` mounted first in `PeekSurfaceView.init`, followed by `borderOverlayView`
 *    mounted second (permanently above `contentContainerView` in sibling z-order, with `hitTest` -> `nil`).
 * 3. Caveats for Subsequent Development: NEVER override `NSView.addSubview(_:)` to delegate to
 *    `addSubview(_:positioned:relativeTo:)`. Mount all Mode A content subviews inside `contentContainerView`.
 */
/// Root rounded clipping container for `PeekPanel`.
@MainActor
final class PeekSurfaceView: NSView {
    let contentContainerView = NSView(frame: .zero)
    private let borderOverlayView = PeekBorderOverlayView(frame: .zero)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = GlintTheme.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1.0
        layer?.borderColor = GlintTheme.ionCyanBorder.cgColor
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
        layer?.borderColor = GlintTheme.ionCyanBorder.cgColor
        layer?.backgroundColor = GlintTheme.obsidianSurface.cgColor
    }
}

/// Borderless, full-screen-penetrating floating `NSPanel` for Mode A (Little Arc transient preview).
@MainActor
final class PeekPanel: NSPanel {
    let surfaceView: PeekSurfaceView
    let pinchMonitor = TrackpadPinchMonitor()
    var onCancelOperation: (@MainActor () -> Void)?
    var onPinchClose: (@MainActor () -> Void)?

    init(contentRect: NSRect) {
        self.surfaceView = PeekSurfaceView(frame: NSRect(origin: .zero, size: contentRect.size))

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

        // Chrome & titlebar hiding while retaining macOS window shadow & resize handles
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovable = true
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        minSize = GlintTheme.minPeekSize

        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        // Transparent window shell with 14pt continuous clipping container
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true

        /*
         * [Bug Fix — Eager Key Status on Non-Activating Floating Panel]
         * 1. Problem Fixed: Ensure `.nonactivatingPanel` never defers becoming the key window until a
         *    text input subview explicitly requests focus.
         * 2. Resolution Logic: Explicitly set `becomesKeyOnlyIfNeeded = false` alongside elevated
         *    `.floating + 1` level (above Mode B drawer) and `[.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]`.
         * 3. Caveats for Subsequent Development: Do not set `becomesKeyOnlyIfNeeded = true` on Mode A
         *    or Mode B panels, otherwise `Esc` and `⌘O` shortcuts will not fire until a text field is clicked.
         */
        isFloatingPanel = false
        becomesKeyOnlyIfNeeded = false
        level = .normal
        hidesOnDeactivate = false
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .transient,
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

    override func cancelOperation(_ sender: Any?) {
        onCancelOperation?()
    }

    /*
     * [Bug Fix — Restore Key Focus on Mode A Click-Back for 3-Finger Tap & Shortcuts]
     * 1. Problem Fixed: Because `PeekPanel` keeps `.nonactivatingPanel` for non-disruptive initial
     *    presentation over full-screen apps, clicking back onto Mode A after switching to another app
     *    left Glint inactive and `isKeyWindow == false`, dropping indirect trackpad `.gesture` events
     *    and local shortcuts.
     * 2. Resolution Logic: Intercept `.leftMouseDown` and `.rightMouseDown` in `sendEvent(_:)` and
     *    explicitly activate Glint and call `makeKeyAndOrderFront(nil)` whenever `!NSApp.isActive || !isKeyWindow`.
     * 3. Caveats for Subsequent Development: Perform this focus restoration before `super.sendEvent(event)`
     *    so the click and subsequent 3-finger taps / `Esc` / `⌘O` shortcuts immediately see key status.
     */
    override func sendEvent(_ event: NSEvent) {
        if (event.type == .leftMouseDown || event.type == .rightMouseDown),
           (!NSApp.isActive || !isKeyWindow) {
            NSApp.activate(ignoringOtherApps: true)
            makeKeyAndOrderFront(nil)
        }
        pinchMonitor.handle(event: event, isPanelKey: isKeyWindow && isVisible, panelLabel: "ModeA")
        super.sendEvent(event)
    }
}
