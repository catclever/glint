import Foundation
import XCTest
@testable import GlintCore

final class DownloadPolicyTests: XCTestCase {

    // MARK: - shouldDownloadResponse

    func testShouldDownloadResponseHandlesUnsupportedMIMEAttachmentHeaderAndForceDownloadMIME() {
        // Non-renderable MIME always triggers download
        XCTAssertTrue(
            DownloadPolicy.shouldDownloadResponse(
                canShowMIMEType: false,
                contentDispositionHeader: nil,
                mimeType: nil
            )
        )
        XCTAssertTrue(
            DownloadPolicy.shouldDownloadResponse(
                canShowMIMEType: false,
                contentDispositionHeader: "inline; filename=\"archive.zip\"",
                mimeType: "application/zip"
            )
        )

        // Content-Disposition: attachment triggers download regardless of canShowMIMEType
        XCTAssertTrue(
            DownloadPolicy.shouldDownloadResponse(
                canShowMIMEType: true,
                contentDispositionHeader: "attachment; filename=\"report.pdf\"",
                mimeType: "application/pdf"
            )
        )
        XCTAssertTrue(
            DownloadPolicy.shouldDownloadResponse(
                canShowMIMEType: true,
                contentDispositionHeader: "ATTACHMENT",
                mimeType: "text/plain"
            )
        )
        XCTAssertTrue(
            DownloadPolicy.shouldDownloadResponse(
                canShowMIMEType: true,
                contentDispositionHeader: "   attachment ; filename*=UTF-8''%E6%B5%8B%E8%AF%95.pdf",
                mimeType: "application/pdf"
            )
        )

        // Inline disposition with "attachment" inside filename must NOT trigger download
        XCTAssertFalse(
            DownloadPolicy.shouldDownloadResponse(
                canShowMIMEType: true,
                contentDispositionHeader: "inline; filename=\"attachment.pdf\"",
                mimeType: "application/pdf"
            )
        )
        XCTAssertFalse(
            DownloadPolicy.shouldDownloadResponse(
                canShowMIMEType: true,
                contentDispositionHeader: "attachment-preview; filename=\"doc.pdf\"",
                mimeType: "application/pdf"
            )
        )

        // Binary / force-download MIME types trigger download even when canShowMIMEType is true
        XCTAssertTrue(
            DownloadPolicy.shouldDownloadResponse(
                canShowMIMEType: true,
                contentDispositionHeader: nil,
                mimeType: "application/octet-stream"
            )
        )
        XCTAssertTrue(
            DownloadPolicy.shouldDownloadResponse(
                canShowMIMEType: true,
                contentDispositionHeader: nil,
                mimeType: "APPLICATION/OCTET-STREAM; charset=binary"
            )
        )
        XCTAssertTrue(
            DownloadPolicy.shouldDownloadResponse(
                canShowMIMEType: true,
                contentDispositionHeader: nil,
                mimeType: "application/force-download"
            )
        )
        XCTAssertTrue(
            DownloadPolicy.shouldDownloadResponse(
                canShowMIMEType: true,
                contentDispositionHeader: nil,
                mimeType: "application/x-download"
            )
        )

        // Standard renderable web documents render inline
        XCTAssertFalse(
            DownloadPolicy.shouldDownloadResponse(
                canShowMIMEType: true,
                contentDispositionHeader: nil,
                mimeType: "text/html; charset=utf-8"
            )
        )
        XCTAssertFalse(
            DownloadPolicy.shouldDownloadResponse(
                canShowMIMEType: true,
                contentDispositionHeader: nil,
                mimeType: "application/pdf"
            )
        )
    }

    // MARK: - isAttachmentDownloadURL

    func testIsAttachmentDownloadURLRecognizesEmailAndCloudAttachmentIndicators() throws {
        let positiveURLs = [
            "https://mail-attachment.googleusercontent.com/attachment/u/0/?ui=2&ik=abc&attid=0.1&disp=safe",
            "https://mail-attachment.googleusercontent.com/attachment/u/0/file.pdf",
            "https://mail.google.com/mail/u/0/?ui=2&view=att&disp=attd&th=1234",
            "https://bucket.oss-cn-hangzhou.aliyuncs.com/invoices/2026.pdf?OSSAccessKeyId=x&response-content-disposition=attachment%3B%20filename%3D2026.pdf",
            "https://my-bucket.s3.amazonaws.com/export.zip?response-content-disposition=ATTACHMENT",
            "https://files.example.com/export?download=1",
            "https://files.example.com/export?DOWNLOAD=TRUE",
            "https://mail.pku.edu.cn/coremail/s?action=download&part=2",
            "https://dl.example.com/attachment/12345",
            "https://download.example.com/files/report.pdf"
        ]

        for raw in positiveURLs {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertTrue(
                DownloadPolicy.isAttachmentDownloadURL(url),
                "Expected attachment download URL detection for \(raw)"
            )
        }

        let negativeURLs = [
            "https://mail.google.com/mail/u/0/#inbox",
            "https://lh3.googleusercontent.com/viewer/abc123",
            "https://example.com/article?utm_source=gmail",
            "https://download.example.com/pricing",
            "https://dl.example.com/about",
            "https://bucket.oss-cn-hangzhou.aliyuncs.com/preview.pdf?response-content-disposition=inline",
            "mailto:user@example.com?download=1"
        ]

        for raw in negativeURLs {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertFalse(
                DownloadPolicy.isAttachmentDownloadURL(url),
                "Did not expect attachment download URL detection for \(raw)"
            )
        }
    }

    // MARK: - sanitizedFilename

    func testSanitizedFilenameStripsTraversalInvalidCharsLeadingDotsAndTruncatesSafely() throws {
        // Path traversal & directory components
        XCTAssertEqual(
            DownloadPolicy.sanitizedFilename(suggested: "../../etc/passwd", fallbackURL: nil),
            "passwd"
        )
        XCTAssertEqual(
            DownloadPolicy.sanitizedFilename(suggested: "C:\\Users\\Alice\\Documents\\budget.xlsx", fallbackURL: nil),
            "budget.xlsx"
        )

        // Colons, null bytes, and control characters
        XCTAssertEqual(
            DownloadPolicy.sanitizedFilename(suggested: "report:2026\0Q1\n.pdf", fallbackURL: nil),
            "report_2026_Q1.pdf"
        )
        XCTAssertEqual(
            DownloadPolicy.sanitizedFilename(suggested: "folder/sub:file.txt", fallbackURL: nil),
            "sub_file.txt"
        )

        // Leading dots stripped so hidden dotfiles cannot be written
        XCTAssertEqual(
            DownloadPolicy.sanitizedFilename(suggested: ".bashrc", fallbackURL: nil),
            "bashrc"
        )
        XCTAssertEqual(
            DownloadPolicy.sanitizedFilename(suggested: "...secret.env", fallbackURL: nil),
            "secret.env"
        )
        XCTAssertEqual(
            DownloadPolicy.sanitizedFilename(suggested: ". .gitignore", fallbackURL: nil),
            "gitignore"
        )

        // Fallbacks to fallbackURL.lastPathComponent and finally "download"
        let fileURL = try XCTUnwrap(URL(string: "https://cdn.example.com/assets/quarterly-report.pdf?download=1"))
        let rootURL = try XCTUnwrap(URL(string: "https://cdn.example.com/"))

        XCTAssertEqual(
            DownloadPolicy.sanitizedFilename(suggested: nil, fallbackURL: fileURL),
            "quarterly-report.pdf"
        )
        XCTAssertEqual(
            DownloadPolicy.sanitizedFilename(suggested: "   \n\t  ", fallbackURL: fileURL),
            "quarterly-report.pdf"
        )
        XCTAssertEqual(
            DownloadPolicy.sanitizedFilename(suggested: "...", fallbackURL: fileURL),
            "quarterly-report.pdf"
        )
        XCTAssertEqual(
            DownloadPolicy.sanitizedFilename(suggested: nil, fallbackURL: rootURL),
            "download"
        )
        XCTAssertEqual(
            DownloadPolicy.sanitizedFilename(suggested: "", fallbackURL: nil),
            "download"
        )

        // Overly long filename truncation preserves extension and fits within 180 chars/bytes
        let longPDF = String(repeating: "a", count: 240) + ".pdf"
        let truncatedPDF = DownloadPolicy.sanitizedFilename(suggested: longPDF, fallbackURL: nil)
        XCTAssertTrue(truncatedPDF.hasSuffix(".pdf"))
        XCTAssertLessThanOrEqual(truncatedPDF.count, 180)
        XCTAssertLessThanOrEqual(truncatedPDF.utf8.count, 180)

        let longArchive = String(repeating: "测", count: 100) + ".tar.gz"
        let truncatedArchive = DownloadPolicy.sanitizedFilename(suggested: longArchive, fallbackURL: nil)
        XCTAssertTrue(truncatedArchive.hasSuffix(".tar.gz"))
        XCTAssertLessThanOrEqual(truncatedArchive.count, 180)
        XCTAssertLessThanOrEqual(truncatedArchive.utf8.count, 180)
    }

    // MARK: - uniqueDestinationURL

    func testUniqueDestinationURLAppendsIncrementalSuffixPreservingExtensions() {
        let dir = URL(fileURLWithPath: "/tmp/GlintDownloadsTest", isDirectory: true)

        // Non-existing file returns base path directly
        let fresh = DownloadPolicy.uniqueDestinationURL(
            directory: dir,
            filename: "report.pdf",
            fileExists: { _ in false }
        )
        XCTAssertEqual(fresh.lastPathComponent, "report.pdf")

        // Single collision -> "report (1).pdf"
        let existingOne: Set<String> = [
            dir.appendingPathComponent("report.pdf").path
        ]
        let second = DownloadPolicy.uniqueDestinationURL(
            directory: dir,
            filename: "report.pdf",
            fileExists: { existingOne.contains($0.path) }
        )
        XCTAssertEqual(second.lastPathComponent, "report (1).pdf")

        // Multiple collisions -> "report (3).pdf"
        let existingThree: Set<String> = [
            dir.appendingPathComponent("report.pdf").path,
            dir.appendingPathComponent("report (1).pdf").path,
            dir.appendingPathComponent("report (2).pdf").path
        ]
        let fourth = DownloadPolicy.uniqueDestinationURL(
            directory: dir,
            filename: "report.pdf",
            fileExists: { existingThree.contains($0.path) }
        )
        XCTAssertEqual(fourth.lastPathComponent, "report (3).pdf")

        // Extensionless filename -> "Makefile (1)"
        let existingMakefile: Set<String> = [
            dir.appendingPathComponent("Makefile").path
        ]
        let nextMakefile = DownloadPolicy.uniqueDestinationURL(
            directory: dir,
            filename: "Makefile",
            fileExists: { existingMakefile.contains($0.path) }
        )
        XCTAssertEqual(nextMakefile.lastPathComponent, "Makefile (1)")

        // Multi-part archive extension preservation -> "backup (1).tar.gz"
        let existingArchive: Set<String> = [
            dir.appendingPathComponent("backup.tar.gz").path
        ]
        let nextArchive = DownloadPolicy.uniqueDestinationURL(
            directory: dir,
            filename: "backup.tar.gz",
            fileExists: { existingArchive.contains($0.path) }
        )
        XCTAssertEqual(nextArchive.lastPathComponent, "backup (1).tar.gz")
    }

    // MARK: - formatByteCount

    func testFormatByteCountProducesDeterministicBase1000ReadoutsAndClampsNegative() {
        XCTAssertEqual(DownloadPolicy.formatByteCount(-500), "0 B")
        XCTAssertEqual(DownloadPolicy.formatByteCount(0), "0 B")
        XCTAssertEqual(DownloadPolicy.formatByteCount(512), "512 B")
        XCTAssertEqual(DownloadPolicy.formatByteCount(1_500), "1.5 KB")
        XCTAssertEqual(DownloadPolicy.formatByteCount(99_400), "99.4 KB")
        XCTAssertEqual(DownloadPolicy.formatByteCount(256_000), "256 KB")
        XCTAssertEqual(DownloadPolicy.formatByteCount(12_400_000), "12.4 MB")
        XCTAssertEqual(DownloadPolicy.formatByteCount(240_000_000), "240 MB")
        XCTAssertEqual(DownloadPolicy.formatByteCount(1_250_000_000), "1.25 GB")
        XCTAssertEqual(DownloadPolicy.formatByteCount(15_400_000_000), "15.4 GB")
    }

    // MARK: - truncatedFilenameForDisplay

    func testTruncatedFilenameForDisplayPreservesExtensionsAndNeverExceedsMaxChars() {
        // Short names stay unchanged
        XCTAssertEqual(
            DownloadPolicy.truncatedFilenameForDisplay("report.pdf", maxChars: 22),
            "report.pdf"
        )
        XCTAssertEqual(
            DownloadPolicy.truncatedFilenameForDisplay("exact_length_22_ch.pdf", maxChars: 22),
            "exact_length_22_ch.pdf"
        )

        // Long PDF filename middle-truncates while preserving `.pdf`
        let truncatedPDF = DownloadPolicy.truncatedFilenameForDisplay(
            "quarterly_financial_report_2026.pdf",
            maxChars: 22
        )
        XCTAssertLessThanOrEqual(truncatedPDF.count, 22)
        XCTAssertTrue(truncatedPDF.hasSuffix(".pdf"))
        XCTAssertTrue(truncatedPDF.contains("…"))
        XCTAssertTrue(truncatedPDF.hasPrefix("quarterly_"))

        // Compound archive `.tar.gz` preserved intact
        let truncatedArchive = DownloadPolicy.truncatedFilenameForDisplay(
            "production_database_backup_2026_12.tar.gz",
            maxChars: 22
        )
        XCTAssertLessThanOrEqual(truncatedArchive.count, 22)
        XCTAssertTrue(truncatedArchive.hasSuffix(".tar.gz"))
        XCTAssertTrue(truncatedArchive.contains("…"))

        // Extensionless long filename middle-truncates cleanly
        let truncatedNoExt = DownloadPolicy.truncatedFilenameForDisplay(
            "super_long_extensionless_build_artifact_name",
            maxChars: 22
        )
        XCTAssertLessThanOrEqual(truncatedNoExt.count, 22)
        XCTAssertTrue(truncatedNoExt.contains("…"))

        // Edge budgets
        XCTAssertEqual(DownloadPolicy.truncatedFilenameForDisplay("anything.pdf", maxChars: 1), "…")
        XCTAssertEqual(DownloadPolicy.truncatedFilenameForDisplay("anything.pdf", maxChars: 0), "")
    }

    // MARK: - DownloadProgressSnapshot

    func testDownloadProgressSnapshotClampsFractionCompletedAndIndeterminateTotal() {
        // Unknown total size yields nil fractionCompleted even if override is supplied
        let unknown = DownloadProgressSnapshot(
            filename: "stream.bin",
            completedBytes: 4_000,
            totalBytes: -1,
            fractionCompleted: 0.5,
            activeCount: 0
        )
        XCTAssertNil(unknown.fractionCompleted)
        XCTAssertEqual(unknown.activeCount, 1)

        let zeroTotal = DownloadProgressSnapshot(
            filename: "stream.bin",
            completedBytes: 1_000,
            totalBytes: 0
        )
        XCTAssertNil(zeroTotal.fractionCompleted)

        // Completed > total clamps to 1.0
        let overflow = DownloadProgressSnapshot(
            filename: "archive.zip",
            completedBytes: 15_000,
            totalBytes: 10_000
        )
        XCTAssertEqual(overflow.fractionCompleted, 1.0)

        // Negative completedBytes clamps to 0
        let negative = DownloadProgressSnapshot(
            filename: "archive.zip",
            completedBytes: -50,
            totalBytes: 10_000
        )
        XCTAssertEqual(negative.completedBytes, 0)
        XCTAssertEqual(negative.fractionCompleted, 0.0)

        // Explicit override clamps cleanly to 0.0...1.0 when totalBytes > 0
        let overrideClampedHigh = DownloadProgressSnapshot(
            filename: "video.mp4",
            completedBytes: 500,
            totalBytes: 1_000,
            fractionCompleted: 1.7
        )
        XCTAssertEqual(overrideClampedHigh.fractionCompleted, 1.0)

        let overrideClampedLow = DownloadProgressSnapshot(
            filename: "video.mp4",
            completedBytes: 500,
            totalBytes: 1_000,
            fractionCompleted: -0.3
        )
        XCTAssertEqual(overrideClampedLow.fractionCompleted, 0.0)
    }

    // MARK: - formatProgressBadge

    func testFormatProgressBadgeCompactModeAAndFullModeBStates() {
        // Compact (Mode A) — single determinate with bytes
        let singleDet = DownloadProgressSnapshot(
            filename: "quarterly_financial_report_2026.pdf",
            completedBytes: 4_500_000,
            totalBytes: 10_000_000,
            activeCount: 1
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressBadge(singleDet, compact: true),
            "↓ 45% · 4.5 MB"
        )

        // Compact (Mode A) — single determinate with 0 bytes
        let singleDetZero = DownloadProgressSnapshot(
            filename: "report.pdf",
            completedBytes: 0,
            totalBytes: 10_000_000,
            activeCount: 1
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressBadge(singleDetZero, compact: true),
            "↓ 0%"
        )

        // Compact (Mode A) — single indeterminate with bytes
        let singleIndetBytes = DownloadProgressSnapshot(
            filename: "stream.tar.gz",
            completedBytes: 3_200_000,
            totalBytes: -1,
            activeCount: 1
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressBadge(singleIndetBytes, compact: true),
            "↓ 3.2 MB"
        )

        // Compact (Mode A) — single indeterminate zero bytes
        let singleIndetZero = DownloadProgressSnapshot(
            filename: "stream.tar.gz",
            completedBytes: 0,
            totalBytes: -1,
            activeCount: 1
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressBadge(singleIndetZero, compact: true),
            "↓ 下载中…"
        )

        // Compact (Mode A) — multi-download (activeCount: 2)
        let multiDet = DownloadProgressSnapshot(
            filename: "a.zip",
            completedBytes: 6_000_000,
            totalBytes: 10_000_000,
            activeCount: 2
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressBadge(multiDet, compact: true),
            "↓ 2项 · 60%"
        )

        let multiIndetBytes = DownloadProgressSnapshot(
            filename: "a.zip",
            completedBytes: 1_500_000,
            totalBytes: -1,
            activeCount: 2
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressBadge(multiIndetBytes, compact: true),
            "↓ 2项 · 1.5 MB"
        )

        let multiIndetZero = DownloadProgressSnapshot(
            filename: "a.zip",
            completedBytes: 0,
            totalBytes: -1,
            activeCount: 2
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressBadge(multiIndetZero, compact: true),
            "↓ 2项下载中…"
        )

        // Full (Mode B) — single determinate
        let modeBDet = DownloadProgressSnapshot(
            filename: "report.pdf",
            completedBytes: 5_000_000,
            totalBytes: 10_000_000,
            activeCount: 1
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressBadge(modeBDet, compact: false),
            "↓ report.pdf · 50% (5.0 MB/10.0 MB)"
        )

        // Full (Mode B) — multi determinate
        let modeBMultiDet = DownloadProgressSnapshot(
            filename: "report.pdf",
            completedBytes: 5_000_000,
            totalBytes: 10_000_000,
            activeCount: 2
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressBadge(modeBMultiDet, compact: false),
            "↓ (2项) report.pdf · 50% (5.0 MB/10.0 MB)"
        )

        // Full (Mode B) — indeterminate with bytes
        let modeBIndetBytes = DownloadProgressSnapshot(
            filename: "report.pdf",
            completedBytes: 2_400_000,
            totalBytes: -1,
            activeCount: 1
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressBadge(modeBIndetBytes, compact: false),
            "↓ report.pdf · 2.4 MB"
        )

        // Full (Mode B) — indeterminate zero bytes
        let modeBIndetZero = DownloadProgressSnapshot(
            filename: "report.pdf",
            completedBytes: 0,
            totalBytes: -1,
            activeCount: 1
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressBadge(modeBIndetZero, compact: false),
            "↓ report.pdf · 准备中…"
        )

        // Full (Mode B) — truncates long filenames cleanly
        let modeBLong = DownloadPolicy.formatProgressBadge(singleDet, compact: false)
        XCTAssertTrue(modeBLong.hasPrefix("↓ "))
        XCTAssertTrue(modeBLong.contains("…"))
        XCTAssertTrue(modeBLong.contains(".pdf · 45% (4.5 MB/10.0 MB)"))
    }

    // MARK: - formatProgressTooltip

    func testFormatProgressTooltipIncludesFullFilenameAndDetailedReadout() {
        let longName = "quarterly_financial_report_2026_final_approved.pdf"

        let det = DownloadProgressSnapshot(
            filename: longName,
            completedBytes: 4_500_000,
            totalBytes: 10_000_000,
            activeCount: 1
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressTooltip(det),
            "\(longName)\n已下载 4.5 MB / 10.0 MB (45%)"
        )

        let detMulti = DownloadProgressSnapshot(
            filename: longName,
            completedBytes: 4_500_000,
            totalBytes: 10_000_000,
            activeCount: 3
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressTooltip(detMulti),
            "\(longName)\n已下载 4.5 MB / 10.0 MB (45%) · 共 3 项进行中"
        )

        let indet = DownloadProgressSnapshot(
            filename: longName,
            completedBytes: 2_400_000,
            totalBytes: -1,
            activeCount: 1
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressTooltip(indet),
            "\(longName)\n已下载 2.4 MB（总大小未知）"
        )

        let preparing = DownloadProgressSnapshot(
            filename: longName,
            completedBytes: 0,
            totalBytes: -1,
            activeCount: 1
        )
        XCTAssertEqual(
            DownloadPolicy.formatProgressTooltip(preparing),
            "\(longName)\n正在准备下载…"
        )
    }
}
