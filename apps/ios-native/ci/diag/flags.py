#!/usr/bin/env python3
"""Switches for one build of this branch, read from its launch arguments:
the week strip kept across changes, and a long note read as it was before.
Run after links.py. flags.py <apps/ios-native>"""
import sys
from pathlib import Path

app = Path(sys.argv[1]) / "KoreNative"


def swap(name, old, new):
    text = (app / name).read_text()
    assert text.count(old) == 1, (name, old)
    (app / name).write_text(text.replace(old, new))


swap("Vault/Index/TextRules.swift", "enum TextRules {\n", "nonisolated(unsafe) var diagDecoder = false\nnonisolated(unsafe) var diagRange = false\n\nenum TextRules {\n")
swap("Vault/Index/TextRules.swift", "        var bytes: [UInt8] = []\n        bytes.reserveCapacity(units.count + units.count / 8)\n",
     "        if diagDecoder { return String(decoding: Array(units), as: UTF16.self) }\n        var bytes: [UInt8] = []\n        bytes.reserveCapacity(units.count + units.count / 8)\n")
swap("Vault/Index/PreviewText.swift", "at: start, before: end)", "at: start, before: diagRange ? nil : end)")
swap("UI/TodayScreen.swift", ".id(store.revision)", '.id(UserDefaults.standard.bool(forKey: "KoreDiagStrip") ? 0 : store.revision)')
swap("Perf/StoreBench.swift", '        case "tick": await tick(store)\n', '''        case "tick": await tick(store)
        case "parse":
            guard let path = store.notes.first(where: { $0.path.hasPrefix("Long/Long note 300") })?.path, let text = try? store.vault.read(path) else { return failed("no_note") }
            let layout = NoteLayout.load(root: store.vault.root)
            for _ in 1...25 {
                for (name, decoder, range) in [("parse_new", false, false), ("parse_decoder", true, false), ("parse_range", false, true), ("parse_both", true, true)] {
                    (diagDecoder, diagRange) = (decoder, range)
                    let ms = await Task.detached(priority: .userInitiated) {
                        let start = DispatchTime.now()
                        _ = IndexedNote(path: path, source: text, layout: layout)
                        return start.elapsed
                    }.value
                    Perf.shared.record(name, ms: ms)
                }
            }
            (diagDecoder, diagRange) = (false, false)
''')
