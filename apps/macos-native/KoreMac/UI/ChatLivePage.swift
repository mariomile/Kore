import SwiftUI

// A live page in the Mac's chat (mock pagine-chat-azioni-2026-12-22): its
// card, the line of a correction with its Undo, and the page beside the chat.

extension MacSession {
    /// "Ask to change it", and "Ask to fix it" with `words` left in the field
    /// for the person to send: the page's conversation, right of the page.
    func ask(about page: String, beside pane: MacPane.ID?, words: String? = nil) {
        guard let store else { return }
        chat.ask(about: store.pages.pinned(page))
        if let words { chatDraft = words }
        if let pane { focusPane(pane) }
        openToTheRight(.chat)
    }

    /// Whether the tab in front shows the page at `path`.
    func shows(page path: String) -> Bool {
        tabs.indices.contains(active) && tabs[active].shown.contains { tabs[active].pane($0)?.route == .file(path) }
    }

    /// The page a reply just made, left of a chat that has the tab to itself.
    /// Anything else on screen stays: the card opens the page.
    func showFreshPage(_ path: String, besideChat pane: MacPane.ID) {
        guard tabs[active].pane(pane) != nil, !tabs[active].isSplit, fits(.left, beside: pane) else { return }
        showPage(path, besideChat: pane)
    }

    /// The page left of its chat, which keeps the keys.
    func showPage(_ path: String, besideChat pane: MacPane.ID) {
        guard !shows(page: path) else { return }
        focusPane(pane)
        if let beside = tabs[active].neighbour(toward: .left) ?? tabs[active].neighbour(toward: .right) {
            go(.file(path), in: beside)
        } else {
            split(.left, route: .file(path))
        }
        if tabs[active].pane(pane) != nil { focusPane(pane) }
    }
}

/// The page a reply made: its name and what it says now. A click opens it.
struct ChatPageCard: View {
    let path: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.paneID) private var pane
    @State private var card: LivePageCard?
    @State private var hovering = false

    private var entry: LivePageEntry { card?.entry ?? store.pages.pinned(path) }

    var body: some View {
        Button {
            if let pane { session.showPage(path, besideChat: pane) } else { session.go(.file(path)) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: entry.symbol, size: 16).foregroundStyle(MacTokens.textSecondary)
                    Text(entry.name).font(MacTokens.font(MacTokens.textSm, .semibold)).foregroundStyle(MacTokens.text).lineLimit(1)
                    Spacer(minLength: MacTokens.space2)
                    if card?.isGone != true { KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(MacTokens.textMuted) }
                }
                Text(card?.says ?? " ").font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
            }
            .padding(.horizontal, MacTokens.space3)
            .padding(.vertical, MacTokens.space3)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .disabled(card?.isGone == true)
        .onPointer { hovering = $0 && card?.isGone != true }
        .reading($card, of: path, in: store)
        .accessibilityLabel([entry.name, card?.says].compactMap(\.self).joined(separator: ", "))
        .accessibilityIdentifier("chat.page")
    }
}

/// Where the card will be, while the model writes the page.
struct ChatPageCardComing: View {
    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            Text("Making the live page").font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.textSecondary)
            GeometryReader { space in
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    ForEach([0.46, 0.88, 0.74], id: \.self) { share in
                        Capsule().fill(MacTokens.surfaceActive).frame(width: space.size.width * share, height: 10)
                    }
                }
            }
            .frame(height: 46)
            .phaseAnimator(MacTokens.reduceMotion ? [1] : [1, 0.45]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.8) }
        }
        .padding(.horizontal, MacTokens.space3)
        .padding(.vertical, MacTokens.space3)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat.pageComing")
    }
}

/// "Changed Quiet projects", with Undo while it is the last one standing.
struct MacPageStep: View {
    let line: ToolActivity
    let undo: (() -> Void)?

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            KoreIcon(name: line.icon, size: 14).foregroundStyle(MacTokens.textMuted)
            words.font(MacTokens.font(MacTokens.textXs)).lineLimit(1)
            Spacer(minLength: MacTokens.space2)
            if line.undone == true {
                Text("Undone").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            } else if let undo {
                Button(action: undo) {
                    HStack(spacing: 5) {
                        KoreIcon(name: "Undo", size: 14)
                        Text("Undo").font(MacTokens.font(MacTokens.textXs, .medium))
                    }
                    .foregroundStyle(MacTokens.accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.korePlain)
                .accessibilityIdentifier("chat.pageUndo")
            }
        }
        .foregroundStyle(MacTokens.textSecondary)
        .frame(minHeight: 26)
    }

    private var words: Text {
        guard let name = line.changedPage else { return Text(line.summary) }
        return Text("Changed \(Text(name).fontWeight(.medium).foregroundStyle(MacTokens.text))")
    }
}

/// The page on screen beside the chat, over the field: what is asked is about it.
struct MacPageChip: View {
    let page: LivePageEntry

    var body: some View {
        HStack(spacing: 7) {
            KoreIcon(name: page.symbol, size: 14).foregroundStyle(MacTokens.textSecondary)
            Text(page.name).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text).lineLimit(1)
        }
        .padding(.leading, MacTokens.space2)
        .padding(.trailing, 10)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surfaceHover))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat.pageChip")
    }
}
