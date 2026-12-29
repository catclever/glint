import Foundation

/// Pure, platform-independent download decision, attachment URL recognition,
/// filename sanitization, and unique destination path helpers for Glint's WebKit controllers.
public enum DownloadPolicy: Sendable {
    /// MIME types that browsers treat as forced binary downloads even if WebKit reports `canShowMIMEType == true`.
    private static let forceDownloadMIMETypes: Set<String> = [
        "application/octet-stream",
        "application/force-download",
        "application/x-download"
    ]

    /// Multi-part archive extensions preserved intact when suffixing duplicate filenames or truncating long names.
    private static let compoundArchiveExtensions: [String] = [
        "tar.gz",
        "tar.xz",
        "tar.bz2",
        "tar.zst",
        "tar.lz4"
    ]

    /// Path fragments indicating an attachment/file download endpoint on `dl.*` / `download.*` hosts.
    private static let downloadHostAttachmentPathMarkers: [String] = [
        "/attach",
        "/download",
        "/dl/",
        "/file/",
        "/files/",
        "/export"
    ]

    /// Maximum character / UTF-8 byte length for sanitized download filenames (leaving room for ` (N)` suffixing).
    private static let maxSanitizedFilenameLength = 180

    /// Returns `true` when an HTTP/WebKit navigation response should be converted into a `WKDownload`
    /// instead of rendered inline in the `WKWebView`.
    ///
    /// - Parameters:
    ///   - canShowMIMEType: `WKNavigationResponse.canShowMIMEType`.
    ///   - contentDispositionHeader: Raw `Content-Disposition` HTTP header value, if present.
    ///   - mimeType: Response MIME type (may include parameters such as `; charset=utf-8`).
    public static func shouldDownloadResponse(
        canShowMIMEType: Bool,
        contentDispositionHeader: String?,
        mimeType: String? = nil
    ) -> Bool {
        if !canShowMIMEType {
            return true
        }

        if let rawDisposition = contentDispositionHeader {
            let trimmed = rawDisposition.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let dispositionType = trimmed.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
                .first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if dispositionType == "attachment"
                || dispositionType.hasPrefix("attachment ")
                || dispositionType.hasPrefix("attachment\t") {
                return true
            }
        }

        if let rawMIME = mimeType {
            let normalizedMIME = rawMIME
                .split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
                .first?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            if forceDownloadMIMETypes.contains(normalizedMIME) {
                return true
            }
        }

        return false
    }

    /// Returns `true` when `url` is an HTTP(S) URL carrying explicit attachment download indicators
    /// (such as Gmail's `mail-attachment.*` / `disp=safe` / `disp=attd`, signed S3/OSS/COS
    /// `response-content-disposition=attachment`, `download=1|true`, `action=download`, or
    /// `dl.*` / `download.*` hosts with attachment paths).
    public static func isAttachmentDownloadURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return false
        }

        if let rawHost = url.host {
            let host = normalizeHost(rawHost)
            if host.hasPrefix("mail-attachment.") {
                return true
            }
            if host.hasPrefix("dl.") || host.hasPrefix("download.") {
                let lowerPath = url.path.lowercased()
                if downloadHostAttachmentPathMarkers.contains(where: { lowerPath.contains($0) }) {
                    return true
                }
            }
        }

        if let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            for item in queryItems {
                let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let value = (item.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

                if name == "disp" && (value == "safe" || value == "attd") {
                    return true
                }
                if name == "download" && (value == "1" || value == "true") {
                    return true
                }
                if name == "response-content-disposition" && value.contains("attachment") {
                    return true
                }
                if name == "action" && value == "download" {
                    return true
                }
            }
        }

        return false
    }

    /// Sanitizes a server-suggested or URL-derived filename so it is safe to save inside `~/Downloads`:
    /// strips directory components (`/` and `\`), trims whitespace/control characters, replaces `:`, `/`, `\`,
    /// and `\0` with `_`, strips leading dots so hidden dotfiles cannot be written, truncates overly long
    /// names while preserving the file extension, and falls back to `fallbackURL?.lastPathComponent` or `"download"`.
    public static func sanitizedFilename(suggested: String?, fallbackURL: URL?) -> String {
        if let suggested {
            let candidate = sanitizeCandidate(suggested)
            if !candidate.isEmpty {
                return truncatePreservingExtension(candidate, maxLength: maxSanitizedFilenameLength)
            }
        }

        if let fallbackURL {
            let lastComponent = fallbackURL.lastPathComponent
            if !lastComponent.isEmpty && lastComponent != "/" && lastComponent != "." && lastComponent != ".." {
                let candidate = sanitizeCandidate(lastComponent)
                if !candidate.isEmpty {
                    return truncatePreservingExtension(candidate, maxLength: maxSanitizedFilenameLength)
                }
            }
        }

        return "download"
    }

    /// Resolves a collision-free file destination inside `directory` by appending ` (1)`, ` (2)`, ...
    /// before the file extension (preserving compound extensions like `.tar.gz`) whenever a file already exists.
    public static func uniqueDestinationURL(
        directory: URL,
        filename: String,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        let safeFilename = sanitizedFilename(suggested: filename, fallbackURL: nil)
        let baseCandidate = directory.appendingPathComponent(safeFilename, isDirectory: false)
        if !fileExists(baseCandidate) {
            return baseCandidate
        }

        let (stem, ext) = splitFilename(safeFilename)
        for index in 1...10_000 {
            let numberedName = ext.isEmpty
                ? "\(stem) (\(index))"
                : "\(stem) (\(index)).\(ext)"
            let candidate = directory.appendingPathComponent(numberedName, isDirectory: false)
            if !fileExists(candidate) {
                return candidate
            }
        }

        let fallbackToken = UUID().uuidString
        let fallbackName = ext.isEmpty
            ? "\(stem) (\(fallbackToken))"
            : "\(stem) (\(fallbackToken)).\(ext)"
        return directory.appendingPathComponent(fallbackName, isDirectory: false)
    }

    // MARK: - Private Helpers

    private static func normalizeHost(_ rawHost: String) -> String {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty else { return "" }

        if host.hasPrefix("["), let closingBracket = host.firstIndex(of: "]") {
            host = String(host[host.index(after: host.startIndex)..<closingBracket])
        } else if let firstColon = host.firstIndex(of: ":"),
                  firstColon == host.lastIndex(of: ":") {
            host = String(host[..<firstColon])
        }

        while host.hasSuffix(".") {
            host.removeLast()
        }
        return host
    }

    private static func sanitizeCandidate(_ raw: String) -> String {
        let trimSet = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        let trimmedInput = raw.trimmingCharacters(in: trimSet)
        guard !trimmedInput.isEmpty else { return "" }

        // Strip any Unix or Windows path directory components by taking the last non-empty segment.
        let pathSegments = trimmedInput.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        guard let lastSegment = pathSegments.last else {
            return ""
        }

        let trimmedSegment = String(lastSegment).trimmingCharacters(in: trimSet)
        guard !trimmedSegment.isEmpty else { return "" }

        var cleanedScalars = String.UnicodeScalarView()
        for scalar in trimmedSegment.unicodeScalars {
            if scalar == ":" || scalar == "/" || scalar == "\\" || scalar.value == 0 {
                cleanedScalars.append("_")
            } else if CharacterSet.controlCharacters.contains(scalar)
                || CharacterSet.newlines.contains(scalar) {
                continue
            } else {
                cleanedScalars.append(scalar)
            }
        }

        var result = String(cleanedScalars).trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip leading dots (and any whitespace exposed after dots) so dotfiles / `.` / `..` cannot be created.
        while let first = result.first, first == "." || first.isWhitespace {
            result.removeFirst()
        }

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func splitFilename(_ filename: String) -> (stem: String, ext: String) {
        let lowercased = filename.lowercased()
        for compoundExt in compoundArchiveExtensions {
            let dotExt = ".\(compoundExt)"
            if lowercased.hasSuffix(dotExt), filename.count > dotExt.count {
                let splitIndex = filename.index(filename.endIndex, offsetBy: -dotExt.count)
                let stem = String(filename[..<splitIndex])
                let extStart = filename.index(after: splitIndex)
                let preservedExt = String(filename[extStart...])
                if !stem.isEmpty {
                    return (stem, preservedExt)
                }
            }
        }

        guard let dotIndex = filename.lastIndex(of: "."),
              dotIndex > filename.startIndex else {
            return (filename, "")
        }

        let extStart = filename.index(after: dotIndex)
        guard extStart < filename.endIndex else {
            return (filename, "")
        }

        let stem = String(filename[..<dotIndex])
        let ext = String(filename[extStart...])
        return (stem, ext)
    }

    private static func truncatePreservingExtension(_ filename: String, maxLength: Int) -> String {
        guard filename.count > maxLength || filename.utf8.count > maxLength else {
            return filename
        }

        let (stem, ext) = splitFilename(filename)
        if !ext.isEmpty,
           ext.count <= 32,
           ext.count + 2 <= maxLength,
           ext.utf8.count + 2 <= maxLength {
            let stemCharBudget = maxLength - ext.count - 1
            let stemByteBudget = maxLength - ext.utf8.count - 1
            var truncatedStem = prefixFitting(stem, maxChars: stemCharBudget, maxUTF8Bytes: stemByteBudget)
            truncatedStem = truncatedStem.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
            if truncatedStem.isEmpty {
                truncatedStem = "download"
            }
            return "\(truncatedStem).\(ext)"
        }

        let truncated = prefixFitting(filename, maxChars: maxLength, maxUTF8Bytes: maxLength)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return truncated.isEmpty ? "download" : truncated
    }

    private static func prefixFitting(_ text: String, maxChars: Int, maxUTF8Bytes: Int) -> String {
        guard maxChars > 0, maxUTF8Bytes > 0 else { return "" }
        var result = ""
        var charCount = 0
        var byteCount = 0
        for ch in text {
            let chBytes = ch.utf8.count
            if charCount + 1 > maxChars || byteCount + chBytes > maxUTF8Bytes {
                break
            }
            result.append(ch)
            charCount += 1
            byteCount += chBytes
        }
        return result
    }
}
