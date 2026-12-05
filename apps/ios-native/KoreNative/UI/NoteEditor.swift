import AppIntents
import SwiftUI
import UIKit

/// The note page: a TextKit 2 text view over the note's Markdown, styled live
/// by `MarkdownStyler`, saved to the vault 400 ms after the last keystroke and
/// again when the page goes away.
struct NoteEditorScreen: View {
    let note: NoteSummary
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    @State private var conflictCopy: String?
    @State private var backlinks: [Backlink]?
    @State private var showBacklinks = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var moving = false
    @State private var confirmDelete = false
    @State private var fileError: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        page
            .modifier(NoteFileActions(note: note, renaming: $renaming, newName: $newName, moving: $moving, confirmDelete: $confirmDelete, fileError: $fileError, run: fileAction))
            .sheet(isPresented: $showBacklinks) {
                BacklinksSheet(note: note, links: backlinks ?? []) { target in
                    Perf.shared.begin("note_open")
                    openNote(target)
                }
            }
            .task {
                let found = await store.backlinks(to: note)
                withAnimation(.snappy) { backlinks = found }
            }
            .overlay(alignment: .bottom) {
                if let conflictCopy {
                    GlassToast(text: "Changed elsewhere. Your edit is in \(conflictCopy)", icon: "Copy")
                }
            }
    }

    private var page: some View {
        NoteEditor(path: note.path, vault: store.vault, folder: note.folder, backlinks: backlinks, openNote: { target in
            Perf.shared.begin("note_open")
            openNote(target)
        }, onOpenLink: { openNote(link: $0, in: store) }, suggest: { store.suggestions(for: $0) }, onSaved: { text, outcome in
            store.didSave(path: note.path, text: text)
            if case let .conflictCopy(name) = outcome { withAnimation(.snappy) { conflictCopy = name } }
        })
        .ignoresSafeArea(.container, edges: .bottom)
        .background(Color(token: Tokens.surfaceApp))
        // On-screen awareness: "summarize this", "share this" mean this note.
        .appEntityIdentifier(EntityIdentifier(for: NoteEntity.self, identifier: note.path))
        .navigationBarTitleDisplayMode(.inline)
        // iOS 27: the bar shrinks away while reading down a long note, back on scroll up.
        .toolbarMinimizationBehavior(.onScrollDown, for: .navigationBar)
        .toolbar { toolbarItems }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
            // How many notes point here, one tap from the list of them.
            ToolbarItem(placement: .topBarTrailing) {
                Button { showBacklinks = true } label: {
                    HStack(spacing: Tokens.space1) {
                        KoreIcon(name: "WikiLink")
                        if let count = backlinks?.count, count > 0 {
                            Text("\(count)")
                                .font(.inter(14, .semibold))
                                .contentTransition(.numericText())
                        }
                    }
                }
                .accessibilityLabel(backlinks.map { "Linked from \($0.count) notes" } ?? "Linked from")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        Task { await store.setPinned(!pinned, note: note) }
                    } label: { Label(pinned ? "Unpin" : "Pin", image: pinned ? "PinOff" : "Pin") }
                    Button {
                        newName = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
                        renaming = true
                    } label: { Label("Rename", image: "Pencil") }
                    Button { moving = true } label: { Label("Move to…", image: "FolderMove") }
                    Button {
                        NotificationCenter.default.post(name: .koreEditProperties, object: note.path)
                    } label: { Label("Properties", image: "Sliders") }
                    NoteActions(note: note)
                    Divider()
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", image: "Trash") }
                } label: {
                    KoreIcon(name: "MoreHorizontal")
                }
                .accessibilityLabel("Note actions")
            }
    }

    private var pinned: Bool { store.notes.first { $0.path == note.path }?.pinned ?? note.pinned }

    /// Renames or moves the file, then shows the note again at its new path.
    private func fileAction(_ run: @escaping () async throws -> NoteSummary) {
        NotificationCenter.default.post(name: .koreRetireEditor, object: note.path)
        Task {
            do {
                let moved = try await run()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
                try? await Task.sleep(for: .milliseconds(350))
                openNote(moved)
            } catch {
                // The file stayed: the editor goes back to saving it.
                NotificationCenter.default.post(name: .koreRetireEditor, object: note.path, userInfo: ["revive": true])
                fileError = error.localizedDescription
            }
        }
    }
}

struct NoteEditor: UIViewRepresentable {
    let path: String
    let vault: Vault
    var placeholder: String? = nil
    /// The page colour: Kore's app surface, as the Tauri note page.
    var background: UIColor = Tokens.surfaceApp
    /// The note page's header and footer (folder, properties, "Linked
    /// from"); nil for a bare editor such as the daily note.
    var folder: String? = nil
    var backlinks: [Backlink]? = nil
    var openNote: (NoteSummary) -> Void = { _ in }
    /// Called with a `[[link]]` target when one is tapped.
    var onOpenLink: (String) -> Void = { _ in }
    /// Notes to offer while typing `[[query`.
    var suggest: (String) -> [NoteSummary] = { _ in [] }
    /// A sideways swipe anywhere on the page: +1 for left (next), -1 for
    /// right (previous). The daily note uses it to change day.
    var onSwipe: ((Int) -> Void)? = nil
    let onSaved: (String, Vault.SaveOutcome) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(path: path, vault: vault, onOpenLink: onOpenLink, suggest: suggest, onSaved: onSaved) }

    func makeUIView(context: Context) -> NoteTextView {
        let view = NoteTextView(usingTextLayoutManager: true)
        let c = context.coordinator
        view.delegate = c
        view.backgroundColor = background
        view.tintColor = Tokens.accent
        view.baseInsets = UIEdgeInsets(top: Tokens.space2, left: Tokens.space5 - 5, bottom: 120, right: Tokens.space5 - 5)
        view.textContainerInset = view.baseInsets
        if let folder {
            let header = UIHostingController(rootView: NoteHeader(folder: folder, model: c.chrome) { [weak c] in c?.editProperties() })
            let footer = UIHostingController(rootView: BacklinksFooter(model: c.chrome, open: openNote))
            for host in [header, footer] as [UIViewController] { host.view.backgroundColor = .clear }
            c.hosts = [header, footer]
            view.header = header.view
            view.footer = footer.view
        }
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.autocorrectionType = EditorPrefs.autocorrect ? .default : .no
        view.spellCheckingType = EditorPrefs.spellCheck ? .default : .no
        view.smartDashesType = .no
        view.smartQuotesType = .no
        view.typingAttributes = c.styler.baseAttributes
        view.textStorage.delegate = c.styler
        c.layout.host = view
        view.textLayoutManager?.delegate = c.layout

        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = c
        view.addGestureRecognizer(tap)
        if let onSwipe {
            c.onSwipe = onSwipe
            for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
                let swipe = UISwipeGestureRecognizer(target: c, action: #selector(Coordinator.swiped(_:)))
                swipe.direction = direction
                swipe.delegate = c
                view.addGestureRecognizer(swipe)
            }
        }

        let bar = FormatBar { [weak c] action in c?.apply(action) } onPick: { [weak c] note in c?.complete(with: note) }
        view.inputAccessoryView = bar
        c.bar = bar

        if let placeholder {
            let label = UILabel()
            label.text = placeholder
            label.font = Tokens.inter(Tokens.bodySize)
            label.textColor = Tokens.textMuted
            label.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(label)
            NSLayoutConstraint.activate([
                label.topAnchor.constraint(equalTo: view.topAnchor, constant: view.textContainerInset.top),
                label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: view.textContainerInset.left + view.textContainer.lineFragmentPadding),
            ])
            c.placeholder = label
        }

        c.textView = view
        c.load()
        c.observeDiskChanges()
        return view
    }

    func updateUIView(_ view: NoteTextView, context: Context) {
        guard folder != nil, context.coordinator.chrome.backlinks != backlinks else { return }
        context.coordinator.chrome.backlinks = backlinks
        // The footer redraws on the next turn; then it can be measured.
        DispatchQueue.main.async { view.setNeedsLayout() }
    }

    static func dismantleUIView(_ view: NoteTextView, coordinator: Coordinator) {
        coordinator.flush()
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        let path: String
        let vault: Vault
        let onSaved: (String, Vault.SaveOutcome) -> Void
        let onOpenLink: (String) -> Void
        let suggest: (String) -> [NoteSummary]
        weak var bar: FormatBar?
        let styler = MarkdownStyler()
        let layout = EditorLayout()
        /// What the page's header and footer show.
        let chrome = NoteChromeModel()
        /// The header's and footer's hosting controllers, kept alive here.
        var hosts: [UIViewController] = []
        weak var textView: UITextView?
        weak var placeholder: UILabel?
        var onSwipe: ((Int) -> Void)?

        /// The text as last read from or written to disk: the compare-before-write base.
        private var base = ""
        private var pendingSave: DispatchWorkItem?
        /// Set once the file was renamed, moved or deleted from the menu.
        private var retired = false
        private var keystrokeStart: UInt64?
        private let io = DispatchQueue(label: "app.kore.native.save", qos: .userInitiated)

        init(path: String, vault: Vault, onOpenLink: @escaping (String) -> Void, suggest: @escaping (String) -> [NoteSummary], onSaved: @escaping (String, Vault.SaveOutcome) -> Void) {
            self.path = path
            self.vault = vault
            self.onOpenLink = onOpenLink
            self.suggest = suggest
            self.onSaved = onSaved
        }

        func load() {
            guard let view = textView else { return }
            let text = (try? vault.read(path)) ?? ""
            base = text
            let storage = view.textStorage
            storage.beginEditing()
            storage.setAttributedString(NSAttributedString(string: text, attributes: styler.baseAttributes))
            styler.restyleAll(storage)
            storage.endEditing()
            placeholder?.isHidden = !text.isEmpty
            refreshProperties(text)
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

        /// Another writer in this app (a Shortcut, Siri) changed the note:
        /// reload it when nothing typed here is waiting to be saved, keeping
        /// the caret where it was. With unsaved typing, compare-before-write
        /// still protects both versions.
        func observeDiskChanges() {
            // A rename, move or delete is about to take the file: save what
            // is typed now, wait for it, and never write to this path again.
            NotificationCenter.default.addObserver(forName: .koreRetireEditor, object: nil, queue: .main) { [weak self] note in
                guard let self, note.object as? String == self.path else { return }
                // The action failed and the file stayed: write again.
                if note.userInfo?["revive"] as? Bool == true { self.retired = false; return }
                self.flush()
                self.io.sync {}
                self.retired = true
            }
            NotificationCenter.default.addObserver(forName: .koreEditProperties, object: nil, queue: .main) { [weak self] note in
                guard let self, note.object as? String == self.path else { return }
                self.editProperties()
            }
            NotificationCenter.default.addObserver(forName: .koreNoteChangedOnDisk, object: nil, queue: .main) { [weak self] note in
                guard let self, let changed = note.object as? String, changed == self.path,
                      let view = self.textView, view.textStorage.string == self.base else { return }
                let caret = view.selectedRange
                self.load()
                view.selectedRange = NSRange(location: min(caret.location, view.textStorage.length), length: 0)
            }
        }

        // MARK: Typing

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            keystrokeStart = DispatchTime.now().uptimeNanoseconds
            let replaced = (textView.textStorage.string as NSString).substring(with: range)
            // Deleting a fence or the frontmatter fence reshapes blocks below it.
            if replaced.contains("```") || replaced.contains("---") { styler.needsFullRestyle = true }
            if text == "\n", continueList(in: textView, at: range) { return false }
            // Backspace at the start of a list item removes its (hidden) marker.
            if text.isEmpty, range.length == 1, let marker = listMarker(around: range.location + 1, in: textView),
               NSMaxRange(marker) == range.location + 1 {
                textView.textStorage.replaceCharacters(in: marker, with: "")
                textView.selectedRange = NSRange(location: marker.location, length: 0)
                textViewDidChange(textView)
                return false
            }
            return true
        }

        /// The hidden `- [ ] ` / `- ` marker of the list line holding `offset`.
        private func listMarker(around offset: Int, in view: UITextView) -> NSRange? {
            let text = view.textStorage.string as NSString
            guard text.length > 0 else { return nil }
            let line = text.lineRange(for: NSRange(location: min(max(0, offset), text.length - 1), length: 0))
            let lineText = text.substring(with: line)
            guard let m = lineText.range(of: #"^\s*[-*+] (\[[ xX]\] )?"#, options: .regularExpression) else { return nil }
            return NSRange(location: line.location, length: (String(lineText[m]) as NSString).length)
        }

        func textViewDidChange(_ textView: UITextView) {
            placeholder?.isHidden = !textView.textStorage.string.isEmpty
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
            updateSuggestions(in: textView)
            scheduleSave()
        }

        // MARK: Link suggestions

        /// The `[[query` being typed before the caret, if any: its range
        /// (after the brackets, up to the caret) and its text.
        private func linkQuery(in view: UITextView) -> (range: NSRange, text: String)? {
            let caret = view.selectedRange
            guard caret.length == 0 else { return nil }
            let text = view.textStorage.string as NSString
            let line = text.lineRange(for: NSRange(location: min(caret.location, max(0, text.length - 1)), length: 0))
            guard caret.location >= line.location else { return nil }
            let before = text.substring(with: NSRange(location: line.location, length: caret.location - line.location))
            guard let open = before.range(of: "[[", options: .backwards) else { return nil }
            let query = String(before[open.upperBound...])
            guard !query.contains("]"), !query.contains("|"), !query.contains("#"), query.count <= 60 else { return nil }
            let length = (query as NSString).length
            return (NSRange(location: caret.location - length, length: length), query)
        }

        private func updateSuggestions(in view: UITextView) {
            guard let bar else { return }
            guard let query = linkQuery(in: view) else { bar.show(suggestions: []); return }
            bar.show(suggestions: suggest(query.text).filter { $0.path != path })
        }

        /// Puts the picked note's link in place of the query: `[[Name]]`,
        /// by file name, the way Kore and Obsidian resolve it.
        func complete(with note: NoteSummary) {
            guard let view = textView, let query = linkQuery(in: view) else { return }
            let name = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
            let text = view.textStorage.string as NSString
            let after = NSMaxRange(query.range)
            let closed = after + 2 <= text.length && text.substring(with: NSRange(location: after, length: 2)) == "]]"
            let insert = closed ? name : name + "]]"
            view.textStorage.replaceCharacters(in: query.range, with: insert)
            view.selectedRange = NSRange(location: query.range.location + (name as NSString).length + 2, length: 0)
            UISelectionFeedbackGenerator().selectionChanged()
            bar?.show(suggestions: [])
            textViewDidChange(view)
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

        // MARK: Properties

        private func refreshProperties(_ text: String) {
            guard !hosts.isEmpty else { return }
            let properties = NoteProperty.parse(text)
            guard properties != chrome.properties else { return }
            chrome.properties = properties
            DispatchQueue.main.async { [weak self] in self?.textView?.setNeedsLayout() }
        }

        /// Opens the frontmatter for typing (it shows in full with the caret
        /// in it), adding an empty one to a note without properties.
        func editProperties() {
            guard let view = textView else { return }
            if !view.textStorage.string.hasPrefix("---\n") {
                view.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "---\n\n---\n")
                styler.needsFullRestyle = true
                textViewDidChange(view)
            }
            view.selectedRange = NSRange(location: 4, length: 0)
            view.becomeFirstResponder()
            moveCaret(to: 4, in: view)
            view.setContentOffset(CGPoint(x: 0, y: -view.adjustedContentInset.top), animated: true)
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

        // MARK: Caret line

        /// The caret's line shows its Markdown; when the caret changes line,
        /// the old line goes clean and the new one opens up.
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard textView.isFirstResponder else { return }
            // The caret never rests inside a hidden list marker.
            let selection = textView.selectedRange
            if selection.length == 0, let marker = listMarker(around: selection.location, in: textView),
               selection.location < NSMaxRange(marker), selection.location >= marker.location {
                textView.selectedRange = NSRange(location: NSMaxRange(marker), length: 0)
                return
            }
            moveCaret(to: textView.selectedRange.location, in: textView)
            updateSuggestions(in: textView)
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            moveCaret(to: textView.selectedRange.location, in: textView)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            guard let old = styler.caret else { return }
            styler.caret = nil
            styler.restyleLines(textView.textStorage, at: [old])
        }

        private func moveCaret(to offset: Int, in view: UITextView) {
            let text = view.textStorage.string as NSString
            let old = styler.caret
            styler.caret = offset
            guard text.length > 0 else { return }
            let clamp = { (o: Int) in min(max(0, o), max(0, text.length - 1)) }
            let newLine = text.paragraphRange(for: NSRange(location: clamp(offset), length: 0))
            if let old, NSLocationInRange(clamp(old), newLine) { return }
            styler.restyleLines(view.textStorage, at: [old, offset].compactMap { $0 })
        }

        // MARK: Checkboxes

        /// A tap in a task's gutter toggles it and wins over the text view's
        /// own tap, so ticking a box never opens the keyboard or the Markdown.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let view = textView else { return false }
            // A day swipe begins anywhere on the page, but never while text
            // is selected: a horizontal drag then adjusts the selection.
            if g is UISwipeGestureRecognizer { return view.selectedRange.length == 0 }
            let point = g.location(in: view)
            return checkbox(at: point, in: view) != nil || link(at: point, in: view) != nil
        }

        /// The `[[link]]` target under `point`. On the line being edited a tap
        /// places the caret instead, so the link stays editable.
        private func link(at point: CGPoint, in view: UITextView) -> String? {
            guard let position = view.closestPosition(to: point) else { return nil }
            let offset = view.offset(from: view.beginningOfDocument, to: position)
            let storage = view.textStorage
            for candidate in [offset, offset - 1] where candidate >= 0 && candidate < storage.length {
                var range = NSRange()
                guard let target = storage.attribute(.koreLink, at: candidate, effectiveRange: &range) as? String,
                      let start = view.position(from: view.beginningOfDocument, offset: range.location),
                      let end = view.position(from: start, offset: range.length),
                      let textRange = view.textRange(from: start, to: end) else { continue }
                // Editing this line (caret anywhere on it): the tap places the caret.
                if view.isFirstResponder, let caret = styler.caret {
                    let text = storage.string as NSString
                    let line = text.paragraphRange(for: NSRange(location: range.location, length: 0))
                    if NSLocationInRange(caret, line) || caret == NSMaxRange(line) && caret == text.length { return nil }
                }
                let hit = view.selectionRects(for: textRange).contains { $0.rect.insetBy(dx: -4, dy: -6).contains(point) }
                return hit ? target : nil
            }
            return nil
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            !(g is UISwipeGestureRecognizer) && other is UITapGestureRecognizer && other.view === textView
        }

        /// A day swipe runs alongside the page's own scrolling.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            g is UISwipeGestureRecognizer
        }

        @objc func swiped(_ g: UISwipeGestureRecognizer) {
            onSwipe?(g.direction == .left ? 1 : -1)
        }

        /// The `[ ]` box of the task line under `point`, if the point is in its gutter.
        private func checkbox(at point: CGPoint, in view: UITextView) -> NSRange? {
            guard let position = view.closestPosition(to: point) else { return nil }
            let offset = view.offset(from: view.beginningOfDocument, to: position)
            let text = view.textStorage.string as NSString
            guard text.length > 0 else { return nil }
            let line = text.lineRange(for: NSRange(location: min(offset, text.length - 1), length: 0))
            let lineText = text.substring(with: line)
            guard let m = lineText.range(of: #"^\s*[-*] \[[ xX]\] "#, options: .regularExpression) else { return nil }
            let markerEnd = line.location + (String(lineText[m]) as NSString).length
            guard let textStart = view.position(from: view.beginningOfDocument, offset: markerEnd) else { return nil }
            guard point.x < view.caretRect(for: textStart).minX + 2 else { return nil }
            return NSRange(location: markerEnd - 3, length: 1)
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let view = textView else { return }
            let point = g.location(in: view)
            if let target = link(at: point, in: view) {
                flush()
                onOpenLink(target)
                return
            }
            guard let box = checkbox(at: point, in: view) else { return }
            let checked = (view.textStorage.string as NSString).substring(with: box) != " "
            view.textStorage.replaceCharacters(in: box, with: checked ? " " : "x")
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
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
            guard !retired, let text = textView?.textStorage.string, text != base else { return }
            refreshProperties(text)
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

/// The note menu's file actions as one modifier: Rename (an alert), Move
/// (the folder picker), Delete (a confirmation), and the error they may end in.
private struct NoteFileActions: ViewModifier {
    let note: NoteSummary
    @Binding var renaming: Bool
    @Binding var newName: String
    @Binding var moving: Bool
    @Binding var confirmDelete: Bool
    @Binding var fileError: String?
    let run: (@escaping () async throws -> NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .alert("Rename note", isPresented: $renaming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { run { try await store.rename(note, to: newName) } }
            } message: {
                Text("Links to this note are updated too.")
            }
            .sheet(isPresented: $moving) {
                FolderPicker(current: note.folder) { folder in
                    run { try await store.move(note, toFolder: folder) }
                }
            }
            .confirmationDialog("Delete \(note.displayTitle)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    NotificationCenter.default.post(name: .koreRetireEditor, object: note.path)
                    Task {
                        _ = try? await store.trash(note)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        dismiss()
                    }
                }
            } message: {
                Text("It moves to the vault's trash, where you can still find it.")
            }
            .alert("Couldn't do that", isPresented: Binding(get: { fileError != nil }, set: { if !$0 { fileError = nil } })) {
                Button("OK") {}
            } message: { Text(fileError ?? "") }
    }
}
