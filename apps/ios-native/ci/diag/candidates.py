#!/usr/bin/env python3
"""Turns the checkout into the version with the changes under trial, for
turns.py to measure beside today's. An experiment, never merged.

  candidates.py <apps/ios-native folder>
"""
import sys
from pathlib import Path

root = Path(sys.argv[1]) / "KoreNative"


def swap(name, old, new):
    path = root / name
    text = path.read_text()
    assert text.count(old) == 1, f"{name}: {text.count(old)} places for {old!r}"
    path.write_text(text.replace(old, new))


# The keyboard's bar is ready before the first tap: made one beat after the
# note and its footer are on screen.
swap("UI/NoteEditorFile.swift", "                self?.addFooter = nil\n", """                self?.addFooter = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { (view as? NoteTextView)?.readyBar() }
""")
swap("UI/NoteChrome.swift", "    var makeBar: (() -> UIView)?\n", """    var makeBar: (() -> UIView)?

    func readyBar() {
        guard inputAccessoryView == nil, let bar = makeBar?() else { return }
        bar.frame.size.width = bounds.width
        bar.layoutIfNeeded()
        inputAccessoryView = bar
    }
""")
