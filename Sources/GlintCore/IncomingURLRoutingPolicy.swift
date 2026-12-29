import Foundation

/// Resolved routing destination for an incoming external URL delivered to Glint.
public enum IncomingURLDestination: Equatable, Sendable {
    /// Open directly inside the matching Mode B keep-alive tool (`toolID`).
    case openInModeB(toolID: String, url: URL)
    /// Hand off directly to Zen Browser (`app.zen-browser.zen`) for Zen pinned/Essential tab matches,
    /// independent of the user's configured `mainBrowserBundleId`.
    case openInZenBrowser(URL)
    /// Hand off directly to the configured primary browser (e.g. Chrome or Zen Browser) without opening Mode A/B.
    case openInMainBrowser(URL)
    /// Open in Glint's Mode A floating Peek window (optionally using the shared persistent login store).
    case openInPeek(URL, authenticated: Bool)
}

/// Pure routing policy reconciling Mode B registered services, Zen Browser pinned/Essential tabs,
/// `directToMainBrowserDomains`, `authenticatedDomains`, and Mode A fallback.
public enum IncomingURLRoutingPolicy {
    /// Generic URL shortener / share-link hosts where root-level matching is unsafe; matching requires
    /// a specific path prefix when the candidate URL carries a non-root path.
    public static let pathStrictHosts: Set<String> = [
        "share.google",
        "goo.gl",
        "t.co",
        "bit.ly",
        "tinyurl.com",
        "dwz.cn",
        "url.cn",
        "is.gd",
        "ow.ly"
    ]

    /// Returns a canonical `"host"` or `"host:port"` key for `http`/`https` URLs, lowercasing,
    /// stripping trailing dots, stripping a single leading `"www."` when a registrable domain remains,
    /// and omitting default ports (`80` for `http`, `443` for `https`).
    public static func normalizedOriginKey(for url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let rawHost = components.host else {
            return nil
        }

        let host = normalizeHost(rawHost)
        guard !host.isEmpty else {
            return nil
        }

        if let port = components.port {
            let isDefaultPort = (scheme == "http" && port == 80) || (scheme == "https" && port == 443)
            if !isDefaultPort {
                return "\(host):\(port)"
            }
        }
        return host
    }

    /// Returns the trimmed path with trailing slashes removed (`"/"` and `""` normalize to `""`).
    public static func normalizedPath(for url: URL) -> String {
        var path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.path ?? url.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    /// Computes a specificity score matching `incoming` against `candidate`, or `nil` if their
    /// normalized host+port origins differ (or if a `pathStrictHosts` entry fails path-prefix matching).
    ///
    /// - Path-prefix match on non-root `candidate` path returns `1000 + candidatePath.count`.
    /// - Host+port match (with non-strict host or root `candidate` path) returns `1`.
    public static func matchScore(incoming: URL, against candidate: URL) -> Int? {
        guard let incomingOrigin = normalizedOriginKey(for: incoming),
              let candidateOrigin = normalizedOriginKey(for: candidate),
              incomingOrigin == candidateOrigin else {
            return nil
        }

        let candidatePath = normalizedPath(for: candidate).lowercased()
        let incomingPath = normalizedPath(for: incoming).lowercased()

        let isPathPrefix = !candidatePath.isEmpty
            && (incomingPath == candidatePath || incomingPath.hasPrefix(candidatePath + "/"))

        let bareHost = hostWithoutPort(incomingOrigin)
        if pathStrictHosts.contains(bareHost) && !candidatePath.isEmpty {
            return isPathPrefix ? (1000 + candidatePath.count) : nil
        }

        return isPathPrefix ? (1000 + candidatePath.count) : 1
    }

    /// Returns the best-matching Mode B tool for `url`, skipping `excludingToolID` and non-HTTP(S) tools
    /// (such as `data:` local HTML tools). Ties break by first-seen config order.
    public static func bestMatchingModeBTool(
        for url: URL,
        tools: [GlintToolConfig],
        excludingToolID: String? = nil
    ) -> (tool: GlintToolConfig, score: Int)? {
        var seenToolIDs = Set<String>()
        var bestMatch: (tool: GlintToolConfig, score: Int)?

        for tool in tools {
            guard seenToolIDs.insert(tool.id).inserted else {
                continue
            }
            if let excludingToolID, tool.id == excludingToolID {
                continue
            }
            guard let candidateURL = tool.resolvedURL,
                  let scheme = candidateURL.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let score = matchScore(incoming: url, against: candidateURL) else {
                continue
            }

            if let currentBest = bestMatch {
                if score > currentBest.score {
                    bestMatch = (tool, score)
                }
            } else {
                bestMatch = (tool, score)
            }
        }

        return bestMatch
    }

    /// Returns the highest specificity score matching `url` against `entries`, or `nil` if none match.
    public static func bestMatchingZenPinnedScore(
        for url: URL,
        entries: [ZenPinnedEntry]
    ) -> Int? {
        var bestScore: Int?
        for entry in entries {
            guard let score = matchScore(incoming: url, against: entry.url) else {
                continue
            }
            if let current = bestScore {
                if score > current {
                    bestScore = score
                }
            } else {
                bestScore = score
            }
        }
        return bestScore
    }

    /// Decides the destination for an incoming URL delivered to Glint (`GlintAppDelegate`).
    public static func decide(
        targetURL: URL,
        config: GlintConfig,
        zenPinnedEntries: [ZenPinnedEntry],
        forcePeek: Bool = false
    ) -> IncomingURLDestination {
        let isAuthenticated = targetURL.host.map {
            DrawerLinkPolicy.host($0, matchesDomainList: config.authenticatedDomains)
        } ?? false

        if forcePeek {
            return .openInPeek(targetURL, authenticated: isAuthenticated)
        }

        let allTools = config.decks.flatMap(\.tools)
        let modeBMatch = config.routeRegisteredToolsToModeB
            ? bestMatchingModeBTool(for: targetURL, tools: allTools)
            : nil
        let zenScore = config.routeZenPinnedToMainBrowser
            ? bestMatchingZenPinnedScore(for: targetURL, entries: zenPinnedEntries)
            : nil
        let isDirectDomain = targetURL.host.map {
            DrawerLinkPolicy.host($0, matchesDomainList: config.directToMainBrowserDomains)
        } ?? false

        if let modeBMatch, let zenScore {
            if zenScore > modeBMatch.score {
                return .openInZenBrowser(targetURL)
            }
            return .openInModeB(toolID: modeBMatch.tool.id, url: targetURL)
        }

        if let modeBMatch {
            return .openInModeB(toolID: modeBMatch.tool.id, url: targetURL)
        }

        if zenScore != nil {
            return .openInZenBrowser(targetURL)
        }

        if isDirectDomain {
            return .openInMainBrowser(targetURL)
        }

        return .openInPeek(targetURL, authenticated: isAuthenticated)
    }

    /// Returns `true` when two URLs refer to the same destination (ignoring `www.`, default ports, and trailing slashes).
    public static func areURLsEquivalent(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let leftOrigin = normalizedOriginKey(for: lhs),
              let rightOrigin = normalizedOriginKey(for: rhs),
              leftOrigin == rightOrigin else {
            return false
        }

        let leftPath = normalizedPath(for: lhs)
        let rightPath = normalizedPath(for: rhs)
        guard leftPath == rightPath else {
            return false
        }

        let leftComps = URLComponents(url: lhs, resolvingAgainstBaseURL: false)
        let rightComps = URLComponents(url: rhs, resolvingAgainstBaseURL: false)
        return (leftComps?.percentEncodedQuery ?? "") == (rightComps?.percentEncodedQuery ?? "")
            && (leftComps?.fragment ?? "") == (rightComps?.fragment ?? "")
    }

    /// Returns `true` when an incoming URL targeting an already-active Mode B tool should open in a new
    /// secondary sub-tab rather than switching to the tool's main tab as-is.
    public static func shouldOpenDeepLinkInSubTab(
        incoming: URL,
        toolHome: URL?,
        currentMainTabURL: URL?
    ) -> Bool {
        if let toolHome, areURLsEquivalent(incoming, toolHome) {
            return false
        }
        if let currentMainTabURL, areURLsEquivalent(incoming, currentMainTabURL) {
            return false
        }
        let comps = URLComponents(url: incoming, resolvingAgainstBaseURL: false)
        let isRootPath = normalizedPath(for: incoming).isEmpty
        let hasNoQuery = (comps?.percentEncodedQuery?.isEmpty ?? true)
        let hasNoFragment = (comps?.fragment?.isEmpty ?? true)
        if isRootPath && hasNoQuery && hasNoFragment {
            return false
        }
        return true
    }

    // MARK: - Private Normalization Helpers

    private static func normalizeHost(_ rawHost: String) -> String {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while host.hasSuffix(".") {
            host.removeLast()
        }
        if host.hasPrefix("www.") {
            let remainder = String(host.dropFirst(4))
            if remainder.contains(".") {
                host = remainder
            }
        }
        return host
    }

    private static func hostWithoutPort(_ originKey: String) -> String {
        if originKey.hasPrefix("["), let closeIdx = originKey.firstIndex(of: "]") {
            return String(originKey[originKey.index(after: originKey.startIndex) ..< closeIdx])
        }
        if let firstColon = originKey.firstIndex(of: ":"),
           firstColon == originKey.lastIndex(of: ":") {
            return String(originKey[..<firstColon])
        }
        return originKey
    }
}
