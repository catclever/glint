import CryptoKit
import Foundation

/// Screen edge where the Mode B persistent tool drawer docks.
public enum GlintDrawerEdge: String, Codable, Equatable, Sendable {
    case left
    case right
}

/// Configuration for the system-wide global link picker (`Fn + Click` -> Velja prompt).
public struct GlobalLinkPickerConfig: Codable, Equatable, Sendable {
    public static let defaultIntentGraceSeconds: Double = 3.0

    public let enabled: Bool
    public let modifier: String
    public let sanitizeURL: Bool
    public let promptAccessibilityOnLaunch: Bool
    public let intentGraceSeconds: Double

    public static let `default` = GlobalLinkPickerConfig()

    public init(
        enabled: Bool = true,
        modifier: String = "fn",
        sanitizeURL: Bool = true,
        promptAccessibilityOnLaunch: Bool = true,
        intentGraceSeconds: Double = GlobalLinkPickerConfig.defaultIntentGraceSeconds
    ) {
        self.enabled = enabled
        let trimmedModifier = modifier.trimmingCharacters(in: .whitespacesAndNewlines)
        self.modifier = trimmedModifier.isEmpty ? "fn" : trimmedModifier
        self.sanitizeURL = sanitizeURL
        self.promptAccessibilityOnLaunch = promptAccessibilityOnLaunch
        self.intentGraceSeconds = GlobalLinkPickerPolicy.normalizedIntentGraceSeconds(intentGraceSeconds)
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case modifier
        case sanitizeURL
        case promptAccessibilityOnLaunch
        case intentGraceSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        let rawModifier = try container.decodeIfPresent(String.self, forKey: .modifier)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.modifier = (rawModifier?.isEmpty == false) ? rawModifier! : "fn"
        self.sanitizeURL = try container.decodeIfPresent(Bool.self, forKey: .sanitizeURL) ?? true
        self.promptAccessibilityOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .promptAccessibilityOnLaunch) ?? true
        let rawIntentGrace = try container.decodeIfPresent(Double.self, forKey: .intentGraceSeconds)
            ?? Self.defaultIntentGraceSeconds
        self.intentGraceSeconds = GlobalLinkPickerPolicy.normalizedIntentGraceSeconds(rawIntentGrace)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(modifier, forKey: .modifier)
        try container.encode(sanitizeURL, forKey: .sanitizeURL)
        try container.encode(promptAccessibilityOnLaunch, forKey: .promptAccessibilityOnLaunch)
        try container.encode(intentGraceSeconds, forKey: .intentGraceSeconds)
    }
}

/// Configuration for a single tool inside a Mode B deck.
public struct GlintToolConfig: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let url: String
    public let icon: String?
    public let profile: String?
    public let pinned: Bool
    public let hibernateAfterMinutes: Int

    public init(
        id: String,
        name: String,
        url: String,
        icon: String? = nil,
        profile: String? = nil,
        pinned: Bool = false,
        hibernateAfterMinutes: Int = 5
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.icon = icon
        self.profile = profile
        self.pinned = pinned
        self.hibernateAfterMinutes = hibernateAfterMinutes
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case url
        case icon
        case profile
        case pinned
        case hibernateAfterMinutes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.url = try container.decode(String.self, forKey: .url)
        self.icon = try container.decodeIfPresent(String.self, forKey: .icon)
        self.profile = try container.decodeIfPresent(String.self, forKey: .profile)
        self.pinned = try container.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        self.hibernateAfterMinutes = try container.decodeIfPresent(Int.self, forKey: .hibernateAfterMinutes) ?? 5
    }

    /// Resolves `url` into a validated `http`/`https` `URL` (with non-empty host) or a non-empty `data:` `URL`,
    /// trimming whitespace and unwrapping Markdown links of the form `[label](inner)`.
    public var resolvedURL: URL? {
        var candidate = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.hasPrefix("["),
           candidate.hasSuffix(")"),
           let separatorRange = candidate.range(of: "]("),
           separatorRange.lowerBound > candidate.startIndex {
            let inner = candidate[separatorRange.upperBound ..< candidate.index(before: candidate.endIndex)]
            candidate = inner.trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.hasPrefix("<"), candidate.hasSuffix(">"), candidate.count >= 2 {
                candidate = String(candidate.dropFirst().dropLast())
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        guard !candidate.isEmpty else {
            return nil
        }

        if candidate.lowercased().hasPrefix("data:") {
            let afterScheme = candidate.dropFirst(5)
            guard !afterScheme.isEmpty,
                  let commaIndex = afterScheme.firstIndex(of: ","),
                  afterScheme.index(after: commaIndex) < afterScheme.endIndex else {
                return nil
            }
            return URL(string: candidate)
        }

        guard let parsed = URL(string: candidate),
              let components = URLComponents(url: parsed, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty else {
            return nil
        }
        return parsed
    }
}

/// Configuration for a Mode B deck (vertical category of tools).
public struct GlintDeckConfig: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let icon: String
    public let tools: [GlintToolConfig]

    public init(
        id: String,
        name: String,
        icon: String = "tray.full.fill",
        tools: [GlintToolConfig]
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.tools = tools
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case icon
        case tools
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        let decodedIcon = try container.decodeIfPresent(String.self, forKey: .icon)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.icon = (decodedIcon?.isEmpty == false) ? decodedIcon! : "tray.full.fill"
        self.tools = try container.decodeIfPresent([GlintToolConfig].self, forKey: .tools) ?? []
    }
}

/// Top-level runtime configuration loaded from `~/.config/glint/config.json`.
public struct GlintConfig: Codable, Equatable, Sendable {
    public let proxyUrl: String?
    public let mainBrowserBundleId: String
    public let drawerEdge: GlintDrawerEdge
    public let directToMainBrowserDomains: [String]
    public let authenticatedDomains: [String]
    public let routeZenPinnedToMainBrowser: Bool
    public let routeRegisteredToolsToModeB: Bool
    public let globalLinkPicker: GlobalLinkPickerConfig
    public let decks: [GlintDeckConfig]

    public static let defaultDirectDomains: [String] = [
        "github.com",
        "linear.app"
    ]

    public static let defaultMailDeck = GlintDeckConfig(
        id: "mail",
        name: "邮箱",
        icon: "envelope.fill",
        tools: [
            GlintToolConfig(
                id: "gmail",
                name: "Gmail",
                url: "https://mail.google.com",
                icon: "envelope.badge.fill",
                profile: nil,
                pinned: false,
                hibernateAfterMinutes: 5
            ),
            GlintToolConfig(
                id: "163vip",
                name: "163 VIP",
                url: "https://vip.163.com",
                icon: "envelope.fill",
                profile: nil,
                pinned: false,
                hibernateAfterMinutes: 5
            ),
            GlintToolConfig(
                id: "163",
                name: "163",
                url: "https://mail.163.com",
                icon: "envelope",
                profile: nil,
                pinned: false,
                hibernateAfterMinutes: 5
            ),
            GlintToolConfig(
                id: "qqmail",
                name: "QQ 邮箱",
                url: "https://mail.qq.com",
                icon: "paperplane.fill",
                profile: nil,
                pinned: false,
                hibernateAfterMinutes: 5
            ),
            GlintToolConfig(
                id: "aliyun",
                name: "阿里企业邮",
                url: "https://qiye.aliyun.com",
                icon: "building.2.fill",
                profile: nil,
                pinned: false,
                hibernateAfterMinutes: 5
            )
        ]
    )

    public static let `default` = GlintConfig(
        proxyUrl: nil,
        mainBrowserBundleId: BrowserHandoff.defaultMainBrowserBundleID,
        drawerEdge: .right,
        directToMainBrowserDomains: defaultDirectDomains,
        authenticatedDomains: [],
        routeZenPinnedToMainBrowser: true,
        routeRegisteredToolsToModeB: true,
        globalLinkPicker: GlobalLinkPickerConfig(),
        decks: [defaultMailDeck]
    )

    public init(
        proxyUrl: String? = nil,
        mainBrowserBundleId: String = BrowserHandoff.defaultMainBrowserBundleID,
        drawerEdge: GlintDrawerEdge = .right,
        directToMainBrowserDomains: [String] = GlintConfig.defaultDirectDomains,
        authenticatedDomains: [String] = [],
        routeZenPinnedToMainBrowser: Bool = true,
        routeRegisteredToolsToModeB: Bool = true,
        globalLinkPicker: GlobalLinkPickerConfig = GlobalLinkPickerConfig(),
        decks: [GlintDeckConfig] = [GlintConfig.defaultMailDeck]
    ) {
        self.proxyUrl = proxyUrl
        let trimmedBundleID = mainBrowserBundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.mainBrowserBundleId = trimmedBundleID.isEmpty ? BrowserHandoff.defaultMainBrowserBundleID : trimmedBundleID
        self.drawerEdge = drawerEdge
        self.directToMainBrowserDomains = directToMainBrowserDomains
        self.authenticatedDomains = authenticatedDomains
        self.routeZenPinnedToMainBrowser = routeZenPinnedToMainBrowser
        self.routeRegisteredToolsToModeB = routeRegisteredToolsToModeB
        self.globalLinkPicker = globalLinkPicker
        self.decks = decks.isEmpty ? [Self.defaultMailDeck] : decks
    }

    private enum CodingKeys: String, CodingKey {
        case proxyUrl
        case mainBrowserBundleId
        case drawerEdge
        case drawerWindow
        case directToMainBrowserDomains
        case authenticatedDomains
        case routeZenPinnedToMainBrowser
        case routeRegisteredToolsToModeB
        case globalLinkPicker
        case decks
    }

    private struct DrawerWindowCompat: Decodable {
        let edge: GlintDrawerEdge?
    }

    private struct PartialProxyFallback: Decodable {
        let proxyUrl: String?
        let mainBrowserBundleId: String?
        let drawerEdge: GlintDrawerEdge?
        let drawerWindow: DrawerWindowCompat?
        let directToMainBrowserDomains: [String]?
        let authenticatedDomains: [String]?
        let routeZenPinnedToMainBrowser: Bool?
        let routeRegisteredToolsToModeB: Bool?
        let globalLinkPicker: GlobalLinkPickerConfig?
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        let rawProxy = try container.decodeIfPresent(String.self, forKey: .proxyUrl)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.proxyUrl = (rawProxy?.isEmpty == false) ? rawProxy : nil

        let rawBundleID = try container.decodeIfPresent(String.self, forKey: .mainBrowserBundleId)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.mainBrowserBundleId = (rawBundleID?.isEmpty == false)
            ? rawBundleID!
            : BrowserHandoff.defaultMainBrowserBundleID

        let directEdge = try container.decodeIfPresent(GlintDrawerEdge.self, forKey: .drawerEdge)
        let nestedEdge = try container.decodeIfPresent(DrawerWindowCompat.self, forKey: .drawerWindow)?.edge
        self.drawerEdge = directEdge ?? nestedEdge ?? .right

        if let decodedDomains = try container.decodeIfPresent([String].self, forKey: .directToMainBrowserDomains) {
            self.directToMainBrowserDomains = decodedDomains
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            self.directToMainBrowserDomains = Self.defaultDirectDomains
        }

        if let decodedAuthDomains = try container.decodeIfPresent([String].self, forKey: .authenticatedDomains) {
            self.authenticatedDomains = decodedAuthDomains
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            self.authenticatedDomains = []
        }

        self.routeZenPinnedToMainBrowser = try container.decodeIfPresent(Bool.self, forKey: .routeZenPinnedToMainBrowser) ?? true
        self.routeRegisteredToolsToModeB = try container.decodeIfPresent(Bool.self, forKey: .routeRegisteredToolsToModeB) ?? true
        self.globalLinkPicker = try container.decodeIfPresent(GlobalLinkPickerConfig.self, forKey: .globalLinkPicker)
            ?? GlobalLinkPickerConfig()

        let decodedDecks = try container.decodeIfPresent([GlintDeckConfig].self, forKey: .decks) ?? []
        self.decks = decodedDecks.isEmpty ? [Self.defaultMailDeck] : decodedDecks
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(proxyUrl, forKey: .proxyUrl)
        try container.encode(mainBrowserBundleId, forKey: .mainBrowserBundleId)
        try container.encode(drawerEdge, forKey: .drawerEdge)
        try container.encode(directToMainBrowserDomains, forKey: .directToMainBrowserDomains)
        try container.encode(authenticatedDomains, forKey: .authenticatedDomains)
        try container.encode(routeZenPinnedToMainBrowser, forKey: .routeZenPinnedToMainBrowser)
        try container.encode(routeRegisteredToolsToModeB, forKey: .routeRegisteredToolsToModeB)
        try container.encode(globalLinkPicker, forKey: .globalLinkPicker)
        try container.encode(decks, forKey: .decks)
    }

    /// Strictly decodes a `GlintConfig` from JSON `Data`, applying defaults for omitted optional keys.
    public static func decode(from data: Data) throws -> GlintConfig {
        try JSONDecoder().decode(GlintConfig.self, from: data)
    }

    /// Loads `GlintConfig` from `configFileURL`, cleanly returning `.default` when missing or unreadable,
    /// and preserving partial top-level settings (such as `proxyUrl` and `authenticatedDomains`) when `decks` or other blocks fail to decode.
    public static func load(from configFileURL: URL? = ProxySettings.defaultConfigFileURL()) -> GlintConfig {
        guard let url = configFileURL,
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return .default
        }

        if let decoded = try? decode(from: data) {
            return decoded
        }

        if let partial = try? JSONDecoder().decode(PartialProxyFallback.self, from: data) {
            let trimmedProxy = partial.proxyUrl?.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedBundle = partial.mainBrowserBundleId?.trimmingCharacters(in: .whitespacesAndNewlines)
            return GlintConfig(
                proxyUrl: (trimmedProxy?.isEmpty == false) ? trimmedProxy : nil,
                mainBrowserBundleId: (trimmedBundle?.isEmpty == false)
                    ? trimmedBundle!
                    : BrowserHandoff.defaultMainBrowserBundleID,
                drawerEdge: partial.drawerEdge ?? partial.drawerWindow?.edge ?? .right,
                directToMainBrowserDomains: partial.directToMainBrowserDomains?
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty } ?? defaultDirectDomains,
                authenticatedDomains: partial.authenticatedDomains?
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty } ?? [],
                routeZenPinnedToMainBrowser: partial.routeZenPinnedToMainBrowser ?? true,
                routeRegisteredToolsToModeB: partial.routeRegisteredToolsToModeB ?? true,
                globalLinkPicker: partial.globalLinkPicker ?? GlobalLinkPickerConfig(),
                decks: [defaultMailDeck]
            )
        }

        return .default
    }
}

/// Deterministic `WKWebsiteDataStore` profile identifier mapping for Mode B cookie/session isolation.
public enum GlintProfileStore {
    /// Fixed UUID for the shared default profile used by Mode A Peek and un-isolated Mode B tools.
    public static let sharedDataStoreUUID = UUID(uuidString: "9A6C4B50-3E2D-4F81-9C1B-5F0D8E7A1001")!

    /// Trims whitespace/newlines and returns `nil` when empty or `"default"` / `"shared"` (case-insensitive).
    public static func normalizedProfileName(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        let lowered = trimmed.lowercased()
        if lowered == "default" || lowered == "shared" {
            return nil
        }
        return trimmed
    }

    /// Maps a profile name deterministically to an RFC 4122 UUID suitable for `WKWebsiteDataStore(forIdentifier:)`.
    public static func dataStoreUUID(forProfile raw: String?) -> UUID {
        guard let name = normalizedProfileName(raw) else {
            return sharedDataStoreUUID
        }
        let digest = SHA256.hash(data: Data("glint.profile.\(name.lowercased())".utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let uuidBytes: uuid_t = (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        )
        return UUID(uuid: uuidBytes)
    }
}

/// Runtime override for a tool's `WKWebsiteDataStore` profile assignment.
public enum ProfileOverride: Codable, Equatable, Sendable {
    case inherit
    case shared
    case isolated(String)
}

/// Persisted runtime overrides for an individual Mode B tool, layered over `GlintToolConfig`.
public struct ToolRuntimeOverride: Codable, Equatable, Sendable {
    public var pinned: Bool?
    public var hibernateAfterMinutes: Int?
    public var profileOverride: ProfileOverride?

    public init(
        pinned: Bool? = nil,
        hibernateAfterMinutes: Int? = nil,
        profileOverride: ProfileOverride? = nil
    ) {
        self.pinned = pinned
        self.hibernateAfterMinutes = hibernateAfterMinutes
        self.profileOverride = profileOverride
    }

    fileprivate var isEmpty: Bool {
        pinned == nil && hibernateAfterMinutes == nil && profileOverride == nil
    }
}

/// Fully resolved runtime configuration for a Mode B tool after applying `ToolOverridePreferences`.
public struct EffectiveToolSettings: Equatable, Sendable {
    public let pinned: Bool
    public let hibernateAfterMinutes: Int
    public let resolvedProfileName: String?
    public let dataStoreUUID: UUID
    public let profileDisplayLabel: String

    public init(
        pinned: Bool,
        hibernateAfterMinutes: Int,
        resolvedProfileName: String?,
        dataStoreUUID: UUID,
        profileDisplayLabel: String
    ) {
        self.pinned = pinned
        self.hibernateAfterMinutes = hibernateAfterMinutes
        self.resolvedProfileName = resolvedProfileName
        self.dataStoreUUID = dataStoreUUID
        self.profileDisplayLabel = profileDisplayLabel
    }
}

/// Stores per-tool Mode B runtime overrides (`pinned`, hibernation timeout, and profile isolation) in `UserDefaults`.
///
/// Marked `@unchecked Sendable` because `UserDefaults` is documented thread-safe by Apple and all read-modify-write
/// operations on the serialized override dictionary are synchronized via `NSLock`.
public final class ToolOverridePreferences: @unchecked Sendable {
    public static let overridesStorageKey = "glint.modeB.toolOverrides.v1"
    public static let customProfilesStorageKey = "glint.modeB.customProfiles.v1"

    private let userDefaults: UserDefaults
    private let lock = NSLock()

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    /// Returns stored runtime overrides for `toolID`, or an empty `ToolRuntimeOverride` if none exist.
    public func override(for toolID: String) -> ToolRuntimeOverride {
        lock.lock()
        defer { lock.unlock() }
        return loadOverridesLocked()[toolID] ?? ToolRuntimeOverride()
    }

    /// Sets or clears the runtime `pinned` override for `toolID`.
    public func setPinned(_ pinned: Bool?, for toolID: String) {
        mutateOverride(for: toolID) { entry in
            entry.pinned = pinned
        }
    }

    /// Sets or clears the runtime `hibernateAfterMinutes` override for `toolID` (`<= 0` disables hibernation).
    public func setHibernateAfterMinutes(_ minutes: Int?, for toolID: String) {
        mutateOverride(for: toolID) { entry in
            entry.hibernateAfterMinutes = minutes
        }
    }

    /// Sets or clears the runtime `profileOverride` for `toolID`.
    public func setProfileOverride(_ override: ProfileOverride?, for toolID: String) {
        let normalizedOverride: ProfileOverride?
        switch override {
        case .none:
            normalizedOverride = nil
        case .some(.inherit):
            normalizedOverride = .inherit
        case .some(.shared):
            normalizedOverride = .shared
        case .some(.isolated(let rawName)):
            if let normalized = GlintProfileStore.normalizedProfileName(rawName) {
                normalizedOverride = .isolated(normalized)
            } else {
                let lowered = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                normalizedOverride = (lowered == "default" || lowered == "shared") ? .shared : nil
            }
        }

        mutateOverride(for: toolID) { entry in
            entry.profileOverride = normalizedOverride
        }
    }

    /// Registers a named isolated profile in `UserDefaults` so it remains selectable in profile menus.
    public func addCustomProfile(_ name: String) {
        guard let normalized = GlintProfileStore.normalizedProfileName(name) else {
            return
        }
        lock.lock()
        defer { lock.unlock() }

        var profiles = loadCustomProfilesLocked()
        if !profiles.contains(where: { $0.caseInsensitiveCompare(normalized) == .orderedSame }) {
            profiles.append(normalized)
            userDefaults.set(profiles, forKey: Self.customProfilesStorageKey)
        }
    }

    /// Returns the sorted, case-insensitively deduplicated list of isolated profile names across
    /// `config` tools, stored `.isolated(name)` overrides, and persisted custom profiles.
    public func availableProfileNames(config: GlintConfig) -> [String] {
        lock.lock()
        let overrides = loadOverridesLocked()
        let customProfiles = loadCustomProfilesLocked()
        lock.unlock()

        var seenByLowercase: [String: String] = [:]

        func insertIfValid(_ raw: String?) {
            guard let normalized = GlintProfileStore.normalizedProfileName(raw) else {
                return
            }
            let key = normalized.lowercased()
            if seenByLowercase[key] == nil {
                seenByLowercase[key] = normalized
            }
        }

        for deck in config.decks {
            for tool in deck.tools {
                insertIfValid(tool.profile)
            }
        }

        for entry in overrides.values {
            if case .isolated(let name) = entry.profileOverride {
                insertIfValid(name)
            }
        }

        for name in customProfiles {
            insertIfValid(name)
        }

        return seenByLowercase.values.sorted {
            let cmp = $0.localizedCaseInsensitiveCompare($1)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return $0 < $1
        }
    }

    /// Computes effective settings for `tool` by layering stored runtime overrides on top of `GlintToolConfig`.
    public func effectiveSettings(for tool: GlintToolConfig) -> EffectiveToolSettings {
        let runtime = override(for: tool.id)

        let pinned = runtime.pinned ?? tool.pinned
        let hibernateAfterMinutes = runtime.hibernateAfterMinutes ?? tool.hibernateAfterMinutes

        let rawProfile: String?
        switch runtime.profileOverride ?? .inherit {
        case .inherit:
            rawProfile = tool.profile
        case .shared:
            rawProfile = nil
        case .isolated(let customName):
            rawProfile = customName
        }

        let resolvedProfileName = GlintProfileStore.normalizedProfileName(rawProfile)
        let dataStoreUUID = GlintProfileStore.dataStoreUUID(forProfile: resolvedProfileName)
        let profileDisplayLabel = resolvedProfileName ?? "默认共享"

        return EffectiveToolSettings(
            pinned: pinned,
            hibernateAfterMinutes: hibernateAfterMinutes,
            resolvedProfileName: resolvedProfileName,
            dataStoreUUID: dataStoreUUID,
            profileDisplayLabel: profileDisplayLabel
        )
    }

    // MARK: - Private Locked Persistence Helpers

    private func mutateOverride(for toolID: String, _ transform: (inout ToolRuntimeOverride) -> Void) {
        lock.lock()
        defer { lock.unlock() }

        var all = loadOverridesLocked()
        var current = all[toolID] ?? ToolRuntimeOverride()
        transform(&current)
        if current.isEmpty {
            all.removeValue(forKey: toolID)
        } else {
            all[toolID] = current
        }
        saveOverridesLocked(all)
    }

    private func loadOverridesLocked() -> [String: ToolRuntimeOverride] {
        guard let data = userDefaults.data(forKey: Self.overridesStorageKey),
              let decoded = try? JSONDecoder().decode([String: ToolRuntimeOverride].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveOverridesLocked(_ overrides: [String: ToolRuntimeOverride]) {
        if overrides.isEmpty {
            userDefaults.removeObject(forKey: Self.overridesStorageKey)
            return
        }
        if let data = try? JSONEncoder().encode(overrides) {
            userDefaults.set(data, forKey: Self.overridesStorageKey)
        }
    }

    private func loadCustomProfilesLocked() -> [String] {
        userDefaults.stringArray(forKey: Self.customProfilesStorageKey) ?? []
    }
}
