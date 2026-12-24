import AppKit
import SwiftUI

/// Rest the pointer on a `[[link]]` and the note it names floats up beside it
/// (Tauri's wiki-link-hover-preview / link-peek): its title, folder, when it
/// last changed and its opening lines. Click the card to open the note.
@MainActor
final class LinkPeek {
    static let shared = LinkPeek()
    private var popover: NSPopover?
    private var anchor: NSView?
    private var watch: Timer?
    private var pending: Task<Void, Never>?
    private weak var source: NSView?

    /// Stop just the in-flight read when the pointer leaves a link. A card
    /// already on screen still has its own grace period for entering it.
    func cancelRead(from view: NSView) {
        guard view === source else { return }
        pending?.cancel()
        pending = nil
        source = nil
    }

    private var linkOnScreen: NSRect = .zero
    /// CI screenshots keep the card up with no pointer on it.
    var holdOpen = false

    func show(_ target: String, at rect: NSRect, in view: NSView) {
        pending?.cancel()
        guard let session = MacSession.current, let store = session.store,
              let note = session.linkedNote(target) else { return }
        source = view
        let vault = store.vault
        pending = Task { [weak self, weak view, weak session, weak store] in
            let body = await Task.detached(priority: .userInitiated) {
                (try? vault.read(note.path)).map(LinkPeek.opening) ?? note.preview
            }.value
            guard !Task.isCancelled, let self, let session, let store, session.store === store,
                  let view, view.window != nil, !view.isHiddenOrHasHiddenAncestor else { return }
            self.pending = nil
            let card = LinkPeekCard(note: note, body: body) { [weak self] in
                self?.close()
                session.go(.note(note.path))
            }
            self.present(card, at: rect, in: view)
        }
    }

    /// A footnote's words beside its number, read from the note as it is now.
    func show(footnote id: String, at rect: NSRect, in view: NSTextView) {
        pending?.cancel()
        guard let words = NoteMarks.definitions(in: view.string)[id], !words.isEmpty else { return }
        present(FootnotePeekCard(words: Self.plain(NoteMarks.reading(words))), at: rect, in: view)
    }

    private func present(_ card: some View, at rect: NSRect, in view: NSView) {
        // Another popover over the page would take the open peek down with it.
        guard !NotePeek.shared.isOpen else { return }
        // A fresh card each time: a shown popover asked to show again stays put.
        self.popover?.close()
        let popover = NSPopover()
        popover.behavior = .semitransient
        popover.animates = !holdOpen
        popover.contentViewController = NSHostingController(rootView: card)
        self.popover = popover
        // Anchored to a stand-in over the link in the window's own (unflipped)
        // content view: anchored to the scrolled, flipped text view, the card
        // landed well above the link.
        guard let window = view.window, let content = window.contentView else { return }
        let inWindow = view.convert(rect, to: nil)
        let anchor = self.anchor ?? NSView()
        if anchor.superview !== content { anchor.removeFromSuperview(); content.addSubview(anchor) }
        anchor.frame = content.convert(inWindow, from: nil)
        self.anchor = anchor
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        linkOnScreen = window.convertToScreen(inWindow)
        // Leaving the link doesn't close the card at once: the pointer may be
        // on its way to it. The watch closes it once it is on neither.
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeIfAway() }
        }
    }

    func close() {
        pending?.cancel()
        pending = nil
        source = nil
        watch?.invalidate()
        watch = nil
        popover?.performClose(nil)
    }

    private func closeIfAway() {
        guard let popover, popover.isShown else { close(); return }
        if holdOpen { return }
        let mouse = NSEvent.mouseLocation
        let card = popover.contentViewController?.view.window?.frame ?? .zero
        if !card.insetBy(dx: -8, dy: -8).contains(mouse) && !linkOnScreen.insetBy(dx: -4, dy: -4).contains(mouse) { close() }
    }

    /// The note's first lines, frontmatter and title heading left out.
    nonisolated static func opening(_ source: String) -> String {
        let body = NoteMarks.reading(String(NoteText.splitFrontmatter(source).1))
        let lines = body.split(separator: "\n", omittingEmptySubsequences: true).lazy
            .map { InlineEmbeds.reading(String($0)).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let kept = lines.dropFirst(lines.first?.hasPrefix("# ") == true ? 1 : 0).prefix(8)
        return kept.map(plain).joined(separator: "\n")
    }

    /// A line as a reader sees it: no list, quote or heading markers, links by their label.
    nonisolated static func plain(_ line: String) -> String {
        var s = line
        if let marker = s.range(of: "^([-*+] (" + TaskMarks.box + " )?|> )", options: .regularExpression) { s.removeSubrange(marker) }
        while s.hasPrefix("#"), let space = s.firstIndex(of: " "), s[..<space].allSatisfy({ $0 == "#" }) {
            s = String(s[s.index(after: space)...])
        }
        s = s.replacingOccurrences(of: #"\[\[([^\]|]+)\|([^\]]+)\]\]"#, with: "$2", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[\[([^\]]+)\]\]"#, with: "$1", options: .regularExpression)
        s = MacMarkdownStyler.inlineLink.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$2")
        for mark in ["**", "__", "`", "=="] { s = s.replacingOccurrences(of: mark, with: "") }
        return s
    }
}

private struct FootnotePeekCard: View {
    let words: String

    var body: some View {
        Text(words)
            .font(MacTokens.font(MacTokens.textXs))
            .foregroundStyle(MacTokens.text)
            .lineSpacing(3)
            .lineLimit(7)
            // Short words keep their own width; longer ones wrap at the link card's.
            .frame(width: words.count > 44 ? 320 - 2 * MacTokens.space3 : nil, alignment: .leading)
            .padding(MacTokens.space3)
    }
}

private struct LinkPeekCard: View {
    let note: NoteSummary
    let body_: String
    let open: () -> Void

    init(note: NoteSummary, body: String, open: @escaping () -> Void) {
        self.note = note
        self.body_ = body
        self.open = open
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: "Note", size: 14).foregroundStyle(MacTokens.textMuted)
                    Text(note.displayTitle)
                        .font(MacTokens.font(MacTokens.textSm, .semibold))
                        .foregroundStyle(MacTokens.text)
                        .lineLimit(1)
                }
                if !body_.isEmpty {
                    Text(body_)
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                        .lineSpacing(3)
                        .lineLimit(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(meta)
                    .font(MacTokens.font(MacTokens.text2xs))
                    .foregroundStyle(MacTokens.textMuted)
            }
            .padding(MacTokens.space3)
            .frame(width: 320, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
    }

    private var meta: String {
        let when = note.modified.formatted(.relative(presentation: .named))
        return note.folder.isEmpty ? "Edited \(when)" : "\(note.folder) · edited \(when)"
    }
}
