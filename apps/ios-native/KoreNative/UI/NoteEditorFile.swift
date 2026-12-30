import SwiftUI
import UIKit

/// The note and its file: opening it, saving what is typed, and taking in what changed on disk.
extension NoteEditor.Coordinator {
    /// The file the text shown is saved as.
    func onDisk(_ shown: String) -> String { toDisk(saved(shown)) }

    private func toDisk(_ text: String) -> String { crlf ? text.replacingOccurrences(of: "\n", with: "\r\n") : text }

    private func fromDisk(_ text: String) -> String { text.replacingOccurrences(of: "\r\n", with: "\n") }

    /// The page is going away: a title line that changed names the file.
    func settleTitle() {
        guard let onTitleSettled, !retired, chrome.inlineName == nil, vault.naming.daily.date(of: path) == nil,
              let text = textView?.textStorage.string, let title = TitleRename.title(of: text),
              NoteNaming.fold(title) != NoteNaming.fold(titleAtOpen ?? "") else { return }
        let old = titleAtOpen
        // After the save in flight: the queue is serial.
        io.async { [path] in DispatchQueue.main.async { onTitleSettled(path, title, old) } }
    }

    /// The page goes on from what the file holds. A title written elsewhere
    /// took its links along there; one typed here has not yet, whatever else
    /// changed in the note.
    private func tookIn(_ disk: String) {
        let title = TitleRename.title(of: fromDisk(disk))
        if title != TitleRename.title(of: fromDisk(base)) { titleAtOpen = title }
        base = disk
    }

    /// Where a note still without a title asks for one: after its `#`. A
    /// note made in a type starts with its fields, maybe with a template's
    /// text too, so only its first visit asks when it holds more than the `#`.
    private func untitledCaret(in text: String) -> Int? {
        if text == "# " { return 2 }
        guard !arrived, outside == nil, CaretMemory.saved(path) == nil,
              let line = styler.titleLineRange(in: text as NSString) else { return nil }
        let title = (text as NSString).substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
        return title == "#" ? CaretMemory.titleEnd(of: line, in: text as NSString) : nil
    }

    @discardableResult
    func load() -> TextChange? {
        guard let view = textView else { return nil }
        ScrollProbe.log("note_load \(path) offset=\(view.contentOffset.y)")
        let disk = (try? vault.read(path)) ?? ""
        PerfBench.lap("read")
        tookIn(disk)
        // A private note never asks the web about its links (Kore's note pane).
        readPrivacy(disk)
        crlf = disk.contains("\r\n")
        let stored = fromDisk(disk)
        seedText = stored.isEmpty ? draft ?? seedProvider?() : nil
        let text = seedText ?? opened(stored)
        // Decided on load, never per keystroke: typing a new title would
        // otherwise flash the old name above it until the rename settles.
        let naming = vault.naming, held = stored.isEmpty ? draft ?? "" : stored
        let summary = NoteText.summarize(head: String(held.prefix(NoteText.headLength)), path: path, naming: naming) { held }
        var inlineName = naming.inlineTitle(text: held, name: summary.title, path: path)
        // A daily note opened as a page (from its folder, a search) has
        // no Daily header above it: its date is its title, as on Tauri.
        if inlineName == nil, chrome.isPage, let day = naming.daily.date(of: path) {
            inlineName = DatePrefs.mobileDayTitle(day)
        }
        // The bar names a file outside the vault.
        if outside != nil { inlineName = nil }
        if chrome.inlineName != inlineName { chrome.inlineName = inlineName }
        styler.demotesTitleLine = inlineName != nil
        let storage = view.textStorage
        // Only the lines that changed are replaced: on a reload the page
        // keeps its layout, and its place. The styler styles the edit.
        let change = TextChange(from: storage.string, to: text)
        // Appending lines below the reader is a local edit. Restyling
        // the viewport here discards TextKit's anchor during a sync.
        if storage.length == 0 || change.range.location < storage.length { styler.needsFullRestyle = true }
        storage.replaceCharacters(in: change.range, with: NSAttributedString(string: change.string, attributes: styler.baseAttributes))
        PerfBench.lap("styled")
        // A new text from disk: nothing typed before it can be undone into it.
        view.undoManager?.removeAllActions()
        placeTitleLine()
        placeholder?.isHidden = !NoteText.asksPrompt(text as NSString)
        view.setNeedsLayout()
        PerfBench.lap("placed")
        refreshProperties(text)
        readLink(stored)
        PerfBench.lap("properties")
        (view as? NoteTextView)?.picked = nil
        refreshOutline()
        inkMarks?.refresh()
        guardWritingTools(text, in: view)
        PerfBench.lap("load_done")
        PerfBench.stamp("editor_loaded")
        if let caret = untitledCaret(in: text) {
            view.selectedRange = NSRange(location: caret, length: 0)
            view.becomeFirstResponder()
        } else if text != stored, seedText == nil {
            // The seeded bullet: the caret waits inside it.
            view.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        } else if !arrived, seedText == nil, !text.isEmpty {
            // Back in a note: the caret where it was left, else the end of
            // its title line (a daily note has none: it starts at the top).
            if let saved = CaretMemory.saved(path) {
                view.selectedRange = CaretMemory.clamped(saved, to: text as NSString)
            } else if chrome.inlineName == nil, let line = styler.titleLineRange(in: text as NSString) {
                view.selectedRange = NSRange(location: CaretMemory.titleEnd(of: line, in: text as NSString), length: 0)
            }
            // No restyle here: the line shows its markup once editing begins.
        }
        blockSelector?.textChanged(change)
        if !arrived { titleAtOpen = TitleRename.title(of: text) }
        arrived = true
        // First frame on screen: the next runloop turn, after layout and commit.
        DispatchQueue.main.async { [weak self] in
            PerfBench.lap("next_turn")
            view.layoutIfNeeded()
            PerfBench.lap("laid_out")
            // The frame itself as well: the display refresh after it was committed.
            let opened = Perf.shared.elapsed("note_open").map { DispatchTime.now().uptimeNanoseconds - UInt64($0 * 1_000_000) }
            Perf.shared.end("note_open")
            if let opened {
                PerfBench.afterNextFrame {
                    Perf.shared.record("note_open_frame", ms: Double(DispatchTime.now().uptimeNanoseconds - opened) / 1_000_000, bytes: text.utf8.count)
                    MotionWatch.shared.watch("note_open_frame")
                }
            }
            PerfBench.launchMark("launch_first_note")
            PerfBench.afterNextFrame {
                (view as? NoteTextView)?.fill?.start()
                self?.addFooter?()
                self?.addFooter = nil
                NoteBar.makeAhead()
            }
            self?.revealAnchor(in: view)
            self?.liveMarks?.appeared()
        }
        return change
    }

    /// This note was opened at a place in it: scroll there, once.
    func revealAnchor(in view: UITextView) {
        guard let anchor = IntentInbox.shared.anchor, anchor.path == path, let page = view as? NoteTextView else { return }
        IntentInbox.shared.anchor = nil
        switch anchor.spot {
        case .fragment(let target): _ = jumpToHeading("#" + target, in: page, arriving: true)
        case .words(let words): showMatch(words, in: page)
        case .offset(let offset):
            let text = page.textStorage.string as NSString
            // A property has no line here: the note opens at its top.
            guard offset >= text.length - NoteText.splitFrontmatter(text as String).1.utf16.count else { return }
            // The note may have grown shorter since it was read.
            var start = 0, end = 0
            text.getLineStart(&start, end: nil, contentsEnd: &end, for: NSRange(location: min(max(0, offset), text.length), length: 0))
            show(NSRange(location: start, length: end - start), in: page)
        }
    }

    /// A search result opened: shows its words, as the result row marks them
    /// (Tauri's `searchText`). The whole query first, else its longest word.
    private func showMatch(_ query: String, in view: NoteTextView) {
        let text = view.textStorage.string as NSString
        let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var range = text.range(of: query, options: options)
        if range.location == NSNotFound,
           let word = query.split(separator: " ").map(String.init).filter({ $0.count > 1 && !$0.contains(":") }).max(by: { $0.count < $1.count }) {
            range = text.range(of: word, options: options)
        }
        if range.location != NSNotFound { show(range, in: view) }
    }

    /// Opens the note on `range`, under a soft accent wash that fades.
    private func show(_ range: NSRange, in view: NoteTextView) {
        view.reveal(range.location, arriving: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak view] in
            guard let view, let start = view.position(from: view.beginningOfDocument, offset: range.location),
                  let end = view.position(from: start, offset: range.length),
                  let span = view.textRange(from: start, to: end) else { return }
            for rect in view.selectionRects(for: span).map(\.rect) where rect.width > 0 {
                let wash = UIView(frame: rect.insetBy(dx: -2, dy: 0))
                wash.backgroundColor = Tokens.accentSoft
                wash.layer.cornerRadius = 4
                wash.isUserInteractionEnabled = false
                // Under the text, never over it.
                view.insertSubview(wash, at: 0)
                UIView.animate(withDuration: 0.6, delay: 1.8, options: [.curveEaseOut]) { wash.alpha = 0 } completion: { _ in wash.removeFromSuperview() }
            }
        }
    }

    /// Another writer in this app (a Shortcut, Siri) changed the note:
    /// reload it when nothing typed here is waiting to be saved, keeping
    /// the caret where it was. With unsaved typing, compare-before-write
    /// still protects both versions.
    func observeDiskChanges() {
        observe(UIResponder.keyboardWillChangeFrameNotification) { [weak self] note in
            self?.keyboard = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .null
        }
        observe(UIResponder.keyboardWillHideNotification) { [weak self] _ in
            self?.keyboard = .null
        }
        // Leaving the app saves what is typed now, not 800 ms later: the
        // system may suspend or kill it before the timer fires.
        observe(UIApplication.didEnterBackgroundNotification) { [weak self] _ in
            CaretMemory.flush()
            self?.settleWords()
            guard let self, self.pendingSave != nil else { return }
            let task = UIApplication.shared.beginBackgroundTask(withName: "kore.save")
            self.flush()
            self.io.async { DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(task) } }
        }
        // A rename, move or delete is about to take the file, or a folder
        // it is in: save what is typed now, never write to this path again.
        // The store waits for that save (NoteWrites) before it moves anything.
        observe(.koreRetireEditor) { [weak self] note in
            guard let self, let taken = note.object as? String, self.path == taken || self.path.hasPrefix(taken + "/") else { return }
            // The action failed and the file stayed: write again, with
            // whatever was typed meanwhile.
            if note.userInfo?["revive"] as? Bool == true {
                guard self.retiredBy == taken else { return }
                self.retiredBy = nil
                self.scheduleSave()
                return
            }
            guard !self.retired else { return }
            self.settleWords()
            self.flush()
            self.retiredBy = taken
            // The file is written under another name now: the app fills the card in there.
            self.postReads.forEach { $0.cancel() }
        }
        observe(.koreNoteMoved) { [weak self] note in
            guard let self, let departure = note.object as? Departure, departure.path == self.path, let new = departure.movedTo else { return }
            self.noteMoved(to: new)
        }
        observe(.koreWriteAtEnd) { [weak self] note in
            guard let self, note.object as? String == self.path, let view = self.textView else { return }
            view.selectedRange = NSRange(location: (view.textStorage.string as NSString).length, length: 0)
            if !view.isFirstResponder { view.becomeFirstResponder() }
            view.scrollRangeToVisible(view.selectedRange)
        }
        observe(.koreAddTag) { [weak self] note in
            guard let self, note.object as? String == self.path, let tag = note.userInfo?["tag"] as? String else { return }
            // The fields are read off the main thread: a type that numbers
            // its notes looks through them all for the next one.
            let tools = self.tools
            Task { @MainActor [weak self] in
                let fields = await Task.detached(priority: .userInitiated) { tools.startingFields(for: tag) }.value
                self?.transformText { NoteText.joining($0, tag: tag, fields: fields) }
                Haptics.notify(.success)
            }
        }
        // The header, the property sheets and the note menu change the text through here.
        chrome.edit = { [weak self] change in self?.transformText(change) }
        chrome.settle = { [weak self] change in
            guard let self, !self.closed else { return }
            self.transformText(undoable: false, change)
        }
        let io = self.io
        chrome.written = { await withCheckedContinuation { done in io.async { done.resume() } } }
        chrome.checkDisk = { [weak self] in self?.diskChanged() }
        chrome.shownText = { [weak self] in
            guard let self, let text = self.textView?.textStorage.string else { return nil }
            return self.toDisk(self.saved(text))
        }
        chrome.saveNow = { [weak self] in
            self?.closePostWords()
            self?.flush()
        }
        chrome.writersChanged = { [weak self] in self?.inkMarks?.refresh() }
        chrome.openOutline = { [weak self] in (self?.textView as? NoteTextView)?.openOutline() }
        observe(.koreNoteChangedOnDisk) { [weak self] note in
            guard let self, let changed = note.object as? String, changed == self.path else { return }
            self.diskChanged()
        }
    }

    /// The prompt's answer. Keep mine: the file already holds it. Load
    /// theirs: their text replaces this page. Keep both: the clashing
    /// lines twice, this side's first, as sync merges them.
    func resolveClash(_ choice: ClashChoice) {
        guard let clash, let view = textView else { chrome.clash = false; return }
        self.clash = nil
        chrome.clash = false
        switch choice {
        case .mine:
            Haptics.selection()
        case .theirs:
            // After any save still on its way: the queue is serial.
            pendingSave?.cancel()
            pendingSave = nil
            let vault = vault, path = path, theirs = clash.theirs
            let file = vault.url(for: path)
            NoteWrites.shared.began(file)
            io.async { [weak self] in
                let written = (try? vault.save(theirs, to: path, base: (try? vault.read(path)) ?? "")) != nil
                DispatchQueue.main.async {
                    defer { NoteWrites.shared.ended(file, landed: written) }
                    guard let self else { return }
                    guard written else {
                        IntentInbox.shared.tell("Couldn\u{2019}t load the other version. Yours is still saved.")
                        return
                    }
                    self.tookIn(theirs)
                    if let view = self.textView { self.reloadKeepingPlace(caret: view.selectedRange) }
                    self.onSaved(path, theirs)
                }
            }
        case .both:
            let mine = saved(view.textStorage.string)
            let both = NoteMerge.merge(base: fromDisk(clash.base), ours: mine, theirs: fromDisk(clash.theirs), newer: .ours)
                ?? NoteMerge.keepBoth(base: fromDisk(clash.base), ours: mine, theirs: fromDisk(clash.theirs), newer: .ours)
            guard both != mine else { return }
            let caret = TextChange.caret(view.selectedRange.location, from: view.textStorage.string, to: both)
            styler.needsFullRestyle = true
            let change = TextChange(from: view.textStorage.string, to: both)
            view.textStorage.replaceCharacters(in: change.range, with: change.string)
            view.undoManager?.removeAllActions()
            view.selectedRange = NSRange(location: caret, length: 0)
            textViewDidChange(view)
        }
    }

    /// Whether the text may change under the reader now; when not, the change
    /// waits (`diskChangeWaiting`). Never under marked text (Japanese,
    /// Chinese, dictation): reloading or merging there broke the composition.
    private func canTakeIn(_ view: UITextView) -> Bool {
        diskChangeWaiting = view.markedTextRange != nil
        return !diskChangeWaiting
    }

    func diskChanged() {
        guard let view = self.textView else { return }
        // Another note took the name kept for this one.
        if draft != nil {
            if Vault.present(vault.url(for: path)) { _ = chrome.store?.renameDraft(path) }
            return
        }
        guard canTakeIn(view) else { return }
        // Sync and the lists say a note changed when its file was only
        // touched, or rewritten with what this page already shows (a
        // pull of our own push, a retried run). Reloading then threw
        // the whole layout away under the reader's finger: blank
        // stretches, and the page back at the top.
        // A file that is gone reads as empty, as load() reads it: a
        // note deleted elsewhere must leave this page, or the next
        // keystroke would write it back on every device.
        let read = try? self.vault.read(self.path)
        // Another app may be halfway through its own file, or have taken it
        // away: what this page shows stays.
        if outside != nil, read == nil { return }
        let disk = read ?? ""
        guard disk != self.base else {
            ScrollProbe.log("disk_change_ignored \(self.path)")
            return
        }
        // Words of a post open for editing go into the note first, to be merged.
        closePostWords()
        let caret = view.selectedRange
        if toDisk(saved(view.textStorage.string)) == self.base {
            self.reloadKeepingPlace(caret: caret)
        } else {
            self.mergeFromDisk(caret: caret.location)
        }
    }

    /// The file really changed and nothing typed here waits: show the
    /// new text where the reader was, not back at the top.
    private func reloadKeepingPlace(caret: NSRange) {
        guard let view = textView as? NoteTextView else { return }
        chrome.outsideChanges += 1
        let place = view.contentOffset.y > -view.adjustedContentInset.top ? view.place() : nil
        let shown = view.textStorage.string, length = view.textStorage.length
        guard let change = load() else { return }
        let selection = NSRange(location: TextChange.caret(caret.location, from: shown, to: view.textStorage.string), length: 0)
        if view.selectedRange != selection { view.selectedRange = selection }
        if length > 0, change.range.location == length { return }
        view.chromeChanged()
        view.layoutIfNeeded()
        if var place {
            place.offset = change.moved(place.offset)
            view.go(to: place)
        }
    }

    /// The file changed under typing not saved yet (a task added from
    /// New, a Shortcut): both land, merged line by line as sync merges,
    /// instead of the next save sending this page to a conflict copy.
    private func mergeFromDisk(caret: Int) {
        guard let view = textView, let disk = try? vault.read(path), disk != base else { return }
        chrome.outsideChanges += 1
        let mine = view.textStorage.string
        // The same lines changed two ways: ask, never double them silently.
        // Saving this side now finds the clash and shows the prompt.
        if NoteMerge.clashes(base: fromDisk(base), ours: saved(mine), theirs: fromDisk(disk)) {
            flush()
            return
        }
        let merged = NoteMerge.merge(base: fromDisk(base), ours: saved(mine), theirs: fromDisk(disk), newer: .ours) ?? mine
        tookIn(disk)
        // A private note never asks the web about its links (Kore's note pane).
        readPrivacy(merged)
        guard merged != mine else { return }
        styler.needsFullRestyle = true
        let change = TextChange(from: mine, to: merged)
        view.textStorage.replaceCharacters(in: change.range, with: change.string)
        // Another writer's lines are not this page's typing: Undo starts over.
        view.undoManager?.removeAllActions()
        view.selectedRange = NSRange(location: TextChange.caret(caret, from: mine, to: merged), length: 0)
        textViewDidChange(view)
        blockSelector?.textChanged(change)
    }

    /// The note menu's private link, read when the text is loaded or
    /// saved; the body is compared with the published one off the main thread.
    private func readLink(_ text: String) {
        linkReads += 1
        var link = NoteChromeModel.Link(gist: NoteGist.record(in: text), isPrivate: NoteText.isPrivate(text))
        if link.gist == chrome.link.gist { link.stale = chrome.link.stale }
        if chrome.link != link { chrome.link = link }
        guard let gist = link.gist else { return }
        let turn = linkReads
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let stale = gist.hash != NoteGist.bodyHash(String(NoteText.splitFrontmatter(text).1))
            DispatchQueue.main.async {
                guard let self, self.linkReads == turn, self.chrome.link.stale != stale else { return }
                self.chrome.link.stale = stale
            }
        }
    }

    /// Whether the note may reach the web. When that turns, its embeds start
    /// over: a shown one asks again. True when it turned.
    @discardableResult
    private func readPrivacy(_ text: String) -> Bool {
        let allowed = !NoteText.isPrivate(text)
        guard allowed != styler.previewsAllowed else { return false }
        styler.previewsAllowed = allowed
        shown = []
        return true
    }

    private func refreshProperties(_ text: String) {
        // Made private while it is open (or back): its embeds and links draw anew.
        if readPrivacy(text) { restyleEmbeds() }
        guard !hosts.isEmpty else { return }
        let body = NoteText.splitFrontmatter(text).1
        let head = String(text[..<body.startIndex])
        let lineTags = TagMembership.lineTagNames(String(body))
        guard head != chrome.head || lineTags != chrome.lineTags else { return }
        chrome.head = head
        chrome.lineTags = lineTags
        placeTitleIcon()
        DispatchQueue.main.async { [weak self] in (self?.textView as? NoteTextView)?.chromeChanged() }
    }

    /// Replaces the text with what `change` makes of it (nil keeps it), the
    /// caret where it was, and saves like typing. Not `undoable`: Undo
    /// never takes it back, and it is saved at once.
    func transformText(undoable: Bool = true, _ change: (String) -> String?) {
        // A file renamed, moved or deleted takes no more text from here.
        guard !retired, let view = textView else { return }
        // It comes when it comes, also mid-composition: the word so far is kept.
        if !undoable, view.markedTextRange != nil { view.unmarkText() }
        guard let next = change(view.textStorage.string), next != view.textStorage.string else { return }
        let caret = view.selectedRange.location
        let grown = (next as NSString).length - view.textStorage.length
        styler.needsFullRestyle = true
        if undoable { view.editWhole(next) } else { view.settleWhole(next) }
        view.selectedRange = NSRange(location: min(max(caret + grown, 0), view.textStorage.length), length: 0)
        textViewDidChange(view)
        if !undoable, !rewriting { flush() }
        // Changed from outside the keyboard (a restore, a property
        // sheet): no line is the caret's, so no marker opens up.
        if !view.isFirstResponder, let old = styler.caret {
            styler.caret = nil
            styler.restyleLines(view.textStorage, at: [old])
        }
    }

    /// What the editor shows for `stored`: a file outside the vault as it is.
    private func opened(_ stored: String) -> String { outside == nil ? Self.seeded(stored) : stored }

    /// An empty body opens on one empty bullet when Start with a bullet
    /// is on (`default-bullet.ts`). A new titled note (`# `) keeps its heading.
    static func seeded(_ stored: String) -> String {
        guard EditorPrefs.startWithBullet, stored != "# " else { return stored }
        let (yaml, body) = NoteText.splitFrontmatter(stored)
        guard body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return stored }
        guard yaml != nil else { return "- " }
        // A file may end at the closing `---`: a bullet on that line would open it again.
        let head = String(stored[..<body.startIndex])
        return head + (head.hasSuffix("\n") ? "- " : "\n- ")
    }

    /// What is saved: a body that is only an empty bullet reads as empty,
    /// so an untouched note (or a day not yet written) stays empty.
    /// What is saved of `shown`: an untouched template seed is not.
    func saved(_ shown: String) -> String {
        shown == seedText ? "" : Self.unseeded(shown)
    }

    static func unseeded(_ shown: String) -> String {
        let (yaml, body) = NoteText.splitFrontmatter(shown)
        if body.range(of: #"^\s*[-*+]\s*$"#, options: .regularExpression) != nil {
            return yaml == nil ? "" : String(shown[..<body.startIndex])
        }
        // An item Return just started and nothing was typed in: not written
        // (Tauri saves no empty last item).
        if let empty = shown.range(of: #"\n[ \t]*([-*+]( \#(TaskMarks.box))?|\d+\.) $"#, options: .regularExpression) {
            return String(shown[..<empty.lowerBound]) + "\n"
        }
        return shown
    }

    /// After the last keystroke (editor-autosave.ts).
    private static let saveDelay = 0.8

    func scheduleSave() {
        guard !rewriting else { return }
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveDelay, execute: work)
    }

    /// `remade`: also with nothing new typed, to take the words of a file made
    /// again at the note's old path to its new one (`NoteSaveChain`).
    func flush(remade: Bool = false) {
        pendingSave?.cancel()
        pendingSave = nil
        guard !retired, let shown = textView?.textStorage.string else { return }
        // A word still being composed is not text yet: save once it is.
        if textView?.markedTextRange != nil { scheduleSave(); return }
        // What load showed for the file, untouched: nothing to write (a
        // whitespace-only file shown as an empty bullet stays as it is).
        guard remade || shown != opened(fromDisk(base)) || seedText != nil else { return }
        let lf = saved(shown)
        let text = toDisk(lf)
        guard remade || text != base else { return }
        // Another note took this name meanwhile: `noteMoved` saves this one under the next.
        if draft != nil, Vault.present(vault.url(for: path)), chrome.store?.renameDraft(path) == true { return }
        // The note has a file from here on: the seed is its text, not a stand-in.
        seedText = nil
        let started = draft
        draft = nil
        refreshProperties(lf)
        readLink(lf)
        if let view = textView { guardWritingTools(lf, in: view) }
        let base = self.base
        self.base = text
        let vault = self.vault, path = self.path, onSaved = self.onSaved, chain = self.saves, store = chrome.store
        let file = vault.url(for: path)
        NoteWrites.shared.began(file)
        io.async { [weak self, leave] in
            defer { withExtendedLifetime(leave) {} }
            let start = DispatchTime.now().uptimeNanoseconds
            var failure: Error?
            let outcome: Vault.EditOutcome?
            // Once more at once when it fails: most failures pass.
            do { outcome = try (try? chain.save(text, to: path, base: base, in: vault)) ?? chain.save(text, to: path, base: base, in: vault) } catch { failure = error; outcome = nil }
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            DispatchQueue.main.async {
                defer { NoteWrites.shared.ended(file, landed: outcome != nil) }
                Perf.shared.record("save", ms: ms)
                guard let outcome else {
                    // The write failed (the folder went away, a full
                    // disk): the file still holds the old text, so the
                    // next save compares against that and retries,
                    // instead of sending the typing to a conflict copy.
                    if self?.base == text { self?.base = chain.kept ?? base }
                    // A new note still has no file: its name may be taken before the next try.
                    if chain.kept == nil { self?.draft = started }
                    // Said, as Tauri's note pane says it, never silent.
                    // Short enough for the toast; the system's reason goes to the log.
                    print("[kore-native] save failed \(path): \(failure?.localizedDescription ?? "-")")
                    let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                    IntentInbox.shared.tell("Couldn\u{2019}t save \u{201C}\(name)\u{201D}. Your edits stay here and save on the next try.")
                    return
                }
                MainActor.assumeIsolated { AgentInk.shared.ownerWrote() }
                self?.draft = nil
                store?.draftLanded(path)
                if let copy = chain.takeCleared() { store?.noteRemovedOnDisk(copy) }
                switch outcome {
                case .saved:
                    onSaved(path, text)
                case .merged(let merged):
                    // Their lines landed beside ours: the page takes them
                    // in, merged with anything typed since this save.
                    onSaved(path, merged)
                    guard let self, let view = self.textView else { return }
                    if self.canTakeIn(view) { self.mergeFromDisk(caret: view.selectedRange.location) }
                case .clash(let theirs):
                    onSaved(path, text)
                    guard let self else { return }
                    self.clash = (base: self.clash?.base ?? base, theirs: theirs)
                    if !self.chrome.clash { withAnimation(.snappy.reduced(ReduceMotion.isOn)) { self.chrome.clash = true } }
                    Haptics.notify(.warning)
                }
            }
        }
    }
}
