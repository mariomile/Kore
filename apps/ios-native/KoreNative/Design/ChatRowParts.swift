import SwiftUI

/// The icon that opens a chat's row, on both apps.
struct ChatMarkIcon: View {
    let mark: ChatMark
    let size: CGFloat

    var body: some View {
        switch mark {
        case .icon(let name): KoreIcon(name: name, size: size)
        case .logo(let name): ProviderMark(logo: name, size: size)
        }
    }
}

/// The line under a chat's title: what the AI does now while it answers, else
/// what `ChatRow.line` says, the words searched on `tone`.
struct ChatRowLine: View {
    let row: ChatRow
    let chat: ChatController
    let tone: Color

    var body: some View {
        if chat.openID == row.id, chat.streaming {
            ChatLiveLine(progress: chat.progress)
        } else {
            Text(AttributedString(row.day.map { $0 + " · " } ?? "") + row.line.lit(tone)).lineLimit(1)
        }
    }
}

private struct ChatLiveLine: View {
    let progress: ChatProgress
    @Environment(VaultStore.self) private var store
    @State private var phrase = ChatPhrase()

    var body: some View {
        HStack(spacing: CGFloat(KoreTokensGen.Space.s2)) {
            WorkingRing()
            Text((phrase.shown ?? progress.now.status(name: name)).words).lineLimit(1)
        }
        .task(id: progress) { await phrase.follow(progress, name: name) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func name(_ note: String) -> String { ActivityRuns.name(note, in: store) }
}

/// A small ring that turns while something goes on, in the ink around it.
struct WorkingRing: View {
    var size: CGFloat = 11
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    var body: some View {
        ZStack {
            Circle().stroke(lineWidth: 1.5).opacity(0.25)
            Circle().trim(from: 0, to: 0.25).stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .rotationEffect(.degrees(turning ? 360 : 0))
                .animation(reduceMotion ? nil : .linear(duration: 1).repeatForever(autoreverses: false), value: turning)
        }
        .frame(width: size, height: size)
        .onAppear { turning = true }
        .accessibilityHidden(true)
    }
}

extension FoundText {
    /// The text with the words searched on `tone`.
    func lit(_ tone: Color) -> AttributedString {
        var out = AttributedString(text)
        if let match, let range = Range<AttributedString.Index>(match, in: out) { out[range].backgroundColor = tone }
        return out
    }
}
