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

    /*
     * [Bug Fix — TUN Proxy Reverse-Downgrade & Dynamic RPC_PROXY_DEST_OVERRIDE Filtering]
     * 1. Problem Fixed:
     *    (a) When the host runs a TUN-mode proxy (Clash Verge / Mihomo / Surge / Sing-box) with macOS
     *        System Proxy disabled, `isMacOSSystemProxyEnabled()` returns `false`, causing Glint to
     *        probe and attach `127.0.0.1:7898` (`httpCONNECTProxy`) to `WKWebsiteDataStore`. WebKit
     *        then forces all HTTP/HTTPS/WebSocket traffic through a TCP-only CONNECT tunnel instead of
     *        letting the kernel `utun` stack handle UDP/QUIC/Fake-IP routing (reverse-downgrade),
     *        stalling Gmail/mail SPA connections and breaking direct/rule bypass.
     *    (b) IDE/CLI subprocesses may inject `RPC_PROXY_DEST_OVERRIDE` pointing to a dynamically
     *        allocated loopback port (e.g. `127.0.0.1:65335`) or paired with
     *        `RPC_PROXY_HEADER_AS_EXTENSION`, bypassing the hardcoded `65050` filter.
     * 2. Resolution Logic:
     *    (a) Detect active Proxy TUN `utun`/`tun` interfaces via `Darwin.getifaddrs` matching known
     *        Fake-IP IPv4 ranges (`198.18.0.0/15`, `28.0.0.0/8`, `172.19.0.0/16`) and Clash TUN IPv6
     *        prefix (`fdfe:dcba:9876::/48`), and return `.direct` in Step 3 before probing local
     *        loopback ports (`config.json` `"proxyUrl"` in Step 1 still takes top precedence).
     *    (b) Skip IDE RPC proxy env vars matching `65050`, parsed `RPC_PROXY_DEST_OVERRIDE` endpoint,
     *        or ephemeral loopback ports (`>= 49152` not in `candidateLocalHTTPProxyPorts`) when
     *        `RPC_PROXY_DEST_OVERRIDE` + `RPC_PROXY_HEADER_AS_EXTENSION` are present.
     * 3. Caveats for Subsequent Development:
     *    - Strictly exclude Tailscale CGNAT (`100.64.0.0/10`), standard RFC1918 LANs (`10.0.0.0/8`,
     *      `172.16.0.0/12` except `172.19.0.0/16`, `192.168.0.0/16`), loopback (`127.0.0.0/8`),
     *      link-local (`169.254.0.0/16`), and Apple system `fe80::` `utun` interfaces so non-proxy
     *      VPNs or macOS system tunnels never falsely suppress local proxy discovery.
     */
    /// Resolves and builds a macOS 14+ `Network.ProxyConfiguration` ready for `WKWebsiteDataStore.proxyConfigurations`,
    /// or returns `nil` when WebKit should connect directly / use macOS System Proxy.
    public static func resolveProxyConfiguration(
        configFileURL: URL? = defaultConfigFileURL(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isSystemProxyEnabled: () -> Bool = isMacOSSystemProxyEnabled,
        isProxyTUNActive: () -> Bool = isMacOSProxyTUNActive,
        isLoopbackPortOpen: (String, UInt16) -> Bool = { host, port in
            isLocalIPv4PortOpen(host: host, port: port)
        }
    ) -> ProxyConfiguration? {
        switch resolve(
            configFileURL: configFileURL,
            environment: environment,
            isSystemProxyEnabled: isSystemProxyEnabled,
            isProxyTUNActive: isProxyTUNActive,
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
        isProxyTUNActive: () -> Bool = isMacOSProxyTUNActive,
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
        let rawRPCOverride = environment["RPC_PROXY_DEST_OVERRIDE"]
        let hasInternalRPCOverride = rawRPCOverride != nil
        let rpcOverrideEndpoint = rawRPCOverride.flatMap { parseProxyEndpoint($0, excludedDomains: excluded) }
        for key in proxyEnvKeys {
            guard let rawValue = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawValue.isEmpty,
                  let endpoint = parseProxyEndpoint(rawValue, excludedDomains: excluded) else {
                continue
            }

            let matchesRPCOverrideEndpoint = rpcOverrideEndpoint.map {
                $0.host.caseInsensitiveCompare(endpoint.host) == .orderedSame && $0.port == endpoint.port
            } ?? false

            // Skip internal Antigravity / IDE RPC proxy ports (static 65050 or dynamic override)
            // so external websites are never routed into it.
            let isInternalRPCProxy =
                (isLoopbackHost(endpoint.host) && endpoint.port == 65050) ||
                matchesRPCOverrideEndpoint ||
                (hasInternalRPCOverride &&
                 environment["RPC_PROXY_HEADER_AS_EXTENSION"] != nil &&
                 isLoopbackHost(endpoint.host) &&
                 endpoint.port >= 49152 &&
                 !candidateLocalHTTPProxyPorts.contains(endpoint.port))
            if isInternalRPCProxy {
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

        // 3. If macOS System Proxy (`scutil --proxy`) OR an active Proxy TUN virtual adapter (`utun`)
        //    is handling traffic, let WebKit use the system network stack directly.
        if isSystemProxyEnabled() || isProxyTUNActive() {
            return .direct
        }

        // 4. Otherwise (Velja / Finder / LaunchServices cold launch with System Proxy & TUN off),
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

    /// Returns `true` when `hostOrderIPv4` falls inside known proxy TUN Fake-IP / virtual adapter ranges:
    /// - `198.18.0.0/15` (Clash / Mihomo / Sing-box Fake-IP & TUN)
    /// - `28.0.0.0/8` (Surge VIF / TUN)
    /// - `172.19.0.0/16` (Sing-box / Mihomo default `inet4_address`)
    /// Explicitly excludes Tailscale CGNAT (`100.64.0.0/10`), standard RFC1918 LANs (`10.0.0.0/8`,
    /// `172.16.0.0`–`172.18.255.255`, `172.20.0.0`–`172.31.255.255`, `192.168.0.0/16`),
    /// loopback (`127.0.0.0/8`), and link-local (`169.254.0.0/16`).
    public static func isProxyTUNIPv4Address(_ hostOrderIPv4: UInt32) -> Bool {
        let is198_18_15 = (hostOrderIPv4 & 0xFFFE_0000) == 0xC612_0000
        let is28_8 = (hostOrderIPv4 & 0xFF00_0000) == 0x1C00_0000
        let is172_19_16 = (hostOrderIPv4 & 0xFFFF_0000) == 0xAC13_0000
        return is198_18_15 || is28_8 || is172_19_16
    }

    /// Parses an IPv4 string via `inet_pton(AF_INET, ...)` and checks `isProxyTUNIPv4Address(_:)`.
    public static func isProxyTUNIPv4(_ ipv4String: String) -> Bool {
        var addr = in_addr()
        guard inet_pton(AF_INET, ipv4String, &addr) == 1 else {
            return false
        }
        return isProxyTUNIPv4Address(UInt32(bigEndian: addr.s_addr))
    }

    /// Returns `true` when the leading 6 bytes match Clash/Mihomo TUN IPv6 ULA prefix `fdfe:dcba:9876::/48`
    /// (excluding system `fe80::` link-local and Tailscale `fd7a:115c:a1e0::/48` `utun` addresses).
    public static func isProxyTUNIPv6Prefix(_ bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)) -> Bool {
        bytes == (0xFD, 0xFE, 0xDC, 0xBA, 0x98, 0x76)
    }

    /// Inspects active `utun`/`tun` interfaces via `Darwin.getifaddrs` to detect a running proxy TUN adapter.
    public static func isMacOSProxyTUNActive() -> Bool {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard Darwin.getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return false
        }
        defer { Darwin.freeifaddrs(firstAddr) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }

            guard let namePtr = current.pointee.ifa_name else { continue }
            let name = String(cString: namePtr)
            guard name.hasPrefix("utun") || name.hasPrefix("tun") else { continue }

            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING) else { continue }

            guard let sockAddr = current.pointee.ifa_addr else { continue }
            let family = Int32(sockAddr.pointee.sa_family)

            if family == AF_INET {
                let ipv4Addr = sockAddr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    $0.pointee.sin_addr.s_addr
                }
                if isProxyTUNIPv4Address(UInt32(bigEndian: ipv4Addr)) {
                    return true
                }
            } else if family == AF_INET6 {
                let prefixBytes = sockAddr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { ptr in
                    let raw = ptr.pointee.sin6_addr.__u6_addr.__u6_addr8
                    return (raw.0, raw.1, raw.2, raw.3, raw.4, raw.5)
                }
                if isProxyTUNIPv6Prefix(prefixBytes) {
                    return true
                }
            }
        }

        return false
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
