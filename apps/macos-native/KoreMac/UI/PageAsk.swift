import SwiftUI

/// What "Ask about this page" scopes the conversation to (page-ask.tsx).
@MainActor
struct AskSubject {
    /// "note", "day" or "folder": the composer reads "Ask about this note".
    let noun: String
    /// The page it belongs to: the rail asks only while this page is open.
    let key: String
    /// Notes that ride every message, as if mentioned.
    let focus: [NoteSummary]
    /// Extra instructions for the conversation.
    let instructions: String
    /// "Focused on …" under the panel's title.
    let subtitle: String?

    static func note(_ path: String, store: VaultStore) -> AskSubject? {
        guard let note = store.notes.first(where: { $0.path == path }) else { return nil }
        return AskSubject(noun: "note", key: "note:" + path, focus: [note], instructions: "",
                          subtitle: "Focused on " + note.displayTitle)
    }

    static func day(_ day: Date, store: VaultStore) -> AskSubject {
        let path = store.daily.path(for: day)
        let name = day.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
        let note = store.notes.first { $0.path == path }
        return AskSubject(
            noun: "day", key: "day:" + path, focus: note.map { [$0] } ?? [],
            instructions: note == nil
                ? "The person is asking about \(name). Its daily note would be \(path), which has nothing yet: search the vault for that day before answering."
                : "",
            subtitle: "Focused on " + name)
    }

    static func folder(_ folder: String) -> AskSubject {
        AskSubject(
            noun: "folder", key: "folder:" + folder, focus: [],
            instructions: "The person is asking about the folder \"\(folder)\". Search and read the notes under \(folder)/ before answering, and keep the answer about that folder.",
            subtitle: "Focused on " + (folder as NSString).lastPathComponent)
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
}

/// The quiet field at the foot of the rail: pressing it turns the rail into
/// a conversation about this page.
struct AskComposer: View {
    let subject: AskSubject
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        Button {
            subject.start(session.chat)
            withAnimation(MacTokens.smooth) { session.askingOn = subject.key }
        } label: {
            HStack(spacing: 10) {
                KoreIcon(name: "Sparkles", size: 16).foregroundStyle(MacTokens.accent)
                Text("Ask about this \(subject.noun)")
                    .font(MacTokens.row)
                    .foregroundStyle(hovering ? MacTokens.textSecondary : MacTokens.textMuted)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(hovering ? MacTokens.surfaceHover : MacTokens.surfaceHover.opacity(0.6)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
        .padding(MacTokens.space2)
    }
}

/// The rail while asking: back to the page's details, the chat, and a way
/// out to the Chat page.
struct PageAskPanel: View {
    let subject: AskSubject
    @Environment(MacSession.self) private var session

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: MacTokens.space2) {
                RoundIconButton(icon: "ChevronLeft", help: "Back to details") {
                    withAnimation(MacTokens.smooth) { session.askingOn = nil }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask about this \(subject.noun)")
                        .font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
                    if let subtitle = subject.subtitle {
                        Text(subtitle).font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                RoundIconButton(icon: "Chat", help: "Open in Chat") {
                    session.askingOn = nil
                    session.go(.chat)
                }
            }
            .padding(.leading, MacTokens.space2)
            .padding(.trailing, MacTokens.space3)
            .padding(.top, 10)
            .padding(.bottom, 6)
            ChatMessages(chat: session.chat, inset: MacTokens.space4)
            ChatComposer(chat: session.chat, placeholder: "Ask about this \(subject.noun)")
                .padding(.horizontal, MacTokens.space2)
                .padding(.bottom, MacTokens.space2)
        }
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
        .help(help)
        .accessibilityLabel(help)
    }
}
