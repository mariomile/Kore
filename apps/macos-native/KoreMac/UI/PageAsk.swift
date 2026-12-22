import SwiftUI

/// What "Ask about this note" scopes the conversation to (page-ask.tsx):
/// ••• > Ask about this note opens Chat in a split beside the page, on a
/// fresh conversation focused on it.
@MainActor
struct AskSubject {
    /// "note", "day" or "folder": the composer reads "Ask about this note".
    let noun: String
    /// Notes that ride every message, as if mentioned.
    let focus: [NoteSummary]
    /// Extra instructions for the conversation.
    let instructions: String

    static func note(_ path: String, store: VaultStore) -> AskSubject? {
        guard let note = store.note(at: path) else { return nil }
        return AskSubject(noun: "note", focus: [note], instructions: "")
    }

    static func day(_ day: Date, store: VaultStore) -> AskSubject {
        let path = store.daily.path(for: day)
        let name = day.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
        let note = store.note(at: path)
        return AskSubject(
            noun: "day", focus: note.map { [$0] } ?? [],
            instructions: note == nil
                ? "The person is asking about \(name). Its daily note would be \(path), which has nothing yet: search the vault for that day before answering."
                : "")
    }

    /// The page's subject, for a page one can ask about.
    static func of(_ route: MacRoute, store: VaultStore) -> AskSubject? {
        switch route {
        case .note(let path): Self.note(path, store: store)
        case .today: Self.day(Date(), store: store)
        case .day(let day): Self.day(day, store: store)
        case .folder(let folder): Self.folder(folder)
        case .file(let path): Self.page(path, store: store)
        default: nil
        }
    }

    /// A live page: what is asked about it is a change to it.
    static func page(_ path: String, store: VaultStore) -> AskSubject {
        AskSubject(
            noun: "page", focus: [],
            instructions: "The person is looking at the page \"\(store.pages.entry(path)?.name ?? path)\": the file \(path) in the vault, a web page Kore runs, which reads their notes through `kore` and has no network. When they ask for a change to it, read that file, change it and write it back whole. Keep its `kore:page` mark, and let it read no more than it needs. Never put text from their notes in the file.")
    }

    static func folder(_ folder: String) -> AskSubject {
        AskSubject(
            noun: "folder", focus: [],
            instructions: "The person is asking about the folder \"\(folder)\". Search and read the notes under \(folder)/ before answering, and keep the answer about that folder.")
    }

    /// Starts a conversation about the subject: fresh and focused on it,
    /// unless the chat already is.
    func start(_ chat: ChatController) {
        let same = chat.instructions == instructions && chat.attached.map(\.path) == focus.map(\.path)
        guard !same else { return }
        chat.newChat()
        chat.attached = focus
        chat.instructions = instructions
    }

    /// Chat about the subject in a split beside `pane` (the tab becomes a split tab).
    func ask(in session: MacSession, beside pane: MacPane.ID?) {
        start(session.chat)
        if let pane { session.focusPane(pane) }
        session.openToTheRight(.chat)
    }
}

struct RoundIconButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 16)
                .foregroundStyle(hovering ? MacTokens.text : MacTokens.textMuted)
                .frame(width: 32, height: 32)
                .background(Circle().fill(hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
        .iconHelp(help)
    }
}
