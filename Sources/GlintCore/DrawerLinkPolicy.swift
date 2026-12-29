import Foundation

/// Navigation routing decision for links, popups, and redirects inside a Mode B tool `WKWebView`.
public enum DrawerNavigationDisposition: Equatable, Sendable {
    /// Load inside the current tool drawer `WKWebView` (keeping OAuth/SSO, same-service flows, and iframes intact).
    case allowInPlace
    /// Open inside a secondary sub-tab sharing the current tool's sandbox/session (preserving full query params).
    case openInSubTab(URL)
    /// Open inside a real popup window preserving `window.opener` so OAuth/SSO callbacks complete cleanly.
    case openInOAuthPopup(URL)
    /// Switch to and open inside another registered Mode B tool.
    case openInTool(toolID: String, URL)
    /// Hand off the sanitized URL to Glint's Mode A floating Peek window, optionally using an authenticated session.
    case openInPeek(URL, authenticated: Bool)
    /// Hand off the sanitized URL directly to Zen Browser (`app.zen-browser.zen`) for Zen pinned/Essential tab matches,
    /// independent of the user's configured `mainBrowserBundleId`.
    case openInZenBrowser(URL, activate: Bool)
    /// Hand off the sanitized URL directly to the user's configured primary workspace browser (e.g. Chrome or Zen Browser).
    case openInMainBrowser(URL, activate: Bool)
}

/// Pure navigation policy deciding whether a Mode B drawer navigation stays in-place, opens in a tool sub-tab,
/// opens in an OAuth popup, pops into Peek, or routes directly to the user's main workspace browser.
public enum DrawerLinkPolicy {
    /// First-party companion registrable domain families whose attachment CDNs and sister hosts share
    /// authenticated sessions with the parent webmail/cloud tool and must stay inside Mode B's sandbox.
    public static let companionDomainGroups: [Set<String>] = [
        ["google.com", "googleusercontent.com"],
        ["163.com", "127.net", "126.net", "netease.com"],
        ["qq.com", "qpic.cn", "gtimg.cn"],
        ["aliyun.com", "aliyuncs.com", "alibabacloud.com"],
        ["volcengine.com", "volces.com"],
        ["feishu.cn", "larkoffice.com", "feishucdn.com", "bytecdn.cn"]
    ]

    /// Recognized first-party / federated SSO endpoints kept inside the drawer or OAuth popup so login flows complete cleanly.
    public static let knownSSOHosts: Set<String> = [
        "accounts.google.com",
        "myaccount.google.com",
        "open.weixin.qq.com",
        "ssl.ptlogin2.qq.com",
        "xui.ptlogin2.qq.com",
        "graph.qq.com",
        "passport.163.com",
        "passport.vip.163.com",
        "reg.163.com",
        "login.aliyun.com",
        "account.aliyun.com",
        "passport.aliyun.com",
        "signin.aliyun.com",
        "iaaa.pku.edu.cn",
        "accounts.feishu.cn",
        "passport.feishu.cn",
        "id.volcengine.com",
        "passport.volcengine.com",
        "sso.volcengine.com",
        "oauth.github.com"
    ]

    /// Leading subdomain labels that identify authentication, account, SSO, or marketing/landing portals.
    private static let authOrLandingFirstLabels: Set<String> = [
        "accounts",
        "account",
        "myaccount",
        "login",
        "signin",
        "sso",
        "auth",
        "passport",
        "id",
        "oauth",
        "workspace"
    ]

    /// Common two-label public suffixes requiring 3 labels to form an eTLD+1 registrable domain.
    public static let multiPartPublicSuffixes: Set<String> = [
        "com.cn",
        "net.cn",
        "org.cn",
        "gov.cn",
        "edu.cn",
        "ac.cn",
        "com.hk",
        "co.uk",
        "org.uk",
        "co.jp",
        "ne.jp",
        "com.sg",
        "com.tw",
        "com.au"
    ]

    /// Computes a lightweight eTLD+1 registrable domain for `host`, normalizing case, trailing dots, and ports.
    /// IPv4 addresses, IPv6 addresses, and `localhost` are returned as normalized literals.
    public static func registrableDomain(forHost host: String) -> String {
        let normalized = normalizeHost(host)
        guard !normalized.isEmpty else { return "" }

        if normalized == "localhost" || normalized.contains(":") || isIPv4Address(normalized) {
            return normalized
        }

        let labels = normalized.split(separator: ".", omittingEmptySubsequences: true).map(String.init)
        guard labels.count > 2 else {
            return labels.joined(separator: ".")
        }

        let lastTwo = "\(labels[labels.count - 2]).\(labels[labels.count - 1])"
        if multiPartPublicSuffixes.contains(lastTwo), labels.count >= 3 {
            return "\(labels[labels.count - 3]).\(lastTwo)"
        }
        return lastTwo
    }

    /// Returns `true` when `lhs` and `rhs` normalize to the same non-empty registrable domain
    /// OR belong to the same first-party companion domain family in `companionDomainGroups`.
    public static func areCompanionDomains(_ lhs: String, _ rhs: String) -> Bool {
        let left = registrableDomain(forHost: lhs)
        let right = registrableDomain(forHost: rhs)
        guard !left.isEmpty, !right.isEmpty else {
            return false
        }
        if left == right {
            return true
        }
        return companionDomainGroups.contains { group in
            group.contains(left) && group.contains(right)
        }
    }

    /// Returns `true` when `host` equals any entry in `domains` or is a subdomain (`*.domain`) thereof.
    public static func host(_ host: String, matchesDomainList domains: [String]) -> Bool {
        let normalizedHost = normalizeHost(host)
        guard !normalizedHost.isEmpty else { return false }

        for rawDomain in domains {
            var candidate = normalizeHost(rawDomain)
            if candidate.hasPrefix("*.") {
                candidate.removeFirst(2)
            }
            while candidate.hasPrefix(".") {
                candidate.removeFirst()
            }
            guard !candidate.isEmpty else { continue }

            if normalizedHost == candidate || normalizedHost.hasSuffix(".\(candidate)") {
                return true
            }
        }
        return false
    }

    /// Returns `true` when `host` is a recognized SSO/account/login/landing portal host
    /// (either listed in `knownSSOHosts` or having a leading subdomain label such as `accounts`,
    /// `login`, `signin`, `sso`, `auth`, `passport`, `id`, `oauth`, `workspace`, etc.).
    public static func isAuthOrLandingHost(_ host: String) -> Bool {
        let normalized = normalizeHost(host)
        guard !normalized.isEmpty else { return false }

        if knownSSOHosts.contains(normalized) {
            return true
        }

        if let dotIndex = normalized.firstIndex(of: ".") {
            let firstLabel = String(normalized[..<dotIndex])
            return authOrLandingFirstLabels.contains(firstLabel)
        }

        return false
    }

    /// Returns `true` when `url` targets a recognized SSO host or a standard OAuth/OIDC authorization endpoint.
    public static func isOAuthAuthorizationURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return false
        }

        if let rawHost = url.host {
            let normalizedHost = normalizeHost(rawHost)
            if knownSSOHosts.contains(normalizedHost) {
                return true
            }
        }

        let lowerPath = url.path.lowercased()
        if lowerPath.contains("/login/oauth")
            || lowerPath.contains("/oauth/authorize")
            || lowerPath.contains("/oauth2/auth")
            || lowerPath.contains("/oauth2/authorize") {
            return true
        }

        if lowerPath.contains("/authorize"),
           let lowerQuery = url.query?.lowercased(),
           lowerQuery.contains("client_id=") {
            return true
        }

        return false
    }

    /// Evaluates how a Mode B drawer `WKNavigationAction` / `createWebViewWith` request should be dispatched.
    public static func decide(
        targetURL: URL,
        toolHomeURL: URL?,
        currentWebViewURL: URL?,
        isMainFrame: Bool,
        isUserLinkActivation: Bool,
        isPopupWindow: Bool,
        isCommandClick: Bool,
        directToMainBrowserDomains: [String],
        authenticatedDomains: [String] = [],
        currentToolID: String? = nil,
        registeredTools: [GlintToolConfig] = [],
        zenPinnedEntries: [ZenPinnedEntry] = [],
        routeRegisteredToolsToModeB: Bool = true,
        routeZenPinnedToMainBrowser: Bool = true
    ) -> DrawerNavigationDisposition {
        // 1. Non-HTTP(S) schemes (data:, about:, javascript:, mailto:, blob:) stay in place.
        guard let scheme = targetURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let rawHost = targetURL.host else {
            return .allowInPlace
        }

        let targetHost = normalizeHost(rawHost)
        guard !targetHost.isEmpty else {
            return .allowInPlace
        }

        // 2. Command+Click opens in the main browser in the background.
        if isCommandClick {
            return .openInMainBrowser(URLRouter.sanitize(targetURL), activate: false)
        }

        // 3. Embedded subframes (e.g. QR login iframes) stay in place.
        if !isMainFrame && !isPopupWindow {
            return .allowInPlace
        }

        // 4. Automatic server/JS redirects stay in place.
        if !isUserLinkActivation && !isPopupWindow {
            return .allowInPlace
        }

        /*
         * [Bug Fix — Keep First-Party SSO/Landing Popups & Normal Same-Tab Clicks Inside Mode B]
         * 1. Problem Fixed:
         *    (a) Previously, all `isOAuthAuthorizationURL` popups were routed to `OAuthPopupController`
         *        unconditionally, causing first-party logins like Gmail (`workspace.google.com` ->
         *        `accounts.google.com` via `target="_blank"`) to spawn a redundant OAuth popup window.
         *    (b) Returning from a first-party auth/landing page (`workspace.google.com`, `accounts.google.com`,
         *        `myaccount.google.com`) back to the tool's home domain (`mail.google.com`) via `target="_blank"`
         *        spawned an extra sub-tab instead of landing directly in the tool's main tab.
         *    (c) Same-tab cross-brand navigations (`isPopupWindow == false`, e.g., `bigmodel.cn` ->
         *        `zhipuai.cn/console`) were hijacked out into Mode A Peek, breaking multi-domain consoles.
         * 2. Resolution Logic:
         *    - Split Step 5 (`!isPopupWindow`) and Step 6 (`isPopupWindow == true`):
         *      * Same-tab navigations keep OAuth precedence over `directToMainBrowserDomains`, route matching
         *        `directToMainBrowserDomains` to the main browser, and allow all other same-tab links in-place.
         *      * Popup/new-window navigations check same-registrable-domain first (Step 6a): first-party
         *        OAuth/SSO targets and post-login jumps from `isAuthOrLandingHost` back to `toolHomeURL`'s
         *        domain stay `.allowInPlace`; other same-domain popups open in Mode B's sub-tab strip.
         *      * Cross-domain OAuth popups (Step 6b) still open in `OAuthPopupController` (preserving
         *        `window.opener` and taking precedence over `directToMainBrowserDomains`), while external
         *        non-OAuth popups route to main browser (Step 6c) or Mode A Peek (Steps 6d–6e).
         * 3. Caveats for Subsequent Development:
         *    - `ToolWindowController.webView(_:createWebViewWith:for:windowFeatures:)` MUST handle
         *      `.allowInPlace` by loading `navigationAction.request` into the existing `webView` and
         *      returning `nil`, so first-party `target="_blank"` login/landing flows stay in the main window.
         *    - Keep `isOAuthAuthorizationURL` tightly scoped and keep Step 6a strictly ahead of Step 6b
         *      so third-party federated OAuth popups (e.g., Railway -> Google/GitHub) still preserve `window.opener`.
         */

        // 5. Same-tab navigation (`!isPopupWindow`): never hijack normal same-tab clicks into Mode A Peek.
        if !isPopupWindow {
            // Attachment download links and OAuth/SSO flows stay in-place inside the authenticated WebView.
            if DownloadPolicy.isAttachmentDownloadURL(targetURL) || isOAuthAuthorizationURL(targetURL) {
                return .allowInPlace
            }
            // Explicitly configured direct-to-main-browser domains still hand off to the workspace browser.
            if host(targetHost, matchesDomainList: directToMainBrowserDomains) {
                return .openInMainBrowser(URLRouter.sanitize(targetURL), activate: true)
            }
            return .allowInPlace
        }

        /*
         * [Bug Fix — Keep Companion Attachment CDN Domains & Attachment Download Popups Inside Authenticated Mode B]
         * 1. Problem Fixed:
         *    Email and cloud tools serve attachments and viewers from sister CDN domains (e.g., Gmail
         *    `mail.google.com` -> `mail-attachment.googleusercontent.com` / `lh3.googleusercontent.com`,
         *    163 Mail -> `127.net`, QQ Mail -> `qpic.cn`, Aliyun Mail -> `aliyuncs.com`, Feishu ->
         *    `larkoffice.com` / `feishucdn.com`) or signed cloud-storage URLs (`response-content-disposition=attachment`).
         *    Previously, Step 6 compared only exact eTLD+1 domains, so `target="_blank"` attachment clicks
         *    were bounced out into incognito Mode A Peek, dropping session cookies and breaking downloads.
         * 2. Resolution Logic:
         *    - Evaluate `areCompanionDomains` against `companionDomainGroups` to form `matchesHomeFamily`
         *      and `matchesCurrentFamily`.
         *    - Route explicit attachment download URLs (`DownloadPolicy.isAttachmentDownloadURL(targetURL)`)
         *      directly to `.allowInPlace` so WebKit keeps the request inside the active authenticated
         *      `WKWebView` without opening a Mode A Peek window or blank sub-tab, then converts the
         *      response into a `WKDownload` in `decidePolicyFor navigationResponse`.
         *    - Keep non-download companion-domain popups (e.g., `lh3.googleusercontent.com/viewer/...`)
         *      inside Mode B's authenticated sub-tab strip via Step 6a.
         * 3. Caveats for Subsequent Development:
         *    - Keep `companionDomainGroups` strictly scoped to trusted first-party sister/CDN domains so
         *      external links inside emails still route to unauthenticated Mode A Peek.
         *    - `ToolWindowController` must check `navigationAction.shouldPerformDownload` BEFORE calling
         *      `DrawerLinkPolicy.decide(...)` and implement `decidePolicyFor navigationResponse` returning
         *      `.download` so `.allowInPlace` attachment requests complete without displacing the current page.
         */

        // 6. Popup / new-window navigation (`isPopupWindow == true`, i.e., `target="_blank"` or `window.open`):
        let targetDomain = registrableDomain(forHost: targetHost)
        let homeDomain: String = {
            guard let homeHost = toolHomeURL?.host, !homeHost.isEmpty else {
                return ""
            }
            return registrableDomain(forHost: homeHost)
        }()
        let currentDomain: String = {
            guard let currentHost = currentWebViewURL?.host, !currentHost.isEmpty else {
                return ""
            }
            return registrableDomain(forHost: currentHost)
        }()

        let matchesHomeDomain = !targetDomain.isEmpty && !homeDomain.isEmpty && homeDomain == targetDomain
        let matchesCurrentDomain = !targetDomain.isEmpty && !currentDomain.isEmpty && currentDomain == targetDomain
        let matchesHomeFamily = matchesHomeDomain || areCompanionDomains(homeDomain, targetDomain)
        let matchesCurrentFamily = matchesCurrentDomain || areCompanionDomains(currentDomain, targetDomain)

        // Attachment download URLs (companion CDN or signed cloud-storage attachment links) stay in-place
        // inside the authenticated WebView so WebKit seamlessly converts the response into a `WKDownload`.
        if DownloadPolicy.isAttachmentDownloadURL(targetURL) {
            return .allowInPlace
        }

        // 6a. Same-domain / first-party companion flows stay inside Mode B's main tab or sub-tab strip.
        if matchesHomeFamily || matchesCurrentFamily {
            // First-party SSO/OAuth popup (e.g. workspace.google.com -> accounts.google.com) stays in main tab.
            if isOAuthAuthorizationURL(targetURL) {
                return .allowInPlace
            }
            // Post-login / landing portal jump back into the tool's home domain stays in main tab.
            if matchesHomeDomain,
               let currentHost = currentWebViewURL?.host,
               isAuthOrLandingHost(currentHost) {
                return .allowInPlace
            }
            // Secondary same-domain or companion-CDN pages inside an active tool open in Mode B's top `28pt` sub-tab bar.
            return .openInSubTab(targetURL)
        }

        // 6b. Third-party OAuth popup (neither home nor current family matches) opens in `OAuthPopupController`
        //     preserving `window.opener` and taking precedence over `directToMainBrowserDomains`.
        if isOAuthAuthorizationURL(targetURL) {
            return .openInOAuthPopup(targetURL)
        }

        // 6c. Cross-tool Mode B services & Zen pinned/Essentials routing (more-specific path prefix wins; ties favor Mode B).
        let otherToolMatch = routeRegisteredToolsToModeB
            ? IncomingURLRoutingPolicy.bestMatchingModeBTool(
                for: targetURL,
                tools: registeredTools,
                excludingToolID: currentToolID
            )
            : nil
        let zenScore = routeZenPinnedToMainBrowser
            ? IncomingURLRoutingPolicy.bestMatchingZenPinnedScore(for: targetURL, entries: zenPinnedEntries)
            : nil

        if let toolMatch = otherToolMatch,
           zenScore == nil || toolMatch.score >= zenScore! {
            return .openInTool(toolID: toolMatch.tool.id, URLRouter.sanitize(targetURL))
        }

        // 6d. Zen pinned/Essential entries hand off directly to Zen Browser (independent of `mainBrowserBundleId`);
        //     explicitly configured direct-to-main-browser domains hand off to the configured workspace browser.
        if zenScore != nil {
            return .openInZenBrowser(URLRouter.sanitize(targetURL), activate: true)
        }
        if host(targetHost, matchesDomainList: directToMainBrowserDomains) {
            return .openInMainBrowser(URLRouter.sanitize(targetURL), activate: true)
        }

        // 6e. Authenticated external domains open in Mode A Peek with shared authenticated session access.
        if host(targetHost, matchesDomainList: authenticatedDomains) {
            return .openInPeek(URLRouter.sanitize(targetURL), authenticated: true)
        }

        // 6f. All other external `target="_blank"` links open in standard unauthenticated Mode A Peek.
        return .openInPeek(URLRouter.sanitize(targetURL), authenticated: false)
    }

    // MARK: - Private Normalization Helpers

    private static func normalizeHost(_ rawHost: String) -> String {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty else { return "" }

        if host.hasPrefix("["), let closingBracket = host.firstIndex(of: "]") {
            host = String(host[host.index(after: host.startIndex)..<closingBracket])
        } else if let firstColon = host.firstIndex(of: ":"),
                  firstColon == host.lastIndex(of: ":") {
            host = String(host[..<firstColon])
        }

        while host.hasSuffix(".") {
            host.removeLast()
        }
        return host
    }

    private static func isIPv4Address(_ host: String) -> Bool {
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return false }
        return octets.allSatisfy { octet in
            !octet.isEmpty && octet.allSatisfy(\.isASCII) && octet.allSatisfy(\.isNumber) && UInt8(octet) != nil
        }
    }
}
