import Foundation

/// Where the other device's version of a file goes when both changed it and
/// its bytes can't be merged: beside the file, never over anything. One rule
/// for Kore Cloud, the iPhone's GitHub sync and the Mac's Git backup.
enum ConflictCopy {
    /// `name (conflict).ext` beside `path` (Tauri's `conflict_copy_path`),
    /// `name (conflict 2).ext` from the second. Split on the file name only:
    /// a dot in a folder name stays put, and `.hidden` has no extension.
    static func path(_ path: String, number: Int = 1) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        let file = (path as NSString).lastPathComponent
        let mark = number == 1 ? "(conflict)" : "(conflict \(number))"
        let renamed: String
        if let dot = file.lastIndex(of: "."), dot != file.startIndex {
            renamed = "\(file[..<dot]) \(mark)\(file[dot...])"
        } else {
            renamed = "\(file) \(mark)"
        }
        return folder.isEmpty ? renamed : folder + "/" + renamed
    }

    /// Where `data` goes beside `path` in `root`: the first name nothing holds,
    /// or the copy that already has these bytes (a sync that runs again).
    static func place(for data: Data, beside path: String, in root: URL) -> String {
        var number = 1
        while true {
            let copy = self.path(path, number: number)
            let url = root.appendingPathComponent(copy)
            if !Vault.present(url) || (try? Data(contentsOf: url)) == data { return copy }
            number += 1
        }
    }
}
