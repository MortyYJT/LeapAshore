import CryptoKit
import UniformTypeIdentifiers
import XCTest
@testable import LeapAshoreDesktop

final class SkydiveMaterialTests: XCTestCase {
    private let first = Data("%PDF-1.4\n% First version\n%%EOF".utf8)
    private let other = Data("%PDF-1.4\n% Other version\n%%EOF".utf8)
    private var version: V {
        let hash = SHA256.hash(data: first).map { String(format: "%02x", $0) }.joined()
        return ["versionNo": 1, "id": "first", "filename": "file.pdf", "mimeType": "application/pdf",
                "sha256": V(hash), "byteSize": V(first.count)]
    }

    func testOnlySelectedVersionCanBePrepared() throws {
        XCTAssertEqual(first.count, other.count)
        XCTAssertThrowsError(try CheckedMaterial(version: version, data: other))
        for key in ["sha256", "byteSize", "id", "versionNo", "filename", "mimeType"] {
            XCTAssertThrowsError(try CheckedMaterial(version: version.with([key: .null]), data: first))
        }
        for name in ["../file.pdf", "/file.pdf", "path\\file.pdf", ".file.pdf", "file.app"] {
            XCTAssertThrowsError(try CheckedMaterial(version: version.with(["filename": V(name)]), data: first))
        }
        XCTAssertNoThrow(try DocumentBytes.verify(first, version: ["versionNo": 1], requireProof: false))
    }

    func testFileReceiverGetsExactlyTheApprovedBytes() async throws {
        let file = try CheckedMaterial(version: version, data: first)
        let provider = file.provider()
        XCTAssertEqual(provider.suggestedName, "file.pdf")
        let actual: Data = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { url, error in
                do {
                    if let error { throw error }
                    continuation.resume(returning: try Data(contentsOf: XCTUnwrap(url)))
                } catch { continuation.resume(throwing: error) }
            }
        }
        XCTAssertEqual(actual, first)
        XCTAssertNotEqual(actual, other)
    }
}
