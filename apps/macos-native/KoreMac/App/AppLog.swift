import AppKit

/// Local diagnostic logs (Tauri's src-tauri/src/logs.rs): one file a day,
/// `kore.<date>.log` in `~/Library/Logs/<bundle id>/`, the last seven kept,
/// for a person to attach to a bug report. Nothing leaves the Mac.
///
/// Lines may name note files, which are their titles, web addresses and the
/// start of a server's error. Never print a note's words, chat text or a
/// credential on a `[kore-…]` line: it lands here.
final class AppLog: @unchecked Sendable {
    static let shared = AppLog(folder: FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/\(Bundle.main.bundleIdentifier ?? "app.kore.native.mac")", isDirectory: true))
    /// Days of files kept; the older ones go when a new day's file starts.
    static let kept = 7

    let folder: URL
    /// The file is written off the main thread, in the order lines came.
    private let queue = DispatchQueue(label: "app.kore.native.log", qos: .utility)
    private var day = ""
    private var file: FileHandle?
    private let days = AppLog.formatter("yyyy-MM-dd")
    private let times = AppLog.formatter("yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX")

    init(folder: URL) { self.folder = folder }

    /// Kore's own diagnostic lines, the ones that begin `[kore-…]`, go to the file.
    static func isDiagnostic(_ line: String) -> Bool { line.hasPrefix("[kore-") }

    func write(_ line: String, at now: Date = Date()) {
        queue.async { [self] in
            open(for: now)
            try? file?.write(contentsOf: Data("\(times.string(from: now)) \(line)\n".utf8))
        }
    }

    /// Waits for the lines handed over so far.
    func flush() { queue.sync {} }

    /// Opens the folder in Finder, made now when no line was written yet.
    @MainActor func reveal() -> Bool {
        flush()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return NSWorkspace.shared.open(folder)
    }

    /// The file for the day of `now`: a new day starts its own and drops the oldest.
    private func open(for now: Date) {
        let today = days.string(from: now)
        guard today != day else { return }
        day = today
        try? file?.close()
        let manager = FileManager.default
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("kore.\(today).log")
        if !manager.fileExists(atPath: url.path) { manager.createFile(atPath: url.path, contents: nil) }
        file = try? FileHandle(forWritingTo: url)
        _ = try? file?.seekToEnd()
        let logs = ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasPrefix("kore.") && $0.hasSuffix(".log") }.sorted()
        for old in logs.dropLast(Self.kept) { try? manager.removeItem(at: folder.appendingPathComponent(old)) }
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }
}

/// Stands in for Swift's `print` across the app, the code shared with the
/// iPhone included: a line still goes to stdout (the bench and CI read it
/// there), and Kore's diagnostics to the day's log file too.
func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {
    let line = items.map { String(describing: $0) }.joined(separator: separator)
    Swift.print(line, terminator: terminator)
    if AppLog.isDiagnostic(line) { AppLog.shared.write(line) }
}
