import UIKit

/// Editor scroll diagnostics, on with `-KoreScrollProbe YES`: prints
/// `[kore-native] scroll_* …` lines for offset jumps, content size and inset
/// changes, note reloads and TextKit's laid-out extent while a note scrolls.
enum ScrollProbe {
    static let on = UserDefaults.standard.bool(forKey: "KoreScrollProbe")

    /// Also appended here when set (`-KoreScrollProbeFile <path>`), for the UI test.
    private static let file: FileHandle? = {
        guard on, let path = UserDefaults.standard.string(forKey: "KoreScrollProbeFile") else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }()

    static func log(_ line: @autoclosure () -> String) {
        guard on else { return }
        let text = "[kore-native] scroll_\(line())"
        print(text)
        file?.write(Data((text + "\n").utf8))
    }

    /// `-KoreScrollProbeSyncPath <path>`: every two seconds the app is told
    /// that note changed on disk, as Kore Cloud tells it after each run and
    /// each retry (a server answering 500 retries often).
    static func startSyncNotices() {
        guard on, let path = UserDefaults.standard.string(forKey: "KoreScrollProbeSyncPath") else { return }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            log("sync_notice \(path)")
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        }
    }

    /// The tallest stretch of the visible page with no laid-out line in it,
    /// leaving out the room kept under the title for the fields.
    static func blankGap(in view: UITextView) -> CGFloat {
        guard let tlm = view.textLayoutManager, let content = tlm.textContentManager else { return 0 }
        let top = view.contentOffset.y + view.adjustedContentInset.top - view.textContainerInset.top
        let bottom = view.contentOffset.y + view.bounds.height - view.textContainerInset.top
        let excluded = view.textContainer.exclusionPaths.map(\.bounds)
        var frames: [CGRect] = []
        tlm.enumerateTextLayoutFragments(from: content.documentRange.location, options: []) { f in
            let r = f.layoutFragmentFrame
            if r.maxY >= top { frames.append(r) }
            return r.minY < bottom
        }
        // Above the text's first line is the header, not a gap.
        var covered = max(top, 0), gap: CGFloat = 0
        for r in frames.sorted(by: { $0.minY < $1.minY }) {
            // The room under the title counts as filled.
            for e in excluded where e.minY <= covered + 1 && e.maxY > covered { covered = e.maxY }
            gap = max(gap, min(r.minY, bottom) - covered)
            covered = max(covered, r.maxY)
            if covered >= bottom { break }
        }
        // Past the text's end is the footer, not a gap: only gaps between lines count.
        return gap
    }

    /// Whether the app is in front: the system also lays it out on its way out,
    /// for its card in the app switcher.
    @MainActor static var state: String { ["app=active", "app=inactive", "app=background"][UIApplication.shared.applicationState.rawValue] }

    /// The few app frames that led here, to name who moved the page.
    static func caller() -> String {
        Thread.callStackSymbols.dropFirst(2).prefix(14)
            .filter { $0.contains("Kore Native") || $0.contains("KoreNative") || $0.contains("UIKit") }
            .prefix(6)
            .map { line in line.split(separator: " ", omittingEmptySubsequences: true).dropFirst(3).prefix(1).joined() }
            .joined(separator: " < ")
    }
}
