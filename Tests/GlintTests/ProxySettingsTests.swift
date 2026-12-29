import Foundation
import XCTest
@testable import GlintCore

final class ProxySettingsTests: XCTestCase {

    // MARK: - Endpoint Parsing

    func testParsesHTTPAndSOCKS5ProxyEndpoints() {
        let httpEndpoint = ProxySettings.parseProxyEndpoint("http://127.0.0.1:7898")
        XCTAssertEqual(
            httpEndpoint,
            ResolvedProxyEndpoint(scheme: .http, host: "127.0.0.1", port: 7898)
        )

        let socks5Endpoint = ProxySettings.parseProxyEndpoint("socks5h://127.0.0.1:1080")
        XCTAssertEqual(
            socks5Endpoint,
            ResolvedProxyEndpoint(scheme: .socks5, host: "127.0.0.1", port: 1080)
        )

        let bareHostPort = ProxySettings.parseProxyEndpoint("127.0.0.1:7890")
        XCTAssertEqual(
            bareHostPort,
            ResolvedProxyEndpoint(scheme: .http, host: "127.0.0.1", port: 7890)
        )

        XCTAssertNil(ProxySettings.parseProxyEndpoint("ftp://127.0.0.1:21"))
        XCTAssertNil(ProxySettings.parseProxyEndpoint("http://127.0.0.1"))
    }

    func testParsesNoProxySkippingCIDRRangesAndWildcardPrefixes() {
        let env = [
            "no_proxy": "100.93.94.93,localhost,127.0.0.1,10.0.0.0/8,*.internal.corp,.example.local"
        ]
        let excluded = ProxySettings.parseExcludedDomains(from: env)

        XCTAssertTrue(excluded.contains("100.93.94.93"))
        XCTAssertTrue(excluded.contains("internal.corp"))
        XCTAssertTrue(excluded.contains("example.local"))
        XCTAssertFalse(excluded.contains(where: { $0.contains("/") }))
    }

    // MARK: - Resolution Priority & Guards

    func testIgnoresInternalAntigravityRPCProxy65050AndAutoDiscoversPort7898() {
        let env = [
            "RPC_PROXY_DEST_OVERRIDE": "100.93.94.93:59075",
            "HTTPS_PROXY": "http://127.0.0.1:65050",
            "HTTP_PROXY": "http://127.0.0.1:65050"
        ]

        let resolution = ProxySettings.resolve(
            configFileURL: nil,
            environment: env,
            isSystemProxyEnabled: { false },
            isProxyTUNActive: { false },
            isLoopbackPortOpen: { host, port in
                host == "127.0.0.1" && port == 7898
            }
        )

        XCTAssertEqual(
            resolution,
            .proxy(ResolvedProxyEndpoint(scheme: .http, host: "127.0.0.1", port: 7898))
        )
    }

    func testUsesListeningEnvironmentProxyWhenValid() {
        let env = [
            "https_proxy": "http://127.0.0.1:7898"
        ]

        let resolution = ProxySettings.resolve(
            configFileURL: nil,
            environment: env,
            isSystemProxyEnabled: { false },
            isProxyTUNActive: { false },
            isLoopbackPortOpen: { _, port in port == 7898 }
        )

        XCTAssertEqual(
            resolution,
            .proxy(ResolvedProxyEndpoint(scheme: .http, host: "127.0.0.1", port: 7898))
        )
    }

    func testConfigFileDirectOverrideForcesDirectConnection() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("glint-proxy-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configURL = tempDir.appendingPathComponent("config.json")
        try #"{"proxyUrl": "direct"}"#.write(to: configURL, atomically: true, encoding: .utf8)

        let resolution = ProxySettings.resolve(
            configFileURL: configURL,
            environment: ["https_proxy": "http://127.0.0.1:7898"],
            isSystemProxyEnabled: { false },
            isLoopbackPortOpen: { _, _ in true }
        )

        XCTAssertEqual(resolution, .direct)
    }

    func testConfigFileExplicitSOCKS5ProxyOverridesEnvironment() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("glint-proxy-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configURL = tempDir.appendingPathComponent("config.json")
        try #"{"proxyUrl": "socks5://127.0.0.1:7899"}"#.write(to: configURL, atomically: true, encoding: .utf8)

        let resolution = ProxySettings.resolve(
            configFileURL: configURL,
            environment: ["https_proxy": "http://127.0.0.1:7898"],
            isSystemProxyEnabled: { false },
            isLoopbackPortOpen: { _, port in port == 7899 }
        )

        XCTAssertEqual(
            resolution,
            .proxy(ResolvedProxyEndpoint(scheme: .socks5, host: "127.0.0.1", port: 7899))
        )
        XCTAssertNotNil(
            ProxySettings.buildProxyConfiguration(
                from: ResolvedProxyEndpoint(scheme: .socks5, host: "127.0.0.1", port: 7899)
            )
        )
    }

    func testReturnsDirectWhenProxyTUNIsActiveSkippingLocalPortProbe() {
        var probed = false

        let resolution = ProxySettings.resolve(
            configFileURL: nil,
            environment: [:],
            isSystemProxyEnabled: { false },
            isProxyTUNActive: { true },
            isLoopbackPortOpen: { _, _ in
                probed = true
                return true
            }
        )

        XCTAssertEqual(resolution, .direct)
        XCTAssertFalse(probed, "Should skip loopback port probing when Proxy TUN is active")
    }

    func testTUNAddressClassifierMatchesFakeIPRangesAndExcludesTailscaleAndLAN() {
        // Fake-IP & Proxy TUN IPv4 ranges
        XCTAssertTrue(ProxySettings.isProxyTUNIPv4("198.18.0.1"))
        XCTAssertTrue(ProxySettings.isProxyTUNIPv4("198.19.255.254"))
        XCTAssertTrue(ProxySettings.isProxyTUNIPv4("28.0.0.1"))
        XCTAssertTrue(ProxySettings.isProxyTUNIPv4("28.255.255.254"))
        XCTAssertTrue(ProxySettings.isProxyTUNIPv4("172.19.0.1"))
        XCTAssertTrue(ProxySettings.isProxyTUNIPv4("172.19.255.254"))

        // Tailscale CGNAT (100.64.0.0/10) must be excluded
        XCTAssertFalse(ProxySettings.isProxyTUNIPv4("100.64.0.1"))
        XCTAssertFalse(ProxySettings.isProxyTUNIPv4("100.93.94.93"))
        XCTAssertFalse(ProxySettings.isProxyTUNIPv4("100.127.255.254"))

        // RFC1918 LAN, loopback, link-local, and malformed inputs must be excluded
        XCTAssertFalse(ProxySettings.isProxyTUNIPv4("10.0.0.1"))
        XCTAssertFalse(ProxySettings.isProxyTUNIPv4("172.16.0.1"))
        XCTAssertFalse(ProxySettings.isProxyTUNIPv4("172.18.255.254"))
        XCTAssertFalse(ProxySettings.isProxyTUNIPv4("172.20.0.1"))
        XCTAssertFalse(ProxySettings.isProxyTUNIPv4("172.31.255.254"))
        XCTAssertFalse(ProxySettings.isProxyTUNIPv4("192.168.1.1"))
        XCTAssertFalse(ProxySettings.isProxyTUNIPv4("127.0.0.1"))
        XCTAssertFalse(ProxySettings.isProxyTUNIPv4("169.254.1.1"))
        XCTAssertFalse(ProxySettings.isProxyTUNIPv4("not-an-ip"))
        XCTAssertFalse(ProxySettings.isProxyTUNIPv4(""))

        // Clash TUN IPv6 ULA prefix vs system fe80:: and Tailscale fd7a::
        XCTAssertTrue(ProxySettings.isProxyTUNIPv6Prefix((0xFD, 0xFE, 0xDC, 0xBA, 0x98, 0x76)))
        XCTAssertFalse(ProxySettings.isProxyTUNIPv6Prefix((0xFE, 0x80, 0x00, 0x00, 0x00, 0x00)))
        XCTAssertFalse(ProxySettings.isProxyTUNIPv6Prefix((0xFD, 0x7A, 0x11, 0x5C, 0xA1, 0xE0)))
    }

    func testIgnoresDynamicAntigravityRPCProxyDestOverridePort() {
        let directOverrideEnv = [
            "RPC_PROXY_DEST_OVERRIDE": "127.0.0.1:65335",
            "HTTPS_PROXY": "http://127.0.0.1:65335",
            "HTTP_PROXY": "http://127.0.0.1:65335"
        ]

        let directOverrideResolution = ProxySettings.resolve(
            configFileURL: nil,
            environment: directOverrideEnv,
            isSystemProxyEnabled: { false },
            isProxyTUNActive: { false },
            isLoopbackPortOpen: { host, port in
                host == "127.0.0.1" && (port == 65335 || port == 7898)
            }
        )

        XCTAssertEqual(
            directOverrideResolution,
            .proxy(ResolvedProxyEndpoint(scheme: .http, host: "127.0.0.1", port: 7898))
        )

        let headerExtensionEnv = [
            "RPC_PROXY_DEST_OVERRIDE": "100.93.94.93:59075",
            "RPC_PROXY_HEADER_AS_EXTENSION": "1",
            "HTTPS_PROXY": "http://127.0.0.1:65335"
        ]

        let headerExtensionResolution = ProxySettings.resolve(
            configFileURL: nil,
            environment: headerExtensionEnv,
            isSystemProxyEnabled: { false },
            isProxyTUNActive: { false },
            isLoopbackPortOpen: { host, port in
                host == "127.0.0.1" && (port == 65335 || port == 7898)
            }
        )

        XCTAssertEqual(
            headerExtensionResolution,
            .proxy(ResolvedProxyEndpoint(scheme: .http, host: "127.0.0.1", port: 7898))
        )
    }

    func testExplicitConfigProxyURLStillOverridesActiveTUN() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("glint-proxy-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configURL = tempDir.appendingPathComponent("config.json")
        try #"{"proxyUrl": "http://127.0.0.1:7898"}"#.write(to: configURL, atomically: true, encoding: .utf8)

        let resolution = ProxySettings.resolve(
            configFileURL: configURL,
            environment: [:],
            isSystemProxyEnabled: { true },
            isProxyTUNActive: { true },
            isLoopbackPortOpen: { _, port in port == 7898 }
        )

        XCTAssertEqual(
            resolution,
            .proxy(ResolvedProxyEndpoint(scheme: .http, host: "127.0.0.1", port: 7898))
        )
    }
}
