import Foundation

/// The app's iCloud Drive container, the one the Tauri iPhone app uses
/// (`iCloud.app.kore`, `gen/apple/kore-open_iOS`), so the same vault opens in
/// both apps and shows as "Kore" in Files. A vault is a folder in the
/// container's `Documents/`.
enum ICloudContainer {
    static let identifier = "iCloud.app.kore"

    /// `-KoreICloudRoot /some/folder` stands in for the container's
    /// `Documents/`, so the harness can drive every iCloud path on a
    /// simulator that is not signed into iCloud.
    private static var standIn: URL? {
        UserDefaults.standard.string(forKey: "KoreICloudRoot").flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// The container's `Documents/`, created when missing; nil when iCloud
    /// Drive is not usable (signed out, entitlement missing). The first call
    /// can take long on a fresh install: never on the main thread.
    static func documentsRoot() -> URL? {
        let documents: URL
        if let standIn {
            documents = standIn
        } else if let container = FileManager.default.url(forUbiquityContainerIdentifier: identifier) {
            documents = container.appendingPathComponent("Documents", isDirectory: true)
        } else {
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        } catch {
            print("[kore-native] icloud_documents_error \(error.localizedDescription)")
            return nil
        }
        return documents
    }

    /// Every vault in the container: the sub-folders that hold notes, sorted
    /// by name (Tauri's `find_graph_dirs`). Symlinks are never followed.
    static func vaultFolders(in documents: URL) -> [String] {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: documents, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        return items
            .filter { item in
                let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return values?.isDirectory == true && values?.isSymbolicLink != true && hasNotes(item)
            }
            .map(\.lastPathComponent)
            .sorted()
    }

    /// True when `root` holds a note, downloaded or still a placeholder (an
    /// iCloud stub lists as its logical file).
    private static func hasNotes(_ root: URL) -> Bool {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsPackageDescendants]) else { return false }
        for case let url as URL in walker {
            let name = url.lastPathComponent
            if name.hasPrefix("."), !(name.hasSuffix(".md.icloud")) {
                if url.hasDirectoryPath { walker.skipDescendants() }
                continue
            }
            if name.hasSuffix(".md") || name.hasSuffix(".md.icloud") { return true }
        }
        return false
    }
}

/// iCloud does not download files on its own on iOS: a note edited on the Mac
/// is a placeholder here until something asks for it (Tauri's
/// `icloud_download_pending` and `icloud_pending_count`). Both kinds count:
/// the legacy `.name.md.icloud` stub and the modern dataless file under its
/// real name.
enum ICloudDownloads {
    /// Counts the placeholders under `root`; with `nudge`, asks iCloud for
    /// each. `notesOnly` keeps to Markdown: a first sync downloads notes
    /// before the pictures, which are most of the bytes.
    static func pending(in root: URL, nudge: Bool, notesOnly: Bool) -> Int {
        let fm = FileManager.default
        guard let walker = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .ubiquitousItemDownloadingStatusKey],
            options: [.skipsPackageDescendants]
        ) else { return 0 }
        var count = 0
        for case let url as URL in walker {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .ubiquitousItemDownloadingStatusKey])
            if values?.isSymbolicLink == true { continue }
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                let target = String(name.dropFirst().dropLast(".icloud".count))
                if notesOnly, !target.hasSuffix(".md") { continue }
                count += 1
                if nudge { try? fm.startDownloadingUbiquitousItem(at: url.deletingLastPathComponent().appendingPathComponent(target)) }
                continue
            }
            // `.kore`, `.git`, `.obsidian`: local to each device, never in iCloud.
            if name.hasPrefix(".") {
                if values?.isDirectory == true { walker.skipDescendants() }
                continue
            }
            if values?.isDirectory == true { continue }
            guard values?.ubiquitousItemDownloadingStatus == URLUbiquitousItemDownloadingStatus.notDownloaded else { continue }
            if notesOnly, url.pathExtension.lowercased() != "md" { continue }
            count += 1
            if nudge { try? fm.startDownloadingUbiquitousItem(at: url) }
        }
        return count
    }
}
