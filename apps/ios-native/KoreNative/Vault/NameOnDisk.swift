import Foundation

extension URL {
    /// The name the disk lists this file under: a Mac's disk also answers to
    /// the one it had before its capitals changed.
    var nameOnDisk: String? { (try? resourceValues(forKeys: [.nameKey]))?.name }
}
