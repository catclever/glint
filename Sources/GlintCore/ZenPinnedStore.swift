import Foundation

/// A pinned sidebar tab or Essential (favorite) entry extracted from Zen Browser's session data.
public struct ZenPinnedEntry: Equatable, Hashable, Sendable {
    public let url: URL
    public let isEssential: Bool

    public init(url: URL, isEssential: Bool) {
        self.url = url
        self.isEssential = isEssential
    }
}

/// Pure-Swift decompressor for Mozilla's `mozLz40\0` framed LZ4 format used by Zen/Firefox session files.
public enum MozLZ4 {
    /// 8-byte Mozilla LZ4 header magic (`"mozLz40\0"`).
    public static let magicHeader: [UInt8] = Array("mozLz40\0".utf8)
    /// Safety cap (64 MiB) guarding against corrupt uncompressed-size headers.
    public static let maxUncompressedBytes = 64 * 1024 * 1024

    /// Decompresses `mozLz40\0`-framed `data`, returning `nil` on any malformed header or stream error.
    public static func decompress(_ data: Data) -> Data? {
        guard data.count >= 12 else {
            return nil
        }

        let bytes = [UInt8](data)
        for index in 0 ..< magicHeader.count {
            if bytes[index] != magicHeader[index] {
                return nil
            }
        }

        let expectedSize = Int(UInt32(bytes[8])
            | (UInt32(bytes[9]) << 8)
            | (UInt32(bytes[10]) << 16)
            | (UInt32(bytes[11]) << 24))

        guard expectedSize >= 0, expectedSize <= maxUncompressedBytes else {
            return nil
        }

        var output: [UInt8] = []
        output.reserveCapacity(expectedSize)

        var cursor = 12
        let inputCount = bytes.count

        if expectedSize == 0 {
            return cursor == inputCount ? Data() : nil
        }

        while cursor < inputCount {
            let token = Int(bytes[cursor])
            cursor += 1

            var literalLength = token >> 4
            if literalLength == 15 {
                while true {
                    guard cursor < inputCount else { return nil }
                    let extra = Int(bytes[cursor])
                    cursor += 1
                    literalLength += extra
                    if output.count + literalLength > expectedSize {
                        return nil
                    }
                    if extra != 255 {
                        break
                    }
                }
            }

            guard cursor + literalLength <= inputCount,
                  output.count + literalLength <= expectedSize else {
                return nil
            }

            if literalLength > 0 {
                output.append(contentsOf: bytes[cursor ..< (cursor + literalLength)])
                cursor += literalLength
            }

            if cursor >= inputCount {
                break
            }

            guard cursor + 2 <= inputCount else {
                return nil
            }
            let offset = Int(bytes[cursor]) | (Int(bytes[cursor + 1]) << 8)
            cursor += 2

            guard offset > 0, offset <= output.count else {
                return nil
            }

            var matchLength = (token & 0x0F) + 4
            if (token & 0x0F) == 15 {
                while true {
                    guard cursor < inputCount else { return nil }
                    let extra = Int(bytes[cursor])
                    cursor += 1
                    matchLength += extra
                    if output.count + matchLength > expectedSize {
                        return nil
                    }
                    if extra != 255 {
                        break
                    }
                }
            }

            guard output.count + matchLength <= expectedSize else {
                return nil
            }

            // Copy byte-by-byte so overlapping RLE matches (`offset < matchLength`) expand properly.
            for _ in 0 ..< matchLength {
                let sourceIndex = output.count - offset
                output.append(output[sourceIndex])
            }
        }

        guard output.count == expectedSize else {
            return nil
        }
        return Data(output)
    }
}

/// Discovers Zen Browser profiles on disk and extracts pinned sidebar & Essential URLs with mtime/size caching.
///
/// Marked `@unchecked Sendable` because all mutable cache state is synchronized by `NSLock`.
public final class ZenPinnedStore: @unchecked Sendable {
    public static let shared = ZenPinnedStore()

    private static let sessionCandidateRelativePaths = [
        "zen-sessions.jsonlz4",
        "sessionstore-backups/recovery.jsonlz4",
        "sessionstore.jsonlz4"
    ]

    private struct FileFingerprint: Equatable {
        let path: String
        let modificationTime: TimeInterval
        let size: UInt64
    }

    private let zenSupportDirectory: URL
    private let fileManager: FileManager
    private let lock = NSLock()
    private var cachedFingerprints: [FileFingerprint]?
    private var cachedEntries: [ZenPinnedEntry] = []

    public static func defaultSupportDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("zen", isDirectory: true)
    }

    public init(
        zenSupportDirectory: URL = ZenPinnedStore.defaultSupportDirectory(),
        fileManager: FileManager = .default
    ) {
        self.zenSupportDirectory = zenSupportDirectory
        self.fileManager = fileManager
    }

    /// Discovers Zen profile directories containing session files, prioritizing `[Install*]` / `installs.ini`
    /// active-install defaults over `[Profile*]` sections (avoiding empty default profile folders).
    public static func discoverProfileDirectories(
        in supportDir: URL,
        fileManager: FileManager = .default
    ) -> [URL] {
        var discovered: [URL] = []
        var seenPaths = Set<String>()

        func appendIfValidSessionDirectory(_ candidate: URL) {
            let standardized = candidate.standardizedFileURL
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: standardized.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                return
            }
            let hasSessionFile = sessionCandidateRelativePaths.contains { relPath in
                fileManager.fileExists(atPath: standardized.appendingPathComponent(relPath).path)
            }
            guard hasSessionFile else {
                return
            }
            if seenPaths.insert(standardized.path).inserted {
                discovered.append(standardized)
            }
        }

        let installsINI = parseINISections(at: supportDir.appendingPathComponent("installs.ini"))
        let profilesINI = parseINISections(at: supportDir.appendingPathComponent("profiles.ini"))

        // Priority 1: Active install defaults from `profiles.ini` `[Install*]` and `installs.ini` sections.
        for section in profilesINI where section.name.lowercased().hasPrefix("install") {
            if let rawDefault = section.values["default"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawDefault.isEmpty {
                appendIfValidSessionDirectory(resolveProfilePath(rawDefault, isRelative: true, supportDir: supportDir))
            }
        }
        for section in installsINI {
            if let rawDefault = section.values["default"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawDefault.isEmpty {
                appendIfValidSessionDirectory(resolveProfilePath(rawDefault, isRelative: true, supportDir: supportDir))
            }
        }

        if !discovered.isEmpty {
            return discovered
        }

        // Priority 2: `[Profile*]` sections (preferring `Default=1` entries first).
        let profileSections = profilesINI.filter { $0.name.lowercased().hasPrefix("profile") }
        let sortedProfileSections = profileSections.sorted { lhs, rhs in
            let lhsDefault = lhs.values["default"] == "1"
            let rhsDefault = rhs.values["default"] == "1"
            if lhsDefault != rhsDefault {
                return lhsDefault && !rhsDefault
            }
            return false
        }
        for section in sortedProfileSections {
            guard let rawPath = section.values["path"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawPath.isEmpty else {
                continue
            }
            let isRelative = section.values["isrelative"] != "0"
            appendIfValidSessionDirectory(resolveProfilePath(rawPath, isRelative: isRelative, supportDir: supportDir))
        }

        if !discovered.isEmpty {
            return discovered
        }

        // Priority 3: Fallback scan of `<supportDir>/Profiles/*`.
        let profilesRoot = supportDir.appendingPathComponent("Profiles", isDirectory: true)
        if let children = try? fileManager.contentsOfDirectory(
            at: profilesRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                appendIfValidSessionDirectory(child)
            }
        }

        return discovered
    }

    /// Parses either `zen-sessions.jsonlz4` JSON or Firefox `recovery.jsonlz4`/`sessionstore.jsonlz4` JSON
    /// into deduplicated `ZenPinnedEntry` items, excluding empty placeholders and auth/SSO redirect hosts.
    public static func parseSessionJSON(_ data: Data) -> [ZenPinnedEntry] {
        guard let decoded = try? JSONDecoder().decode(RawSessionDocument.self, from: data) else {
            return []
        }

        var allTabs: [RawSessionTab] = []
        if let topTabs = decoded.tabs {
            allTabs.append(contentsOf: topTabs)
        }
        if let windows = decoded.windows {
            for window in windows {
                if let windowTabs = window.tabs {
                    allTabs.append(contentsOf: windowTabs)
                }
            }
        }

        var essentialByURL: [String: Bool] = [:]
        var orderedURLs: [URL] = []

        func recordCandidate(_ rawURLString: String?, isEssential: Bool) {
            guard let raw = rawURLString?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  let url = URL(string: raw),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = url.host?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !host.isEmpty else {
                return
            }

            // Skip transient login/SSO redirect hosts captured inside expired tabs.
            if DrawerLinkPolicy.isAuthOrLandingHost(host) {
                return
            }

            let key = url.absoluteString
            if let existing = essentialByURL[key] {
                essentialByURL[key] = existing || isEssential
            } else {
                essentialByURL[key] = isEssential
                orderedURLs.append(url)
            }
        }

        for tab in allTabs {
            let isEssential = (tab.zenEssential == true)
            let isPinned = (tab.pinned == true)
            guard (isPinned || isEssential), tab.zenIsEmpty != true else {
                continue
            }

            if let entries = tab.entries, !entries.isEmpty {
                let activeEntry: RawSessionEntry?
                if let oneBasedIndex = tab.index,
                   oneBasedIndex >= 1,
                   oneBasedIndex <= entries.count {
                    activeEntry = entries[oneBasedIndex - 1]
                } else {
                    activeEntry = entries.last
                }
                recordCandidate(activeEntry?.url, isEssential: isEssential)
            }

            let initialState = tab._zenPinnedInitialState ?? tab.zenPinnedInitialState
            recordCandidate(initialState?.entry?.url, isEssential: isEssential)
        }

        return orderedURLs.map { url in
            ZenPinnedEntry(url: url, isEssential: essentialByURL[url.absoluteString] ?? false)
        }
    }

    /// Returns cached or freshly parsed pinned/Essential entries across discovered Zen profiles.
    /// Returns `[]` safely if Zen is not installed or session files cannot be read.
    public func pinnedEntries() -> [ZenPinnedEntry] {
        let profileDirs = Self.discoverProfileDirectories(in: zenSupportDirectory, fileManager: fileManager)
        guard !profileDirs.isEmpty else {
            lock.lock()
            cachedFingerprints = []
            cachedEntries = []
            lock.unlock()
            return []
        }

        var sessionFiles: [URL] = []
        for dir in profileDirs {
            let zenSessions = dir.appendingPathComponent("zen-sessions.jsonlz4")
            if fileManager.fileExists(atPath: zenSessions.path) {
                sessionFiles.append(zenSessions)
            }
            let recovery = dir.appendingPathComponent("sessionstore-backups/recovery.jsonlz4")
            let fallbackStore = dir.appendingPathComponent("sessionstore.jsonlz4")
            if fileManager.fileExists(atPath: recovery.path) {
                sessionFiles.append(recovery)
            } else if fileManager.fileExists(atPath: fallbackStore.path) {
                sessionFiles.append(fallbackStore)
            }
        }

        var fingerprintTargets = sessionFiles
        for iniName in ["profiles.ini", "installs.ini"] {
            let iniURL = zenSupportDirectory.appendingPathComponent(iniName)
            if fileManager.fileExists(atPath: iniURL.path) {
                fingerprintTargets.append(iniURL)
            }
        }

        let currentFingerprints = fingerprintTargets.compactMap { fingerprint(for: $0) }

        lock.lock()
        if let cachedFingerprints, cachedFingerprints == currentFingerprints {
            let entries = cachedEntries
            lock.unlock()
            return entries
        }
        lock.unlock()

        var mergedEssentialByURL: [String: Bool] = [:]
        var orderedURLs: [URL] = []

        for fileURL in sessionFiles {
            guard let compressed = try? Data(contentsOf: fileURL),
                  let decompressed = MozLZ4.decompress(compressed) else {
                continue
            }
            let parsed = Self.parseSessionJSON(decompressed)
            for entry in parsed {
                let key = entry.url.absoluteString
                if let existing = mergedEssentialByURL[key] {
                    mergedEssentialByURL[key] = existing || entry.isEssential
                } else {
                    mergedEssentialByURL[key] = entry.isEssential
                    orderedURLs.append(entry.url)
                }
            }
        }

        let mergedEntries = orderedURLs.map { url in
            ZenPinnedEntry(url: url, isEssential: mergedEssentialByURL[url.absoluteString] ?? false)
        }

        lock.lock()
        cachedFingerprints = currentFingerprints
        cachedEntries = mergedEntries
        lock.unlock()

        return mergedEntries
    }

    // MARK: - Private INI & File Helpers

    private struct INISection {
        let name: String
        var values: [String: String] = [:]
    }

    private static func parseINISections(at fileURL: URL) -> [INISection] {
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return []
        }

        var sections: [INISection] = []
        var current: INISection?

        for rawLine in content.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") {
                continue
            }
            if line.hasPrefix("[") && line.hasSuffix("]") && line.count >= 2 {
                if let finished = current {
                    sections.append(finished)
                }
                let sectionName = String(line.dropFirst().dropLast())
                current = INISection(name: sectionName)
                continue
            }
            if let equalsIdx = line.firstIndex(of: "=") {
                let key = String(line[..<equalsIdx]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let value = String(line[line.index(after: equalsIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if current != nil {
                    current?.values[key] = value
                }
            }
        }

        if let finished = current {
            sections.append(finished)
        }
        return sections
    }

    private static func resolveProfilePath(_ rawPath: String, isRelative: Bool, supportDir: URL) -> URL {
        if isRelative {
            return supportDir.appendingPathComponent(rawPath, isDirectory: true)
        }
        return URL(fileURLWithPath: rawPath, isDirectory: true)
    }

    private func fingerprint(for fileURL: URL) -> FileFingerprint? {
        guard let attrs = try? fileManager.attributesOfItem(atPath: fileURL.path) else {
            return nil
        }
        let modDate = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        return FileFingerprint(
            path: fileURL.standardizedFileURL.path,
            modificationTime: modDate,
            size: size
        )
    }
}

// MARK: - Session JSON Decodable Models

private struct RawSessionDocument: Decodable {
    let tabs: [RawSessionTab]?
    let windows: [RawSessionWindow]?
}

private struct RawSessionWindow: Decodable {
    let tabs: [RawSessionTab]?
}

private struct RawSessionTab: Decodable {
    let pinned: Bool?
    let zenEssential: Bool?
    let zenIsEmpty: Bool?
    let index: Int?
    let entries: [RawSessionEntry]?
    let _zenPinnedInitialState: RawPinnedInitialState?
    let zenPinnedInitialState: RawPinnedInitialState?
}

private struct RawPinnedInitialState: Decodable {
    let entry: RawSessionEntry?
}

private struct RawSessionEntry: Decodable {
    let url: String?
}
