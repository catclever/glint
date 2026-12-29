import AppKit
import Foundation
import GlintCore
import WebKit

// MARK: - GlintDownloadManager

/// Centralized `@MainActor` `WKDownloadDelegate` manager shared by Mode B, Mode A Peek, and OAuth popups.
/// Retains every in-flight `WKDownload` until completion/failure so ARC never prematurely cancels active
/// transfers, writes sanitized collision-free filenames into `~/Downloads`, and supports revealing
/// downloaded files directly in Finder.
@MainActor
final class GlintDownloadManager: NSObject, WKDownloadDelegate {
    static let shared = GlintDownloadManager()

    private final class ActiveDownloadEntry {
        let download: WKDownload
        var destinationURL: URL?
        var displayFilename: String
        let onStarted: (@MainActor (String) -> Void)?
        let onFinished: (@MainActor (URL, String) -> Void)?
        let onFailed: (@MainActor (String, String) -> Void)?

        init(
            download: WKDownload,
            displayFilename: String,
            onStarted: (@MainActor (String) -> Void)?,
            onFinished: (@MainActor (URL, String) -> Void)?,
            onFailed: (@MainActor (String, String) -> Void)?
        ) {
            self.download = download
            self.displayFilename = displayFilename
            self.onStarted = onStarted
            self.onFinished = onFinished
            self.onFailed = onFailed
        }
    }

    private var activeDownloads: [ObjectIdentifier: ActiveDownloadEntry] = [:]

    private override init() {
        super.init()
    }

    /// Attaches `self` as `download.delegate` and retains `download` until `downloadDidFinish`
    /// or `didFailWithError` completes.
    func attach(
        _ download: WKDownload,
        onStarted: (@MainActor (String) -> Void)? = nil,
        onFinished: (@MainActor (URL, String) -> Void)? = nil,
        onFailed: (@MainActor (String, String) -> Void)? = nil
    ) {
        let initialFilename = DownloadPolicy.sanitizedFilename(
            suggested: nil,
            fallbackURL: download.originalRequest?.url
        )
        let entry = ActiveDownloadEntry(
            download: download,
            displayFilename: initialFilename,
            onStarted: onStarted,
            onFinished: onFinished,
            onFailed: onFailed
        )
        activeDownloads[ObjectIdentifier(download)] = entry
        download.delegate = self
    }

    /// Reveals the completed download in Finder and selects it.
    func revealInFinder(_ fileURL: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    // MARK: - WKDownloadDelegate

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String
    ) async -> URL? {
        let fileManager = FileManager.default
        let downloadsDirectory = fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)

        let cleanName = DownloadPolicy.sanitizedFilename(
            suggested: suggestedFilename,
            fallbackURL: response.url ?? download.originalRequest?.url
        )

        do {
            try fileManager.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
        } catch {
            let key = ObjectIdentifier(download)
            let entry = activeDownloads.removeValue(forKey: key)
            entry?.onFailed?(cleanName, error.localizedDescription)
            return nil
        }

        // Guard against simultaneous downloads reserving the exact same filename before disk creation completes.
        let reservedPaths = Set(
            activeDownloads.values.compactMap { $0.destinationURL?.standardizedFileURL.path }
        )
        let destURL = DownloadPolicy.uniqueDestinationURL(
            directory: downloadsDirectory,
            filename: cleanName,
            fileExists: { candidate in
                reservedPaths.contains(candidate.standardizedFileURL.path)
                    || fileManager.fileExists(atPath: candidate.path)
            }
        )
        let displayFilename = destURL.lastPathComponent

        let key = ObjectIdentifier(download)
        if let entry = activeDownloads[key] {
            entry.destinationURL = destURL
            entry.displayFilename = displayFilename
            entry.onStarted?(displayFilename)
        }

        return destURL
    }

    func downloadDidFinish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        guard let entry = activeDownloads.removeValue(forKey: key) else {
            return
        }
        if let destinationURL = entry.destinationURL {
            entry.onFinished?(destinationURL, entry.displayFilename)
        }
    }

    func download(
        _ download: WKDownload,
        didFailWithError error: any Error,
        resumeData: Data?
    ) {
        let key = ObjectIdentifier(download)
        guard let entry = activeDownloads.removeValue(forKey: key) else {
            return
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        entry.onFailed?(entry.displayFilename, nsError.localizedDescription)
    }
}

// MARK: - GlintFilePicker

/// Shared native macOS `NSOpenPanel` presenter for `WKUIDelegate.webView(_:runOpenPanelWith:...)`
/// across Mode B, Mode A Peek, and OAuth popup windows.
@MainActor
enum GlintFilePicker {
    @MainActor
    private final class CompletionGate {
        private var completionHandler: (@MainActor ([URL]?) -> Void)?

        init(_ completionHandler: @escaping @MainActor ([URL]?) -> Void) {
            self.completionHandler = completionHandler
        }

        func complete(with urls: [URL]?) {
            guard let handler = completionHandler else { return }
            completionHandler = nil
            handler(urls)
        }
    }

    /// Presents a native `NSOpenPanel` configured from `WKOpenPanelParameters`, attached as a sheet
    /// when `anchorWindow` is visible, and guarantees `completionHandler` runs exactly once on `@MainActor`.
    static func presentOpenPanel(
        parameters: WKOpenPanelParameters,
        anchorWindow: NSWindow?,
        completionHandler: @escaping @MainActor ([URL]?) -> Void
    ) {
        let openPanel = NSOpenPanel()
        openPanel.allowsMultipleSelection = parameters.allowsMultipleSelection
        openPanel.canChooseDirectories = parameters.allowsDirectories
        openPanel.canChooseFiles = !parameters.allowsDirectories
        openPanel.resolvesAliases = true

        let gate = CompletionGate(completionHandler)
        NSApp.activate(ignoringOtherApps: true)

        if let anchorWindow, anchorWindow.isVisible {
            openPanel.beginSheetModal(for: anchorWindow) { response in
                Task { @MainActor in
                    gate.complete(with: response == .OK ? openPanel.urls : nil)
                }
            }
        } else {
            openPanel.begin { response in
                Task { @MainActor in
                    gate.complete(with: response == .OK ? openPanel.urls : nil)
                }
            }
        }
    }
}
