import SwiftUI

/// A note whose file carries git conflict markers (Tauri's
/// conflict-note-view.tsx): its text as it reads, the two versions of each
/// place one under the other, and one choice for all of them. Resolving
/// splices the raw file: the editor would not round-trip the markers.
struct ConflictNoteView: View {
    let text: String
    let title: String
    let path: String
    /// Called once the file holds the answer; with nil when it no longer
    /// asks what is on screen.
    let resolved: (ConflictAnswer?) -> Void
    @Environment(VaultStore.self) private var store
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        let page = ConflictMarkers.page(text)
        PageScroll {
            VStack(alignment: .leading, spacing: Tokens.space4) {
                Text(page.title ?? title)
                    .font(.kore(.title))
                    .foregroundStyle(Color(token: Tokens.text))
                    .textSelection(.enabled)
                    .padding(.bottom, Tokens.space2)
                ForEach(Array(page.segments.enumerated()), id: \.offset) { _, segment in
                    switch segment {
                    case .text(let words):
                        MarkdownText(markdown: words)
                    case .conflict(let first, let second):
                        VStack(spacing: Tokens.space2) {
                            side(first, isFirst: true)
                            side(second, isFirst: false)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Where the note's own title and text stand: nothing moves once
            // it is answered.
            .padding(.horizontal, KoreLayout.margin)
            .padding(.top, Tokens.space3)
            .padding(.bottom, Tokens.space5)
        }
        .background(Color(token: Tokens.surfaceApp))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ConflictCard(title: "Edited on two devices at once", message: failure ?? ConflictMarkers.ask(places: ConflictMarkers.blockCount(text)), failed: failure != nil) {
                choice("Keep first", .ours)
                choice("Keep second", .theirs)
                choice("Keep both", .both)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("note-conflict")
    }

    private func side(_ side: ConflictMarkers.Side, isFirst: Bool) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space1) {
            Text(ConflictMarkers.name(of: side, first: isFirst))
                .font(.kore(.secondary))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .lineLimit(1)
            if side.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Nothing here").font(.kore(.row)).foregroundStyle(Color(token: Tokens.textSecondary))
            } else {
                MarkdownText(markdown: side.text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Tokens.space4)
        .padding(.vertical, Tokens.space3)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
        .accessibilityElement(children: .contain)
    }

    private func choice(_ title: String, _ keep: ConflictMarkers.Keep) -> some View {
        KorePill(title: title, kind: .soft, fullWidth: true) { resolve(keep) }
            .disabled(busy)
            .accessibilityIdentifier("conflict-keep-\(keep)")
    }

    private func resolve(_ keep: ConflictMarkers.Keep) {
        guard !busy else { return }
        busy = true
        failure = nil
        let vault = store.vault, path = path, shown = text
        Task {
            do {
                resolved(try await Task.detached(priority: .userInitiated) { try vault.answer(keep, in: path, shown: shown) }.value)
            } catch {
                failure = "Couldn’t save your choice: \(error.localizedDescription)"
            }
            busy = false
        }
    }
}

/// The page of a note edited on two devices at once: the question while the
/// file holds both versions, `content` once it is answered, with Undo.
struct AsksWhichVersion: ViewModifier {
    let path: String
    /// What the page is called when its text has no title of its own.
    let title: String
    let chrome: NoteChromeModel
    @Environment(VaultStore.self) private var store
    /// The file's text while it carries conflict markers.
    @State private var conflicted: String?
    @State private var answered: ConflictAnswer?
    /// Seconds the notice with Undo stays. A flow that types before it taps
    /// Undo asks for more (`-KoreNoticeStay`): a slow Mac needs longer.
    private static let noticeStay = UserDefaults.standard.object(forKey: "KoreNoticeStay") == nil ? 6 : UserDefaults.standard.double(forKey: "KoreNoticeStay")

    func body(content: Content) -> some View {
        let asks = store.conflicts.contains { $0.path == path }
        // One container, not a Group: a Group hands the notice below to each
        // branch, and the page that fades out took the other's Undo with it.
        ZStack {
            if let conflicted {
                ConflictNoteView(text: conflicted, title: title, path: path) { answer in
                    guard let answer else { return reload() }
                    store.noteChangedOnDisk(path)
                    withAnimation(.koreSnappy) {
                        self.conflicted = nil
                        answered = answer
                    }
                }
            } else {
                content
            }
        }
        .task(id: "\(path)|\(asks)|\(store.revision)") {
            // The list learns of an Undo a moment after this page.
            guard asks || conflicted != nil else { return }
            let found = await textThatAsks()
            guard !Task.isCancelled, found != conflicted else { return }
            conflicted = found
        }
        .overlay(alignment: .bottom) {
            if let answered {
                GlassToast(text: ConflictMarkers.kept(answered.keep), icon: "CheckCircle", action: ("Undo", { undo(answered) }))
                    .id(answered.id)
                    .task(id: answered.id) {
                        guard (try? await Task.sleep(for: .seconds(Self.noticeStay))) != nil else { return }
                        withAnimation(.koreSnappy) { if self.answered == answered { self.answered = nil } }
                    }
            }
        }
    }

    /// The file's text while it asks, read off the main thread.
    private func textThatAsks() async -> String? {
        let vault = store.vault, path = path
        return await Task.detached(priority: .userInitiated) { () -> String? in
            guard let text = try? vault.read(path), ConflictMarkers.present(in: text) else { return nil }
            return text
        }.value
    }

    private func reload() {
        Task { conflicted = await textThatAsks() }
    }

    /// Both versions back, with what was written in the note since: the last
    /// words typed reach the file first.
    private func undo(_ answer: ConflictAnswer) {
        withAnimation(.koreSnappy) { answered = nil }
        chrome.saveNow()
        let vault = store.vault, path = path
        Task {
            await chrome.written()
            do {
                try await Task.detached(priority: .userInitiated) { try vault.undo(answer, in: path) }.value
                store.noteChangedOnDisk(path)
                let found = await textThatAsks()
                withAnimation(.koreSnappy) { conflicted = found }
            } catch {
                Operations.shared.fail("Couldn’t undo your choice", error.localizedDescription)
            }
        }
    }
}
