import SwiftUI

/// The text of a task in the quick-edit sheet (Tauri's task-edit-sheet.tsx
/// uses its note editor here): one paragraph styled as the note editor
/// styles it, `[[` offers notes and dates, `#` offers tags, and selected
/// words take bold, italic, strike, code, highlight and links. NoteEditor
/// itself is a whole file (loads, saves, header, footer, embeds), so this
/// is the small text view with the same styler, format tools and
/// suggestion chips, over a string the sheet owns.
struct TaskTextEditor: UIViewRepresentable {
    @Binding var text: String
    /// Raise the keyboard as soon as the sheet opens (a new task).
    var focused = false
    var suggest: (String) -> [NoteSummary] = { _ in [] }
    var suggestTags: (String) -> [String] = { _ in [] }
    var typeOf: (String) -> NoteType? = { _ in nil }
    let onSubmit: () -> Void

    /// A task is one line: line breaks (pasted text, dictation) become spaces.
    static func oneLine(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"[\r\n]+"#, with: " ", options: .regularExpression)
    }

    /// The tools of this field's keyboard bar.
    static let tools: Set<FormatBar.Action> = [.link, .tag, .bold, .italic, .strike, .code, .highlight, .webLink, .dismiss]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let c = context.coordinator
        let view = HistoryTextView(usingTextLayoutManager: true)
        c.styler.history = view.editorUndo?.history
        view.delegate = c
        view.backgroundColor = .clear
        view.tintColor = Tokens.accent
        view.isScrollEnabled = true
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.autocorrectionType = EditorPrefs.autocorrect ? .default : .no
        view.spellCheckingType = EditorPrefs.spellCheck ? .default : .no
        view.smartDashesType = .no
        view.smartQuotesType = .no
        view.returnKeyType = .done
        view.typingAttributes = c.styler.baseAttributes
        view.textStorage.delegate = c.styler
        view.accessibilityLabel = "Task"
        view.accessibilityIdentifier = "task-text"
        let bar = FormatBar(only: Self.tools) { [weak c] action in c?.apply(action) }
        view.inputAccessoryView = bar
        c.bar = bar
        c.textView = view
        c.load(text, in: view)
        if focused {
            DispatchQueue.main.async {
                view.becomeFirstResponder()
                view.selectedRange = NSRange(location: view.textStorage.length, length: 0)
            }
        }
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let c = context.coordinator
        c.parent = self
        // Changed from outside (never while typing): shown as it is.
        if view.textStorage.string != text, !view.isFirstResponder { c.load(text, in: view) }
    }

    /// Wraps to the sheet's width, up to five lines, then scrolls.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? UIScreen.main.bounds.width
        let fit = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let line = view.font?.lineHeight ?? 24
        return CGSize(width: width, height: min(max(fit.height, line), line * 5 + 4))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: TaskTextEditor
        let styler = MarkdownStyler()
        weak var textView: UITextView?
        weak var bar: FormatBar?

        init(_ parent: TaskTextEditor) { self.parent = parent }

        func load(_ text: String, in view: UITextView) {
            let storage = view.textStorage
            storage.beginEditing()
            storage.setAttributedString(NSAttributedString(string: text, attributes: styler.baseAttributes))
            styler.restyleAll(storage)
            storage.endEditing()
            view.undoManager?.removeAllActions()
        }

        // MARK: Delegate

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
            textView.undoableKey(replacement, over: range) { leavesKey(range, replacement, in: textView) }
        }

        private func leavesKey(_ range: NSRange, _ replacement: String, in textView: UITextView) -> Bool {
            if replacement == "\n" { parent.onSubmit(); return false }
            guard replacement.contains(where: \.isNewline) else { return true }
            textView.edit(range, TaskTextEditor.oneLine(replacement))
            textViewDidChange(textView)
            return false
        }

        func textViewDidChange(_ textView: UITextView) {
            textView.editorUndo?.textChanged()
            guard textView.markedTextRange == nil else { return }
            parent.text = textView.textStorage.string
            textView.invalidateIntrinsicContentSize()
            updateSuggestions(in: textView)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let selected = textView.selectedRange
            bar?.turn(to: FormatBar.Target(selected, in: textView.textStorage.string as NSString))
            if selected.length > 0 {
                let text = textView.textStorage.string as NSString
                let tools: [(InlineFormat, FormatBar.Action)] = [(.bold, .bold), (.italic, .italic), (.strike, .strike), (.code, .code), (.highlight, .highlight)]
                bar?.setActive(Set(tools.filter { $0.0.isApplied(in: text, selection: selected) }.map(\.1)))
            }
            if textView.isFirstResponder { updateSuggestions(in: textView) }
        }

        // The line shows its Markdown while the caret is in it, as in a note.
        func textViewDidBeginEditing(_ textView: UITextView) {
            styler.caret = 0
            styler.restyleLines(textView.textStorage, at: [0])
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            styler.caret = nil
            styler.restyleLines(textView.textStorage, at: [0])
            bar?.show([])
        }

        // MARK: Tools

        func apply(_ action: FormatBar.Action) {
            guard let view = textView else { return }
            switch action {
            case .bold: format(.bold, in: view)
            case .italic: format(.italic, in: view)
            case .strike: format(.strike, in: view)
            case .code: format(.code, in: view)
            case .highlight: format(.highlight, in: view)
            case .webLink: commit(InlineFormat.link(in: view.textStorage.string as NSString, selection: view.selectedRange, address: nil), in: view)
            case .link: insert("[[]]", caretAfter: 2, in: view)
            case .tag: insert(Self.needsSpace(before: view) ? " #" : "#", caretAfter: nil, in: view)
            case .dismiss: view.resignFirstResponder()
            default: break
            }
        }

        private func format(_ kind: InlineFormat, in view: UITextView) {
            commit(kind.toggle(in: view.textStorage.string as NSString, selection: view.selectedRange), in: view)
        }

        private func commit(_ edit: InlineFormat.Edit, in view: UITextView) {
            Haptics.selection()
            view.edit(edit.range, edit.text)
            view.selectedRange = edit.selection
            textViewDidChange(view)
        }

        private static func needsSpace(before view: UITextView) -> Bool {
            let at = view.selectedRange.location
            guard at > 0 else { return false }
            let before = (view.textStorage.string as NSString).substring(with: NSRange(location: at - 1, length: 1))
            return !(before == " " || before == "\t")
        }

        private func insert(_ string: String, caretAfter: Int?, in view: UITextView) {
            let at = view.selectedRange
            view.edit(at, string)
            view.selectedRange = NSRange(location: at.location + (caretAfter ?? (string as NSString).length), length: 0)
            Haptics.selection()
            textViewDidChange(view)
        }

        // MARK: Suggestions

        /// The `[[query` or `#query` before the caret: where its text starts
        /// and what it says.
        static func query(in text: NSString, caret: Int, trigger: String) -> (range: NSRange, text: String)? {
            guard caret <= text.length else { return nil }
            let before = text.substring(to: caret)
            if trigger == "[[" {
                guard let open = before.range(of: "[[", options: .backwards) else { return nil }
                let query = String(before[open.upperBound...])
                guard !query.contains("]"), !query.contains("|"), !query.contains("#"), query.count <= 60 else { return nil }
                let length = (query as NSString).length
                return (NSRange(location: caret - length, length: length), query)
            }
            guard let m = before.range(of: #"(?<![\w#/])#[\p{L}\p{N}_/-]{0,40}$"#, options: .regularExpression) else { return nil }
            let query = String(before[m].dropFirst())
            let length = (query as NSString).length
            return (NSRange(location: caret - length, length: length), query)
        }

        private func updateSuggestions(in view: UITextView) {
            guard let bar else { return }
            let caret = view.selectedRange
            guard view.markedTextRange == nil, caret.length == 0, view.isFirstResponder else { bar.show([]); return }
            let text = view.textStorage.string as NSString
            if let link = Self.query(in: text, caret: caret.location, trigger: "[[") {
                let name = link.text.trimmingCharacters(in: .whitespaces)
                let days = DateSuggestions.suggestions(name, context: .now())
                var chips = days.map { day in
                    let long = Self.longDay(day.date)
                    return FormatBar.Suggestion(id: "day:" + day.date, title: day.phrase ?? long, icon: "Calendar", label: "Link to \(long)",
                                                detail: day.phrase == nil ? nil : long) { [weak self] in self?.completeLink(day.date) }
                }
                chips += parent.suggest(link.text).map { note in
                    let type = parent.typeOf(note.path)
                    return FormatBar.Suggestion(id: note.path, title: note.title, icon: "Note", label: "Link to \(note.title)",
                                                detail: NotePlace.detail(path: note.path, typeName: type?.name),
                                                image: NotePickerRows.image(for: type, size: 16)) { [weak self] in self?.completeLink(Self.target(of: note, among: self?.parent.suggest(Self.stem(note.path)) ?? [])) }
                }
                bar.show(chips)
            } else if let tag = Self.query(in: text, caret: caret.location, trigger: "#") {
                bar.show(parent.suggestTags(tag.text).filter { $0.caseInsensitiveCompare(tag.text) != .orderedSame }.map { tag in
                    .init(id: "#" + tag, title: tag, icon: "Hash", label: "Tag \(tag)") { [weak self] in self?.completeTag(tag) }
                })
            } else {
                bar.show([])
            }
        }

        static func stem(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

        /// The link's target: the file name, or the folder path when two
        /// notes share the name (so it opens the one picked).
        static func target(of note: NoteSummary, among candidates: [NoteSummary]) -> String {
            let name = stem(note.path)
            let twin = candidates.contains { $0.path != note.path && stem($0.path).caseInsensitiveCompare(name) == .orderedSame }
            return twin ? (note.path as NSString).deletingPathExtension : name
        }

        private static func longDay(_ iso: String) -> String {
            guard let date = TaskDates.iso.date(from: iso) else { return iso }
            return DatePrefs.mobileDayTitle(date)
        }

        private func completeLink(_ target: String) {
            guard let view = textView, let query = Self.query(in: view.textStorage.string as NSString, caret: view.selectedRange.location, trigger: "[[") else { return }
            let text = view.textStorage.string as NSString
            let after = NSMaxRange(query.range)
            let closed = after + 2 <= text.length && text.substring(with: NSRange(location: after, length: 2)) == "]]"
            view.edit(query.range, closed ? target : target + "]]")
            view.selectedRange = NSRange(location: query.range.location + (target as NSString).length + 2, length: 0)
            Haptics.selection()
            bar?.show([])
            textViewDidChange(view)
        }

        private func completeTag(_ tag: String) {
            guard let view = textView, let query = Self.query(in: view.textStorage.string as NSString, caret: view.selectedRange.location, trigger: "#") else { return }
            view.edit(query.range, tag + " ")
            view.selectedRange = NSRange(location: query.range.location + (tag as NSString).length + 1, length: 0)
            Haptics.selection()
            bar?.show([])
            textViewDidChange(view)
        }
    }
}
