#!/usr/bin/env python3
"""Lets a harness open links in a build without the simulator's "Open in
Kore Native?" question, and prints when a search was answered: the same few
lines in every tree measured. links.py <apps/ios-native>"""
import sys
from pathlib import Path

app = Path(sys.argv[1]) / "KoreNative"
bench = app / "Perf/PerfBench.swift"
text = bench.read_text()
start = "    static func start() {\n        guard on else { return }\n"
assert text.count(start) == 1
text = text.replace(start, start + "        DiagLinks.start()\n") + '''
@MainActor
enum DiagLinks {
    static func start() {
        guard let path = UserDefaults.standard.string(forKey: "KoreDiagLinks") else { return }
        Task {
            while true {
                try? await Task.sleep(for: .milliseconds(50))
                guard let text = try? String(contentsOfFile: path, encoding: .utf8), let url = URL(string: text) else { continue }
                try? FileManager.default.removeItem(atPath: path)
                await UIApplication.shared.open(url)
            }
        }
    }
}
'''
bench.write_text(text)
search = app / "UI/GlobalSearch.swift"
text = search.read_text()
if "looked_up" not in text:
    after = "let found = await store.lookup(typed).notes\n            guard !Task.isCancelled else { return }\n"
    assert text.count(after) == 1
    text = text.replace(after, after + '            if let ms = Perf.shared.elapsed("search_results") { print(String(format: "[kore-native] lap_looked_up %.2f", ms)) }\n')
    search.write_text(text)
perf = app / "Vault/Perf.swift"
assert "func elapsed" in perf.read_text(), "Perf.elapsed is missing"

# The three store cases, and how long each file read on the main thread takes.
here = Path(__file__).resolve().parents[2]
store = app / "Perf/StoreBench.swift"
if not store.exists() and (app / "Vault/Index/VaultIndex.swift").exists():
    def swap(text, old, new):
        assert text.count(old) == 1, old
        return text.replace(old, new)
    cases = (here / "KoreNative/Perf/StoreBench.swift").read_text()
    # As this tree asks: it waits for the index by asking, and has one answer.
    cases = swap(cases, "await vault.index?.settled()", 'await Task.detached { _ = vault.index?.rows("SELECT 1") { _ in } }.value')
    cases = swap(cases, "for _ in 0..<10_000 where vault.index?.isBehind == false { await Task.yield() }", "try? await Task.sleep(for: .milliseconds(3))")
    cases = swap(cases, '            guard vault.index?.isBehind == true else { return failed("no_burst") }\n', "")
    cases = swap(cases, '''        await store.lookup("design") { _ in
            if !isAnswered { Perf.shared.record(name, ms: start.elapsed) }
            isAnswered = true
        }
''', '''        _ = await store.lookup("design")
        if !isAnswered { Perf.shared.record(name, ms: start.elapsed) }
        isAnswered = true
''')
    store.write_text(cases)
    bench.write_text(swap(swap(bench.read_text(), "static func run(_ items: [URLQueryItem]) {", "static func run(_ items: [URLQueryItem], store: VaultStore) {"),
                          "        default:\n            break\n        }\n    }\n\n    /// A tap into",
                          "        case let name?:\n            Task { await StoreBench.run(name, store: store) }\n        case nil:\n            break\n        }\n    }\n\n    /// A tap into"))
    root = app / "App/KoreNativeApp.swift"
    root.write_text(swap(root.read_text(), "PerfBench.run(items)", "PerfBench.run(items, store: store)"))
vault = app / "Vault/Vault.swift"
text = vault.read_text()
line = "        try String(contentsOf: url(for: path), encoding: .utf8)\n"
if store.exists():
    assert text.count(line) == 1
    vault.write_text(text.replace(line, '''        let start = DispatchTime.now().uptimeNanoseconds
        defer { if Thread.isMainThread { print("[kore-native] main_read \\(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)") } }
        return try String(contentsOf: url(for: path), encoding: .utf8)
'''))
