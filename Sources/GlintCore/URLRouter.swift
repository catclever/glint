import Foundation

/// Represents the routing decision for an incoming external URL delivered to Glint.
public enum GlintRouteAction: Equatable, Sendable {
    /// Open the resolved (and optionally sanitized) web URL in Glint's Mode A transient peek window.
    case peek(URL)
    /// Ignore the URL because it is malformed or uses an unsupported/unsafe scheme.
    case ignore(reason: String)
}

/// Stateless, `Sendable` URL router and tracking-parameter sanitizer for Glint.
public struct URLRouter: Sendable {
    /// Custom URL scheme registered by Glint (`glint://peek?url=<encoded_url>`).
    public static let customScheme = "glint"

    /// Exact query parameter names (lowercased) treated as tracking noise and stripped when enabled.
    public static let exactTrackingParameters: Set<String> = [
        "spm",
        "fbclid",
        "igshid",
        "gclid",
        "mc_cid",
        "mc_eid"
    ]

    /// Whether tracking query parameters (`utm_*`, `spm`, `fbclid`, etc.) should be stripped.
    public var stripTrackingParams: Bool

    public init(stripTrackingParams: Bool = true) {
        self.stripTrackingParams = stripTrackingParams
    }

    /// Routes an incoming URL using this router's configuration.
    public func route(_ url: URL) -> GlintRouteAction {
        Self.route(url, stripTrackingParams: stripTrackingParams)
    }

    /// Static convenience entry point for routing an incoming external URL.
    public static func route(_ url: URL, stripTrackingParams: Bool = true) -> GlintRouteAction {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let rawScheme = components.scheme?.lowercased() else {
            return .ignore(reason: "Malformed URL or missing scheme")
        }

        switch rawScheme {
        case "http", "https":
            return validateAndFinalizeWebURL(url, components: components, stripTrackingParams: stripTrackingParams)

        case customScheme:
            return routeCustomScheme(components: components, stripTrackingParams: stripTrackingParams)

        default:
            return .ignore(reason: "Unsupported URL scheme: \(rawScheme)")
        }
    }

    /// Removes known tracking query parameters (`utm_*`, `spm`, `fbclid`, `igshid`, `gclid`, `mc_cid`, `mc_eid`)
    /// while preserving non-tracking query parameters (with original percent-encoding) and URL fragments.
    public static func sanitize(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let encodedItems = components.percentEncodedQueryItems,
              !encodedItems.isEmpty else {
            return url
        }

        let filteredItems = encodedItems.filter { item in
            let decodedName = item.name.removingPercentEncoding ?? item.name
            return !isTrackingParameter(decodedName)
        }

        guard filteredItems.count != encodedItems.count else {
            return url
        }

        components.percentEncodedQueryItems = filteredItems.isEmpty ? nil : filteredItems
        return components.url ?? url
    }

    /// Returns `true` if the given query parameter name is a recognized tracking parameter.
    public static func isTrackingParameter(_ name: String) -> Bool {
        let normalized = name.lowercased()
        if normalized.hasPrefix("utm_") {
            return true
        }
        return exactTrackingParameters.contains(normalized)
    }

    /// Returns `true` when `url` is a `glint://peek?...` invocation explicitly requesting Mode A via
    /// `force=peek`, `force=1`, or `force=true` (bypassing automatic Zen/Mode B smart routing).
    public static func isForcePeekRequested(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == customScheme,
              (components.host?.lowercased() ?? "") == "peek",
              let queryItems = components.queryItems else {
            return false
        }
        return queryItems.contains { item in
            guard item.name.lowercased() == "force",
                  let value = item.value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
                return false
            }
            return value == "peek" || value == "1" || value == "true"
        }
    }

    // MARK: - Private Helpers

    private static func routeCustomScheme(
        components: URLComponents,
        stripTrackingParams: Bool
    ) -> GlintRouteAction {
        let command = components.host?.lowercased() ?? ""
        let path = components.path
        guard command == "peek", path.isEmpty || path == "/" else {
            return .ignore(reason: "Unsupported glint command: \(command.isEmpty ? path : command)")
        }

        guard let queryItems = components.queryItems,
              let rawTarget = queryItems.first(where: { $0.name.lowercased() == "url" })?.value?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !rawTarget.isEmpty else {
            return .ignore(reason: "Missing or empty 'url' query parameter in glint://peek")
        }

        guard let targetURL = URL(string: rawTarget),
              let targetComponents = URLComponents(url: targetURL, resolvingAgainstBaseURL: false),
              let targetScheme = targetComponents.scheme?.lowercased() else {
            return .ignore(reason: "Malformed target URL in glint://peek")
        }

        guard targetScheme == "http" || targetScheme == "https" else {
            return .ignore(reason: "Target URL scheme must be http or https, got: \(targetScheme)")
        }

        return validateAndFinalizeWebURL(
            targetURL,
            components: targetComponents,
            stripTrackingParams: stripTrackingParams
        )
    }

    private static func validateAndFinalizeWebURL(
        _ url: URL,
        components: URLComponents,
        stripTrackingParams: Bool
    ) -> GlintRouteAction {
        guard let host = components.host, !host.isEmpty else {
            return .ignore(reason: "Web URL is missing a valid host")
        }

        let finalURL = stripTrackingParams ? sanitize(url) : url
        return .peek(finalURL)
    }
}
