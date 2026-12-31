#if KORE_BENCH
import AppKit

/// What every scenario waits for, looks up and counts.
@MainActor
extension Bench {
    /// From `action` to the drawn frame with the note in it: the editor's
    /// "loaded" signal when it builds one, else the next run-loop turn (a
    /// kept tab comes to the front), then the window drawn.
    func timeToShow(_ snippet: String, _ action: () -> Void) async -> Double {
        final class Seen { var loaded = false }
        let seen = Seen()
        let token = NotificationCenter.default.addObserver(forName: .koreEditorLoaded, object: nil, queue: nil) { _ in seen.loaded = true }
        defer { NotificationCenter.default.removeObserver(token) }
        let t0 = CACurrentMediaTime()
        action()
        // One turn of the run loop: SwiftUI applies the change.
        try? await Task.sleep(for: .milliseconds(1))
        let deadline = t0 + 20
        var checked = CACurrentMediaTime()
        while !seen.loaded, CACurrentMediaTime() < deadline {
            // Already built (a kept tab, the same note): nothing will load.
            if CACurrentMediaTime() - checked > 0.004 {
                checked = CACurrentMediaTime()
                if visibleTextViews().contains(where: { $0.string.contains(snippet) && Self.shown($0) }) { break }
            }
            try? await Task.sleep(for: .milliseconds(1))
        }
        split.ready = (CACurrentMediaTime() - t0) * 1000
        await nextFrame()
        return (CACurrentMediaTime() - t0) * 1000
    }

    /// On screen: no ancestor hidden or faded out (a kept tab behind the front one).
    static func shown(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let v = current {
            if v.isHidden || v.alphaValue < 0.01 || (v.layer?.opacity ?? 1) < 0.01 { return false }
            current = v.superview
        }
        return true
    }

    /// Lets pending SwiftUI and AppKit work land, then draws the window and
    /// commits it: the frame the user sees.
    func nextFrame() async {
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
    }

    /// The longest run-loop turn of the main thread in the next `seconds`:
    /// work between waking and sleeping again, the twin of a long task.
    /// `action` runs in them, in a turn of its own.
    func longestBlock(for seconds: Double, during action: (@MainActor () -> Void)? = nil) async -> Double {
        final class Turns { var start = 0.0; var worst = 0.0 }
        let turns = Turns()
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, activity in
            let now = CACurrentMediaTime()
            if activity == .afterWaiting { turns.start = now } else if turns.start > 0 { turns.worst = max(turns.worst, now - turns.start) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        if let action { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { MainActor.assumeIsolated(action) } }
        try? await Task.sleep(for: .seconds(seconds))
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
        return turns.worst * 1000
    }

    func settle() async { try? await Task.sleep(for: .milliseconds(1500)) }

    func visibleTextViews() -> [NSTextView] {
        Self.all(NSTextView.self, in: window.contentView).filter { !$0.isHiddenOrHasHiddenAncestor && $0.window != nil }
    }

    /// The gate's `snippetOf`: the first plain words of the body.
    func snippet(of path: String) -> String {
        let text = (try? String(contentsOf: store.vault.url(for: path), encoding: .utf8)) ?? ""
        let body = text.replacingOccurrences(of: #"^---\n[\s\S]*?\n---\n"#, with: "", options: .regularExpression)
        let pattern = try! NSRegularExpression(pattern: #"^(?:- )?([A-Z][a-z]+(?: [a-z]+){3})"#, options: .anchorsMatchLines)
        let ns = body as NSString
        guard let match = pattern.firstMatch(in: body, range: NSRange(location: 0, length: ns.length)) else { return String(body.prefix(20)) }
        return ns.substring(with: match.range(at: 1))
    }

    // MARK: Helpers

    static func all<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }

    static func markdown(in root: URL) -> [(path: String, size: Int)] {
        let keys: [URLResourceKey] = [.fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        let prefix = root.standardizedFileURL.path + "/"
        var found: [(String, Int)] = []
        for case let url as URL in walker where url.pathExtension == "md" {
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { continue }
            found.append((String(path.dropFirst(prefix.count)), (try? url.resourceValues(forKeys: Set(keys)).fileSize) ?? 0))
        }
        return found
    }

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    /// Milliseconds since this process started.
    static func sinceLaunch() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &info, &size, nil, 0)
        let start = info.kp_proc.p_un.__p_starttime
        let began = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
        return (Date().timeIntervalSince1970 - began) * 1000
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[(sorted.count - 1) / 2]
    }

    static func percentile(_ values: [Double], _ fraction: Double) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * fraction))]
    }
}
#endif
