import AppKit
import SwiftUI

/// `[[` in the editor (Tauri's use-editor-autocomplete): typing after it
/// opens a card under the caret with the vault's notes that match, newest
/// first, and "Create" for a name no note has. ↑ ↓ move, Return or Tab
/// picks, Esc leaves what was typed. Picking writes `[[Note]]` (the file's
/// name, as Tauri names a note) and puts the caret after it.
@MainActor
final class MacLinkCompleter {
    weak var textView: NSTextView?
    let vault: Vault
    /// A note "Create" made, so the vault's lists learn of it.
    var onCreated: (String) -> Void = { _ in }

    private var current: (start: Int, query: String)?
    private var closedAt: Int?
    private var panel: NSPanel?
    private let model = LinkModel()
    private var running = false

    nonisolated init(vault: Vault) { self.vault = vault }

    /// The open `[[` before the caret on its line, and what follows it.
    static func query(in text: NSString, caret: Int) -> (start: Int, query: String)? {
        guard caret >= 2, caret <= text.length else { return nil }
        let line = text.paragraphRange(for: NSRange(location: caret, length: 0))
        let before = text.substring(with: NSRange(location: line.location, length: caret - line.location)) as NSString
        let open = before.range(of: "[[", options: .backwards)
        guard open.location != NSNotFound else { return nil }
        let query = before.substring(from: NSMaxRange(open))
        guard query.count <= 80, !query.contains("]"), !query.contains("|"), !query.hasPrefix(" ") else { return nil }
        return (line.location + open.location, query)
    }

    func update() {
        guard !running, let view = textView else { return }
        let range = view.selectedRange()
        let found = range.length == 0 && view.window?.firstResponder === view
            ? Self.query(in: view.string as NSString, caret: range.location) : nil
        if let closedAt, found?.start != closedAt { self.closedAt = nil }
        guard let found, found.start != closedAt else { hide(); return }
        let notes = MacSession.current?.store?.notes ?? []
        let q = found.query.trimmingCharacters(in: .whitespaces)
        var rows: [LinkRow] = (q.isEmpty ? notes.sorted { $0.modified > $1.modified }
            : notes.filter { $0.displayTitle.localizedStandardContains(q) || $0.aliases.contains { $0.localizedStandardContains(q) } }
                .sorted { a, b in
                    let ap = a.displayTitle.lowercased().hasPrefix(q.lowercased()), bp = b.displayTitle.lowercased().hasPrefix(q.lowercased())
                    return ap != bp ? ap : a.modified > b.modified
                })
            .prefix(8).map { .note($0) }
        if !q.isEmpty, !notes.contains(where: { $0.displayTitle.caseInsensitiveCompare(q) == .orderedSame }) {
            rows.append(.create(q))
        }
        guard !rows.isEmpty else { hide(); return }
        if current?.query != found.query { model.selected = 0 }
        current = found
        model.rows = rows
        model.selected = min(model.selected, rows.count - 1)
        show(in: view)
    }

    func hide() {
        current = nil
        guard let panel else { return }
        self.panel = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func handle(_ selector: Selector) -> Bool {
        guard current != nil, panel != nil else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            model.selected = (model.selected + 1) % max(1, model.rows.count)
        case #selector(NSResponder.moveUp(_:)):
            model.selected = (model.selected - 1 + model.rows.count) % max(1, model.rows.count)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            if model.rows.indices.contains(model.selected) { pick(model.rows[model.selected]) }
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
        let path: String
        switch row {
        case .note(let note): path = note.path
        case .create(let title):
            guard let made = try? vault.createLinkedNote(titled: title) else { NSSound.beep(); return }
            onCreated(made)
            path = made
        }
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let text = view.string as NSString
        let caret = view.selectedRange().location
        var end = caret
        // An auto-closed `]]` after the caret is part of the link.
        if end + 2 <= text.length, text.substring(with: NSRange(location: end, length: 2)) == "]]" { end += 2 }
        let replaced = NSRange(location: current.start, length: end - current.start)
        let link = "[[\(stem)]]"
        guard view.shouldChangeText(in: replaced, replacementString: link) else { return }
        view.textStorage?.replaceCharacters(in: replaced, with: link)
        view.didChangeText()
        view.setSelectedRange(NSRange(location: replaced.location + (link as NSString).length, length: 0))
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
}

@Observable
final class LinkModel {
    var rows: [LinkRow] = []
    var selected = 0
    var pick: (LinkRow) -> Void = { _ in }
}

/// The card: the slash menu's surface, one row per note with its folder muted.
struct LinkList: View {
    let model: LinkModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(model.rows.enumerated()), id: \.offset) { i, row in
                        line(row, lit: i == model.selected)
                            .id(i)
                            .onTapGesture { model.pick(row) }
                            .onHover { if $0 { model.selected = i } }
                    }
                }
                .padding(SlashList.inset)
            }
            .scrollIndicators(.never)
            .onChange(of: model.selected) { _, i in proxy.scrollTo(i) }
        }
        .background(MacTokens.surface, in: RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.border))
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
            }
        }
        .padding(.horizontal, MacTokens.space2)
        .frame(height: SlashList.rowHeight)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(lit ? MacTokens.surfaceHover : .clear))
        .contentShape(Rectangle())
    }
}
