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
    private var linkOnScreen: NSRect = .zero
    /// CI screenshots keep the card up with no pointer on it.
    var holdOpen = false

    func show(_ target: String?, at rect: NSRect, in view: NSView) {
        // Leaving the link doesn't close the card at once: the pointer may be
        // on its way to it. The watch below closes it once it is on neither.
        guard let target else { return }
        guard let session = MacSession.current, let store = session.store,
              let note = session.linkedNote(target) else { return }
        let body = (try? store.vault.read(note.path)).map(Self.opening) ?? note.preview
        let card = LinkPeekCard(note: note, body: body) { [weak self] in
            self?.close()
            session.go(.note(note.path))
        }
        let popover = self.popover ?? NSPopover()
        popover.behavior = .semitransient
        popover.animates = true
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
        if holdOpen {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak popover] in
                print("[kore-mac] linkpeek link \(self.linkOnScreen) card \(popover?.contentViewController?.view.window?.frame ?? .zero) screen \(window.screen?.visibleFrame ?? .zero)")
            }
        }
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeIfAway() }
        }
    }

    func close() {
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
    static func opening(_ source: String) -> String {
        let body = NoteText.splitFrontmatter(source).1
        let lines = body.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let kept = (lines.first?.hasPrefix("# ") == true ? Array(lines.dropFirst()) : lines).prefix(8)
        return kept.map(plain).joined(separator: "\n")
    }

    /// A line as a reader sees it: no list, quote or heading markers, links by their label.
    static func plain(_ line: String) -> String {
        var s = line
        for marker in ["- [ ] ", "- [x] ", "- ", "* ", "+ ", "> "] where s.hasPrefix(marker) {
            s.removeFirst(marker.count); break
        }
        while s.hasPrefix("#"), let space = s.firstIndex(of: " "), s[..<space].allSatisfy({ $0 == "#" }) {
            s = String(s[s.index(after: space)...])
        }
        s = s.replacingOccurrences(of: #"\[\[([^\]|]+)\|([^\]]+)\]\]"#, with: "$2", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[\[([^\]]+)\]\]"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        for mark in ["**", "__", "`", "=="] { s = s.replacingOccurrences(of: mark, with: "") }
        return s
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
        .buttonStyle(.plain)
    }

    private var meta: String {
        let when = note.modified.formatted(.relative(presentation: .named))
        return note.folder.isEmpty ? "Edited \(when)" : "\(note.folder) · edited \(when)"
    }
}
