import SwiftUI

/// A note edited on two devices at once: while its file holds both versions,
/// the question covers the editor, which stays mounted under it.
struct AsksWhichVersion: ViewModifier {
    /// Where the editor stands.
    enum Host {
        /// A page of its own, under the pane's corner buttons.
        case page
        /// A small page with nothing in its corner.
        case peek
        /// A day among others, as tall as its text: the stream scrolls, not the day.
        case stream
    }

    let path: String
    /// What the note is called when its text has no title of its own.
    let title: String
    let handle: EditorHandle
    var host = Host.page
    @Environment(VaultStore.self) private var store
    @State private var source: String?

    func body(content: Content) -> some View {
        let asks = store.conflicts.contains { $0.path == path }
        ZStack(alignment: .top) {
            content.opacity(host == .stream && source != nil ? 0 : 1)
            if let source {
                ConflictNotePage(source: source, path: path, title: title, handle: handle, host: host) { settled in
                    if settled { self.source = nil } else { reload() }
                }
            }
        }
        .task(id: "\(path)#\(asks)#\(store.revision)") {
            guard asks || source != nil else { return }
            let found = await textThatAsks()
            guard !Task.isCancelled else { return }
            source = found
        }
    }

    /// The file's text while it asks, read off the main thread.
    private func textThatAsks() async -> String? {
        let (vault, path) = (store.vault, path)
        let text = await Task.detached(priority: .userInitiated) { try? vault.read(path) }.value
        return text.flatMap { ConflictMarkers.present(in: $0) ? $0 : nil }
    }

    private func reload() { Task { source = await textThatAsks() } }
}

/// The question: the text as it reads, the two versions of each place side by
/// side, and one choice for all of them. The answer is a typed edit, so ⌘Z
/// takes it back like any other; the notice's Undo puts the two versions back
/// and keeps what was written since.
private struct ConflictNotePage: View {
    let source: String
    let path: String
    let title: String
    let handle: EditorHandle
    let host: AsksWhichVersion.Host
    /// Called with true once answered, with false when the note no longer
    /// asks what is on screen.
    let answered: (Bool) -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @State private var narrow = false

    var body: some View {
        VStack(spacing: 0) {
            bar(places: ConflictMarkers.blockCount(source))
            if host == .stream {
                note(source)
            } else {
                PageScroll { note(source) }
                    .scrollIndicators(.never)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: host == .stream ? nil : .infinity)
        .background(MacTokens.surface)
        .onGeometryChange(for: Bool.self) { $0.size.width < 560 } action: { narrow = $0 }
        // The keys go nowhere the page hides.
        .onAppear { handle.resignFocus() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("note-conflict")
    }

    /// The bar clears the pane's corner where there is one.
    private var trailing: CGFloat {
        host == .page && !visibility.split ? PaneCorner.room(for: .note(path)) : MacTokens.space6
    }

    private func bar(places: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: MacTokens.space2) {
                ask(places).fixedSize()
                Spacer(minLength: MacTokens.space4)
                choices
            }
            VStack(alignment: .leading, spacing: MacTokens.space3) {
                ask(places).fixedSize(horizontal: false, vertical: true)
                choices
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, MacTokens.pageGutter)
        .padding(.trailing, trailing)
        .padding(.vertical, MacTokens.space3)
    }

    private func ask(_ places: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Edited on two devices at once").font(MacTokens.headline).foregroundStyle(MacTokens.text)
            Text(ConflictMarkers.ask(places: places)).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
        }
    }

    private var choices: some View {
        HStack(spacing: MacTokens.space2) {
            choice("Keep first", .ours)
            choice("Keep second", .theirs)
            choice("Keep both", .both)
        }
    }

    private func choice(_ title: String, _ keep: ConflictMarkers.Keep) -> some View {
        SettingsButton(title: title, kind: .soft) { resolve(keep) }
            .accessibilityIdentifier("conflict-keep-\(keep)")
    }

    // MARK: The note

    private func note(_ source: String) -> some View {
        let page = ConflictMarkers.page(source)
        // A private note's pictures are not asked for from here either.
        let embeds = !NoteText.isPrivate(source)
        return VStack(alignment: .leading, spacing: MacTokens.space4) {
            Text(page.title ?? title)
                .font(MacTokens.font(MacTokens.text2xl, .semibold))
                .foregroundStyle(MacTokens.text)
                .textSelection(.enabled)
            ForEach(Array(page.segments.enumerated()), id: \.offset) { _, segment in
                switch segment {
                case .text(let words):
                    MacMarkdownText(markdown: words, size: MacMarkdownStyler.bodySize, embeds: embeds)
                case .conflict(let first, let second):
                    let layout = narrow ? AnyLayout(VStackLayout(spacing: MacTokens.space2)) : AnyLayout(HStackLayout(alignment: .top, spacing: MacTokens.space2))
                    layout {
                        side(first, isFirst: true, embeds: embeds)
                        side(second, isFirst: false, embeds: embeds)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: MacTokens.readingWidth, alignment: .leading)
        .padding(.horizontal, MacTokens.pageGutter)
        .padding(.top, MacTokens.space5)
        .padding(.bottom, MacTokens.space12)
        .frame(maxWidth: .infinity)
    }

    private func side(_ side: ConflictMarkers.Side, isFirst: Bool, embeds: Bool) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            Text(ConflictMarkers.name(of: side, first: isFirst))
                .font(MacTokens.meta)
                .foregroundStyle(MacTokens.textSecondary)
                .lineLimit(1)
            if side.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Nothing here").font(MacTokens.font(MacMarkdownStyler.bodySize)).foregroundStyle(MacTokens.textSecondary)
            } else {
                MacMarkdownText(markdown: side.text, size: MacMarkdownStyler.bodySize, embeds: embeds)
            }
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, MacTokens.space3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        .accessibilityElement(children: .contain)
    }

    // MARK: The answer

    private func resolve(_ keep: ConflictMarkers.Keep) {
        var answer: ConflictAnswer?
        handle.rewrite { text in
            answer = ConflictAnswer(keep, in: text, shown: source)
            return answer?.after ?? text
        }
        guard let answer else { return answered(false) }
        answered(true)
        handle.focus()
        let (handle, session, store, path) = (handle, session, store, path)
        session.notify(ConflictMarkers.kept(keep)) {
            guard handle.session == nil else { return handle.rewrite(answer.undone) }
            // Its page is closed: the file itself.
            do {
                try store.vault.undo(answer, in: path)
                store.noteChangedOnDisk(path)
            } catch {
                session.notify("Couldn’t undo your choice: \(error.localizedDescription)", failed: true)
            }
        }
    }
}
