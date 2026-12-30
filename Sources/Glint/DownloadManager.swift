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

    /*
     * [Bug Fix — Real-Time `WKDownload.progress` Observation & Ephemeral DataStore Retention]
     * 1. Problem Fixed: `GlintDownloadManager` previously only fired `onStarted` once without observing
     *    `WKDownload.progress`, leaving users with no live progress feedback; additionally, dismissing an
     *    ephemeral Mode A window mid-download could deallocate its `nonPersistent()` `WKWebsiteDataStore`.
     * 2. Resolution Logic: Retain `download.webView?.configuration.websiteDataStore` on `ActiveDownloadEntry`
     *    for the transfer lifetime, observe `download.progress` KVO (`completedUnitCount`, `totalUnitCount`,
     *    `fractionCompleted`) with `response.expectedContentLength` fallback, emit throttled `DownloadProgressSnapshot`
     *    updates on `@MainActor`, and invalidate all KVO tokens on completion, failure, and `deinit`.
     * 3. Caveats for Subsequent Development: Always call `invalidateObservations()` before dropping an
     *    `ActiveDownloadEntry` so KVO callbacks never fire after teardown; `observations` is mutated strictly
     *    on `@MainActor` and cleared in `deinit` under exclusive ownership.
     */
    private final class ActiveDownloadEntry {
        let download: WKDownload
        let retainedDataStore: WKWebsiteDataStore?
        var destinationURL: URL?
        var displayFilename: String
        var expectedContentLength: Int64 = -1
        nonisolated(unsafe) var observations: [NSKeyValueObservation] = []
        var lastEmittedProgressTimestamp: ContinuousClock.Instant?
        var lastEmittedPercent: Int?
        var didEmitNonZeroBytes: Bool = false
        let onStarted: (@MainActor (String) -> Void)?
        let onProgress: (@MainActor (DownloadProgressSnapshot) -> Void)?
        let onFinished: (@MainActor (URL, String) -> Void)?
        let onFailed: (@MainActor (String, String) -> Void)?

        init(
            download: WKDownload,
            retainedDataStore: WKWebsiteDataStore?,
            displayFilename: String,
            onStarted: (@MainActor (String) -> Void)?,
            onProgress: (@MainActor (DownloadProgressSnapshot) -> Void)?,
            onFinished: (@MainActor (URL, String) -> Void)?,
            onFailed: (@MainActor (String, String) -> Void)?
        ) {
            self.download = download
            self.retainedDataStore = retainedDataStore
            self.displayFilename = displayFilename
            self.onStarted = onStarted
            self.onProgress = onProgress
            self.onFinished = onFinished
            self.onFailed = onFailed
        }

        nonisolated func invalidateObservations() {
            for observation in observations {
                observation.invalidate()
            }
            observations.removeAll()
        }

        deinit {
            invalidateObservations()
        }
    }

    private var activeDownloads: [ObjectIdentifier: ActiveDownloadEntry] = [:]

    /// Current number of active in-flight downloads managed by Glint.
    var activeDownloadCount: Int {
        activeDownloads.count
    }

    private override init() {
        super.init()
    }

    /// Attaches `self` as `download.delegate`, retains `download` and its `WKWebsiteDataStore` until
    /// `downloadDidFinish` or `didFailWithError` completes, and streams throttled `DownloadProgressSnapshot` updates.
    func attach(
        _ download: WKDownload,
        onStarted: (@MainActor (String) -> Void)? = nil,
        onProgress: (@MainActor (DownloadProgressSnapshot) -> Void)? = nil,
        onFinished: (@MainActor (URL, String) -> Void)? = nil,
        onFailed: (@MainActor (String, String) -> Void)? = nil
    ) {
        let initialFilename = DownloadPolicy.sanitizedFilename(
            suggested: nil,
            fallbackURL: download.originalRequest?.url
        )
        let retainedDataStore = download.webView?.configuration.websiteDataStore
        let entry = ActiveDownloadEntry(
            download: download,
            retainedDataStore: retainedDataStore,
            displayFilename: initialFilename,
            onStarted: onStarted,
            onProgress: onProgress,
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
            entry?.invalidateObservations()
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
            entry.expectedContentLength = response.expectedContentLength
            entry.onStarted?(displayFilename)
            startProgressObservation(for: entry, key: key)
            emitProgressSnapshot(for: key, force: true)
        }

        return destURL
    }

    func downloadDidFinish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        guard let entry = activeDownloads.removeValue(forKey: key) else {
            return
        }
        entry.invalidateObservations()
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
        entry.invalidateObservations()
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        entry.onFailed?(entry.displayFilename, nsError.localizedDescription)
    }

    // MARK: - Private Progress Observation

    private func startProgressObservation(for entry: ActiveDownloadEntry, key: ObjectIdentifier) {
        entry.invalidateObservations()
        let progress = entry.download.progress

        let completedObs = progress.observe(\.completedUnitCount, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.emitProgressSnapshot(for: key, force: false)
            }
        }
        let totalObs = progress.observe(\.totalUnitCount, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.emitProgressSnapshot(for: key, force: false)
            }
        }
        let fractionObs = progress.observe(\.fractionCompleted, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.emitProgressSnapshot(for: key, force: false)
            }
        }
        entry.observations = [completedObs, totalObs, fractionObs]
    }

    private func emitProgressSnapshot(for key: ObjectIdentifier, force: Bool) {
        guard let entry = activeDownloads[key] else {
            return
        }

        let progress = entry.download.progress
        let completed = max(Int64(0), progress.completedUnitCount)
        let progressTotal = progress.totalUnitCount

        let effectiveTotal: Int64
        if progressTotal > 0 {
            effectiveTotal = progressTotal
        } else if entry.expectedContentLength > 0 {
            effectiveTotal = entry.expectedContentLength
        } else {
            effectiveTotal = -1
        }

        let explicitFraction: Double?
        if progressTotal > 0 {
            let kvoFraction = progress.fractionCompleted
            if kvoFraction.isFinite && (kvoFraction > 0.0 || completed == 0) {
                explicitFraction = kvoFraction
            } else {
                explicitFraction = Double(completed) / Double(progressTotal)
            }
        } else if effectiveTotal > 0 {
            explicitFraction = Double(completed) / Double(effectiveTotal)
        } else {
            explicitFraction = nil
        }

        let snapshot = DownloadProgressSnapshot(
            filename: entry.displayFilename,
            completedBytes: completed,
            totalBytes: effectiveTotal,
            fractionCompleted: explicitFraction,
            activeCount: activeDownloads.count
        )

        let currentPercent = snapshot.fractionCompleted.map {
            Int((min(max($0, 0.0), 1.0) * 100.0).rounded())
        }
        let now = ContinuousClock.now
        let isFirstNonZeroBytes = !entry.didEmitNonZeroBytes && completed > 0
        let percentAdvanced = currentPercent != nil && currentPercent != entry.lastEmittedPercent
        let reachedComplete = currentPercent == 100 && entry.lastEmittedPercent != 100
        let throttleElapsed: Bool = {
            guard let last = entry.lastEmittedProgressTimestamp else { return true }
            return (now - last) >= .milliseconds(80)
        }()

        guard force || isFirstNonZeroBytes || percentAdvanced || reachedComplete || throttleElapsed else {
            return
        }

        if completed > 0 {
            entry.didEmitNonZeroBytes = true
        }
        entry.lastEmittedProgressTimestamp = now
        entry.lastEmittedPercent = currentPercent
        entry.onProgress?(snapshot)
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
