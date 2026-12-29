import AppKit
import Foundation

/// Centralized design tokens and pure geometry/URL-presentation helpers for Glint.
public enum GlintTheme {

    // MARK: - Color Tokens

    /// Primary Accent — Ion Cyan (`#2DD4BF`, `rgb(45, 212, 191)`).
    public static var ionCyan: NSColor {
        NSColor(srgbRed: 45.0 / 255.0, green: 212.0 / 255.0, blue: 191.0 / 255.0, alpha: 1.0)
    }

    /// Mode A 1pt glowing border — Ion Cyan at 35% opacity.
    public static var ionCyanBorder: NSColor {
        NSColor(srgbRed: 45.0 / 255.0, green: 212.0 / 255.0, blue: 191.0 / 255.0, alpha: 0.35)
    }

    /// Keep-Alive Accent — Pulse Amber (`#F59E0B`, `rgb(245, 158, 11)`).
    public static var pulseAmber: NSColor {
        NSColor(srgbRed: 245.0 / 255.0, green: 158.0 / 255.0, blue: 11.0 / 255.0, alpha: 1.0)
    }

    /// Mode B Keep-Alive / Drawer Accent Border — Pulse Amber at 38% opacity.
    public static var pulseAmberBorder: NSColor {
        NSColor(srgbRed: 245.0 / 255.0, green: 158.0 / 255.0, blue: 11.0 / 255.0, alpha: 0.38)
    }

    /// Alert / Unread Badge — Signal Coral (`#EF4444`, `rgb(239, 68, 68)`).
    public static var signalCoral: NSColor {
        NSColor(srgbRed: 239.0 / 255.0, green: 68.0 / 255.0, blue: 68.0 / 255.0, alpha: 1.0)
    }

    /// Window Chrome Surface — Obsidian Glass (`#0F172A` @ 78% opacity).
    public static var obsidianSurface: NSColor {
        NSColor(srgbRed: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0, alpha: 0.78)
    }

    // MARK: - Layout & Metric Constants

    /// Continuous window corner radius (`14pt`).
    public static let cornerRadius: CGFloat = 14.0

    /// Minimal Mode A top status bar height (`28pt`).
    public static let peekHeaderHeight: CGFloat = 28.0

    /// Mode A loading progress line height (`1.5pt`).
    public static let progressBarHeight: CGFloat = 1.5

    /// Default Mode A transient peek window size (`800 × 540`).
    public static let defaultPeekSize = NSSize(width: 800.0, height: 540.0)

    /// Minimum resizable Mode A transient peek window size (`520 × 380`).
    public static let minPeekSize = NSSize(width: 520.0, height: 380.0)

    /// Minimum breathing margin around the peek window relative to the screen's visible frame.
    public static let peekScreenMargin: CGFloat = 24.0

    /// Vertical slack ratio placed below the peek panel (`0.94` yields near-top bias).
    public static let peekVerticalBiasFromBottom: CGFloat = 0.94

    /// Horizontal slack ratio placed to the left of the peek panel (`0.86` yields strong right bias).
    public static let peekHorizontalBiasFromLeft: CGFloat = 0.86

    // MARK: - Mode B Tool Drawer Layout Tokens

    /// Vertical tool icon rail width inside the Mode B drawer window (`44pt`).
    public static let toolRailWidth: CGFloat = 44.0

    /// Default Mode B web content viewport width (`1036pt`, desktop landscape).
    public static let defaultToolWebWidth: CGFloat = 1036.0

    /// Default Mode B total drawer window width (`44 + 1036 = 1080pt`).
    public static let defaultToolWindowWidth: CGFloat = 1080.0

    /// Default Mode B drawer window height (`820pt`, desktop landscape).
    public static let defaultToolWindowHeight: CGFloat = 820.0

    /// Minimum resizable Mode B tool drawer window size (`460 × 420`).
    public static let minToolWindowSize = NSSize(width: 460.0, height: 420.0)

    /// Maximum Mode B default height ratio relative to `visibleFrame.height` on compact displays (`88%`).
    public static let toolWindowHeightRatio: CGFloat = 0.88

    /// Edge breathing margin around the Mode B drawer window (`12pt`).
    public static let toolWindowEdgeMargin: CGFloat = 12.0

    // MARK: - Dynamic Live Safari User-Agent

    /*
     * [Bug Fix — Dynamic Live Safari User-Agent Resolution]
     * 1. Problem Fixed: Hardcoding `Version/17.6` in `ToolWindowController`, `PeekWindowController`, and
     *    `OAuthPopupController` caused Google/Gmail and other strict web apps to reject Glint's `WKWebView`
     *    with "browser version not supported" on macOS 26.7.1 / Safari 27.0.
     * 2. Resolution Logic: Detect the host system's installed Safari version at runtime from
     *    `/Applications/Safari.app/Contents/Info.plist` (`CFBundleShortVersionString`), validate it as a
     *    strict dotted ASCII numeric version in `buildSafariUserAgent(safariShortVersion:)`, and fall back
     *    to `fallbackSafariVersion` (`"26.0"`) when missing, unreadable, or malformed.
     * 3. Caveats for Subsequent Development: All `WKWebView` controllers (Mode A, Mode B, OAuth popup) MUST
     *    read `GlintTheme.safariUserAgent` instead of duplicating hardcoded Safari UA strings. Keep the
     *    frozen `Intel Mac OS X 10_15_7` and `AppleWebKit/605.1.15` tokens aligned with desktop Safari.
     */

    /// Fallback Safari marketing version used when `/Applications/Safari.app/Contents/Info.plist` is unavailable.
    public static let fallbackSafariVersion: String = "26.0"

    /// Live desktop Safari User-Agent string resolved once from the host macOS Safari bundle.
    public static let safariUserAgent: String = buildSafariUserAgent(
        safariShortVersion: detectInstalledSafariVersion()
    )

    /// Builds a desktop Safari User-Agent string from `safariShortVersion`, validating that the trimmed
    /// version is a non-empty dotted ASCII numeric string (starts and ends with an ASCII digit, contains
    /// only ASCII digits and `.`, and has no `..`), falling back to `fallbackSafariVersion` otherwise.
    public static func buildSafariUserAgent(safariShortVersion: String?) -> String {
        let trimmed = safariShortVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let version = isValidSafariVersion(trimmed) ? trimmed : fallbackSafariVersion
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(version) Safari/605.1.15"
    }

    /// Reads `CFBundleShortVersionString` from the installed Safari bundle's `Info.plist`, returning `nil`
    /// if the file is missing, unreadable (e.g. under a restricted sandbox), or lacks a valid string value.
    public static func detectInstalledSafariVersion(
        plistPath: String = "/Applications/Safari.app/Contents/Info.plist"
    ) -> String? {
        let plistURL = URL(fileURLWithPath: plistPath)
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
              ) as? [String: Any],
              let shortVersion = plist["CFBundleShortVersionString"] as? String else {
            return nil
        }

        let trimmed = shortVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func isValidSafariVersion(_ candidate: String) -> Bool {
        guard !candidate.isEmpty, !candidate.contains("..") else {
            return false
        }
        let scalars = candidate.unicodeScalars
        guard let first = scalars.first, let last = scalars.last else {
            return false
        }
        let isASCIIDigit: (UnicodeScalar) -> Bool = { $0.value >= 48 && $0.value <= 57 }
        guard isASCIIDigit(first), isASCIIDigit(last) else {
            return false
        }
        return scalars.allSatisfy { isASCIIDigit($0) || $0 == "." }
    }

    // MARK: - Pure Presentation & Geometry Helpers

    /// Returns `true` when the URL uses the `https` scheme (case-insensitive).
    public static func isSecureHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https"
    }

    /// Formats a clean, concise host label for the `28pt` Mode A header bar,
    /// stripping a leading `"www."` prefix when a domain follows and preserving non-default ports.
    public static func displayHost(for url: URL) -> String {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        guard let rawHost = (components?.host ?? url.host)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawHost.isEmpty else {
            return url.absoluteString
        }

        let lowercasedHost = rawHost.lowercased()
        let strippedHost: String
        if lowercasedHost.hasPrefix("www."), lowercasedHost.count > 4 {
            strippedHost = String(lowercasedHost.dropFirst(4))
        } else {
            strippedHost = lowercasedHost
        }

        if let port = components?.port {
            let scheme = components?.scheme?.lowercased()
            let isDefaultPort = (scheme == "https" && port == 443) || (scheme == "http" && port == 80)
            if !isDefaultPort {
                return "\(strippedHost):\(port)"
            }
        }

        return strippedHost
    }

    /// Computes the initial screen frame for the Mode A transient peek panel:
    /// 1. Enforces `minPeekSize` before clamping to `visibleFrame` (inset by `peekScreenMargin`).
    /// 2. Positions horizontally with right bias (`86%` of horizontal slack to the left).
    /// 3. Positions vertically with upper bias (`94%` of vertical slack below the window).
    public static func initialPeekFrame(preferredSize: NSSize, visibleFrame: NSRect) -> NSRect {
        guard visibleFrame.width > 0, visibleFrame.height > 0 else {
            return NSRect(origin: visibleFrame.origin, size: defaultPeekSize)
        }

        let marginX = min(peekScreenMargin, max((visibleFrame.width - 1.0) * 0.5, 0.0))
        let marginY = min(peekScreenMargin, max((visibleFrame.height - 1.0) * 0.5, 0.0))
        let usableFrame = visibleFrame.insetBy(dx: marginX, dy: marginY)

        let desiredWidth = max(preferredSize.width, minPeekSize.width)
        let desiredHeight = max(preferredSize.height, minPeekSize.height)

        let width = min(desiredWidth, usableFrame.width).rounded()
        let height = min(desiredHeight, usableFrame.height).rounded()

        let slackX = max(usableFrame.width - width, 0.0)
        let slackY = max(usableFrame.height - height, 0.0)

        let originX = (usableFrame.minX + slackX * peekHorizontalBiasFromLeft).rounded()
        let originY = (usableFrame.minY + slackY * peekVerticalBiasFromBottom).rounded()

        return NSRect(x: originX, y: originY, width: width, height: height)
    }

    /// Computes the initial screen frame for the Mode B persistent tool drawer:
    /// 1. Uses `preferredSize` or defaults to `(defaultToolWindowWidth, min(defaultToolWindowHeight, visibleFrame.height * toolWindowHeightRatio))`.
    /// 2. Enforces `minToolWindowSize` clamped to `usableFrame` (`visibleFrame` inset by `toolWindowEdgeMargin`).
    /// 3. Anchors against the configured `edge` (`.right` or `.left`) and vertically centers within `usableFrame`.
    public static func initialToolWindowFrame(
        preferredSize: NSSize? = nil,
        visibleFrame: NSRect,
        edge: GlintDrawerEdge = .right
    ) -> NSRect {
        guard visibleFrame.width > 0, visibleFrame.height > 0 else {
            return NSRect(
                origin: visibleFrame.origin,
                size: NSSize(width: defaultToolWindowWidth, height: defaultToolWindowHeight)
            )
        }

        let marginX = min(toolWindowEdgeMargin, max((visibleFrame.width - 1.0) * 0.5, 0.0))
        let marginY = min(toolWindowEdgeMargin, max((visibleFrame.height - 1.0) * 0.5, 0.0))
        let usableFrame = visibleFrame.insetBy(dx: marginX, dy: marginY)

        let rawWidth = preferredSize?.width ?? defaultToolWindowWidth
        let rawHeight = preferredSize?.height
            ?? min(defaultToolWindowHeight, (visibleFrame.height * toolWindowHeightRatio).rounded())

        let desiredWidth = max(rawWidth, minToolWindowSize.width)
        let desiredHeight = max(rawHeight, minToolWindowSize.height)

        let width = min(desiredWidth, usableFrame.width).rounded()
        let height = min(desiredHeight, usableFrame.height).rounded()

        let originX: CGFloat = switch edge {
        case .right:
            (usableFrame.maxX - width).rounded()
        case .left:
            usableFrame.minX.rounded()
        }
        let originY = (usableFrame.minY + max(usableFrame.height - height, 0.0) * 0.5).rounded()

        return NSRect(x: originX, y: originY, width: width, height: height)
    }

    /// Clamps a saved Mode B drawer frame into the active screen's `usableFrame`
    /// while respecting `min(minToolWindowSize, usableFrame.size)` as the minimum size.
    public static func clampedToolWindowFrame(_ savedFrame: NSRect, visibleFrame: NSRect) -> NSRect {
        guard visibleFrame.width > 0, visibleFrame.height > 0 else {
            return initialToolWindowFrame(preferredSize: savedFrame.size, visibleFrame: visibleFrame)
        }

        let marginX = min(toolWindowEdgeMargin, max((visibleFrame.width - 1.0) * 0.5, 0.0))
        let marginY = min(toolWindowEdgeMargin, max((visibleFrame.height - 1.0) * 0.5, 0.0))
        let usableFrame = visibleFrame.insetBy(dx: marginX, dy: marginY)

        let minWidth = min(minToolWindowSize.width, usableFrame.width)
        let minHeight = min(minToolWindowSize.height, usableFrame.height)

        let width = min(max(savedFrame.width, minWidth), usableFrame.width).rounded()
        let height = min(max(savedFrame.height, minHeight), usableFrame.height).rounded()

        let maxOriginX = max(usableFrame.minX, usableFrame.maxX - width)
        let maxOriginY = max(usableFrame.minY, usableFrame.maxY - height)

        let originX = min(max(savedFrame.origin.x, usableFrame.minX), maxOriginX).rounded()
        let originY = min(max(savedFrame.origin.y, usableFrame.minY), maxOriginY).rounded()

        return NSRect(x: originX, y: originY, width: width, height: height)
    }
}
