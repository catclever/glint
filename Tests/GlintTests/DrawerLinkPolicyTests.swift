import Foundation
import XCTest
@testable import GlintCore

final class DrawerLinkPolicyTests: XCTestCase {

    // MARK: - eTLD+1 Registrable Domain, Host Matching & Auth/Landing Detection

    func testRegistrableDomainHandlesStandardMultiPartSuffixesAndLiterals() {
        XCTAssertEqual(DrawerLinkPolicy.registrableDomain(forHost: "mail.163.com"), "163.com")
        XCTAssertEqual(DrawerLinkPolicy.registrableDomain(forHost: "vip.163.com"), "163.com")
        XCTAssertEqual(DrawerLinkPolicy.registrableDomain(forHost: "Mail.Google.COM.:443"), "google.com")
        XCTAssertEqual(DrawerLinkPolicy.registrableDomain(forHost: "docs.google.com:8443"), "google.com")

        // Multi-part public suffixes including edu.cn & ac.cn
        XCTAssertEqual(DrawerLinkPolicy.registrableDomain(forHost: "mail.sina.com.cn"), "sina.com.cn")
        XCTAssertEqual(DrawerLinkPolicy.registrableDomain(forHost: "mail.pku.edu.cn"), "pku.edu.cn")
        XCTAssertEqual(DrawerLinkPolicy.registrableDomain(forHost: "iaaa.pku.edu.cn"), "pku.edu.cn")
        XCTAssertEqual(DrawerLinkPolicy.registrableDomain(forHost: "www.cas.ac.cn"), "cas.ac.cn")
        XCTAssertEqual(DrawerLinkPolicy.registrableDomain(forHost: "news.bbc.co.uk"), "bbc.co.uk")
        XCTAssertEqual(DrawerLinkPolicy.registrableDomain(forHost: "sub.service.co.jp."), "service.co.jp")

        // IPv4, IPv6, and localhost
        XCTAssertEqual(DrawerLinkPolicy.registrableDomain(forHost: "127.0.0.1:8080"), "127.0.0.1")
        XCTAssertEqual(DrawerLinkPolicy.registrableDomain(forHost: "localhost:3000"), "localhost")
        XCTAssertEqual(DrawerLinkPolicy.registrableDomain(forHost: "[::1]:9000"), "::1")
    }

    func testHostMatchesDomainListRequiresDotBoundary() {
        let domains = ["github.com", "Linear.App"]

        XCTAssertTrue(DrawerLinkPolicy.host("github.com", matchesDomainList: domains))
        XCTAssertTrue(DrawerLinkPolicy.host("gist.github.com", matchesDomainList: domains))
        XCTAssertTrue(DrawerLinkPolicy.host("DOCS.LINEAR.APP.", matchesDomainList: domains))

        XCTAssertFalse(DrawerLinkPolicy.host("mygithub.com", matchesDomainList: domains))
        XCTAssertFalse(DrawerLinkPolicy.host("github.com.evil.org", matchesDomainList: domains))
        XCTAssertFalse(DrawerLinkPolicy.host("", matchesDomainList: domains))
    }

    func testIsAuthOrLandingHostRecognizesKnownSSOAndAuthSubdomainLabels() {
        for host in [
            "accounts.google.com",
            "myaccount.google.com",
            "workspace.google.com",
            "ACCOUNT.ALIYUN.COM:443",
            "login.example.com.",
            "signin.aws.amazon.com",
            "sso.company.org",
            "auth.service.io",
            "passport.feishu.cn",
            "id.volcengine.com",
            "oauth.github.com",
            "iaaa.pku.edu.cn"
        ] {
            XCTAssertTrue(
                DrawerLinkPolicy.isAuthOrLandingHost(host),
                "Expected auth/landing host detection for \(host)"
            )
        }

        for nonAuthHost in [
            "mail.google.com",
            "docs.google.com",
            "github.com",
            "console.volcengine.com",
            "localhost",
            ""
        ] {
            XCTAssertFalse(
                DrawerLinkPolicy.isAuthOrLandingHost(nonAuthHost),
                "Expected non-auth host for \(nonAuthHost)"
            )
        }
    }

    // MARK: - Navigation Decisions

    func testSameRegistrableDomainAndMultiPartSuffixBoundaries() throws {
        let vip163Home = try XCTUnwrap(URL(string: "https://vip.163.com"))
        let mail163Link = try XCTUnwrap(URL(string: "https://mail.163.com/js6/main.jsp"))

        // vip.163.com <-> mail.163.com share 163.com (same-tab stays in-place)
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: mail163Link,
                toolHomeURL: vip163Home,
                currentWebViewURL: vip163Home,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: false,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .allowInPlace
        )

        // Multi-part suffix: sina.com.cn opens sub-tab for vip.sina.com.cn popups, but pops Peek for other.com.cn popups;
        // normal same-tab clicks stay in-place without hijacking into Mode A Peek.
        let sinaHome = try XCTUnwrap(URL(string: "https://mail.sina.com.cn"))
        let sinaVIP = try XCTUnwrap(URL(string: "https://vip.sina.com.cn/inbox"))
        let otherCN = try XCTUnwrap(URL(string: "https://other.com.cn/article?utm_source=sina"))
        let expectedOtherCN = try XCTUnwrap(URL(string: "https://other.com.cn/article"))

        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: sinaVIP,
                toolHomeURL: sinaHome,
                currentWebViewURL: sinaHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: []
            ),
            .openInSubTab(sinaVIP)
        )

        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: otherCN,
                toolHomeURL: sinaHome,
                currentWebViewURL: sinaHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: []
            ),
            .openInPeek(expectedOtherCN, authenticated: false)
        )

        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: otherCN,
                toolHomeURL: sinaHome,
                currentWebViewURL: sinaHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: false,
                isCommandClick: false,
                directToMainBrowserDomains: []
            ),
            .allowInPlace
        )

        // edu.cn boundary: mail.pku.edu.cn <-> portal.pku.edu.cn share pku.edu.cn, while tsinghua.edu.cn is external
        let pkuMailHome = try XCTUnwrap(URL(string: "https://mail.pku.edu.cn"))
        let pkuPortal = try XCTUnwrap(URL(string: "https://portal.pku.edu.cn/portal2017/"))
        let tsinghuaURL = try XCTUnwrap(URL(string: "https://mail.tsinghua.edu.cn/?utm_source=pku"))
        let expectedTsinghuaURL = try XCTUnwrap(URL(string: "https://mail.tsinghua.edu.cn/"))

        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: pkuPortal,
                toolHomeURL: pkuMailHome,
                currentWebViewURL: pkuMailHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: []
            ),
            .openInSubTab(pkuPortal)
        )

        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: tsinghuaURL,
                toolHomeURL: pkuMailHome,
                currentWebViewURL: pkuMailHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: []
            ),
            .openInPeek(expectedTsinghuaURL, authenticated: false)
        )
    }

    func testSameDomainPopupOpensInSubTabWithUntouchedQueryParams() throws {
        let volcHome = try XCTUnwrap(URL(string: "https://console.volcengine.com/ark"))
        let sameDomainPopup = try XCTUnwrap(
            URL(string: "https://console.volcengine.com/ark/apiKey?region=cn-beijing&utm_source=console")
        )

        // target="_blank" / window.open within the same registrable domain -> sub-tab with full query params
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: sameDomainPopup,
                toolHomeURL: volcHome,
                currentWebViewURL: volcHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .openInSubTab(sameDomainPopup)
        )

        // Subdomain popup matching currentWebViewURL (e.g. after navigating inside a tool) -> sub-tab
        let aliyunDocs = try XCTUnwrap(URL(string: "https://help.aliyun.com/document_detail/123?spm=a2c4g"))
        let aliyunCurrent = try XCTUnwrap(URL(string: "https://ecs.console.aliyun.com/home"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: aliyunDocs,
                toolHomeURL: try XCTUnwrap(URL(string: "https://qiye.aliyun.com")),
                currentWebViewURL: aliyunCurrent,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .openInSubTab(aliyunDocs)
        )
    }

    func testGmailFirstPartySSOLoginAndLandingPopupsStayInPlaceWhileInAppDocsOpenSubTab() throws {
        let gmailHome = try XCTUnwrap(URL(string: "https://mail.google.com"))
        let workspaceLanding = try XCTUnwrap(URL(string: "https://workspace.google.com/gmail/"))
        let googleAccountsLogin = try XCTUnwrap(
            URL(string: "https://accounts.google.com/v3/signin/identifier?continue=https%3A%2F%2Fmail.google.com")
        )
        let myAccountLanding = try XCTUnwrap(URL(string: "https://myaccount.google.com/"))

        // 1. First-party target="_blank" login: workspace.google.com -> accounts.google.com stays in main tab
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: googleAccountsLogin,
                toolHomeURL: gmailHome,
                currentWebViewURL: workspaceLanding,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .allowInPlace
        )

        // 2. Post-login target="_blank" landing -> home stays in main tab without spawning an extra sub-tab
        let gmailInbox = try XCTUnwrap(URL(string: "https://mail.google.com/mail/u/0/#inbox"))
        for landingURL in [googleAccountsLogin, myAccountLanding, workspaceLanding] {
            XCTAssertEqual(
                DrawerLinkPolicy.decide(
                    targetURL: gmailInbox,
                    toolHomeURL: gmailHome,
                    currentWebViewURL: landingURL,
                    isMainFrame: false,
                    isUserLinkActivation: true,
                    isPopupWindow: true,
                    isCommandClick: false,
                    directToMainBrowserDomains: GlintConfig.defaultDirectDomains
                ),
                .allowInPlace,
                "Expected in-place transition from \(landingURL.absoluteString) to Gmail inbox"
            )
        }

        // 3. In-app same-domain popup: mail.google.com -> docs.google.com/document/d/1 opens in sub-tab
        let googleDoc = try XCTUnwrap(URL(string: "https://docs.google.com/document/d/1"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: googleDoc,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailInbox,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .openInSubTab(googleDoc)
        )

        // 4. External email body link (target="_blank") -> sanitized unauthenticated Mode A Peek
        let emailExternalLink = try XCTUnwrap(URL(string: "https://example.com/article?utm_source=x"))
        let sanitizedExternalLink = try XCTUnwrap(URL(string: "https://example.com/article"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: emailExternalLink,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailInbox,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .openInPeek(sanitizedExternalLink, authenticated: false)
        )
    }

    func testSameTabCrossBrandLinksStayInPlaceWhileDirectDomainsStillOpenMainBrowser() throws {
        let bigModelHome = try XCTUnwrap(URL(string: "https://open.bigmodel.cn"))
        let zhipuConsole = try XCTUnwrap(URL(string: "https://zhipuai.cn/console"))

        // Same-tab cross-brand link never hijacks out into Mode A Peek
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: zhipuConsole,
                toolHomeURL: bigModelHome,
                currentWebViewURL: bigModelHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: false,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .allowInPlace
        )

        // Explicitly configured direct-to-main-browser domain still hands off on same-tab click
        let githubRepo = try XCTUnwrap(URL(string: "https://github.com/apple/swift?utm_source=zhipu"))
        let sanitizedGitHubRepo = try XCTUnwrap(URL(string: "https://github.com/apple/swift"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: githubRepo,
                toolHomeURL: bigModelHome,
                currentWebViewURL: bigModelHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: false,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .openInMainBrowser(sanitizedGitHubRepo, activate: true)
        )
    }

    func testKnownSSOIframesRedirectsAndNonHTTPSchemesStayInPlace() throws {
        let gmailHome = try XCTUnwrap(URL(string: "https://mail.google.com"))

        // Non-HTTP(S) schemes stay in place
        for raw in [
            "about:blank",
            "mailto:team@example.com",
            "javascript:void(0)",
            "data:text/html;charset=utf-8,%3Ch1%3EHello%3C%2Fh1%3E",
            "blob:https://mail.google.com/550e8400-e29b-41d4-a716-446655440000"
        ] {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertEqual(
                DrawerLinkPolicy.decide(
                    targetURL: url,
                    toolHomeURL: gmailHome,
                    currentWebViewURL: gmailHome,
                    isMainFrame: true,
                    isUserLinkActivation: true,
                    isPopupWindow: false,
                    isCommandClick: false,
                    directToMainBrowserDomains: GlintConfig.defaultDirectDomains
                ),
                .allowInPlace
            )
        }

        // Known SSO hosts stay in place for non-popup main-frame clicks
        for ssoHost in [
            "accounts.google.com",
            "open.weixin.qq.com",
            "passport.163.com",
            "login.aliyun.com",
            "signin.aliyun.com",
            "iaaa.pku.edu.cn",
            "accounts.feishu.cn",
            "id.volcengine.com",
            "sso.volcengine.com",
            "oauth.github.com"
        ] {
            let ssoURL = try XCTUnwrap(URL(string: "https://\(ssoHost)/oauth2/authorize?client_id=test"))
            XCTAssertEqual(
                DrawerLinkPolicy.decide(
                    targetURL: ssoURL,
                    toolHomeURL: gmailHome,
                    currentWebViewURL: gmailHome,
                    isMainFrame: true,
                    isUserLinkActivation: true,
                    isPopupWindow: false,
                    isCommandClick: false,
                    directToMainBrowserDomains: GlintConfig.defaultDirectDomains
                ),
                .allowInPlace
            )
        }

        // Subframe (e.g. embedded QR login iframe) stays in place
        let externalIframe = try XCTUnwrap(URL(string: "https://qr.example.org/embed"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: externalIframe,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailHome,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: false,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .allowInPlace
        )

        // Automatic server/JS redirect stays in place
        let autoRedirect = try XCTUnwrap(URL(string: "https://auth-gateway.example.net/callback"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: autoRedirect,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailHome,
                isMainFrame: true,
                isUserLinkActivation: false,
                isPopupWindow: false,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .allowInPlace
        )
    }

    func testOAuthPopupsOpenInOAuthPopupAndOverrideDirectBrowserDomains() throws {
        // 1. Railway -> GitHub OAuth popup overrides directToMainBrowserDomains (["github.com"]) and keeps all query params
        let railwayHome = try XCTUnwrap(URL(string: "https://railway.com/login"))
        let githubOAuth = try XCTUnwrap(
            URL(string: "https://github.com/login/oauth/authorize?client_id=railway123&state=xyz&utm_source=login")
        )
        XCTAssertTrue(DrawerLinkPolicy.isOAuthAuthorizationURL(githubOAuth))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: githubOAuth,
                toolHomeURL: railwayHome,
                currentWebViewURL: railwayHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: ["github.com", "linear.app"]
            ),
            .openInOAuthPopup(githubOAuth)
        )

        // Same-tab click to GitHub OAuth also bypasses directToMainBrowserDomains and stays in-place
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: githubOAuth,
                toolHomeURL: railwayHome,
                currentWebViewURL: railwayHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: false,
                isCommandClick: false,
                directToMainBrowserDomains: ["github.com", "linear.app"]
            ),
            .allowInPlace
        )

        // 2. Third-party Google OAuth popup (railway.com -> accounts.google.com) -> .openInOAuthPopup with untouched query params
        let googleSSO = try XCTUnwrap(
            URL(string: "https://accounts.google.com/o/oauth2/v2/auth?client_id=abc&redirect_uri=https://railway.com/cb")
        )
        XCTAssertTrue(DrawerLinkPolicy.isOAuthAuthorizationURL(googleSSO))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: googleSSO,
                toolHomeURL: railwayHome,
                currentWebViewURL: railwayHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .openInOAuthPopup(googleSSO)
        )

        // 3. Generic OAuth path detection (/oauth/authorize, /oauth2/auth, /oauth2/authorize, /authorize?client_id=...)
        let genericOAuthURLs = [
            "https://idp.example.com/oauth/authorize?state=1",
            "https://idp.example.com/oauth2/auth?response_type=code",
            "https://idp.example.com/v2/oauth2/authorize?scope=openid",
            "https://idp.example.com/connect/authorize?response_type=code&client_id=glint"
        ]
        for raw in genericOAuthURLs {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertTrue(DrawerLinkPolicy.isOAuthAuthorizationURL(url), "Expected OAuth detection for \(raw)")
            XCTAssertEqual(
                DrawerLinkPolicy.decide(
                    targetURL: url,
                    toolHomeURL: railwayHome,
                    currentWebViewURL: railwayHome,
                    isMainFrame: true,
                    isUserLinkActivation: true,
                    isPopupWindow: true,
                    isCommandClick: false,
                    directToMainBrowserDomains: []
                ),
                .openInOAuthPopup(url)
            )
        }

        // Non-OAuth /authorize without client_id should NOT be treated as OAuth
        let plainAuthorize = try XCTUnwrap(URL(string: "https://docs.example.com/authorize?section=intro"))
        XCTAssertFalse(DrawerLinkPolicy.isOAuthAuthorizationURL(plainAuthorize))
    }

    func testExternalLinksPopPeekAuthenticatedOrUnauthenticatedWhileCommandClickAndDirectDomainsOpenMainBrowser() throws {
        let gmailHome = try XCTUnwrap(URL(string: "https://mail.google.com"))
        let articleURL = try XCTUnwrap(
            URL(string: "https://news.ycombinator.com/item?id=42000&utm_source=gmail&fbclid=abc123")
        )
        let sanitizedArticle = try XCTUnwrap(URL(string: "https://news.ycombinator.com/item?id=42000"))

        // 1. target="_blank" popup to external site -> unauthenticated Peek (sanitized)
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: articleURL,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains,
                authenticatedDomains: ["feishu.cn"]
            ),
            .openInPeek(sanitizedArticle, authenticated: false)
        )

        // 2. External link matching authenticatedDomains -> authenticated Peek (sanitized)
        let feishuDoc = try XCTUnwrap(
            URL(string: "https://myteam.feishu.cn/docx/abc123?utm_source=email&spm=99")
        )
        let sanitizedFeishuDoc = try XCTUnwrap(URL(string: "https://myteam.feishu.cn/docx/abc123"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: feishuDoc,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains,
                authenticatedDomains: ["feishu.cn", "pku.edu.cn"]
            ),
            .openInPeek(sanitizedFeishuDoc, authenticated: true)
        )

        // 3. Command+Click -> Main browser in background (activate: false), sanitized
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: articleURL,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: false,
                isCommandClick: true,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains,
                authenticatedDomains: ["news.ycombinator.com"]
            ),
            .openInMainBrowser(sanitizedArticle, activate: false)
        )

        // 4. Direct-to-main-browser domain (github.com subdomain) -> Main browser in foreground (activate: true)
        let githubPR = try XCTUnwrap(
            URL(string: "https://gist.github.com/user/123?utm_medium=email&spm=1.2")
        )
        let sanitizedGitHubPR = try XCTUnwrap(URL(string: "https://gist.github.com/user/123"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: githubPR,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailHome,
                isMainFrame: true,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains,
                authenticatedDomains: ["github.com"]
            ),
            .openInMainBrowser(sanitizedGitHubPR, activate: true)
        )
    }

    // MARK: - Companion Domains & Attachment Download Routing

    func testAreCompanionDomainsGroupsFirstPartyAttachmentCDNs() {
        XCTAssertTrue(DrawerLinkPolicy.areCompanionDomains("google.com", "googleusercontent.com"))
        XCTAssertTrue(DrawerLinkPolicy.areCompanionDomains("mail.google.com", "mail-attachment.googleusercontent.com"))
        XCTAssertTrue(DrawerLinkPolicy.areCompanionDomains("163.com", "127.net"))
        XCTAssertTrue(DrawerLinkPolicy.areCompanionDomains("163.com", "126.net"))
        XCTAssertTrue(DrawerLinkPolicy.areCompanionDomains("qq.com", "qpic.cn"))
        XCTAssertTrue(DrawerLinkPolicy.areCompanionDomains("aliyun.com", "aliyuncs.com"))
        XCTAssertTrue(DrawerLinkPolicy.areCompanionDomains("volcengine.com", "volces.com"))
        XCTAssertTrue(DrawerLinkPolicy.areCompanionDomains("feishu.cn", "larkoffice.com"))
        XCTAssertTrue(DrawerLinkPolicy.areCompanionDomains("feishu.cn", "feishucdn.com"))

        XCTAssertFalse(DrawerLinkPolicy.areCompanionDomains("google.com", "example.com"))
        XCTAssertFalse(DrawerLinkPolicy.areCompanionDomains("163.com", "qq.com"))
        XCTAssertFalse(DrawerLinkPolicy.areCompanionDomains("", "google.com"))
    }

    func testCompanionCDNAndAttachmentDownloadPopupsStayAuthenticatedInsideModeB() throws {
        let gmailHome = try XCTUnwrap(URL(string: "https://mail.google.com"))
        let gmailInbox = try XCTUnwrap(URL(string: "https://mail.google.com/mail/u/0/#inbox"))

        // 1. Gmail attachment download popup -> .allowInPlace (NOT .openInPeek)
        let gmailAttachment = try XCTUnwrap(
            URL(string: "https://mail-attachment.googleusercontent.com/attachment/u/0/?disp=safe&attid=0.1")
        )
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: gmailAttachment,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailInbox,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .allowInPlace
        )

        // 2. Gmail companion host preview popup -> .openInSubTab (stays authenticated in Mode B)
        let gmailPreview = try XCTUnwrap(URL(string: "https://lh3.googleusercontent.com/viewer/abc123"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: gmailPreview,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailInbox,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .openInSubTab(gmailPreview)
        )

        // 3. 163 Mail -> nosdn.127.net signed attachment download -> .allowInPlace
        let mail163Home = try XCTUnwrap(URL(string: "https://mail.163.com"))
        let mail163Attachment = try XCTUnwrap(
            URL(string: "https://nosdn.127.net/mail/attach/report.pdf?response-content-disposition=attachment%3Bfilename%3Dreport.pdf")
        )
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: mail163Attachment,
                toolHomeURL: mail163Home,
                currentWebViewURL: mail163Home,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .allowInPlace
        )

        // 4. Aliyun Mail -> *.aliyuncs.com signed attachment download -> .allowInPlace
        let aliyunMailHome = try XCTUnwrap(URL(string: "https://qiye.aliyun.com"))
        let aliyunOSSAttachment = try XCTUnwrap(
            URL(string: "https://mail-attach.oss-cn-hangzhou.aliyuncs.com/invoice.pdf?response-content-disposition=attachment")
        )
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: aliyunOSSAttachment,
                toolHomeURL: aliyunMailHome,
                currentWebViewURL: aliyunMailHome,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .allowInPlace
        )

        // 5. Unrelated third-party external target="_blank" link in Gmail still routes to Mode A Peek
        let externalNews = try XCTUnwrap(URL(string: "https://example.com/news?utm_source=gmail"))
        let sanitizedExternalNews = try XCTUnwrap(URL(string: "https://example.com/news"))
        XCTAssertEqual(
            DrawerLinkPolicy.decide(
                targetURL: externalNews,
                toolHomeURL: gmailHome,
                currentWebViewURL: gmailInbox,
                isMainFrame: false,
                isUserLinkActivation: true,
                isPopupWindow: true,
                isCommandClick: false,
                directToMainBrowserDomains: GlintConfig.defaultDirectDomains
            ),
            .openInPeek(sanitizedExternalNews, authenticated: false)
        )
    }
}
