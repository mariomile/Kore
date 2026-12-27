import UniformTypeIdentifiers
import XCTest
@testable import Kore_Native

/// Finder offers Kore for the kinds of file named in the app's Info.plist: a
/// kind the vault doesn't keep would open, then never sync.
final class OfferedFilesTests: XCTestCase {
    func testEveryKindOfFileOfferedIsOneTheVaultKeeps() throws {
        let kinds = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        let names = kinds.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }.filter { $0 != UTType.folder.identifier }
        XCTAssertGreaterThan(names.count, 5, "the kinds are read")
        for name in names {
            let end = try XCTUnwrap(UTType(name)?.preferredFilenameExtension, "\(name) has a file extension")
            XCTAssertNotNil(VaultPath.classify("File.\(end)"), "\(name), .\(end)")
        }
    }
}
