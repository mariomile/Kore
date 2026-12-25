import SwiftUI

/// The chats behind ☰: search and a new chat on top, then the chats by day.
/// ↑ and ↓ walk the rows from the field, Return opens the one with the ring,
/// ⌥Return opens its menu.
struct ChatMenu: View {
    let chat: ChatController
    let close: () -> Void
    @Environment(MacSession.self) private var session
    @State private var finder = ChatFinder()
    /// The row last walked to with the arrows.
    @State private var walked: UUID?
    @State private var renaming: UUID?
    @State private var newTitle = ""
    /// Return came before its search ended: the first match opens when it does.
    @State private var opensFirst = false
    /// Hands the keyboard back to the search field.
    @State private var focusRequest = 0
    @State private var spot = MenuAnchor.Spot()
    @State private var overNewChat = false

    var body: some View {
        let groups = finder.groups(chat.history)
        let rows = groups.flatMap(\.items)
        let ringed = target(in: rows)
        VStack(spacing: MacTokens.space2) {
            HStack(spacing: MacTokens.space2) {
                searchField(rows: rows, ringed: ringed)
                newChatButton
            }
            .padding(.horizontal, MacTokens.space3)
            if rows.isEmpty {
                nothing
            } else {
                list(groups, ringed: ringed?.id)
            }
        }
        .padding(.top, MacTokens.space3)
        .panelWidth(360)
        .onChange(of: finder.query) {
            walked = nil
            opensFirst = false
        }
        .task(id: finder.ask(chat.history)) {
            await finder.find(in: chat.history)
            guard opensFirst, finder.isSettled else { return }
            opensFirst = false
            if let first = finder.groups(chat.history).first?.items.first { open(first.id) }
        }
    }

    /// The row Return opens: the one walked to, else a search's first.
    private func target(in rows: [ChatRow]) -> ChatRow? {
        rows.first { $0.id == walked } ?? (finder.asking.isEmpty ? nil : rows.first)
    }

    // MARK: Search, new chat

    private func searchField(rows: [ChatRow], ringed: ChatRow?) -> some View {
        HStack(spacing: 6) {
            KoreIcon(name: "Search", size: 14).foregroundStyle(MacTokens.textMuted)
            KeyField(text: $finder.query, placeholder: "Search chats", size: MacTokens.textXs, weight: .regular, accessibilityLabel: "Search chats",
                     submit: { if finder.isSettled { if let ringed { open(ringed.id) } } else { opensFirst = true } },
                     submitOption: { if let ringed { spot.pop(NSMenu(actions(ringed.conversation))) } },
                     cancel: close, id: "chatMenu.search", focusRequest: focusRequest,
                     keys: { walk($0, from: ringed, in: rows) })
            if !finder.query.isEmpty {
                Button {
                    finder.query = ""
                    focusRequest += 1
                } label: {
                    KoreIcon(name: "Close", size: 14)
                        .foregroundStyle(MacTokens.textSecondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.korePlain)
                .iconHelp("Clear search")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, MacTokens.space1)
        .frame(height: 28)
        .background(Capsule().fill(MacTokens.surfaceHover))
    }

    private var newChatButton: some View {
        Button {
            chat.newChat()
            close()
        } label: {
            HStack(spacing: MacTokens.space1) {
                KoreIcon(name: "Plus", size: 14)
                Text("New chat").font(MacTokens.secondary)
            }
            .foregroundStyle(MacTokens.text)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(overNewChat ? MacTokens.surfaceActive : MacTokens.surfaceHover))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .fixedSize()
        .onPointer { overNewChat = $0 }
    }

    private func walk(_ arrow: KeyField.Arrow, from ringed: ChatRow?, in rows: [ChatRow]) {
        guard let at = rows.firstIndex(where: { $0.id == ringed?.id }) else { return walked = rows.first?.id ?? walked }
        walked = rows[min(max(at + (arrow == .down ? 1 : -1), 0), rows.count - 1)].id
    }

    private func open(_ id: UUID) {
        chat.open(id)
        close()
    }

    // MARK: The chats

    private func list(_ groups: [DayGroup<ChatRow>], ringed: UUID?) -> some View {
        // As tall as its rows, up to a screenful.
        let rows = CGFloat(groups.reduce(0) { $0 + $1.items.count })
        let height = CGFloat(groups.count) * Self.labelHeight + rows * Self.rowHeight + Self.foot
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(groups, id: \.label) { group in
                        Text(group.label)
                            .font(MacTokens.secondary)
                            .foregroundStyle(MacTokens.textSecondary)
                            .padding(.horizontal, MacTokens.space2)
                            .padding(.bottom, MacTokens.space1)
                            .frame(height: Self.labelHeight, alignment: .bottomLeading)
                            .accessibilityAddTraits(.isHeader)
                            .id(group.label)
                        ForEach(group.items) { row in
                            item(row, ringed: row.id == ringed).id(row.id)
                        }
                    }
                }
                .padding(.horizontal, MacTokens.space2)
                .padding(.bottom, Self.foot)
            }
            .scrollIndicators(.never)
            .frame(height: min(432, height))
            .onChange(of: walked) { _, row in
                guard let row else { return }
                // The day comes into view with its first chat.
                if let group = groups.first(where: { $0.items.first?.id == row }) { reader.scrollTo(group.label) }
                reader.scrollTo(row)
            }
        }
    }

    fileprivate static let rowHeight: CGFloat = 46
    private static let labelHeight: CGFloat = 34
    private static let foot = MacTokens.space4

    @ViewBuilder private func item(_ row: ChatRow, ringed: Bool) -> some View {
        let selected = row.id == chat.openID
        if renaming == row.id {
            ChatMenuRow(row: row, chat: chat, selected: selected, ringed: ringed) {
                KeyField(text: $newTitle, placeholder: "Title", size: MacTokens.textXs, accessibilityLabel: "Rename chat",
                         submit: { finishRename(saving: true) }, cancel: { finishRename(saving: false) },
                         leave: { if renaming == row.id { finishRename(saving: true) } }, id: "chatMenu.rename")
                    .frame(height: 18)
                    .background {
                        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(MacTokens.surface)
                            .strokeBorder(MacTokens.borderStrong)
                            .padding(-3)
                    }
                    .padding(.bottom, MacTokens.space1)
            }
        } else {
            Button { open(row.id) } label: {
                ChatMenuRow(row: row, chat: chat, selected: selected, ringed: ringed) {
                    Text(row.title.lit(MacTokens.accentSoft))
                        .font(MacTokens.font(MacTokens.textXs, selected ? .medium : .regular))
                        .foregroundStyle(MacTokens.text)
                        .lineLimit(1)
                        .frame(height: 18)
                }
            }
            .buttonStyle(.korePlain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .background { if ringed { MenuAnchor(spot: spot) } }
            .contextMenu { MenuItems(items: actions(row.conversation)) }
        }
    }

    private var nothing: some View {
        finder.asking.isEmpty
            ? EmptyState(icon: "Chat", title: "Your chats will be here", detail: "Ask your notes something to start.")
            : EmptyState(icon: "SearchOff", title: "No chats match “\(finder.asking)”", detail: "Search looks in titles and messages.")
    }

    // MARK: What a chat's menu does

    private func actions(_ conversation: Conversation) -> [MenuAction] {
        let id = conversation.id
        return [
            .button(conversation.pinned ? "Unpin" : "Pin", icon: conversation.pinned ? "PinOff" : "Pin") {
                withAnimation(MacTokens.snappy) { chat.setPinned(!conversation.pinned, id) }
            },
            .button("Rename", icon: "Pencil") {
                newTitle = conversation.title
                renaming = id
            },
            .button("Delete", icon: "Trash", destructive: true) {
                withAnimation(MacTokens.snappy) { session.deleteChat(id) }
            },
        ]
    }

    private func finishRename(saving: Bool) {
        guard let id = renaming else { return }
        renaming = nil
        if saving { chat.rename(id, to: newTitle) }
        focusRequest += 1
    }
}

/// A chat: whose model, its title (or the field that renames it), and how it
/// ended or what it is doing. The open one is a tone up, its ink stronger.
private struct ChatMenuRow<Title: View>: View {
    let row: ChatRow
    let chat: ChatController
    let selected: Bool
    /// The keyboard is on it.
    let ringed: Bool
    @ViewBuilder let title: Title
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: MacTokens.space2) {
            ChatMarkIcon(mark: row.conversation.mark, size: 16)
                .foregroundStyle(selected ? MacTokens.text : MacTokens.textSecondary)
                .frame(width: 20, height: 18)
            VStack(alignment: .leading, spacing: 0) {
                title.frame(maxWidth: .infinity, alignment: .leading)
                ChatRowLine(row: row, chat: chat, tone: MacTokens.accentSoft)
                    .font(MacTokens.secondary)
                    .foregroundStyle(MacTokens.textSecondary.mix(with: MacTokens.text, by: selected ? 0.35 : 0))
                    .frame(height: 16)
            }
        }
        .padding(.horizontal, MacTokens.space2)
        .frame(height: ChatMenu.rowHeight)
        .background(shape.fill(selected ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
        .decoration { if ringed { shape.strokeBorder(MacTokens.textMuted, lineWidth: 1.5) } }
        .contentShape(shape)
        .onPointer { hovering = $0 }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous) }
}

private extension MacSession {
    /// Deletes a chat; the notice and ⌘Z bring back every chat deleted in the
    /// last moments, for as long as the history keeps them.
    func deleteChat(_ id: UUID) {
        chat.delete(id)
        guard let words = chat.history.deletedNotice else { return }
        var told: Notice.ID?
        let undo = UndoOnce(named: "Delete Chat") { [weak self] in
            guard let self else { return }
            if let told { forgetNotice(told) }
            withAnimation(MacTokens.snappy) { self.chat.undoDelete() }
        }
        undo.register()
        told = notify(words) { undo.run() }
        Task {
            try? await Task.sleep(for: chat.history.undoTime)
            undo.expire()
        }
    }
}
