#!/usr/bin/env python3
"""Adds timers to one checkout of the app: where Kore's part of a tap goes.

  ticks.py <apps/ios-native folder>

Diagnosis only: applied to throwaway trees, so two commits get the same timers.
"""
import re, sys
from pathlib import Path

root = Path(sys.argv[1]) / "KoreNative"
T = "PerfBench.tick"


def edit(name, *changes):
    path = root / name
    text = path.read_text()
    for anchor, new in changes:
        found = len(re.findall(anchor, text, re.M))
        assert found == 1, f"{name}: {anchor!r} found {found} times"
        text = re.sub(anchor, new, text, count=1, flags=re.M)
    path.write_text(text)


after = lambda name: r"\g<0>" + f'; {T}("{name}")'
before = lambda name: f"        {T}(\"{name}\")\n" + r"\g<0>"

edit("Perf/PerfBench.swift",
     (r"^    static func enter\(\) \{", """    private static var ticked: CFTimeInterval = 0
    private static var parts: [String: Double] = [:]
    /// Called from the styler too, which runs on the main thread undeclared.
    nonisolated static func tick(_ name: String) {
        MainActor.assumeIsolated {
            guard on else { return }
            let now = CACurrentMediaTime()
            if depth > 0 { parts[name, default: 0] += now - ticked }
            ticked = now
        }
    }

    static func enter() {"""),
     (r"^        if depth == 0 \{ entered = CACurrentMediaTime\(\) \}$", r"\g<0>" + "\n        if depth == 0 { ticked = entered }"),
     (r"^        ours = 0$", "        ours = 0; parts = [:]"),
     (r'^            print\(String\(format: "\[kore-native\] focus_ours.*$', r"\g<0>" + """
            for (name, seconds) in parts { print(String(format: "[kore-native] part_%@ %.3f", name, seconds * 1000)) }"""))
edit("UI/NoteChrome.swift",
     (r"^        fill\?\.style\(around: selectedRange\)$", after("style_around")),
     (r"^        if inputAccessoryView == nil \{ inputAccessoryView = makeBar\?\(\) \}$", after("make_bar")),
     (r"^        guard (?:maskSystemCaret\(\)|selectionDisplay\.maskCaret\(true\)).*$", after("mask_caret")),
     (r"^        guard rect\.height > 0, rect\.minX\.isFinite.*$", before("caret_rect")))
edit("UI/NoteEditorTaps.swift",
     (r"^        \(textView as\? NoteTextView\)\?\.updateCaret\(\)$", f'        {T}("selection_head")\n' + r"\g<0>" + f'; {T}("caret_move")'),
     (r"^        bar\?\.showFormats\(selected\.length > 0\)$", after("formats")),
     (r"^        CaretMemory\.remember.*$", after("caret_memory")),
     (r"^        moveCaret\(to: textView\.selectedRange\.location, in: textView\)\n        updateSuggestions\(in: textView\)\n        updateCapabilities\(in: textView\)$",
      f"""        {T}("markers")
        moveCaret(to: textView.selectedRange.location, in: textView); {T}("move_caret_end")
        updateSuggestions(in: textView); {T}("suggestions")
        updateCapabilities(in: textView); {T}("capabilities")"""))
edit("UI/NoteEditorSuggestions.swift", (r"^        updateSlash\(in: view\)$", after("slash")))
edit("UI/MarkdownStyler.swift",
     (r"^        let foldedSections = folded\.isEmpty.*$", after("sections")),
     (r"^            style\(storage, in: line\)\n        \}\n        storage\.endEditing\(\)$",
      f"""            style(storage, in: line)
        }}
        {T}("style_lines")
        storage.endEditing(); {T}("end_editing")"""))
