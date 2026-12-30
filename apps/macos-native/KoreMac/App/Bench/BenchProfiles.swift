#if KORE_BENCH
import AppKit
import SwiftUI

/// Where the main thread's time goes: actions done again under `sample`.
@MainActor
extension Bench {
    /// Where the main thread's time goes in the slowest key actions, each
    /// done and undone six times under `sample`.
    func profileActions() async {
        let session = session
        var pairs: [(String, () -> Void, () -> Void)] = [
            ("page all notes", { session.go(.allNotes) }, { session.go(.today) }),
            // A fresh tab each time: the page's first build, as the timed round sees it.
            ("page all notes first", { session.newTab(.allNotes) }, { session.tabs.closeFront() }),
            ("page tasks first", { session.newTab(.tasks) }, { session.tabs.closeFront() }),
            ("page graph first", { session.newTab(.graph) }, { session.tabs.closeFront() }),
            ("page tasks", { session.go(.tasks) }, { session.go(.today) }),
            ("sidebar", { session.showsSidebar = false }, { session.showsSidebar = true }),
            ("month", { session.showsMonth = true }, { session.showsMonth = false }),
            ("settings accent", {
                session.showsSettings = true
                let next = UserDefaults.standard.string(forKey: MacAppearance.accentKey) == "teal" ? "indigo" : "teal"
                UserDefaults.standard.set(next, forKey: MacAppearance.accentKey)
                MacAppearance.accentChanged()
            }, { session.showsSettings = false }),
            ("split right", { session.split(.right) }, { session.tabs.front.remove(session.tabs.front.focus) }),
        ]
        if let collectionKey {
            pairs.append(("collection first", { session.newTab(.type(collectionKey)) }, { session.tabs.closeFront() }))
        }
        session.go(.today); await settle()
        for (label, there, back) in pairs {
            let sampler = Self.startSample(seconds: 4)
            for _ in 0..<6 {
                there(); await nextFrame(); try? await Task.sleep(for: .milliseconds(250))
                back(); await nextFrame(); try? await Task.sleep(for: .milliseconds(250))
            }
            // The cost spreads over many small views: show them all.
            Self.printMain(await Self.finish(sampler), label: label, minimum: 4)
        }
    }

    /// Where the main thread's time goes on Back to a kept Daily, as the
    /// timed round does it: a fresh tab, three pages built, then Back.
    func profileBack() async {
        let session = session
        for _ in 0..<2 {
            session.newTab(.today); await settle()
            for route in [MacRoute.allNotes, .graph, .tasks] { session.go(route); await settle() }
            let sampler = Self.startSample(seconds: 1)
            // The sampler attached before the action.
            try? await Task.sleep(for: .milliseconds(300))
            session.go(.today)
            Self.printMain(await Self.finish(sampler), label: "page back", minimum: 3)
            session.tabs.closeFront(); await settle()
        }
    }

    /// Where the main thread's time goes while Settings goes back into its
    /// button, the open kept out of the sample.
    func profileSettingsClose() async {
        let session = session
        for _ in 0..<3 {
            session.showsSettings = true; await settle()
            let sampler = Self.startSample(seconds: 1)
            try? await Task.sleep(for: .milliseconds(300))
            session.showsSettings = false
            Self.printMain(await Self.finish(sampler), label: "settings close", minimum: 3)
            await settle()
        }
    }

    /// Where the main thread's time goes on a switch between two kept tabs.
    mutating func profileTabs(_ paths: [String]) async {
        guard paths.count == 2 else { return }
        session.newTab(.note(paths[0])); await settle()
        let first = session.tabs.front.id
        session.newTab(.note(paths[1])); await settle()
        let second = session.tabs.front.id
        let sampler = Self.startSample(seconds: 3)
        for _ in 0..<12 {
            _ = await timeToShow(snippet(of: paths[0])) { session.tabs.select(first) }
            _ = await timeToShow(snippet(of: paths[1])) { session.tabs.select(second) }
        }
        Self.printMain(await Self.finish(sampler), label: "tab switch")
    }

    /// Where the main thread's time goes while the huge note opens.
    mutating func profileOpen(_ path: String, away: String) async {
        let sampler = Self.startSample(seconds: 3)
        for _ in 0..<4 {
            _ = await timeToShow(snippet(of: path)) { session.go(.note(path)) }
            _ = await timeToShow(snippet(of: away)) { session.go(.note(away)) }
        }
        Self.printMain(await Self.finish(sampler), label: "huge note open")
    }

    mutating func profile(_ path: String) async {
        let snippet = snippet(of: path)
        _ = await timeToShow(snippet) { session.go(.note(path)) }
        await settle()
        if let text = visibleTextViews().first(where: { $0.string.contains(snippet) }) {
            window.makeFirstResponder(text)
            text.setSelectedRange(NSRange(location: (text.string as NSString).range(of: snippet).location, length: 0))
            for character in "profiling the save " {
                text.insertText(String(character), replacementRange: text.selectedRange())
                try? await Task.sleep(for: .milliseconds(60))
            }
            Self.printMain(await Self.sample(seconds: 2), label: "after typing")
        }
        session.go(.allNotes)
        try? await Task.sleep(for: .seconds(2))
        let scrolls = Self.all(NSScrollView.self, in: window.contentView).filter { !($0.documentView is NSTextView) && !$0.isHiddenOrHasHiddenAncestor }
        guard let scroll = scrolls.max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }) else { return }
        let sampler = Self.startSample(seconds: 3)
        let clip = scroll.contentView
        for _ in 0..<60 {
            clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + 400))
            scroll.reflectScrolledClipView(clip)
            await nextFrame()
            try? await Task.sleep(for: .milliseconds(40))
        }
        Self.printMain(await Self.finish(sampler), label: "list scroll")
    }

    /// Where the main thread's time goes in the save after a burst of typing.
    func profileSave(_ path: String, label: String) async {
        let snippet = snippet(of: path)
        guard let text = visibleTextViews().first(where: { $0.string.contains(snippet) }) else { return }
        window.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: (text.string as NSString).range(of: snippet).location, length: 0))
        for character in "saved " {
            text.insertText(String(character), replacementRange: text.selectedRange())
            try? await Task.sleep(for: .milliseconds(60))
        }
        Self.printMain(await Self.sample(seconds: 3), label: label)
    }

    /// Where those folds spend the main thread, under `sample`.
    func profileFolds(_ folds: [(String, () -> Void)]) async {
        guard UserDefaults.standard.bool(forKey: "KoreBenchProfile") else { return }
        for pair in stride(from: 0, to: folds.count, by: 2) {
            let sampler = Self.startSample(seconds: 5)
            try? await Task.sleep(for: .milliseconds(800))
            for _ in 0..<4 {
                for (_, step) in folds[pair..<(pair + 2)] { step(); try? await Task.sleep(for: .milliseconds(500)) }
            }
            Self.printMain(await Self.finish(sampler), label: "fold " + folds[pair].0, minimum: 4)
        }
    }

    // MARK: Sampling

    static func startSample(seconds: Int) -> (Process, URL) {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("kore-sample-\(UUID().uuidString).txt")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        process.arguments = [String(getpid()), String(seconds), "1", "-mayDie", "-file", out.path]
        try? process.run()
        return (process, out)
    }

    static func finish(_ sampler: (Process, URL)) async -> String {
        let process = sampler.0
        await Task.detached { process.waitUntilExit() }.value
        // Read leniently: `sample` can cut a symbol inside a character, and a
        // strict read of such a file gives nothing.
        guard let data = try? Data(contentsOf: sampler.1) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func sample(seconds: Int) async -> String { await finish(startSample(seconds: seconds)) }

    /// The main thread's call graph, frames seen in 20+ samples: depth,
    /// count and symbol, SwiftUI's own layout plumbing left out so the
    /// frames that are ours (or the leaf doing the work) show.
    static func printMain(_ text: String, label: String, minimum: Int = 20) {
        print("[kore-sample] ==== \(label)")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        // A main thread seen on more than one queue is headed
        // "Main Thread   DispatchQueue_<multiple>", without the queue's name.
        guard let start = lines.firstIndex(where: { $0.contains("com.apple.main-thread") || $0.contains(": Main Thread") }) else { print("[kore-sample] no main thread in \(text.utf8.count) bytes"); return }
        let noise = ["LayoutEngineBox", "UnaryLayout", "LayoutProxy", "_PaddingLayout", "_FlexFrameLayout", "_FrameLayout", "StackLayout",
                     "ViewLayoutEngine", "deduplicated", "protocol witness", "load address", "LayoutEngine.", "closure #1 in closure #1"]
        var shown = 0
        for line in lines[(start + 1)...] {
            if line.trimmingCharacters(in: .whitespaces).isEmpty || line.contains("Thread_") { break }
            guard let digit = line.firstIndex(where: \.isNumber) else { continue }
            let depth = line.distance(from: line.startIndex, to: digit)
            let rest = line[digit...]
            guard let count = Int(rest.prefix { $0.isNumber }), count >= minimum else { continue }
            let symbol = rest.drop { $0.isNumber || $0 == " " }
            guard !noise.contains(where: { symbol.contains($0) }) else { continue }
            print("[kore-sample] \(depth / 2) \(count) \(symbol.prefix(150))")
            shown += 1
            if shown > (minimum < 20 ? 2_500 : 220) { break }
        }
    }
}
#endif
