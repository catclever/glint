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
    /// 2. Positions horizontally with right bias (`70%` of horizontal slack to the left).
    /// 3. Positions vertically with upper bias (`72%` of vertical slack below the window).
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
}
