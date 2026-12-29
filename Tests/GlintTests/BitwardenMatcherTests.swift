import Foundation
import JavaScriptCore
import XCTest
@testable import GlintCore

final class BitwardenMatcherTests: XCTestCase {

    // MARK: - rbw JSON & TSV Parsers

    func testParseListJSONSupportsFlatNestedAndFiltersEmptyEntries() throws {
        let json = Data("""
        [
          {
            "id": "entry-1",
            "name": "GitHub",
            "user": "alice@example.com",
            "folder": "Dev",
            "uris": ["https://github.com/login", "https://github.com/login", "  "]
          },
          {
            "id": "entry-2",
            "name": "Aliyun Console",
            "username": "ops@company.com",
            "folder": null,
            "data": {
              "username": "ignored-fallback",
              "uris": [
                { "uri": "https://signin.aliyun.com", "match": null },
                { "uri": "https://qiye.aliyun.com" }
              ]
            }
          },
          {
            "id": "entry-3",
            "name": "Nested Username Only",
            "data": {
              "username": "nested@pku.edu.cn",
              "uris": [{ "uri": "https://iaaa.pku.edu.cn" }]
            }
          },
          {
            "id": "",
            "name": "Missing ID"
          },
          {
            "id": "entry-empty-name",
            "name": "   "
          }
        ]
        """.utf8)

        let entries = try BitwardenEntrySummary.parseListJSON(json)
        XCTAssertEqual(entries.count, 3)

        XCTAssertEqual(
            entries[0],
            BitwardenEntrySummary(
                id: "entry-1",
                name: "GitHub",
                user: "alice@example.com",
                folder: "Dev",
                uris: ["https://github.com/login"]
            )
        )
        XCTAssertEqual(
            entries[1],
            BitwardenEntrySummary(
                id: "entry-2",
                name: "Aliyun Console",
                user: "ops@company.com",
                folder: nil,
                uris: ["https://signin.aliyun.com", "https://qiye.aliyun.com"]
            )
        )
        XCTAssertEqual(
            entries[2],
            BitwardenEntrySummary(
                id: "entry-3",
                name: "Nested Username Only",
                user: "nested@pku.edu.cn",
                folder: nil,
                uris: ["https://iaaa.pku.edu.cn"]
            )
        )

        XCTAssertThrowsError(try BitwardenEntrySummary.parseListJSON(Data("not json".utf8)))
    }

    func testParseTabSeparatedListHandlesMissingOptionalColumnsAndCRLF() {
        let tsv = [
            "id-1\tGmail\tme@gmail.com\tMail",
            "id-2\tPKU Mail\t\tSchool\r",
            "id-3\tMinimal Two Columns",
            "\tSkipped Missing ID\tuser\tfolder",
            "id-4\t   \tuser\tfolder",
            ""
        ].joined(separator: "\n")

        let entries = BitwardenEntrySummary.parseTabSeparatedList(tsv)
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0], BitwardenEntrySummary(id: "id-1", name: "Gmail", user: "me@gmail.com", folder: "Mail", uris: []))
        XCTAssertEqual(entries[1], BitwardenEntrySummary(id: "id-2", name: "PKU Mail", user: nil, folder: "School", uris: []))
        XCTAssertEqual(entries[2], BitwardenEntrySummary(id: "id-3", name: "Minimal Two Columns", user: nil, folder: nil, uris: []))
    }

    func testParseGetRawJSONExtractsCredentialsTotpAndURIs() throws {
        let rawWithTotp = Data("""
        {
          "id": "cred-1",
          "name": "Volcengine Ark",
          "folder": "Cloud",
          "data": {
            "username": "dev@company.com",
            "password": "  p@ss\\\"word\\n123  ",
            "totp": "otpauth://totp/Volcengine?secret=JBSWY3DPEHPK3PXP",
            "uris": [
              { "uri": "https://console.volcengine.com", "match": null },
              { "uri": "https://id.volcengine.com" }
            ]
          }
        }
        """.utf8)

        let cred = try BitwardenCredential.parseGetRawJSON(rawWithTotp, totpCode: " 482910\n")
        XCTAssertEqual(cred.id, "cred-1")
        XCTAssertEqual(cred.name, "Volcengine Ark")
        XCTAssertEqual(cred.username, "dev@company.com")
        // Passwords must preserve exact characters including leading/trailing whitespace.
        XCTAssertEqual(cred.password, "  p@ss\"word\n123  ")
        XCTAssertTrue(cred.hasTotp)
        XCTAssertEqual(cred.totpCode, "482910")
        XCTAssertEqual(cred.uris, ["https://console.volcengine.com", "https://id.volcengine.com"])

        let rawWithoutTotp = Data("""
        {
          "id": "cred-2",
          "name": "Simple Login",
          "data": {
            "username": null,
            "password": null,
            "totp": null,
            "uris": null
          }
        }
        """.utf8)
        let cred2 = try BitwardenCredential.parseGetRawJSON(rawWithoutTotp)
        XCTAssertEqual(cred2.username, "")
        XCTAssertEqual(cred2.password, "")
        XCTAssertFalse(cred2.hasTotp)
        XCTAssertNil(cred2.totpCode)
        XCTAssertEqual(cred2.uris, [])
    }

    // MARK: - Domain, URI & Alias Matching + Ranking

    func testDomainMatcherRanksExactHostOverDomainOverNameOverAliasAndBreaksTies() throws {
        let pageURL = try XCTUnwrap(URL(string: "https://mail.google.com/mail/u/0/"))

        let exactHost = BitwardenEntrySummary(
            id: "1",
            name: "Personal Inbox",
            user: "b@gmail.com",
            uris: ["https://mail.google.com"]
        )
        let sameDomain = BitwardenEntrySummary(
            id: "2",
            name: "Google Drive",
            user: "a@gmail.com",
            uris: ["https://drive.google.com"]
        )
        let nameHasDomain = BitwardenEntrySummary(
            id: "3",
            name: "Backup google.com account",
            user: "c@gmail.com",
            uris: []
        )
        let aliasMatchZ = BitwardenEntrySummary(
            id: "4",
            name: "Gmail Secondary",
            user: "z@gmail.com",
            uris: []
        )
        let aliasMatchA = BitwardenEntrySummary(
            id: "5",
            name: "Gmail Secondary",
            user: "a@gmail.com",
            uris: []
        )
        let aliasMatchEarlierName = BitwardenEntrySummary(
            id: "6",
            name: "alpha gmail",
            user: "m@gmail.com",
            uris: []
        )
        let unrelated = BitwardenEntrySummary(
            id: "7",
            name: "Linear Workspace",
            user: "dev@linear.app",
            uris: ["https://linear.app", "androidapp://com.google.android.gm"]
        )

        let ranked = BitwardenDomainMatcher.matchingEntries(
            for: pageURL,
            from: [unrelated, aliasMatchZ, nameHasDomain, sameDomain, aliasMatchA, exactHost, aliasMatchEarlierName]
        )

        XCTAssertEqual(
            ranked.map(\.id),
            ["1", "2", "3", "6", "5", "4"]
        )
        XCTAssertEqual(BitwardenDomainMatcher.score(entry: exactHost, for: pageURL), 300)
        XCTAssertEqual(BitwardenDomainMatcher.score(entry: sameDomain, for: pageURL), 200)
        XCTAssertEqual(BitwardenDomainMatcher.score(entry: nameHasDomain, for: pageURL), 120)
        XCTAssertEqual(BitwardenDomainMatcher.score(entry: aliasMatchA, for: pageURL), 100)
        XCTAssertEqual(BitwardenDomainMatcher.score(entry: unrelated, for: pageURL), 0)
    }

    func testDomainMatcherSupportsBilingualAliasesEduCNAndSchemelessURIs() throws {
        let entries: [BitwardenEntrySummary] = [
            BitwardenEntrySummary(id: "pku-cn", name: "北大邮箱", user: "student@pku.edu.cn"),
            BitwardenEntrySummary(id: "pku-uri", name: "School SSO", user: "20240001", uris: ["iaaa.pku.edu.cn/iaaa/oauth.jsp"]),
            BitwardenEntrySummary(id: "aliyun-cn", name: "阿里云企业邮箱", user: "alice@example.com"),
            BitwardenEntrySummary(id: "volc-cn", name: "火山方舟控制台", user: "dev"),
            BitwardenEntrySummary(id: "feishu-cn", name: "飞书工作台", user: "dev"),
            BitwardenEntrySummary(id: "zhipu-cn", name: "智谱开放平台", user: "dev"),
            BitwardenEntrySummary(id: "kimi", name: "Kimi API", user: "dev"),
            BitwardenEntrySummary(id: "minimax", name: "MiniMax Console", user: "dev"),
            BitwardenEntrySummary(id: "gpushare", name: "恒源云算力", user: "dev"),
            BitwardenEntrySummary(id: "qq", name: "腾讯企业账号", user: "12345"),
            BitwardenEntrySummary(id: "netease", name: "网易 VIP 邮箱", user: "vip@163.com")
        ]

        // pku.edu.cn matches URI domain (200) and Chinese alias "北大" (100)
        let pkuMatches = BitwardenDomainMatcher.matchingEntries(
            for: try XCTUnwrap(URL(string: "https://mail.pku.edu.cn/coremail/")),
            from: entries
        )
        XCTAssertEqual(pkuMatches.map(\.id), ["pku-uri", "pku-cn"])

        // Spot-check bilingual alias table
        let aliasChecks: [(String, String)] = [
            ("https://qiye.aliyun.com", "aliyun-cn"),
            ("https://console.volcengine.com/ark", "volc-cn"),
            ("https://accounts.feishu.cn/accounts/page/login", "feishu-cn"),
            ("https://open.bigmodel.cn/login", "zhipu-cn"),
            ("https://platform.moonshot.cn/console", "kimi"),
            ("https://platform.minimaxi.com", "minimax"),
            ("https://gpushare.com/login", "gpushare"),
            ("https://mail.qq.com", "qq"),
            ("https://vip.163.com", "netease")
        ]
        for (urlString, expectedID) in aliasChecks {
            let url = try XCTUnwrap(URL(string: urlString))
            let matched = BitwardenDomainMatcher.matchingEntries(for: url, from: entries)
            XCTAssertEqual(matched.first?.id, expectedID, "Expected '\(expectedID)' to match \(urlString)")
        }

        // Non-HTTP(S) data: URL produces no matches
        let dataURL = try XCTUnwrap(URL(string: "data:text/html;charset=utf-8,%3Ch1%3EIcon%3C%2Fh1%3E"))
        XCTAssertTrue(BitwardenDomainMatcher.matchingEntries(for: dataURL, from: entries).isEmpty)
    }

    // MARK: - Safe JS Autofill Script Generation & Execution

    func testAutofillScriptSafelyEscapesSpecialCharactersAndFillsReactAndIframeDOM() throws {
        let trickyUsername = "user'\"\\</script>\nline2\u{2028}中文👤"
        let trickyPassword = #"P@ss'word"with\backslash</script>"# + "\nline2\r\t🔐密码"

        let script = BitwardenAutofillScript.build(username: trickyUsername, password: trickyPassword)

        // Never emit raw unescaped </script>
        XCTAssertFalse(script.lowercased().contains("</script>"))

        // Execute the generated script in JavaScriptCore against a mock DOM + same-origin iframe
        // + cross-origin throwing iframe to verify syntax validity, exact unescaping, prototype setter, and events.
        let context = try XCTUnwrap(JSContext())
        var jsException: String?
        context.exceptionHandler = { _, value in
            jsException = value?.toString()
        }

        let harness = """
        const eventsLog = [];
        let nativeSetterCalls = 0;

        function Event(type, opts) {
          this.type = type;
          this.bubbles = Boolean(opts && opts.bubbles);
        }

        function HTMLInputElement(cfg) {
          this.tagName = 'INPUT';
          this._type = cfg.type || 'text';
          this.type = this._type;
          this.name = cfg.name || '';
          this.id = cfg.id || '';
          this.placeholder = cfg.placeholder || '';
          this.disabled = Boolean(cfg.disabled);
          this.readOnly = Boolean(cfg.readOnly);
          this.form = cfg.form || null;
          this._value = '';
          this._rect = cfg.rect || { width: 200, height: 32 };
          this._display = cfg.display || 'block';
        }
        HTMLInputElement.prototype.getAttribute = function(k) {
          if (k === 'type') return this._type;
          return '';
        };
        HTMLInputElement.prototype.getBoundingClientRect = function() {
          return this._rect;
        };
        HTMLInputElement.prototype.focus = function() {};
        HTMLInputElement.prototype.dispatchEvent = function(ev) {
          eventsLog.push(this.id + ':' + ev.type + ':' + ev.bubbles);
        };
        Object.defineProperty(HTMLInputElement.prototype, 'value', {
          configurable: true,
          get: function() { return this._value; },
          set: function(v) {
            nativeSetterCalls += 1;
            this._value = String(v);
          }
        });

        const formObj = { _inputs: [], querySelectorAll: function() { return this._inputs; } };
        const searchInput = new HTMLInputElement({ id: 'search', type: 'search', form: formObj });
        const hiddenInput = new HTMLInputElement({ id: 'csrf', type: 'hidden', form: formObj });
        const userInput = new HTMLInputElement({ id: 'email', type: 'email', name: 'email', form: formObj });
        const passInput = new HTMLInputElement({ id: 'pwd', type: 'password', name: 'password', form: formObj });
        formObj._inputs = [searchInput, hiddenInput, userInput, passInput];

        const iframeWindow = {
          HTMLInputElement: HTMLInputElement,
          Event: Event,
          getComputedStyle: function(el) { return { display: el._display, visibility: 'visible', opacity: '1' }; }
        };
        const sameOriginDoc = {
          defaultView: iframeWindow,
          querySelectorAll: function(sel) {
            if (sel === 'input') return formObj._inputs;
            return [];
          }
        };
        const crossOriginFrame = {};
        Object.defineProperty(crossOriginFrame, 'contentDocument', {
          get: function() { throw new Error('SecurityError'); }
        });
        const sameOriginFrame = { contentDocument: sameOriginDoc };

        var window = {
          HTMLInputElement: HTMLInputElement,
          Event: Event,
          getComputedStyle: function(el) { return { display: el._display, visibility: 'visible', opacity: '1' }; }
        };
        var document = {
          defaultView: window,
          querySelectorAll: function(sel) {
            if (sel === 'iframe') return [crossOriginFrame, sameOriginFrame];
            return [];
          }
        };
        """

        context.evaluateScript(harness)
        XCTAssertNil(jsException, "Harness failed: \(jsException ?? "")")

        let result = context.evaluateScript(script)
        XCTAssertNil(jsException, "Generated autofill JS threw exception: \(jsException ?? "")")

        let dict = result?.toDictionary()
        XCTAssertEqual(dict?["filledUsername"] as? Bool, true)
        XCTAssertEqual(dict?["filledPassword"] as? Bool, true)

        XCTAssertEqual(context.evaluateScript("userInput.value")?.toString(), trickyUsername)
        XCTAssertEqual(context.evaluateScript("passInput.value")?.toString(), trickyPassword)
        XCTAssertEqual(context.evaluateScript("searchInput.value")?.toString(), "")
        XCTAssertEqual(context.evaluateScript("hiddenInput.value")?.toString(), "")
        XCTAssertEqual(context.evaluateScript("nativeSetterCalls")?.toInt32(), 2)

        let events = context.evaluateScript("eventsLog.join(',')")?.toString()
        XCTAssertEqual(
            events,
            "email:input:true,email:change:true,email:blur:true,pwd:input:true,pwd:change:true,pwd:blur:true"
        )
    }
}
