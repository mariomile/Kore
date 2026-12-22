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
