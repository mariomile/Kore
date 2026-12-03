import SwiftUI
import UIKit

/// The note page: a TextKit 2 text view over the note's Markdown, styled live
/// by `MarkdownStyler`, saved to the vault 400 ms after the last keystroke and
/// again when the page goes away.
struct NoteEditorScreen: View {
    let note: NoteSummary
    @Environment(VaultStore.self) private var store
    @State private var conflictCopy: String?

    var body: some View {
        NoteEditor(path: note.path, vault: store.vault, onSaved: { text, outcome in
            store.didSave(path: note.path, text: text)
            if case let .conflictCopy(name) = outcome { conflictCopy = name }
        })
        .ignoresSafeArea(.container, edges: .bottom)
        .background(Color(token: Tokens.surface))
        .navigationBarTitleDisplayMode(.inline)
        // iOS 27: the bar shrinks away while reading down a long note, back on scroll up.
        .toolbarMinimizationBehavior(.onScrollDown, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(note.folder.isEmpty ? " " : note.folder)
                    .font(.inter(13, .medium))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .overlay(alignment: .bottom) {
            if let conflictCopy {
                Text("Changed elsewhere. Your edit is in \(conflictCopy)")
                    .font(.inter(13, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .padding(.horizontal, Tokens.space4)
                    .padding(.vertical, Tokens.space2 + 2)
                    .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
                    .padding(.bottom, Tokens.space6)
            }
        }
    }
}

struct NoteEditor: UIViewRepresentable {
    let path: String
    let vault: Vault
    let onSaved: (String, Vault.SaveOutcome) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(path: path, vault: vault, onSaved: onSaved) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: true)
        let c = context.coordinator
        view.delegate = c
        view.backgroundColor = Tokens.surface
        view.tintColor = Tokens.accent
        view.textContainerInset = UIEdgeInsets(top: Tokens.space2, left: Tokens.space5 - 5, bottom: 120, right: Tokens.space5 - 5)
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.autocorrectionType = .default
        view.smartDashesType = .no
        view.smartQuotesType = .no
        view.typingAttributes = c.styler.baseAttributes
        view.textStorage.delegate = c.styler

        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = c
        view.addGestureRecognizer(tap)

        view.inputAccessoryView = FormatBar { [weak c] action in c?.apply(action) }

        c.textView = view
        c.load()
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {}

    static func dismantleUIView(_ view: UITextView, coordinator: Coordinator) {
        coordinator.flush()
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        let path: String
        let vault: Vault
        let onSaved: (String, Vault.SaveOutcome) -> Void
        let styler = MarkdownStyler()
        weak var textView: UITextView?

        /// The text as last read from or written to disk: the compare-before-write base.
        private var base = ""
        private var pendingSave: DispatchWorkItem?
        private var keystrokeStart: UInt64?
        private let io = DispatchQueue(label: "app.kore.native.save", qos: .userInitiated)

        init(path: String, vault: Vault, onSaved: @escaping (String, Vault.SaveOutcome) -> Void) {
            self.path = path
            self.vault = vault
            self.onSaved = onSaved
        }

        func load() {
            guard let view = textView else { return }
            let text = (try? vault.read(path)) ?? ""
            base = text
            let storage = view.textStorage
            storage.beginEditing()
            storage.setAttributedString(NSAttributedString(string: text, attributes: styler.baseAttributes))
            styler.style(storage, in: NSRange(location: 0, length: (text as NSString).length))
            storage.endEditing()
            if text == "# " {
                view.selectedRange = NSRange(location: 2, length: 0)
                view.becomeFirstResponder()
            }
            // First frame on screen: the next runloop turn, after layout and commit.
            DispatchQueue.main.async {
                view.layoutIfNeeded()
                Perf.shared.end("note_open")
            }
        }

        // MARK: Typing

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            keystrokeStart = DispatchTime.now().uptimeNanoseconds
            if text == "\n", continueList(in: textView, at: range) { return false }
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            if let start = keystrokeStart {
                keystrokeStart = nil
                // Main-thread work for this key alone (edit + styling), which a
                // burst of keys cannot inflate the way the next-turn timer can.
                Perf.shared.record("keystroke_work", ms: Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                DispatchQueue.main.async {
                    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                    Perf.shared.record("keystroke", ms: ms)
                }
            }
            scheduleSave()
        }

        /// Return in a list item starts the next item; return on an empty item ends the list.
        private func continueList(in view: UITextView, at range: NSRange) -> Bool {
            let text = view.textStorage.string as NSString
            let line = text.lineRange(for: NSRange(location: range.location, length: 0))
            let current = text.substring(with: NSRange(location: line.location, length: range.location - line.location))
            let patterns = [#"^(\s*)([-*]) \[[ xX]\] "#, #"^(\s*)([-*+]) "#, #"^(\s*)(\d+)\. "#]
            for (kind, pattern) in patterns.enumerated() {
                guard let m = current.range(of: pattern, options: .regularExpression) else { continue }
                let marker = String(current[m])
                if current.count == marker.count {
                    // Empty item: drop the marker.
                    view.textStorage.replaceCharacters(in: NSRange(location: line.location, length: (marker as NSString).length), with: "")
                    view.selectedRange = NSRange(location: line.location, length: 0)
                } else {
                    let indent = String(marker.prefix { $0 == " " || $0 == "\t" })
                    let next: String
                    switch kind {
                    case 0: next = indent + "- [ ] "
                    case 1: next = marker
                    default:
                        let n = Int(marker.trimmingCharacters(in: .whitespaces).dropLast(2)) ?? 0
                        next = indent + "\(n + 1). "
                    }
                    view.textStorage.replaceCharacters(in: range, with: "\n" + next)
                    view.selectedRange = NSRange(location: range.location + 1 + (next as NSString).length, length: 0)
                }
                textViewDidChange(view)
                return true
            }
            return false
        }

        // MARK: Format bar

        func apply(_ action: FormatBar.Action) {
            guard let view = textView else { return }
            switch action {
            case .task: toggleLinePrefix("- [ ] ", in: view)
            case .bullet: toggleLinePrefix("- ", in: view)
            case .heading: toggleLinePrefix("## ", in: view)
            case .bold: wrapSelection("**", "**", in: view)
            case .link: wrapSelection("[[", "]]", in: view)
            case .dismiss: view.resignFirstResponder()
            }
        }

        private func toggleLinePrefix(_ prefix: String, in view: UITextView) {
            let text = view.textStorage.string as NSString
            let caret = view.selectedRange
            let line = text.lineRange(for: NSRange(location: caret.location, length: 0))
            let current = text.substring(with: line)
            let length = (prefix as NSString).length
            if current.hasPrefix(prefix) {
                view.textStorage.replaceCharacters(in: NSRange(location: line.location, length: length), with: "")
                view.selectedRange = NSRange(location: max(line.location, caret.location - length), length: 0)
            } else {
                view.textStorage.replaceCharacters(in: NSRange(location: line.location, length: 0), with: prefix)
                view.selectedRange = NSRange(location: caret.location + length, length: caret.length)
            }
            textViewDidChange(view)
        }

        private func wrapSelection(_ open: String, _ close: String, in view: UITextView) {
            let range = view.selectedRange
            let selected = (view.textStorage.string as NSString).substring(with: range)
            view.textStorage.replaceCharacters(in: range, with: open + selected + close)
            let openLength = (open as NSString).length
            view.selectedRange = NSRange(location: range.location + openLength, length: range.length)
            textViewDidChange(view)
        }

        // MARK: Checkboxes

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let view = textView else { return }
            let point = g.location(in: view)
            guard let position = view.closestPosition(to: point) else { return }
            let offset = view.offset(from: view.beginningOfDocument, to: position)
            let text = view.textStorage.string as NSString
            let line = text.lineRange(for: NSRange(location: min(offset, max(0, text.length - 1)), length: 0))
            let lineText = text.substring(with: line)
            guard let m = lineText.range(of: #"^\s*[-*] \[[ xX]\]"#, options: .regularExpression) else { return }
            let markerEnd = line.location + (String(lineText[m]) as NSString).length
            guard offset >= line.location, offset <= markerEnd + 1 else { return }
            let box = NSRange(location: markerEnd - 2, length: 1)
            let checked = text.substring(with: box) != " "
            view.textStorage.replaceCharacters(in: box, with: checked ? " " : "x")
            UISelectionFeedbackGenerator().selectionChanged()
            scheduleSave()
        }

        // MARK: Save

        private func scheduleSave() {
            pendingSave?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.flush() }
            pendingSave = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        }

        func flush() {
            pendingSave?.cancel()
            pendingSave = nil
            guard let text = textView?.textStorage.string, text != base else { return }
            let base = self.base
            self.base = text
            let vault = self.vault, path = self.path, onSaved = self.onSaved
            io.async {
                let start = DispatchTime.now().uptimeNanoseconds
                let outcome = try? vault.save(text, to: path, base: base)
                let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                DispatchQueue.main.async {
                    Perf.shared.record("save", ms: ms)
                    if let outcome { onSaved(text, outcome) }
                }
            }
        }
    }
}
