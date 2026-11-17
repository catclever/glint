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
}
