import UIKit

/// The chips over the keyboard: notes for `[[`, tags for `#`, people and days for `@`.
extension NoteEditor.Coordinator {
    /// The text typed before the caret on its line, at most a query's reach
    /// back: a `[[`, `#` or `@` query is never longer, and reading a long
    /// line whole cost a copy and a search of it on every key.
    static func typedBefore(_ caret: Int, in text: NSString, line: NSRange, reach: Int = 256) -> String {
        let start = max(line.location, caret - reach)
        return text.substring(with: NSRange(location: start, length: caret - start))
    }

    /// The `[[query` being typed before the caret, if any: its range
    /// (after the brackets, up to the caret) and its text.
    func linkQuery(in view: UITextView) -> (range: NSRange, text: String)? {
        let caret = view.selectedRange
        guard caret.length == 0 else { return nil }
        let text = view.textStorage.string as NSString
        let line = text.lineRange(for: NSRange(location: min(caret.location, max(0, text.length - 1)), length: 0))
        guard caret.location >= line.location else { return nil }
        let before = Self.typedBefore(caret.location, in: text, line: line)
        guard let open = before.range(of: "[[", options: .backwards) else { return nil }
        let query = String(before[open.upperBound...])
        guard !query.contains("]"), !query.contains("|"), !query.contains("#"), query.count <= 60 else { return nil }
        let length = (query as NSString).length
        return (NSRange(location: caret.location - length, length: length), query)
    }

    /// The `#query` being typed before the caret: its range (after the
    /// `#`, up to the caret) and its text.
    private func tagQuery(in view: UITextView) -> (range: NSRange, text: String)? {
        let caret = view.selectedRange
        guard caret.length == 0, view.isFirstResponder else { return nil }
        let text = view.textStorage.string as NSString
        let line = caretLine(text, caret.location)
        guard caret.location >= line.location else { return nil }
        let before = Self.typedBefore(caret.location, in: text, line: line)
        guard let m = before.range(of: #"(?<![\w#/])#[\p{L}\p{N}_/-]{0,40}$"#, options: .regularExpression) else { return nil }
        let query = String(before[m].dropFirst())
        let length = (query as NSString).length
        return (NSRange(location: caret.location - length, length: length), query)
    }

    func updateSuggestions(in view: UITextView) {
        updateSlash(in: view)
        guard let bar else { return }
        // A word still being composed is not the query yet: the chips
        // wait for it (they come back as it commits).
        if view.markedTextRange != nil {
            bar.show([])
        } else if let query = linkQuery(in: view) {
            let name = query.text.trimmingCharacters(in: .whitespaces)
            // A date phrase ("tomorrow", "next fri", "12/25") offers its
            // daily notes first (core date-suggestions.ts).
            let days = DateSuggestions.suggestions(name, context: .now())
            var chips = days.map { day in
                let long = Self.longDay(day.date)
                return FormatBar.Suggestion(id: "day:" + day.date, title: day.phrase ?? long, icon: "Calendar", label: "Link to \(long)",
                                            detail: day.phrase == nil ? nil : long) { [weak self] in self?.completeDay(day.date) }
            }
            let notes = suggest(name)
            chips += noteChips(notes) { [weak self] note in self?.complete(with: note) }
            // Apple Contacts with no note of that name yet (Tauri's link menu).
            chips += ContactSuggestions.matches(name).filter { contact in
                !notes.contains { $0.title.caseInsensitiveCompare(contact.fullName) == .orderedSame }
            }.map { contact in
                .init(id: "contact:" + contact.fullName, title: contact.fullName, icon: "Sym-user", label: "Link to \(contact.fullName), from Contacts",
                      detail: contact.emails.first ?? contact.phones.first ?? "Contact") { [weak self] in self?.completeWithContact(contact) }
            }
            // No note by that name: one to make it, as Tauri's picker
            // offers, unless the words read as a date.
            if !name.isEmpty, days.isEmpty, !notes.contains(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) {
                chips.append(.init(id: "new:" + name, title: name, icon: "NotePlus", label: "New note named \(name)",
                                   detail: "New note") { [weak self] in self?.completeWithNewNote(named: name) })
            }
            bar.show(chips)
        } else if let query = mentionQuery(in: view) {
            bar.show(noteChips(suggest(query.text)) { [weak self] note in self?.completeMention(with: note) })
        } else if let query = tagQuery(in: view) {
            bar.show(suggestTags(query.text).filter { $0.caseInsensitiveCompare(query.text) != .orderedSame }.map { tag in
                .init(id: "#" + tag, title: tag, icon: "Hash", label: "Tag \(tag)") { [weak self] in self?.completeTag(tag) }
            })
        } else {
            bar.show([])
        }
    }

    /// The notes a query offers as chips: the type's glyph, the title,
    /// and `Type · Folder` under it (Tauri's note-picker rows).
    private func noteChips(_ notes: [NoteSummary], pick: @escaping (NoteSummary) -> Void) -> [FormatBar.Suggestion] {
        notes.filter { $0.path != path }.map { note in
            let type = typeOf(note.path)
            return .init(id: note.path, title: note.title, icon: "Note", label: "Link to \(note.title)",
                         detail: NotePlace.detail(path: note.path, typeName: type?.name),
                         image: NotePickerRows.image(for: type, size: 16)) { pick(note) }
        }
    }

    /// The `@query` before the caret: an `@` at the start of the line or
    /// after a space, then a name that starts with a letter (so an email,
    /// `@09:30` and `@repeat(…)` never open it). The range includes the `@`.
    func mentionQuery(in view: UITextView) -> (range: NSRange, text: String)? {
        let caret = view.selectedRange
        guard caret.length == 0, view.isFirstResponder else { return nil }
        let text = view.textStorage.string as NSString
        let line = caretLine(text, caret.location)
        guard caret.location >= line.location else { return nil }
        let before = Self.typedBefore(caret.location, in: text, line: line) as NSString
        let at = before.range(of: "@", options: .backwards)
        guard at.location != NSNotFound else { return nil }
        if at.location > 0, let c = Unicode.Scalar(before.character(at: at.location - 1)), !CharacterSet.whitespaces.contains(c) { return nil }
        let query = before.substring(from: at.location + 1)
        guard query.isEmpty || query.range(of: #"^\p{L}[\p{L}\p{N}'.-]*( [\p{L}\p{N}'.-]+){0,2}$"#, options: .regularExpression) != nil else { return nil }
        return (NSRange(location: caret.location - before.length + at.location, length: before.length - at.location), query)
    }

    /// Puts the picked note's link in place of `@query`.
    func completeMention(with note: NoteSummary) {
        guard let view = textView, let query = mentionQuery(in: view) else { return }
        let name = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
        let link = "[[\(name)]]"
        view.edit(query.range, link)
        view.selectedRange = NSRange(location: query.range.location + (link as NSString).length, length: 0)
        Haptics.selection()
        bar?.show([])
        textViewDidChange(view)
    }

    /// Puts the picked tag in place of the query, with a space after it.
    func completeTag(_ tag: String) {
        guard let view = textView, let query = tagQuery(in: view) else { return }
        view.edit(query.range, tag + " ")
        view.selectedRange = NSRange(location: query.range.location + (tag as NSString).length + 1, length: 0)
        Haptics.selection()
        bar?.show([])
        textViewDidChange(view)
    }

    /// Puts the picked note's link in place of the query: `[[Name]]`,
    /// by file name, the way Kore and Obsidian resolve it.
    func complete(with note: NoteSummary) {
        guard let view = textView, let query = linkQuery(in: view) else { return }
        let stem = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
        // Two notes share the name: the link names the folder, so it
        // opens the one picked (Tauri writes the shortest unique path).
        let twin = suggest(stem).contains { $0.path != note.path && (($0.path as NSString).lastPathComponent as NSString).deletingPathExtension.caseInsensitiveCompare(stem) == .orderedSame }
        let name = twin ? (note.path as NSString).deletingPathExtension : stem
        let text = view.textStorage.string as NSString
        let after = NSMaxRange(query.range)
        let closed = after + 2 <= text.length && text.substring(with: NSRange(location: after, length: 2)) == "]]"
        let insert = closed ? name : name + "]]"
        view.edit(query.range, insert)
        view.selectedRange = NSRange(location: query.range.location + (name as NSString).length + 2, length: 0)
        Haptics.selection()
        bar?.show([])
        textViewDidChange(view)
    }

    /// Puts a daily-note link (`[[yyyy-MM-dd]]`, a date chip) in place of the query.
    func completeDay(_ iso: String) {
        guard let view = textView, let query = linkQuery(in: view) else { return }
        let text = view.textStorage.string as NSString
        let after = NSMaxRange(query.range)
        let closed = after + 2 <= text.length && text.substring(with: NSRange(location: after, length: 2)) == "]]"
        view.edit(query.range, closed ? iso : iso + "]]")
        view.selectedRange = NSRange(location: query.range.location + (iso as NSString).length + 2, length: 0)
        Haptics.selection()
        bar?.show([])
        textViewDidChange(view)
    }

    /// "Tuesday, December 15" for a `yyyy-MM-dd` day.
    static func longDay(_ iso: String) -> String {
        guard let date = TaskDates.iso.date(from: iso) else { return iso }
        return DatePrefs.mobileDayTitle(date)
    }

    /// Makes the note `[[name` asks for, at the vault's root as Tauri
    /// does, and links it.
    /// A contact's person note, born with their details as bullets, then linked.
    func completeWithContact(_ contact: ContactSuggestions.Match) {
        guard let path = try? tools.createNote(named: contact.fullName) else { return }
        let details = ContactSuggestions.details(contact)
        if !details.isEmpty, let text = try? tools.read(path) {
            let joined = text.hasSuffix("\n") || text.isEmpty ? text : text + "\n"
            _ = try? tools.save(joined + (joined.isEmpty ? "" : "\n") + details + "\n", to: path, base: text)
        }
        guard let note = tools.summary(of: path) else { return }
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        complete(with: note)
    }

    func completeWithNewNote(named name: String) {
        guard let path = try? tools.createNote(named: name), let note = tools.summary(of: path) else { return }
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        complete(with: note)
    }
}
