import CFNetwork
import Darwin
import Foundation
import Network

/// Scheme supported by WebKit `Network.ProxyConfiguration`.
public enum GlintProxyScheme: String, Equatable, Sendable {
    case http
    case https
    case socks5
}

/// Parsed proxy endpoint and bypass domain list.
public struct ResolvedProxyEndpoint: Equatable, Sendable {
    public let scheme: GlintProxyScheme
    public let host: String
    public let port: UInt16
    public let excludedDomains: [String]

    public init(
        scheme: GlintProxyScheme,
        host: String,
        port: UInt16,
        excludedDomains: [String] = ProxySettings.defaultExcludedDomains
    ) {
        self.scheme = scheme
        self.host = host
        self.port = port
        self.excludedDomains = excludedDomains
    }
}

/// Result of resolving which proxy configuration Mode A / Mode B `WKWebsiteDataStore` should use.
public enum ProxyResolution: Equatable, Sendable {
    /// Do not attach custom `proxyConfigurations` (connect directly or defer to active macOS System Proxy).
    case direct
    /// Route WebKit networking through the resolved HTTP CONNECT or SOCKS5 proxy endpoint.
    case proxy(ResolvedProxyEndpoint)
}

/*
 * [Bug Fix — WebKit Out-of-Process Proxy Resolution for Local Clash/Surge/v2ray Setups]
 * 1. Problem Fixed: When macOS System Proxy (`scutil --proxy`) is disabled and the user routes traffic
 *    through a local proxy via shell `http_proxy`/`https_proxy` (`127.0.0.1:7898`) or per-browser config,
 *    `WKWebView`'s out-of-process `com.apple.WebKit.Networking` XPC service ignores POSIX environment
 *    variables and stalls/fails connecting to sites like `github.com`. Furthermore, GUI launchers like
 *    Velja invoke `Glint.app` via `launchd` without shell `.zshrc` environment variables, while IDE
 *    subprocesses may inject internal RPC proxy overrides (`127.0.0.1:65050` via `RPC_PROXY_DEST_OVERRIDE`).
 * 2. Resolution Logic:
 *    (a) Check `~/.config/glint/config.json` (`"proxyUrl"`, honoring `"direct"`/`"none"` to force direct);
 *    (b) Check process proxy environment variables while explicitly filtering out internal `RPC_PROXY_DEST_OVERRIDE`
 *        (`127.0.0.1:65050`);
 *    (c) When macOS System Proxy is disabled, probe standard local proxy ports (`7898, 7890, 7897, 6152, 10808`)
 *        via a fast non-blocking loopback socket check, and verify loopback reachability before attaching
 *        `Network.ProxyConfiguration` to `WKWebsiteDataStore.proxyConfigurations`.
 * 3. Caveats for Subsequent Development: When Phase 3 introduces full `config.json` decoding, keep `"proxyUrl"`
 *    compatible at the root object level (or inside `network.proxyUrl`) so existing user configs remain valid.
 */
public enum ProxySettings {
    /// Baseline loopback & mDNS domains excluded from proxying.
    public static let defaultExcludedDomains: [String] = [
        "localhost",
        "127.0.0.1",
        "::1",
        "local"
    ]

    /// Candidate local mixed/HTTP proxy ports probed when System Proxy is disabled and no env/config URL is set.
    public static let candidateLocalHTTPProxyPorts: [UInt16] = [
        7898, // User custom Clash / Mihomo port
        7890, // Clash default HTTP/mixed port
        7897, // Clash Verge Rev default mixed port
        6152, // Surge default HTTP proxy port
        10808 // v2ray / xray default local port
    ]

    /// Environment variable keys checked in priority order.
    private static let proxyEnvKeys: [String] = [
        "HTTPS_PROXY",
        "https_proxy",
        "ALL_PROXY",
        "all_proxy",
        "HTTP_PROXY",
        "http_proxy"
    ]

    private struct PartialConfigFile: Decodable {
        let proxyUrl: String?
    }

    /// Resolves and builds a macOS 14+ `Network.ProxyConfiguration` ready for `WKWebsiteDataStore.proxyConfigurations`,
    /// or returns `nil` when WebKit should connect directly / use macOS System Proxy.
    public static func resolveProxyConfiguration(
        configFileURL: URL? = defaultConfigFileURL(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isSystemProxyEnabled: () -> Bool = isMacOSSystemProxyEnabled,
        isLoopbackPortOpen: (String, UInt16) -> Bool = { host, port in
            isLocalIPv4PortOpen(host: host, port: port)
        }
    ) -> ProxyConfiguration? {
        switch resolve(
            configFileURL: configFileURL,
            environment: environment,
            isSystemProxyEnabled: isSystemProxyEnabled,
            isLoopbackPortOpen: isLoopbackPortOpen
        ) {
        case .direct:
            return nil
        case .proxy(let endpoint):
            return buildProxyConfiguration(from: endpoint)
        }
    }

    /// Pure/injectable resolution entry point for unit testing and diagnostics.
    public static func resolve(
        configFileURL: URL? = defaultConfigFileURL(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isSystemProxyEnabled: () -> Bool = isMacOSSystemProxyEnabled,
        isLoopbackPortOpen: (String, UInt16) -> Bool = { host, port in
            isLocalIPv4PortOpen(host: host, port: port)
        }
    ) -> ProxyResolution {
        let excluded = parseExcludedDomains(from: environment)

        // 1. Explicit `~/.config/glint/config.json` `proxyUrl` takes top priority.
        if let configuredRaw = readConfiguredProxyURL(from: configFileURL) {
            let normalized = configuredRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if normalized == "direct" || normalized == "none" || normalized == "off" || normalized == "false" {
                return .direct
            }
            if let endpoint = parseProxyEndpoint(configuredRaw, excludedDomains: excluded) {
                if isLoopbackHost(endpoint.host) {
                    return isLoopbackPortOpen(endpoint.host, endpoint.port) ? .proxy(endpoint) : .direct
                }
                return .proxy(endpoint)
            }
        }

        // 2. Process environment (`https_proxy` / `http_proxy` / `all_proxy`), guarding against internal IDE RPC proxy.
        let hasInternalRPCOverride = environment["RPC_PROXY_DEST_OVERRIDE"] != nil
        for key in proxyEnvKeys {
            guard let rawValue = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawValue.isEmpty,
                  let endpoint = parseProxyEndpoint(rawValue, excludedDomains: excluded) else {
                continue
            }

            // Skip internal Antigravity / IDE RPC proxy port 65050 so external websites are never routed into it.
            if (hasInternalRPCOverride && endpoint.port == 65050) ||
               (isLoopbackHost(endpoint.host) && endpoint.port == 65050) {
                continue
            }

            if isLoopbackHost(endpoint.host) {
                if isLoopbackPortOpen(endpoint.host, endpoint.port) {
                    return .proxy(endpoint)
                }
                continue
            }

            return .proxy(endpoint)
        }

        // 3. If macOS System Proxy (`scutil --proxy`) is active, let WebKit use it natively.
        if isSystemProxyEnabled() {
            return .direct
        }

        // 4. Otherwise (Velja / Finder / LaunchServices cold launch with System Proxy off),
        //    auto-discover active local Clash/Surge/v2ray port on 127.0.0.1.
        for port in candidateLocalHTTPProxyPorts {
            if isLoopbackPortOpen("127.0.0.1", port) {
                return .proxy(
                    ResolvedProxyEndpoint(
                        scheme: .http,
                        host: "127.0.0.1",
                        port: port,
                        excludedDomains: excluded
                    )
                )
            }
        }

        return .direct
    }

    /// Parses a proxy string (`http://127.0.0.1:7898`, `socks5://127.0.0.1:1080`, or `127.0.0.1:7898`).
    public static func parseProxyEndpoint(
        _ rawURLString: String,
        excludedDomains: [String] = defaultExcludedDomains
    ) -> ResolvedProxyEndpoint? {
        let trimmed = rawURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let normalizedString = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let components = URLComponents(string: normalizedString),
              let rawScheme = components.scheme?.lowercased(),
              let rawHost = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawHost.isEmpty,
              let rawPort = components.port,
              (1...65535).contains(rawPort) else {
            return nil
        }

        let scheme: GlintProxyScheme
        switch rawScheme {
        case "http":
            scheme = .http
        case "https":
            scheme = .https
        case "socks5", "socks5h", "socks":
            scheme = .socks5
        default:
            return nil
        }

        return ResolvedProxyEndpoint(
            scheme: scheme,
            host: rawHost,
            port: UInt16(rawPort),
            excludedDomains: excludedDomains
        )
    }

    /// Parses `NO_PROXY` / `no_proxy` into clean domain/host strings compatible with `Network.ProxyConfiguration.excludedDomains`
    /// (stripping leading `*.` / `.` and omitting CIDR ranges like `10.0.0.0/8` that `ProxyConfiguration` does not accept as domain names).
    public static func parseExcludedDomains(from environment: [String: String]) -> [String] {
        var result = defaultExcludedDomains
        let rawNoProxy = environment["NO_PROXY"] ?? environment["no_proxy"] ?? ""
        guard !rawNoProxy.isEmpty else { return result }

        for token in rawNoProxy.split(separator: ",") {
            var entry = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entry.isEmpty, !entry.contains("/") else { continue }
            if entry.hasPrefix("*.") {
                entry.removeFirst(2)
            } else if entry.hasPrefix(".") {
                entry.removeFirst()
            }
            guard !entry.isEmpty, entry != "*" else { continue }
            if !result.contains(where: { $0.caseInsensitiveCompare(entry) == .orderedSame }) {
                result.append(entry)
            }
        }
        return result
    }

    /// Builds a `Network.ProxyConfiguration` from a `ResolvedProxyEndpoint`.
    public static func buildProxyConfiguration(from endpoint: ResolvedProxyEndpoint) -> ProxyConfiguration? {
        guard let nwPort = NWEndpoint.Port(rawValue: endpoint.port) else {
            return nil
        }
        let nwEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(endpoint.host), port: nwPort)

        var config: ProxyConfiguration
        switch endpoint.scheme {
        case .http:
            config = ProxyConfiguration(httpCONNECTProxy: nwEndpoint, tlsOptions: nil)
        case .https:
            config = ProxyConfiguration(httpCONNECTProxy: nwEndpoint, tlsOptions: NWProtocolTLS.Options())
        case .socks5:
            config = ProxyConfiguration(socksv5Proxy: nwEndpoint)
        }
        config.excludedDomains = endpoint.excludedDomains
        return config
    }

    /// Default path to `~/.config/glint/config.json`.
    public static func defaultConfigFileURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("glint", isDirectory: true)
            .appendingPathComponent("config.json", isDirectory: false)
    }

    // MARK: - Private System & Socket Checks

    private static func readConfiguredProxyURL(from configFileURL: URL?) -> String? {
        guard let url = configFileURL,
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(PartialConfigFile.self, from: data),
              let raw = decoded.proxyUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private static func isLoopbackHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        return lower == "127.0.0.1" || lower == "localhost" || lower == "::1"
    }

    public static func isMacOSSystemProxyEnabled() -> Bool {
        guard let unmanaged = CFNetworkCopySystemProxySettings(),
              let settings = unmanaged.takeRetainedValue() as? [String: Any] else {
            return false
        }
        let keys = ["HTTPEnable", "HTTPSEnable", "SOCKSEnable", "ProxyAutoConfigEnable"]
        return keys.contains { (settings[$0] as? NSNumber)?.intValue == 1 }
    }

    /// Fast non-blocking POSIX TCP loopback check (~0.1ms on `lo0`, capped at `timeoutMs`).
    public static func isLocalIPv4PortOpen(
        host: String = "127.0.0.1",
        port: UInt16,
        timeoutMs: Int32 = 25
    ) -> Bool {
        let ipv4String = (host.lowercased() == "localhost") ? "127.0.0.1" : host
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, ipv4String, &addr.sin_addr) == 1 else {
            return false
        }

        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        if connectResult == 0 {
            return true
        }
        guard errno == EINPROGRESS else {
            return false
        }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let pollResult = Darwin.poll(&pfd, 1, timeoutMs)
        guard pollResult > 0, (pfd.revents & Int16(POLLOUT)) != 0 else {
            return false
        }

        var socketError: Int32 = 0
        var errorLen = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &errorLen) == 0 else {
            return false
        }
        return socketError == 0
    }
}
