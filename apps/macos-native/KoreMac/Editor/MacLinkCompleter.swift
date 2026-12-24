import AppKit
import SwiftUI

/// The editor's suggestion card (Tauri's use-editor-autocomplete, the
/// iPhone's suggestion chips), opened by what is typed before the caret:
/// - `[[`: the vault's notes that match, newest first, the daily notes a
///   date phrase names ("tomorrow", "next fri"), and "Create" for a name
///   no note has; picking writes `[[Note]]` (the file's name).
/// - `#`: the vault's tags; picking writes the tag and a space.
/// - `@` at a word's start: notes; picking writes `[[Note]]` over `@name`.
/// ↑ ↓ move, Return or Tab picks, Esc leaves what was typed.
@MainActor
final class MacLinkCompleter {
    weak var textView: NSTextView?
    let vault: Vault
    /// A note "Create" made, so the vault's lists learn of it.
    var onCreated: (String) -> Void = { _ in }

    /// What opened the card, where its query starts, and the query.
    struct Query: Equatable {
        enum Kind { case link, tag, mention }
        let kind: Kind
        /// The text the pick replaces starts here: after `[[` or `#`, at the `@`.
        let start: Int
        let text: String
    }

    private var current: Query?
    private var closedAt: Int?
    private var panel: NSPanel?
    private let model = LinkModel()
    private var running = false

    nonisolated init(vault: Vault) { self.vault = vault }

    /// The open trigger before the caret on its line, if any.
    static func query(in text: NSString, caret: Int) -> Query? {
        guard caret > 0, caret <= text.length else { return nil }
        let line = text.paragraphRange(for: NSRange(location: caret, length: 0))
        let before = text.substring(with: NSRange(location: line.location, length: caret - line.location)) as NSString
        let open = before.range(of: "[[", options: .backwards)
        if open.location != NSNotFound {
            let query = before.substring(from: NSMaxRange(open))
            if query.count <= 80, !query.contains("]"), !query.contains("|"), !query.hasPrefix(" ") {
                return Query(kind: .link, start: line.location + NSMaxRange(open), text: query)
            }
        }
        // `#tag`: not inside a word, a heading's `#`, or a URL's fragment.
        let tag = before.range(of: #"(?<![\w#/&])#[\p{L}\p{N}_/-]{0,40}$"#, options: .regularExpression)
        if tag.location != NSNotFound {
            return Query(kind: .tag, start: line.location + tag.location + 1, text: before.substring(from: tag.location + 1))
        }
        // `@name` at a word's start, a name that starts with a letter, so an
        // email, `@09:30` and `@repeat(…)` never open it.
        let at = before.range(of: "@", options: .backwards)
        guard at.location != NSNotFound else { return nil }
        if at.location > 0, let c = Unicode.Scalar(before.character(at: at.location - 1)), !CharacterSet.whitespaces.contains(c) { return nil }
        let name = before.substring(from: at.location + 1)
        guard name.isEmpty || name.range(of: #"^\p{L}[\p{L}\p{N}'.-]*( [\p{L}\p{N}'.-]+){0,2}$"#, options: .regularExpression) != nil else { return nil }
        return Query(kind: .mention, start: line.location + at.location, text: name)
    }

    /// The card's rows for a query, from the vault's notes and tags.
    static func rows(for query: Query, store: VaultStore, today: DateSuggestions.Context = .now()) -> [LinkRow] {
        let q = query.text.trimmingCharacters(in: .whitespaces)
        switch query.kind {
        case .tag:
            return store.tagSuggestions(for: q).filter { $0.caseInsensitiveCompare(q) != .orderedSame }.map { .tag($0) }
        case .mention:
            return notes(q, in: store.notes).map { .note($0) }
        case .link:
            let days = DateSuggestions.suggestions(q, context: today).map { day -> LinkRow in
                let long = TaskDates.iso.date(from: day.date).map { DatePrefs.mobileDayTitle($0) } ?? day.date
                return .day(day.date, title: day.phrase ?? long, detail: day.phrase == nil ? nil : long)
            }
            let found = notes(q, in: store.notes)
            var rows = days + found.map { .note($0) }
            // Apple Contacts with no note of that name yet (Tauri's link menu).
            rows += ContactSuggestions.matches(q).filter { contact in
                !store.notes.contains { $0.displayTitle.caseInsensitiveCompare(contact.fullName) == .orderedSame }
            }.map { .contact($0) }
            // No note by that name: one to make it, unless the words read as a date.
            if !q.isEmpty, days.isEmpty, !store.notes.contains(where: { $0.displayTitle.caseInsensitiveCompare(q) == .orderedSame }) {
                rows.append(.create(q))
            }
            return rows
        }
    }

    /// Notes for a name: titles and aliases that start with it first, then
    /// any that hold it, newest first; the newest notes for no name.
    private static func notes(_ q: String, in notes: [NoteSummary]) -> [NoteSummary] {
        let found = q.isEmpty ? notes.sorted { $0.modified > $1.modified }
            : notes.filter { $0.displayTitle.localizedStandardContains(q) || $0.aliases.contains { $0.localizedStandardContains(q) } }
                .sorted { a, b in
                    let ap = a.displayTitle.lowercased().hasPrefix(q.lowercased()), bp = b.displayTitle.lowercased().hasPrefix(q.lowercased())
                    return ap != bp ? ap : a.modified > b.modified
                }
        return Array(found.prefix(8))
    }

    func update() {
        guard !running, let view = textView else { return }
        let range = view.selectedRange()
        // Never in code, nor while a word is still being composed.
        let inCode = (view as? MacNoteTextView)?.inFence?(range.location) == true
        let found = range.length == 0 && view.window?.firstResponder === view && !view.hasMarkedText() && !inCode
            ? Self.query(in: view.string as NSString, caret: range.location) : nil
        if let closedAt, found?.start != closedAt { self.closedAt = nil }
        guard let found, found.start != closedAt, let store = MacSession.current?.store else { hide(); return }
        let rows = Self.rows(for: found, store: store)
        if found.kind == .tag, let load = store.tagLoad {
            Task { [weak self] in await load.value; self?.update() }
        }
        guard !rows.isEmpty else { hide(); return }
        if current?.text != found.text || current?.kind != found.kind { model.lit.light(0) }
        current = found
        model.rows = rows
        if model.lit.index >= rows.count { model.lit.light(rows.count - 1) }
        show(in: view)
    }

    func hide() {
        current = nil
        guard let panel else { return }
        self.panel = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// The card is showing, so it takes the keys in `takes`.
    var isOpen: Bool { current != nil && panel != nil }

    /// The keys an open card takes before anything else on the page reads them.
    static func takes(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        flags.isDisjoint(with: [.command, .option, .control, .shift]) && [125, 126, 36, 76, 48, 53].contains(keyCode)
    }

    func handle(_ selector: Selector) -> Bool {
        guard isOpen else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            model.lit.light((model.lit.index + 1) % max(1, model.rows.count))
        case #selector(NSResponder.moveUp(_:)):
            model.lit.light((model.lit.index - 1 + model.rows.count) % max(1, model.rows.count))
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            if model.rows.indices.contains(model.lit.index) { pick(model.rows[model.lit.index]) }
        case #selector(NSResponder.cancelOperation(_:)):
            closedAt = current?.start
            hide()
        default:
            return false
        }
        return true
    }

    private func pick(_ row: LinkRow) {
        guard let view = textView, let current else { return }
        running = true
        defer { running = false; hide() }
        let text = view.string as NSString
        let caret = view.selectedRange().location
        var end = caret
        let written: String
        switch row {
        case .tag(let tag):
            written = tag + " "
        case .day(let iso, _, _):
            written = iso
        case .note(let note):
            written = Self.stem(note.path)
        case .create(let title):
            guard let made = try? vault.createLinkedNote(titled: title) else { NSSound.beep(); return }
            onCreated(made)
            written = Self.stem(made)
        case .contact(let contact):
            // Their person note, born with their email and phone as bullets.
            guard let made = try? vault.createLinkedNote(titled: contact.fullName) else { NSSound.beep(); return }
            let details = ContactSuggestions.details(contact)
            if !details.isEmpty, let text = try? vault.read(made) {
                let joined = text.isEmpty || text.hasSuffix("\n") ? text : text + "\n"
                _ = try? vault.save(joined + (joined.isEmpty ? "" : "\n") + details + "\n", to: made, base: text)
            }
            onCreated(made)
            written = Self.stem(made)
        }
        let replacement: String
        switch current.kind {
        case .tag:
            replacement = written
        case .mention:
            replacement = "[[\(written)]]"
        case .link:
            // An auto-closed `]]` after the caret is part of the link.
            if end + 2 <= text.length, text.substring(with: NSRange(location: end, length: 2)) == "]]" { end += 2 }
            replacement = written + "]]"
        }
        let replaced = NSRange(location: current.start, length: end - current.start)
        guard view.shouldChangeText(in: replaced, replacementString: replacement) else { return }
        view.textStorage?.replaceCharacters(in: replaced, with: replacement)
        view.didChangeText()
        view.setSelectedRange(NSRange(location: replaced.location + (replacement as NSString).length, length: 0))
    }

    /// A note's file name, as Kore and Obsidian resolve a link.
    private static func stem(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private func show(in view: NSTextView) {
        guard let current, let window = view.window else { return }
        let caret = view.firstRect(forCharacterRange: NSRange(location: current.start, length: 0), actualRange: nil)
        let rows = CGFloat(min(model.rows.count, 9))
        let size = CGSize(width: 320, height: rows * SlashList.rowHeight + 2 * SlashList.inset)
        let screen = window.screen?.visibleFrame ?? window.frame
        var origin = CGPoint(x: caret.minX - MacTokens.space3, y: caret.minY - MacTokens.space1 - size.height)
        if origin.y < max(screen.minY, window.frame.minY) + MacTokens.space2 { origin.y = caret.maxY + MacTokens.space1 }
        origin.x = min(origin.x, screen.maxX - size.width - MacTokens.space2)
        let frame = CGRect(origin: origin, size: size)
        if let panel {
            panel.setFrame(frame, display: true)
            return
        }
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        model.pick = { [weak self] row in self?.pick(row) }
        let host = NSHostingView(rootView: LinkList(model: model))
        host.frame = CGRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        self.panel = panel
    }
}

enum LinkRow: Equatable {
    case note(NoteSummary)
    case create(String)
    /// A daily note: its day (`yyyy-MM-dd`), the phrase or long day, and the long day under a phrase.
    case day(String, title: String, detail: String?)
    case tag(String)
    /// A person from Apple Contacts who has no note yet.
    case contact(ContactSuggestions.Match)
}

@Observable
final class LinkModel {
    var rows: [LinkRow] = []
    var lit = LitRow()
    var pick: (LinkRow) -> Void = { _ in }
}

/// The card: the slash menu's surface, one row per note with its folder muted.
struct LinkList: View {
    let model: LinkModel

    var body: some View {
        ScrollViewReader { proxy in
            PageScroll {
                VStack(spacing: 0) {
                    ForEach(Array(model.rows.enumerated()), id: \.offset) { i, row in
                        line(row, lit: i == model.lit.index)
                            .id(i)
                            .onTapGesture { model.pick(row) }
                            .onContinuousHover { if case .active = $0, let row = model.lit.pointed(at: i) { model.lit = row } }
                    }
                }
                .padding(SlashList.inset)
            }
            .scrollIndicators(.never)
            .onChange(of: model.lit.index) { _, i in proxy.scrollTo(i) }
        }
        .background(MacTokens.surface, in: RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.border).allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
    }

    private func line(_ row: LinkRow, lit: Bool) -> some View {
        HStack(spacing: MacTokens.space3) {
            switch row {
            case .note(let note):
                KoreIcon(name: "Note", size: 16).foregroundStyle(lit ? MacTokens.accent : MacTokens.textSecondary)
                Text(note.displayTitle).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                Text(note.folder).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            case .create(let title):
                KoreIcon(name: "Plus", size: 16).foregroundStyle(lit ? MacTokens.accent : MacTokens.textSecondary)
                Text("Create “\(title)”").font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: 0)
            case .day(_, let title, let detail):
                KoreIcon(name: "Calendar", size: 16).foregroundStyle(lit ? MacTokens.accent : MacTokens.textSecondary)
                Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                if let detail { Text(detail).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1) }
            case .tag(let tag):
                KoreIcon(name: "Hash", size: 16).foregroundStyle(lit ? MacTokens.accent : MacTokens.textSecondary)
                Text(tag).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: 0)
            case .contact(let contact):
                KoreIcon(name: "User", size: 16).foregroundStyle(lit ? MacTokens.accent : MacTokens.textSecondary)
                Text(contact.fullName).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                Text(contact.emails.first ?? contact.phones.first ?? "Contact").font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            }
        }
        .padding(.horizontal, MacTokens.space2)
        .frame(height: SlashList.rowHeight)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(lit ? MacTokens.surfaceHover : .clear))
        .contentShape(Rectangle())
    }
}
