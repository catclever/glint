import AppKit
import Foundation
import GlintCore
import WebKit

/// Transfers sole reading ownership of a pipe's `FileHandle` into a detached reader task
/// without triggering Swift 6 strict-concurrency diagnostics.
private struct PipeReaderBox: @unchecked Sendable {
    let handle: FileHandle

    func readToEnd() -> Data {
        handle.readDataToEndOfFile()
    }
}

/// Strong target box retaining an `NSMenuItem` `@MainActor` callback closure.
@MainActor
private final class BitwardenMenuActionBox: NSObject {
    let handler: @MainActor () -> Void

    init(_ handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }
}

/// `@MainActor` Bitwarden CLI (`rbw`) autofill bridge shared by Mode A Peek, Mode B Drawer,
/// and OAuth popups. Handles explicit binary discovery, `pinentry-mac`-safe `PATH` injection,
/// automatic unlock, domain/URI matching, multi-account picker `NSMenu`, TOTP clipboard copy,
/// and framework-compatible JavaScript injection.
@MainActor
final class BitwardenService: NSObject {
    static let shared = BitwardenService()

    private static let explicitRBWCandidates: [String] = [
        "/opt/homebrew/bin/rbw",
        "/usr/local/bin/rbw",
        "/usr/bin/rbw"
    ]

    private nonisolated static let processSearchPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    private var isAutofillInFlight = false

    private override init() {
        super.init()
    }

    // MARK: - Executable Resolution

    /// Resolves the `rbw` CLI binary explicitly across standard Homebrew/system paths before searching `PATH`.
    static func resolveRBWPath(
        fileManager: FileManager = .default,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        for candidate in explicitRBWCandidates where fileManager.isExecutableFile(atPath: candidate) {
            return candidate
        }

        if let rawPath = environment["PATH"] {
            for dir in rawPath.split(separator: ":") {
                let dirString = String(dir).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !dirString.isEmpty else { continue }
                let candidate = (dirString as NSString).appendingPathComponent("rbw")
                if fileManager.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }

        return nil
    }

    // MARK: - Subprocess Execution

    /// Executes `rbw` off the main actor with a LaunchServices-safe `PATH` so `rbw-agent` can locate
    /// `/opt/homebrew/bin/pinentry-mac`, reading stdout and stderr concurrently to avoid pipe deadlocks.
    nonisolated private static func runProcess(
        executablePath: String,
        arguments: [String]
    ) async -> (exitCode: Int32, stdout: Data, stderr: Data) {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments

            var env = ProcessInfo.processInfo.environment
            env["PATH"] = Self.processSearchPath
            process.environment = env

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe
            process.standardInput = FileHandle.nullDevice

            do {
                try process.run()
            } catch {
                return (exitCode: -1, stdout: Data(), stderr: Data())
            }

            let stdoutReader = PipeReaderBox(handle: stdoutPipe.fileHandleForReading)
            let stderrReader = PipeReaderBox(handle: stderrPipe.fileHandleForReading)

            let stderrTask = Task.detached(priority: .userInitiated) {
                stderrReader.readToEnd()
            }
            let stdoutData = stdoutReader.readToEnd()
            let stderrData = await stderrTask.value

            process.waitUntilExit()
            try? stdoutReader.handle.close()
            try? stderrReader.handle.close()

            return (exitCode: process.terminationStatus, stdout: stdoutData, stderr: stderrData)
        }.value
    }

    // MARK: - Public Autofill Entry Point

    /// Triggers end-to-end Bitwarden unlock, domain matching, account picker (when ambiguous/unmatched),
    /// TOTP clipboard copy, and DOM autofill for `webView`.
    func triggerAutofill(
        in webView: WKWebView,
        anchorWindow: NSWindow,
        statusToast: @escaping @MainActor (String) -> Void
    ) {
        guard let pageURL = webView.url,
              let scheme = pageURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            statusToast("当前页面不支持自动填充")
            return
        }

        guard let rbwPath = Self.resolveRBWPath() else {
            statusToast("未找到 rbw，请先安装 Bitwarden CLI")
            return
        }

        guard !isAutofillInFlight else {
            statusToast("Bitwarden 正在处理中...")
            return
        }

        isAutofillInFlight = true

        Task { @MainActor [weak self, weak webView, weak anchorWindow] in
            guard let self else { return }

            // 1. Ensure vault is unlocked (triggers macOS native pinentry-mac with Keychain / Touch ID if locked).
            let unlockedCheck = await Self.runProcess(executablePath: rbwPath, arguments: ["unlocked"])
            if unlockedCheck.exitCode != 0 {
                statusToast("正在拉起 Bitwarden 解锁...")
                let unlockResult = await Self.runProcess(executablePath: rbwPath, arguments: ["unlock"])
                guard unlockResult.exitCode == 0 else {
                    self.isAutofillInFlight = false
                    statusToast("Bitwarden 未解锁（可重试或在终端运行 rbw unlock）")
                    return
                }
            }

            guard let webView, let anchorWindow else {
                self.isAutofillInFlight = false
                return
            }

            // 2. Fetch all vault entry summaries (`rbw list --raw`, with tab-separated fallback).
            let allEntries = await self.fetchAllEntries(rbwPath: rbwPath)

            // 3. Match against the current page URL.
            let matches = BitwardenDomainMatcher.matchingEntries(for: pageURL, from: allEntries)

            // 4. Supplemental URI lookup when `rbw list` omits URIs and name-based matching finds nothing.
            if matches.isEmpty {
                if let directCredential = await self.lookupDirectCredentialByHost(for: pageURL, rbwPath: rbwPath) {
                    self.isAutofillInFlight = false
                    await self.fillCredential(
                        directCredential,
                        rbwPath: rbwPath,
                        in: webView,
                        statusToast: statusToast
                    )
                    return
                }
            }

            self.isAutofillInFlight = false

            // 5. Dispatch single match immediately or present an account picker menu.
            if matches.count == 1 {
                let single = matches[0]
                await self.fillEntry(
                    entryID: single.id,
                    displayName: single.name,
                    rbwPath: rbwPath,
                    in: webView,
                    statusToast: statusToast
                )
            } else {
                self.presentAccountPickerMenu(
                    matches: matches,
                    allEntries: allEntries,
                    pageURL: pageURL,
                    rbwPath: rbwPath,
                    webView: webView,
                    anchorWindow: anchorWindow,
                    statusToast: statusToast
                )
            }
        }
    }

    // MARK: - Entry Fetching & Supplemental URI Lookup

    private func fetchAllEntries(rbwPath: String) async -> [BitwardenEntrySummary] {
        let rawListResult = await Self.runProcess(executablePath: rbwPath, arguments: ["list", "--raw"])
        if rawListResult.exitCode == 0,
           let parsed = try? BitwardenEntrySummary.parseListJSON(rawListResult.stdout),
           !parsed.isEmpty {
            return parsed
        }

        let tsvResult = await Self.runProcess(
            executablePath: rbwPath,
            arguments: ["list", "--fields", "id,name,user,folder"]
        )
        if tsvResult.exitCode == 0,
           let output = String(data: tsvResult.stdout, encoding: .utf8) {
            return BitwardenEntrySummary.parseTabSeparatedList(output)
        }

        return []
    }

    private func lookupDirectCredentialByHost(
        for pageURL: URL,
        rbwPath: String
    ) async -> BitwardenCredential? {
        guard let rawHost = pageURL.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawHost.isEmpty else {
            return nil
        }

        var queries: [String] = [rawHost]
        let registrableDomain = DrawerLinkPolicy.registrableDomain(forHost: rawHost)
        if !registrableDomain.isEmpty, registrableDomain != rawHost {
            queries.append(registrableDomain)
        }

        for query in queries {
            let result = await Self.runProcess(executablePath: rbwPath, arguments: ["get", "--raw", query])
            guard result.exitCode == 0,
                  let credential = try? BitwardenCredential.parseGetRawJSON(result.stdout),
                  !credential.id.isEmpty else {
                continue
            }
            return credential
        }

        return nil
    }

    // MARK: - Picker NSMenu

    private func presentAccountPickerMenu(
        matches: [BitwardenEntrySummary],
        allEntries: [BitwardenEntrySummary],
        pageURL: URL,
        rbwPath: String,
        webView: WKWebView,
        anchorWindow: NSWindow,
        statusToast: @escaping @MainActor (String) -> Void
    ) {
        guard anchorWindow.isVisible, let contentView = anchorWindow.contentView else {
            return
        }

        let menu = NSMenu()

        if matches.count > 1 {
            let header = NSMenuItem(title: "选择要填充的 Bitwarden 账号", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            for match in matches {
                let itemTitle = Self.menuTitle(for: match)
                let item = makeMenuItem(title: itemTitle) { [weak self, weak webView] in
                    guard let self, let webView else { return }
                    Task { @MainActor in
                        await self.fillEntry(
                            entryID: match.id,
                            displayName: match.name,
                            rbwPath: rbwPath,
                            in: webView,
                            statusToast: statusToast
                        )
                    }
                }
                menu.addItem(item)
            }
        } else {
            let header = NSMenuItem(
                title: "未自动匹配 \(GlintTheme.displayHost(for: pageURL))",
                action: nil,
                keyEquivalent: ""
            )
            header.isEnabled = false
            menu.addItem(header)
        }

        menu.addItem(.separator())

        let allEntriesItem = NSMenuItem(
            title: "全部 Bitwarden 条目 (\(allEntries.count))",
            action: nil,
            keyEquivalent: ""
        )
        let allSubmenu = NSMenu()
        let sortedEntries = allEntries.sorted { lhs, rhs in
            let nameCmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if nameCmp != .orderedSame {
                return nameCmp == .orderedAscending
            }
            let userCmp = (lhs.user ?? "").localizedCaseInsensitiveCompare(rhs.user ?? "")
            if userCmp != .orderedSame {
                return userCmp == .orderedAscending
            }
            return lhs.id < rhs.id
        }

        if sortedEntries.isEmpty {
            let emptyItem = NSMenuItem(title: "（无可用条目）", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            allSubmenu.addItem(emptyItem)
        } else {
            for entry in sortedEntries {
                let itemTitle = Self.menuTitle(for: entry)
                let item = makeMenuItem(title: itemTitle) { [weak self, weak webView] in
                    guard let self, let webView else { return }
                    Task { @MainActor in
                        await self.fillEntry(
                            entryID: entry.id,
                            displayName: entry.name,
                            rbwPath: rbwPath,
                            in: webView,
                            statusToast: statusToast
                        )
                    }
                }
                allSubmenu.addItem(item)
            }
        }
        allEntriesItem.submenu = allSubmenu
        menu.addItem(allEntriesItem)

        menu.addItem(.separator())

        let lockItem = makeMenuItem(title: "锁定 Bitwarden") {
            Task { @MainActor in
                _ = await Self.runProcess(executablePath: rbwPath, arguments: ["lock"])
                statusToast("Bitwarden 已锁定")
            }
        }
        menu.addItem(lockItem)

        let anchorX = max(contentView.bounds.midX - 110.0, 16.0)
        let anchorY: CGFloat = contentView.isFlipped
            ? min(44.0, max(contentView.bounds.height - 16.0, 16.0))
            : max(contentView.bounds.maxY - 44.0, 16.0)
        menu.popUp(positioning: nil, at: NSPoint(x: anchorX, y: anchorY), in: contentView)
    }

    private static func menuTitle(for entry: BitwardenEntrySummary) -> String {
        if let user = entry.user, !user.isEmpty {
            return "\(entry.name) · \(user)"
        }
        return entry.name
    }

    private func makeMenuItem(title: String, action: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(handleMenuItemAction(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = BitwardenMenuActionBox(action)
        return item
    }

    @objc private func handleMenuItemAction(_ sender: NSMenuItem) {
        (sender.representedObject as? BitwardenMenuActionBox)?.handler()
    }

    // MARK: - Credential Fetch & DOM Injection

    private func fillEntry(
        entryID: String,
        displayName: String,
        rbwPath: String,
        in webView: WKWebView,
        statusToast: @escaping @MainActor (String) -> Void
    ) async {
        let getResult = await Self.runProcess(executablePath: rbwPath, arguments: ["get", "--raw", entryID])
        guard getResult.exitCode == 0,
              let credential = try? BitwardenCredential.parseGetRawJSON(getResult.stdout) else {
            statusToast("读取 Bitwarden 条目失败：\(displayName)")
            return
        }

        await fillCredential(credential, rbwPath: rbwPath, in: webView, statusToast: statusToast)
    }

    private func fillCredential(
        _ credential: BitwardenCredential,
        rbwPath: String,
        in webView: WKWebView,
        statusToast: @escaping @MainActor (String) -> Void
    ) async {
        var totpCopied = false
        if credential.hasTotp {
            let codeResult = await Self.runProcess(executablePath: rbwPath, arguments: ["code", credential.id])
            if codeResult.exitCode == 0,
               let rawCode = String(data: codeResult.stdout, encoding: .utf8)?
                   .trimmingCharacters(in: .whitespacesAndNewlines),
               !rawCode.isEmpty {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(rawCode, forType: .string)
                totpCopied = true
            }
        }

        let script = BitwardenAutofillScript.build(
            username: credential.username,
            password: credential.password
        )

        do {
            let result = try await webView.evaluateJavaScript(script)
            var filledUsername = false
            var filledPassword = false
            if let dict = result as? [String: Any] {
                filledUsername = (dict["filledUsername"] as? Bool)
                    ?? ((dict["filledUsername"] as? NSNumber)?.boolValue ?? false)
                filledPassword = (dict["filledPassword"] as? Bool)
                    ?? ((dict["filledPassword"] as? NSNumber)?.boolValue ?? false)
            }

            if filledUsername || filledPassword {
                statusToast(
                    totpCopied
                        ? "Bitwarden 已填充（验证码已复制）"
                        : "Bitwarden 已填充：\(credential.name)"
                )
            } else {
                statusToast(
                    totpCopied
                        ? "未检测到登录框（验证码已复制）"
                        : "未检测到可见登录输入框"
                )
            }
        } catch {
            statusToast(
                totpCopied
                    ? "页面填充失败（验证码已复制）"
                    : "页面填充失败"
            )
        }
    }
}
