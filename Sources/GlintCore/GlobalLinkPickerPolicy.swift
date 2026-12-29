import CoreGraphics
import Foundation

/// Parsed modifier chord for activating the global link picker.
public struct GlobalLinkPickerModifierSet: OptionSet, Equatable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let fn = GlobalLinkPickerModifierSet(rawValue: 1 << 0)
    public static let option = GlobalLinkPickerModifierSet(rawValue: 1 << 1)
    public static let control = GlobalLinkPickerModifierSet(rawValue: 1 << 2)
    public static let shift = GlobalLinkPickerModifierSet(rawValue: 1 << 3)
    public static let command = GlobalLinkPickerModifierSet(rawValue: 1 << 4)

    /// Equivalent `CGEventFlags` bitmask for the configured modifier set.
    public var cgEventFlags: CGEventFlags {
        var flags = CGEventFlags()
        if contains(.fn) {
            flags.insert(.maskSecondaryFn)
        }
        if contains(.option) {
            flags.insert(.maskAlternate)
        }
        if contains(.control) {
            flags.insert(.maskControl)
        }
        if contains(.shift) {
            flags.insert(.maskShift)
        }
        if contains(.command) {
            flags.insert(.maskCommand)
        }
        return flags
    }

    /// Parses a `+`-separated case-insensitive modifier specification (e.g. `"fn"`, `"option+shift"`),
    /// safely falling back to `.fn` if empty or containing any invalid token.
    public static func parse(_ raw: String) -> GlobalLinkPickerModifierSet {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .fn
        }

        let parts = trimmed.split(separator: "+", omittingEmptySubsequences: false)
        var parsed = GlobalLinkPickerModifierSet()

        for part in parts {
            let token = part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch token {
            case "fn", "function":
                parsed.insert(.fn)
            case "option", "opt", "alt":
                parsed.insert(.option)
            case "control", "ctrl":
                parsed.insert(.control)
            case "shift":
                parsed.insert(.shift)
            case "command", "cmd":
                parsed.insert(.command)
            default:
                return .fn
            }
        }

        return parsed.isEmpty ? .fn : parsed
    }
}

/// Accessibility pre-warming strategy required for an external application's web/link tree.
public enum GlobalLinkPickerAXPrewarmMode: Equatable, Sendable {
    /// Native AppKit/WebKit apps generally expose `AXLink` elements without extra activation flags.
    case none
    /// Gecko-based browsers (Zen, Firefox) require `AXEnhancedUserInterface` to expose link nodes reliably.
    case enhancedUserInterfaceOnly
    /// Chromium & Electron applications require both `AXEnhancedUserInterface` and `AXManualAccessibility`.
    case chromiumAndElectron

    /// Whether `AXEnhancedUserInterface` should be set to `true` asynchronously when activated.
    public var enablesEnhancedUserInterface: Bool {
        self != .none
    }

    /// Whether `AXManualAccessibility` should also be set to `true` asynchronously when activated.
    public var enablesManualAccessibility: Bool {
        self == .chromiumAndElectron
    }
}

/// Pure, `Sendable` decision logic backing `GlobalLinkPickerMonitor`.
public enum GlobalLinkPickerPolicy: Sendable {
    /// Modifier flags evaluated during click interception; ignores hardware flags such as
    /// `.maskNumericPad`, `.maskAlphaShift`, and `.maskNonCoalesced`.
    public static let relevantModifierMask: CGEventFlags = [
        .maskSecondaryFn,
        .maskAlternate,
        .maskControl,
        .maskShift,
        .maskCommand
    ]

    /// Container/document Accessibility roles that represent a page or window boundary where
    /// parent traversal must stop so page-level `AXURL` attributes are never mistaken for links.
    public static let boundaryStopAXRoles: Set<String> = [
        "AXWebArea",
        "AXWindow",
        "AXApplication",
        "AXScrollArea",
        "AXSplitGroup",
        "AXTabGroup",
        "AXToolbar",
        "AXMenuBar",
        "AXDockItem",
        "AXSheet",
        "AXDrawer",
        "AXPopover"
    ]

    /// Text-input roles that should not be treated directly as hyperlinks via `AXURL`.
    public static let nonLinkInputAXRoles: Set<String> = [
        "AXTextField",
        "AXTextArea",
        "AXComboBox",
        "AXSearchField"
    ]

    private static let chromiumAndElectronExactOrDottedBundleIDs: [String] = [
        "com.google.chrome",
        "org.chromium.chromium",
        "company.thebrowser.browser",
        "company.thebrowser.dia",
        "com.microsoft.edgemac",
        "com.brave.browser",
        "com.vivaldi.vivaldi",
        "com.operasoftware.opera",
        "com.operasoftware.operagx",
        "com.operasoftware.operanext",
        "com.operasoftware.operadeveloper",
        "com.tinyspeck.slackmacgap",
        "com.hnc.discord",
        "com.hnc.discordptb",
        "com.hnc.discordcanary",
        "com.microsoft.vscode",
        "com.microsoft.vscodeinsiders",
        "com.vscodium",
        "com.todesktop.230313mzl4w4u92",
        "notion.id",
        "com.notion.id",
        "com.linear",
        "md.obsidian",
        "com.figma.desktop",
        "com.postmanlabs.mac",
        "com.spotify.client",
        "com.electron",
        "org.electron"
    ]

    /// Parses a modifier specification string (e.g. `"fn"`, `"option+shift"`) into `CGEventFlags`,
    /// falling back to `.maskSecondaryFn` if empty or invalid.
    public static func parseModifierSpec(_ raw: String) -> CGEventFlags {
        GlobalLinkPickerModifierSet.parse(raw).cgEventFlags
    }

    /// Returns `true` when `flags` (masked to `relevantModifierMask`) exactly matches `required`,
    /// ignoring `.maskNumericPad`, `.maskAlphaShift`, etc., while rejecting unwanted extra modifiers.
    public static func matchesModifierFlags(_ flags: CGEventFlags, required: CGEventFlags) -> Bool {
        let normalizedRequired = required.intersection(relevantModifierMask)
        guard !normalizedRequired.isEmpty else {
            return false
        }
        return flags.intersection(relevantModifierMask) == normalizedRequired
    }

    /// Normalizes a configured `Fn+Click` intent grace window duration in seconds.
    /// Returns `0.0` for non-finite (`NaN`, `±inf`) or non-positive values; otherwise returns `raw`.
    public static func normalizedIntentGraceSeconds(_ raw: Double) -> Double {
        guard raw.isFinite, raw > 0.0 else {
            return 0.0
        }
        return raw
    }

    /// Returns `true` when an unmatched `Fn+Click` intent recorded `elapsed` ago is still active
    /// inside the configured grace window (`graceSeconds`).
    public static func isClickIntentActive(elapsed: Duration, graceSeconds: Double) -> Bool {
        let normalized = normalizedIntentGraceSeconds(graceSeconds)
        guard normalized > 0.0, elapsed >= .zero else {
            return false
        }
        return elapsed <= .seconds(normalized)
    }

    /// Returns `false` when the target process is Glint itself or Velja (preventing interception loops
    /// and letting Glint's built-in `WKNavigationDelegate` handle clicks inside Mode A / Mode B).
    public static func isEligibleTargetProcess(
        pid: Int32,
        selfPID: Int32,
        bundleIdentifier: String?
    ) -> Bool {
        guard pid != selfPID else {
            return false
        }

        if let normalizedBundleID = bundleIdentifier?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           !normalizedBundleID.isEmpty {
            if normalizedBundleID == BrowserHandoff.glintBundleID.lowercased()
                || normalizedBundleID == BrowserHandoff.veljaBundleID.lowercased() {
                return false
            }
        }

        return true
    }

    /// Extracts a validated `http`/`https` `URL` (with a non-empty host) from a raw Accessibility attribute value
    /// (`URL`, `NSURL`, `String`, or `NSString`), optionally stripping tracking query parameters via `URLRouter.sanitize`.
    public static func extractEligibleWebURL(from rawValue: Any?, sanitize: Bool) -> URL? {
        guard let rawValue else {
            return nil
        }

        let candidateURL: URL?
        switch rawValue {
        case let url as URL:
            candidateURL = url
        case let nsURL as NSURL:
            candidateURL = nsURL as URL
        case let string as String:
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            candidateURL = trimmed.isEmpty ? nil : URL(string: trimmed)
        case let nsString as NSString:
            let trimmed = (nsString as String).trimmingCharacters(in: .whitespacesAndNewlines)
            candidateURL = trimmed.isEmpty ? nil : URL(string: trimmed)
        default:
            candidateURL = nil
        }

        guard let parsed = candidateURL,
              let components = URLComponents(url: parsed, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty else {
            return nil
        }

        return sanitize ? URLRouter.sanitize(parsed) : parsed
    }

    /// Classifies an application bundle identifier to determine which Accessibility flags must be pre-warmed
    /// upon activation so first-click link resolution inside non-native DOM trees stays fast.
    public static func axPrewarmMode(for bundleIdentifier: String?) -> GlobalLinkPickerAXPrewarmMode {
        guard let normalized = bundleIdentifier?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !normalized.isEmpty else {
            return .none
        }

        if normalized == "app.zen-browser"
            || normalized.hasPrefix("app.zen-browser.")
            || normalized.hasPrefix("org.mozilla.firefox")
            || normalized == "org.mozilla.nightly"
            || normalized.hasPrefix("org.mozilla.nightly.") {
            return .enhancedUserInterfaceOnly
        }

        for candidate in chromiumAndElectronExactOrDottedBundleIDs {
            if normalized == candidate || normalized.hasPrefix("\(candidate).") {
                return .chromiumAndElectron
            }
        }

        return .none
    }

    /// Returns `true` when parent-chain link traversal should stop at `role` (e.g. `AXWebArea`, `AXWindow`).
    public static func shouldStopAncestorWalk(atRole role: String?) -> Bool {
        guard let role else { return false }
        return boundaryStopAXRoles.contains(role)
    }

    /// Returns `true` when an element with `role` (other than `AXLink`) may provide a fallback `AXURL`
    /// without risk of pulling an unlinked `AXImage` `src` or a page/input container URL.
    public static func canUseDirectURLFallback(forRole role: String?) -> Bool {
        guard let role, !role.isEmpty else {
            return false
        }
        if role == "AXImage"
            || boundaryStopAXRoles.contains(role)
            || nonLinkInputAXRoles.contains(role) {
            return false
        }
        return true
    }
}
