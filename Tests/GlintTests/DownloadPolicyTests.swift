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
}
