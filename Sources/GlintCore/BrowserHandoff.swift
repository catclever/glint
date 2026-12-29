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
    /// Lists all application bundle URLs registered to open the given URL.
    func urlsForApplications(toOpen url: URL) -> [URL]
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

    public func urlsForApplications(toOpen url: URL) -> [URL] {
        NSWorkspace.shared.urlsForApplications(toOpen: url)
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
    /// Zen Browser bundle identifier (used directly for Zen pinned/Essential tab handoffs,
    /// independent of the user's configured `mainBrowserBundleId`).
    public static let zenBrowserBundleID = "app.zen-browser.zen"
    /// Default primary browser bundle identifier (Zen Browser).
    public static let defaultMainBrowserBundleID = zenBrowserBundleID
    /// Velja browser-picker bundle identifier.
    public static let veljaBundleID = "com.sindresorhus.Velja"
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

    /// Builds a `velja://open?url=<encoded>&prompt` deep link for triggering Velja's interactive
    /// browser picker (equivalent to `Fn + Click` on a link) for `url`.
    /// Returns `nil` if `url` is not an `http`/`https` URL with a non-empty host.
    public static func veljaPromptURL(for url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty else {
            return nil
        }

        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: ":/?&=?+#")
        guard let encodedURL = url.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }

        var components = URLComponents()
        components.scheme = "velja"
        components.host = "open"
        components.percentEncodedQuery = "url=\(encodedURL)&prompt"
        return components.url
    }

    /// Returns `true` when Velja is installed on disk and does not resolve to Glint itself.
    @MainActor
    public func isVeljaInstalled() -> Bool {
        guard let veljaAppURL = workspace.urlForApplication(withBundleIdentifier: Self.veljaBundleID) else {
            return false
        }
        return !isSelfApplication(at: veljaAppURL)
    }

    /// Opens `url` via Velja's interactive browser-picker prompt (`velja://open?url=...&prompt`),
    /// bringing Velja's picker UI to the foreground. Returns `.unavailable` if Velja is not installed
    /// or `url` is not a valid `http`/`https` URL.
    @MainActor
    @discardableResult
    public func openInVeljaPrompt(_ url: URL) -> BrowserHandoffOutcome {
        guard let promptURL = Self.veljaPromptURL(for: url),
              let veljaAppURL = workspace.urlForApplication(withBundleIdentifier: Self.veljaBundleID),
              !isSelfApplication(at: veljaAppURL) else {
            return .unavailable
        }

        workspace.open([promptURL], withApplicationAt: veljaAppURL, activates: true)
        return .opened(
            applicationURL: veljaAppURL,
            bundleIdentifier: Self.veljaBundleID,
            activated: true,
            usedFallback: false
        )
    }

    /// Opens `url` directly in the specified browser bundle URL, guarding against self-recursion into Glint.
    @MainActor
    @discardableResult
    public func openInBrowser(
        _ url: URL,
        applicationURL: URL,
        activate: Bool = true
    ) -> BrowserHandoffOutcome {
        guard !isSelfApplication(at: applicationURL) else {
            return .unavailable
        }

        let bundleID = workspace.bundleIdentifier(forApplicationAt: applicationURL)
        workspace.open([url], withApplicationAt: applicationURL, activates: activate)
        return .opened(
            applicationURL: applicationURL,
            bundleIdentifier: bundleID,
            activated: activate,
            usedFallback: false
        )
    }

    /// Lists installed external browser application URLs capable of opening `url`,
    /// excluding Glint and Velja and deduplicating by bundle identifier.
    @MainActor
    public func availableExternalBrowsers(for url: URL) -> [URL] {
        let candidates = workspace.urlsForApplications(toOpen: url)
        var seenKeys = Set<String>()
        var result: [URL] = []

        for appURL in candidates {
            if isSelfApplication(at: appURL) {
                continue
            }
            let bundleID = workspace.bundleIdentifier(forApplicationAt: appURL)
            if let bundleID,
               bundleID.caseInsensitiveCompare(Self.veljaBundleID) == .orderedSame {
                continue
            }
            if appURL.lastPathComponent.caseInsensitiveCompare("Velja.app") == .orderedSame {
                continue
            }

            let dedupKey = bundleID?.lowercased() ?? appURL.standardizedFileURL.path.lowercased()
            if seenKeys.insert(dedupKey).inserted {
                result.append(appURL)
            }
        }

        return result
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
