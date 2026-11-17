import AppKit
import Foundation

/// Outcome of handing off a URL to an external browser.
public enum BrowserHandoffOutcome: Equatable, Sendable {
    /// Opened the URL with the resolved browser application.
    case opened(applicationURL: URL, bundleIdentifier: String?, activated: Bool, usedFallback: Bool)
    /// Could not locate any safe external browser on disk.
    case unavailable
}

/// Abstraction over `NSWorkspace` browser lookup and launch operations so unit tests
/// can verify target resolution, activation flags, and anti-self-recursion without spawning GUI apps.
@MainActor
public protocol WorkspaceBrowserOpening: Sendable {
    /// Resolves the on-disk bundle URL for an application with the given bundle identifier.
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL?
    /// Resolves the system's default application URL registered to open the given URL.
    func urlForApplication(toOpen url: URL) -> URL?
    /// Reads the bundle identifier of an application bundle at the given file URL.
    func bundleIdentifier(forApplicationAt applicationURL: URL) -> String?
    /// Opens the given URLs with the specified application bundle URL and activation policy.
    func open(_ urls: [URL], withApplicationAt applicationURL: URL, activates: Bool)
}

/// Production `WorkspaceBrowserOpening` backed by `NSWorkspace.shared`.
public struct SystemWorkspaceBrowserOpener: WorkspaceBrowserOpening, Sendable {
    public nonisolated init() {}

    public func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    public func urlForApplication(toOpen url: URL) -> URL? {
        NSWorkspace.shared.urlForApplication(toOpen: url)
    }

    public func bundleIdentifier(forApplicationAt applicationURL: URL) -> String? {
        Bundle(url: applicationURL)?.bundleIdentifier
    }

    public func open(_ urls: [URL], withApplicationAt applicationURL: URL, activates: Bool) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = activates
        NSWorkspace.shared.open(
            urls,
            withApplicationAt: applicationURL,
            configuration: config,
            completionHandler: nil
        )
    }
}

/// Service that promotes or dispatches URLs from Glint to the user's main workspace browser (Zen Browser by default),
/// with anti-self-recursion fallback protection.
public struct BrowserHandoff: Sendable {
    /// Default primary browser bundle identifier (Zen Browser).
    public static let defaultMainBrowserBundleID = "app.zen-browser.zen"
    /// Glint's own bundle identifier, excluded from handoff targets to prevent infinite self-recursion.
    public static let glintBundleID = "dev.local.glint"
    /// Last-resort macOS system browser bundle identifier.
    public static let safariBundleID = "com.apple.Safari"

    /// Shared default handoff service backed by `NSWorkspace.shared`.
    public static let shared = BrowserHandoff()

    private let workspace: any WorkspaceBrowserOpening
    private let selfBundleIdentifier: String

    public init(
        workspace: any WorkspaceBrowserOpening = SystemWorkspaceBrowserOpener(),
        selfBundleIdentifier: String = BrowserHandoff.glintBundleID
    ) {
        self.workspace = workspace
        self.selfBundleIdentifier = selfBundleIdentifier
    }

    /// Opens `url` in the specified main browser (defaulting to Zen Browser), falling back safely
    /// to the system default browser (if not Glint itself) or Safari when Zen Browser is not installed.
    ///
    /// - Parameters:
    ///   - url: The URL to hand off.
    ///   - bundleIdentifier: Target browser bundle ID (defaults to `"app.zen-browser.zen"`).
    ///   - activate: `true` to bring the target browser to the foreground (`⌘O` promote),
    ///               `false` to open in the background without stealing focus (`⌘+Click`).
    /// - Returns: A `BrowserHandoffOutcome` describing which application handled the request.
    @MainActor
    @discardableResult
    public func openInMainBrowser(
        _ url: URL,
        bundleIdentifier: String = BrowserHandoff.defaultMainBrowserBundleID,
        activate: Bool = true
    ) -> BrowserHandoffOutcome {
        // 1. Try the configured primary browser (unless misconfigured to Glint itself).
        if !isSelfBundleIdentifier(bundleIdentifier),
           let targetAppURL = workspace.urlForApplication(withBundleIdentifier: bundleIdentifier),
           !isSelfApplication(at: targetAppURL) {
            workspace.open([url], withApplicationAt: targetAppURL, activates: activate)
            return .opened(
                applicationURL: targetAppURL,
                bundleIdentifier: bundleIdentifier,
                activated: activate,
                usedFallback: false
            )
        }

        // 2. Fallback to the system default handler for the URL, guarding against self-recursion into Glint.
        if let defaultAppURL = workspace.urlForApplication(toOpen: url),
           !isSelfApplication(at: defaultAppURL) {
            let resolvedBundleID = workspace.bundleIdentifier(forApplicationAt: defaultAppURL)
            workspace.open([url], withApplicationAt: defaultAppURL, activates: activate)
            return .opened(
                applicationURL: defaultAppURL,
                bundleIdentifier: resolvedBundleID,
                activated: activate,
                usedFallback: true
            )
        }

        // 3. Final fallback to macOS Safari if default browser was nil or pointed back to Glint.
        if !isSelfBundleIdentifier(Self.safariBundleID),
           let safariURL = workspace.urlForApplication(withBundleIdentifier: Self.safariBundleID),
           !isSelfApplication(at: safariURL) {
            workspace.open([url], withApplicationAt: safariURL, activates: activate)
            return .opened(
                applicationURL: safariURL,
                bundleIdentifier: Self.safariBundleID,
                activated: activate,
                usedFallback: true
            )
        }

        return .unavailable
    }

    // MARK: - Private Guards

    @MainActor
    private func isSelfApplication(at appURL: URL) -> Bool {
        if let bundleID = workspace.bundleIdentifier(forApplicationAt: appURL) {
            return isSelfBundleIdentifier(bundleID)
        }
        return appURL.lastPathComponent.caseInsensitiveCompare("Glint.app") == .orderedSame
    }

    private func isSelfBundleIdentifier(_ candidate: String) -> Bool {
        candidate.caseInsensitiveCompare(selfBundleIdentifier) == .orderedSame
    }
}
