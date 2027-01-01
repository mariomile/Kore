import AppKit
import SwiftUI

/// The round pill under a text selection (Tauri's selection-bubble.tsx,
/// Craft's selection bar): the marks (bold, italic, strikethrough, highlight,
/// code), Link to a note or a web address (⌘K), and Ask AI (⌘⇧J). It shows a
/// beat after the selection settles, so a drag-select never flickers it.
final class SelectionBar {
    weak var view: MacNoteTextView?
    let vault: Vault
    private var host: NSHostingView<SelectionPill>?
    private var pending: DispatchWorkItem?
    private var picker: NSPopover?

    init(vault: Vault) { self.vault = vault }

    /// The selection moved: hide now, show again once it rests.
    func update() {
        pending?.cancel()
        hide()
        guard let view, view.window?.firstResponder === view else { return }
        let range = view.selectedRange()
        // A saved post is one block: it has no words to format.
        guard range.length > 0, view.selectedPost == nil, view.selectedSolid == nil,
              !(view.string as NSString).substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.showWhenSettled(range) } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func hide() {
        host?.removeFromSuperview()
        host = nil
    }

    private func showWhenSettled(_ range: NSRange) {
        // The page was left meanwhile: off its window the words have no place.
        guard let view, view.window?.firstResponder === view, view.selectedRange() == range else { return }
        // Still dragging: wait for the mouse to come up.
        if NSEvent.pressedMouseButtons != 0 {
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.showWhenSettled(range) } }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
            return
        }
        let pill = NSHostingView(rootView: SelectionPill(
            mark: { [weak self] in self?.view?.mark($0) },
            link: { [weak self] in self?.showLinkPicker() },
            ai: { [weak self] in
                guard let self, let view = self.view else { return }
                self.hide()
                MainActor.assumeIsolated { AISelection.show(in: view, vault: self.vault) }
            }))
        let size = pill.fittingSize
        let end = Self.end(of: range, in: view)
        let x = min(max(view.textContainerInset.width, end.midX - size.width / 2), view.bounds.width - size.width - MacTokens.space2)
        // Over the line when the window ends right under it, never cut there.
        let gap: CGFloat = 6, shown = view.visibleRect.maxY, under = end.maxY + gap
        let isCut = end.maxY <= shown && under + size.height > shown
        pill.frame = NSRect(x: x, y: isCut ? end.minY - gap - size.height : under, width: size.width, height: size.height)
        view.addSubview(pill)
        host = pill
    }

    /// ⌘K, or the pill's Link: a note picker under the selection, whose pick
    /// each line and cell selected links to. False with nothing selected, so
    /// ⌘K keeps its usual meaning there.
    @discardableResult func showLinkPicker() -> Bool {
        guard let view else { return false }
        let range = view.selectedRange()
        guard range.length > 0 else { return false }
        guard let words = WordsToLink(in: view.string as NSString, selection: range, open: view.styler?.openPages ?? .init()) else { NSSound.beep(); return true }
        let notes = MainActor.assumeIsolated { MacSession.current?.store?.notes ?? [] }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: LinkPicker(selected: words.label ?? "", notes: notes, creates: true) { [weak self, weak popover] link in
            popover?.close()
            guard let self, let view = self.view, let link = link.flatMap({ t in MainActor.assumeIsolated { Self.made(t) } }) else { return }
            view.apply(words.edit(in: view.string as NSString) { Self.markdown(link, text: $0) })
        })
        let anchor = host?.frame ?? Self.end(of: range, in: view)
        hide()
        popover.show(relativeTo: anchor, of: view, preferredEdge: .maxY)
        picker = popover
        return true
    }

    /// A pick: a note, a web address, or the title of a note to make (Tauri's
    /// "New note “…”" row).
    enum Target { case note(NoteSummary), url(String), create(String) }

    /// A `.create` pick made into its note (in the vault's new-note folder,
    /// titled as typed); nil when the vault would not take it.
    @MainActor static func made(_ target: Target) -> Target? {
        guard case .create(let title) = target else { return target }
        return MacSession.current?.store?.createLinkedNote(title).map(Target.note)
    }

    /// `[[Note|text]]` (`[[Note]]` when the text is the note's name), or
    /// `[text](url)`, as Tauri's link-selection.ts writes them.
    static func markdown(_ target: Target, text: String) -> String {
        switch target {
        case .note(let note):
            let stem = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
            return LinkText.wikiLink(stem: stem, text: text)
        case .url(let url):
            return LinkText.webLink(url: url, text: text)
        case .create(let title):
            return LinkText.wikiLink(stem: title, text: text)
        }
    }

    /// The caret rect after the last word of `range`: a block is selected with
    /// its line break, whose own place is the line under it.
    static func end(of range: NSRange, in view: NSTextView) -> NSRect {
        let last = (view.string as NSString).rangeOfCharacter(from: .whitespacesAndNewlines.inverted, options: .backwards, range: range)
        return rect(in: view, at: NSMaxRange(last.location == NSNotFound ? range : last))
    }

    /// The caret rect at `location`, in the view's (flipped) coordinates.
    private static func rect(in view: NSTextView, at location: Int) -> NSRect {
        guard let window = view.window else { return .zero }
        let screen = view.firstRect(forCharacterRange: NSRange(location: location, length: 0), actualRange: nil)
        return view.convert(window.convertFromScreen(screen), from: nil)
    }
}

/// The pill: marks, then Link, then Ask AI.
struct SelectionPill: View {
    let mark: (InlineFormat) -> Void
    let link: () -> Void
    let ai: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            button("Bold", "Bold  ⌘B") { mark(.bold) }
            button("Italic", "Italic  ⌘I") { mark(.italic) }
            button("Strikethrough", "Strikethrough  ⌘⇧X") { mark(.strike) }
            button("Highlight", "Highlight  ⌘⇧H") { mark(.highlight) }
            button("Code", "Code  ⌘E") { mark(.code) }
            Rectangle().fill(.clear).frame(width: MacTokens.space1)
            button("Link", "Link  ⌘K", action: link)
            button("Sparkles", "Ask AI  ⌘⇧J", tint: MacTokens.accent, action: ai)
        }
        .padding(4)
        .background(Capsule().fill(MacTokens.surface))
        .overlay(Capsule().strokeBorder(MacTokens.border, lineWidth: 1).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .padding(12)
        .fixedSize()
    }

    private func button(_ icon: String, _ help: String, tint: Color = MacTokens.textSecondary, action: @escaping () -> Void) -> some View {
        PillIcon(icon: icon, tint: tint, action: action).iconHelp(help)
    }
}

private struct PillIcon: View {
    let icon: String
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 16).foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(Circle().fill(hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}

/// Link: search the vault's notes, or paste a web address.
struct LinkPicker: View {
    let selected: String
    let notes: [NoteSummary]
    /// The field's placeholder; Move to note asks for a note only.
    var prompt = "Link to a note, or paste a link"
    var webLinks = true
    /// A last row makes a note titled as typed when none has that name.
    var creates = false
    let pick: (SelectionBar.Target?) -> Void
    @State private var query: String
    @State private var lit = LitRow()
    @FocusState private var focused: Bool

    init(selected: String, notes: [NoteSummary], prompt: String? = nil, webLinks: Bool = true, creates: Bool = false,
         pick: @escaping (SelectionBar.Target?) -> Void) {
        self.selected = selected
        self.notes = notes
        self.pick = pick
        if let prompt { self.prompt = prompt }
        self.webLinks = webLinks
        self.creates = creates
        let plain = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        _query = State(initialValue: plain.count <= 60 ? plain : "")
    }

    private var url: String? { webLinks ? LinkText.url(fromQuery: query) : nil }

    private var matches: [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let list = q.isEmpty ? notes.sorted { $0.modified > $1.modified }
            : notes.filter { $0.displayTitle.localizedStandardContains(q) || $0.aliases.contains { $0.localizedStandardContains(q) } }
                .sorted { a, b in
                    let ap = a.displayTitle.lowercased().hasPrefix(q.lowercased()), bp = b.displayTitle.lowercased().hasPrefix(q.lowercased())
                    return ap != bp ? ap : a.modified > b.modified
                }
        return Array(list.prefix(8))
    }

    /// The title a new note would take: what is typed, when it is no web
    /// address and no note already goes by it.
    private var newTitle: String? {
        let title = query.trimmingCharacters(in: .whitespaces)
        guard creates, !title.isEmpty, url == nil else { return nil }
        let folded = title.lowercased()
        let taken = notes.contains { $0.displayTitle.lowercased() == folded || $0.aliases.contains { $0.lowercased() == folded } }
        return taken ? nil : title
    }

    private var rows: [SelectionBar.Target] {
        (url.map { [.url($0)] } ?? []) + matches.map { .note($0) } + (newTitle.map { [.create($0)] } ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: "Search", size: 14).foregroundStyle(MacTokens.textMuted)
                TextField("", text: $query, prompt: Text(prompt).foregroundStyle(MacTokens.textMuted))
                    .textFieldStyle(.plain)
                    .font(MacTokens.row)
                    .focused($focused)
                    .onSubmit { choose(lit.index) }
                    .onKeyPress(.downArrow) { lit.light(min(lit.index + 1, max(0, rows.count - 1))); return .handled }
                    .onKeyPress(.upArrow) { lit.light(max(lit.index - 1, 0)); return .handled }
                    .onKeyPress(.escape) { pick(nil); return .handled }
                    .onChange(of: query) { lit.light(0) }
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(height: 36)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    Button { choose(index) } label: { label(row, lit: index == lit.index) }
                        .buttonStyle(.korePlain)
                        .onPointerMove { if $0 != nil, let row = lit.pointed(at: index) { lit = row } }
                }
                if rows.isEmpty {
                    Text("No note with that name").font(MacTokens.row).foregroundStyle(MacTokens.textMuted)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .padding(.horizontal, MacTokens.space2)
                }
            }
            .padding(MacTokens.space1)
        }
        .panelWidth(340)
        .onAppear { focused = true }
    }

    private func choose(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        pick(rows[index])
    }

    @ViewBuilder private func label(_ row: SelectionBar.Target, lit: Bool) -> some View {
        HStack(spacing: MacTokens.space2) {
            switch row {
            case .url(let url):
                KoreIcon(name: "Link", size: 14).foregroundStyle(MacTokens.textSecondary)
                Text("Link to \(url)").font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
            case .create(let title):
                KoreIcon(name: "NotePlus", size: 14).foregroundStyle(MacTokens.textSecondary)
                Text("New note “\(title)”").font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
            case .note(let note):
                KoreIcon(name: "Note", size: 14).foregroundStyle(MacTokens.textSecondary)
                Text(note.displayTitle).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                if !note.folder.isEmpty {
                    Text(note.folder).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                }
            }
        }
        .padding(.horizontal, MacTokens.space2)
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(lit ? MacTokens.surfaceActive : .clear))
        .contentShape(Rectangle())
    }
}
