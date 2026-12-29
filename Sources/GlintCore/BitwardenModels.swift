import Foundation

/// Summary metadata for a Bitwarden vault entry returned by `rbw list`.
public struct BitwardenEntrySummary: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let user: String?
    public let folder: String?
    public let uris: [String]

    public init(
        id: String,
        name: String,
        user: String? = nil,
        folder: String? = nil,
        uris: [String] = []
    ) {
        self.id = id
        self.name = name
        self.user = user
        self.folder = folder
        self.uris = uris
    }

    /// Decodes a `rbw list --raw` JSON array, supporting both flat `uris: [String]` / `user` / `username`
    /// and nested `data.username` / `data.uris: [{ "uri": "..." }]` shapes while filtering out invalid entries
    /// with empty `id` or `name`.
    public static func parseListJSON(_ data: Data) throws -> [BitwardenEntrySummary] {
        let rawEntries = try JSONDecoder().decode([RawListEntry].self, from: data)
        return rawEntries.compactMap { raw -> BitwardenEntrySummary? in
            guard let id = Self.nonEmptyTrimmed(raw.id),
                  let name = Self.nonEmptyTrimmed(raw.name) else {
                return nil
            }

            let resolvedUser = Self.nonEmptyTrimmed(raw.user)
                ?? Self.nonEmptyTrimmed(raw.username)
                ?? Self.nonEmptyTrimmed(raw.data?.username)
            let resolvedFolder = Self.nonEmptyTrimmed(raw.folder)
            let resolvedURIs = Self.extractCleanURIs(
                topLevel: raw.uris,
                nested: raw.data?.uris
            )

            return BitwardenEntrySummary(
                id: id,
                name: name,
                user: resolvedUser,
                folder: resolvedFolder,
                uris: resolvedURIs
            )
        }
    }

    /// Fallback parser for tab-separated `rbw list --fields id,name,user,folder` output.
    public static func parseTabSeparatedList(_ output: String) -> [BitwardenEntrySummary] {
        var results: [BitwardenEntrySummary] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : String(rawLine)
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 2 else { continue }

            let id = columns[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let name = columns[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !name.isEmpty else { continue }

            let user: String?
            if columns.count >= 3 {
                let trimmed = columns[2].trimmingCharacters(in: .whitespacesAndNewlines)
                user = trimmed.isEmpty ? nil : trimmed
            } else {
                user = nil
            }

            let folder: String?
            if columns.count >= 4 {
                let trimmed = columns[3].trimmingCharacters(in: .whitespacesAndNewlines)
                folder = trimmed.isEmpty ? nil : trimmed
            } else {
                folder = nil
            }

            results.append(
                BitwardenEntrySummary(
                    id: id,
                    name: name,
                    user: user,
                    folder: folder,
                    uris: []
                )
            )
        }

        return results
    }

    // MARK: - Private JSON Decoding Helpers

    private struct RawListEntry: Decodable {
        let id: String?
        let name: String?
        let user: String?
        let username: String?
        let folder: String?
        let uris: [RawURIElement]?
        let data: RawNestedData?
    }

    private struct RawNestedData: Decodable {
        let username: String?
        let uris: [RawURIElement]?
    }

    fileprivate static func nonEmptyTrimmed(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    fileprivate static func extractCleanURIs(
        topLevel: [RawURIElement]? = nil,
        nested: [RawURIElement]? = nil
    ) -> [String] {
        var seen: Set<String> = []
        var uris: [String] = []

        func appendAll(_ items: [RawURIElement]?) {
            guard let items else { return }
            for item in items {
                guard let cleaned = nonEmptyTrimmed(item.uri),
                      !seen.contains(cleaned) else {
                    continue
                }
                seen.insert(cleaned)
                uris.append(cleaned)
            }
        }

        appendAll(topLevel)
        appendAll(nested)
        return uris
    }
}

/// Decodable helper accepting either a raw JSON string URI (`"https://..."`)
/// or an `rbw` URI object (`{ "uri": "https://...", "match": null }`).
fileprivate struct RawURIElement: Decodable {
    let uri: String?

    private enum CodingKeys: String, CodingKey {
        case uri
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let stringValue = try? single.decode(String.self) {
            self.uri = stringValue
            return
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.uri = try container.decodeIfPresent(String.self, forKey: .uri)
    }
}

/// Full credential payload parsed from `rbw get --raw <id>` (plus optional TOTP code from `rbw code <id>`).
public struct BitwardenCredential: Equatable, Sendable {
    public let id: String
    public let name: String
    public let username: String
    public let password: String
    public let hasTotp: Bool
    public let totpCode: String?
    public let uris: [String]

    public init(
        id: String,
        name: String,
        username: String,
        password: String,
        hasTotp: Bool = false,
        totpCode: String? = nil,
        uris: [String] = []
    ) {
        self.id = id
        self.name = name
        self.username = username
        self.password = password
        self.hasTotp = hasTotp
        self.totpCode = totpCode
        self.uris = uris
    }

    /// Decodes a `rbw get --raw <id>` JSON object into a `BitwardenCredential`.
    public static func parseGetRawJSON(_ data: Data, totpCode: String? = nil) throws -> BitwardenCredential {
        let raw = try JSONDecoder().decode(RawGetEntry.self, from: data)
        let resolvedUsername = raw.data?.username ?? ""
        let resolvedPassword = raw.data?.password ?? ""
        let normalizedTotpCode = BitwardenEntrySummary.nonEmptyTrimmed(totpCode)
        let hasTotpSecret = BitwardenEntrySummary.nonEmptyTrimmed(raw.data?.totp) != nil
        let resolvedURIs = BitwardenEntrySummary.extractCleanURIs(nested: raw.data?.uris)

        return BitwardenCredential(
            id: raw.id.trimmingCharacters(in: .whitespacesAndNewlines),
            name: raw.name.trimmingCharacters(in: .whitespacesAndNewlines),
            username: resolvedUsername,
            password: resolvedPassword,
            hasTotp: hasTotpSecret,
            totpCode: normalizedTotpCode,
            uris: resolvedURIs
        )
    }

    private struct RawGetEntry: Decodable {
        let id: String
        let name: String
        let data: RawGetData?
    }

    private struct RawGetData: Decodable {
        let username: String?
        let password: String?
        let totp: String?
        let uris: [RawURIElement]?
    }
}

/// Ranks Bitwarden vault entries against the currently loaded web page URL using URI host/domain
/// matching, entry name stems, and bilingual service aliases.
public enum BitwardenDomainMatcher {
    /// Lowercased alias keywords keyed by registrable domain (eTLD+1).
    public static let domainAliases: [String: [String]] = [
        "google.com": ["gmail", "google"],
        "aliyun.com": ["aliyun", "alibaba", "阿里"],
        "163.com": ["163", "netease", "网易"],
        "qq.com": ["qq", "tencent", "腾讯"],
        "pku.edu.cn": ["pku", "北大", "北京大学"],
        "volcengine.com": ["volcengine", "火山", "方舟"],
        "feishu.cn": ["feishu", "lark", "飞书"],
        "bigmodel.cn": ["bigmodel", "zhipu", "智谱"],
        "moonshot.cn": ["moonshot", "kimi"],
        "minimaxi.com": ["minimax", "minimaxi"],
        "gpushare.com": ["gpushare", "恒源云"],
        "railway.com": ["railway"],
        "deepl.com": ["deepl"]
    ]

    private static let allowedShortStems: Set<String> = ["qq", "163", "pku"]

    /// Returns entries matching `pageURL` with score > 0, sorted by descending score,
    /// then case-insensitive `name`, then `user ?? ""`.
    public static func matchingEntries(
        for pageURL: URL,
        from entries: [BitwardenEntrySummary]
    ) -> [BitwardenEntrySummary] {
        guard let pageContext = PageMatchContext(url: pageURL) else {
            return []
        }

        let scored: [(entry: BitwardenEntrySummary, score: Int)] = entries.compactMap { entry in
            let entryScore = score(entry: entry, context: pageContext)
            guard entryScore > 0 else { return nil }
            return (entry: entry, score: entryScore)
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score {
                    return lhs.score > rhs.score
                }

                let nameComparison = lhs.entry.name.localizedCaseInsensitiveCompare(rhs.entry.name)
                if nameComparison != .orderedSame {
                    return nameComparison == .orderedAscending
                }

                let lhsUser = lhs.entry.user ?? ""
                let rhsUser = rhs.entry.user ?? ""
                let userComparison = lhsUser.localizedCaseInsensitiveCompare(rhsUser)
                if userComparison != .orderedSame {
                    return userComparison == .orderedAscending
                }

                return lhs.entry.id < rhs.entry.id
            }
            .map(\.entry)
    }

    /// Computes the relevance score for a single entry against `pageURL` (`0` if unmatched).
    public static func score(entry: BitwardenEntrySummary, for pageURL: URL) -> Int {
        guard let context = PageMatchContext(url: pageURL) else {
            return 0
        }
        return score(entry: entry, context: context)
    }

    // MARK: - Private Matching Helpers

    private struct PageMatchContext {
        let host: String
        let domain: String
        let primaryStem: String
        let isIPLiteral: Bool

        init?(url: URL) {
            guard let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let rawHost = url.host else {
                return nil
            }
            let normalizedHost = BitwardenDomainMatcher.normalizeHost(rawHost)
            guard !normalizedHost.isEmpty else {
                return nil
            }
            let domain = DrawerLinkPolicy.registrableDomain(forHost: normalizedHost)
            guard !domain.isEmpty else {
                return nil
            }

            let isIP = normalizedHost.contains(":") || BitwardenDomainMatcher.isIPv4Address(normalizedHost)
            let stem: String
            if let dotIndex = domain.firstIndex(of: ".") {
                stem = String(domain[..<dotIndex])
            } else {
                stem = domain
            }

            self.host = normalizedHost
            self.domain = domain
            self.primaryStem = stem
            self.isIPLiteral = isIP
        }
    }

    private static func score(entry: BitwardenEntrySummary, context: PageMatchContext) -> Int {
        var bestScore = 0

        for rawURI in entry.uris {
            guard let uriHost = extractHost(fromURI: rawURI) else { continue }
            if uriHost == context.host {
                bestScore = max(bestScore, 300)
                break
            }
            let uriDomain = DrawerLinkPolicy.registrableDomain(forHost: uriHost)
            if !uriDomain.isEmpty && uriDomain == context.domain {
                bestScore = max(bestScore, 200)
            }
        }

        if bestScore >= 200 {
            return bestScore
        }

        let lowerName = entry.name.lowercased()
        if lowerName.contains(context.host) || lowerName.contains(context.domain) {
            bestScore = max(bestScore, 120)
        }

        if bestScore < 100 {
            let stemMatches: Bool = {
                guard !context.isIPLiteral, !context.primaryStem.isEmpty else { return false }
                guard context.primaryStem.count >= 3 || allowedShortStems.contains(context.primaryStem) else {
                    return false
                }
                return lowerName.contains(context.primaryStem)
            }()

            let aliasMatches: Bool = {
                guard let aliases = domainAliases[context.domain] else { return false }
                return aliases.contains { lowerName.contains($0) }
            }()

            if stemMatches || aliasMatches {
                bestScore = max(bestScore, 100)
            }
        }

        return bestScore
    }

    private static func extractHost(fromURI rawURI: String) -> String? {
        let trimmed = rawURI.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let parsed = URL(string: trimmed), let scheme = parsed.scheme?.lowercased() {
            if scheme == "http" || scheme == "https" {
                guard let rawHost = parsed.host else { return nil }
                let normalized = normalizeHost(rawHost)
                return normalized.isEmpty ? nil : normalized
            }

            // Reject explicit non-HTTP(S) schemes like `androidapp://`, `mailto:`, `javascript:`.
            // Allow scheme-less `host:port/path` inputs where the character after `:` is a port digit.
            if trimmed.contains("://") {
                return nil
            }
            if let colonIndex = trimmed.firstIndex(of: ":") {
                let afterColon = trimmed.index(after: colonIndex)
                guard afterColon < trimmed.endIndex, trimmed[afterColon].isNumber else {
                    return nil
                }
            }
        }

        if let fallbackURL = URL(string: "https://\(trimmed)"),
           let rawHost = fallbackURL.host {
            let normalized = normalizeHost(rawHost)
            return normalized.isEmpty ? nil : normalized
        }

        return nil
    }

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

/// Generates React/Vue/Angular & same-origin iframe compatible JavaScript autofill payloads.
public enum BitwardenAutofillScript {
    /// Builds a self-executing JavaScript IIFE that safely fills visible login fields
    /// and returns `{ filledUsername: Bool, filledPassword: Bool }`.
    public static func build(username: String, password: String) -> String {
        let usernameLiteral = encodeJavaScriptStringLiteral(username)
        let passwordLiteral = encodeJavaScriptStringLiteral(password)

        return """
        (function() {
          const username = \(usernameLiteral);
          const password = \(passwordLiteral);

          const disallowedTypes = {
            password: true,
            hidden: true,
            search: true,
            checkbox: true,
            radio: true,
            submit: true,
            button: true,
            reset: true,
            file: true,
            image: true,
            range: true,
            color: true
          };

          const allowedUsernameTypes = {
            '': true,
            text: true,
            email: true,
            tel: true,
            username: true
          };

          const usernameHintPattern = /(user|mail|email|login|account|acct|phone|mobile|tel|id|账号|帐号|邮箱|手机|用户名)/i;

          function collectDocuments(rootDoc, visited, out) {
            if (!rootDoc || visited.has(rootDoc)) {
              return;
            }
            visited.add(rootDoc);
            out.push(rootDoc);

            let frames = [];
            try {
              frames = rootDoc.querySelectorAll('iframe');
            } catch (_) {
              frames = [];
            }

            for (let i = 0; i < frames.length; i++) {
              try {
                const childDoc = frames[i].contentDocument;
                if (childDoc) {
                  collectDocuments(childDoc, visited, out);
                }
              } catch (_) {}
            }
          }

          function isVisibleAndEditable(el, win) {
            if (!el || el.disabled || el.readOnly) {
              return false;
            }
            const rawType = (el.getAttribute ? (el.getAttribute('type') || '') : (el.type || '')).toLowerCase().trim();
            if (rawType === 'hidden') {
              return false;
            }
            try {
              if (win && typeof win.getComputedStyle === 'function') {
                const style = win.getComputedStyle(el);
                if (style) {
                  if (style.display === 'none' || style.visibility === 'hidden' || parseFloat(style.opacity) === 0) {
                    return false;
                  }
                }
              }
            } catch (_) {}
            try {
              if (typeof el.getBoundingClientRect === 'function') {
                const rect = el.getBoundingClientRect();
                if (rect && rect.width <= 0 && rect.height <= 0) {
                  return false;
                }
              }
            } catch (_) {}
            return true;
          }

          function isPasswordInput(el, win) {
            if (!el) return false;
            const attrType = (el.getAttribute ? (el.getAttribute('type') || '') : '').toLowerCase().trim();
            const domType = (el.type || '').toLowerCase().trim();
            if (attrType !== 'password' && domType !== 'password') {
              return false;
            }
            return isVisibleAndEditable(el, win);
          }

          function isUsernameCandidate(el, win) {
            if (!el) return false;
            const attrType = (el.getAttribute ? (el.getAttribute('type') || '') : '').toLowerCase().trim();
            const domType = (el.type || 'text').toLowerCase().trim();
            if (disallowedTypes[attrType] || disallowedTypes[domType]) {
              return false;
            }
            if (!allowedUsernameTypes[attrType] && !allowedUsernameTypes[domType]) {
              return false;
            }
            return isVisibleAndEditable(el, win);
          }

          function usernameHintScore(el) {
            let score = 0;
            const attrType = (el.getAttribute ? (el.getAttribute('type') || '') : (el.type || '')).toLowerCase();
            const ac = (el.getAttribute ? (el.getAttribute('autocomplete') || '') : (el.autocomplete || '')).toLowerCase();
            if (ac.indexOf('username') !== -1 || ac.indexOf('email') !== -1) score += 30;
            if (attrType === 'email') score += 20;
            if (attrType === 'tel') score += 10;
            const meta = [
              el.name || '',
              el.id || '',
              el.placeholder || '',
              el.getAttribute ? (el.getAttribute('aria-label') || '') : ''
            ].join(' ');
            if (usernameHintPattern.test(meta)) score += 15;
            return score;
          }

          function pickUsernameNearPassword(doc, win, passwordEl) {
            const scope = passwordEl.form || doc;
            const inputs = Array.prototype.slice.call(scope.querySelectorAll('input'));
            const passwordIndex = inputs.indexOf(passwordEl);

            const preceding = [];
            const following = [];
            for (let i = 0; i < inputs.length; i++) {
              const candidate = inputs[i];
              if (candidate === passwordEl || !isUsernameCandidate(candidate, win)) {
                continue;
              }
              if (passwordIndex === -1 || i < passwordIndex) {
                preceding.push(candidate);
              } else {
                following.push(candidate);
              }
            }

            if (preceding.length > 0) {
              let best = preceding[preceding.length - 1];
              let bestHint = usernameHintScore(best);
              for (let i = preceding.length - 2; i >= 0; i--) {
                const candidateHint = usernameHintScore(preceding[i]);
                if (candidateHint > bestHint) {
                  best = preceding[i];
                  bestHint = candidateHint;
                }
              }
              return best;
            }

            if (passwordEl.form) {
              const docInputs = Array.prototype.slice.call(doc.querySelectorAll('input'));
              const docPasswordIndex = docInputs.indexOf(passwordEl);
              for (let i = docPasswordIndex - 1; i >= 0; i--) {
                if (isUsernameCandidate(docInputs[i], win)) {
                  return docInputs[i];
                }
              }
            }

            return following.length > 0 ? following[0] : null;
          }

          function setNativeValue(el, value, win) {
            try {
              if (typeof el.focus === 'function') {
                el.focus();
              }
            } catch (_) {}

            const proto = win && win.HTMLInputElement && win.HTMLInputElement.prototype;
            const descriptor = proto ? Object.getOwnPropertyDescriptor(proto, 'value') : null;
            if (descriptor && typeof descriptor.set === 'function') {
              descriptor.set.call(el, value);
            } else {
              el.value = value;
            }

            const EventCtor = (win && win.Event) || (typeof Event !== 'undefined' ? Event : null);
            ['input', 'change', 'blur'].forEach(function(eventName) {
              try {
                if (EventCtor && typeof el.dispatchEvent === 'function') {
                  el.dispatchEvent(new EventCtor(eventName, { bubbles: true, cancelable: true }));
                }
              } catch (_) {}
            });
          }

          const docs = [];
          collectDocuments(document, new Set(), docs);

          let filledUsername = false;
          let filledPassword = false;

          for (let d = 0; d < docs.length; d++) {
            const doc = docs[d];
            const win = doc.defaultView || window;
            let allInputs = [];
            try {
              allInputs = Array.prototype.slice.call(doc.querySelectorAll('input'));
            } catch (_) {
              allInputs = [];
            }

            const passwordInputs = allInputs.filter(function(el) {
              return isPasswordInput(el, win);
            });

            if (passwordInputs.length > 0) {
              const targetPassword = passwordInputs[0];
              if (username.length > 0) {
                const targetUsername = pickUsernameNearPassword(doc, win, targetPassword);
                if (targetUsername) {
                  setNativeValue(targetUsername, username, win);
                  filledUsername = true;
                }
              }
              if (password.length > 0) {
                setNativeValue(targetPassword, password, win);
                filledPassword = true;
              }
              break;
            }
          }

          if (!filledPassword && !filledUsername && username.length > 0) {
            let bestDocWin = null;
            let bestCandidate = null;
            let bestScore = -1;

            for (let d = 0; d < docs.length; d++) {
              const doc = docs[d];
              const win = doc.defaultView || window;
              let allInputs = [];
              try {
                allInputs = Array.prototype.slice.call(doc.querySelectorAll('input'));
              } catch (_) {
                allInputs = [];
              }

              for (let i = 0; i < allInputs.length; i++) {
                const candidate = allInputs[i];
                if (!isUsernameCandidate(candidate, win)) {
                  continue;
                }
                const score = usernameHintScore(candidate);
                if (score > bestScore) {
                  bestScore = score;
                  bestCandidate = candidate;
                  bestDocWin = win;
                }
              }
            }

            if (bestCandidate && bestScore > 0) {
              setNativeValue(bestCandidate, username, bestDocWin);
              filledUsername = true;
            }
          }

          return {
            filledUsername: Boolean(filledUsername),
            filledPassword: Boolean(filledPassword)
          };
        })();
        """
    }

    /// Safely encodes any Swift `String` as a JavaScript string literal via `JSONEncoder`,
    /// additionally escaping U+2028/U+2029 and `</` sequences so the payload is immune to
    /// quotes, backslashes, `</script>`, newlines, and Unicode edge cases.
    private static func encodeJavaScriptStringLiteral(_ value: String) -> String {
        let encoder = JSONEncoder()
        guard let encodedData = try? encoder.encode(value),
              var literal = String(data: encodedData, encoding: .utf8) else {
            return "\"\""
        }
        literal = literal
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
            .replacingOccurrences(of: "</", with: "<\\/")
        return literal
    }
}
