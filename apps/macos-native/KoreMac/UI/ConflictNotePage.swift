import SwiftUI

/// A note edited on two devices at once, over its editor: the text as it
/// reads, the two versions of each place side by side, and one choice for all
/// of them. The answer is a typed edit, so ⌘Z takes it back like any other;
/// the notice's Undo puts the two versions back and keeps what was written since.
struct ConflictNotePage: View {
    let path: String
    let handle: EditorHandle
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @State private var source: String?
    @State private var narrow = false

    var body: some View {
        Group {
            if let source {
                VStack(spacing: 0) {
                    bar(places: ConflictMarkers.blockCount(source))
                    PageScroll { note(source) }
                        .scrollIndicators(.never)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MacTokens.surface)
                .onGeometryChange(for: Bool.self) { $0.size.width < 560 } action: { narrow = $0 }
                // The keys go nowhere the page hides.
                .onAppear { handle.resignFocus() }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("note-conflict")
            }
        }
        .task(id: "\(path)#\(store.revision)") {
            let (vault, path) = (store.vault, path)
            let text = await Task.detached(priority: .userInitiated) { try? vault.read(path) }.value
            guard !Task.isCancelled else { return }
            source = text.flatMap { ConflictMarkers.present(in: $0) ? $0 : nil }
        }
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
        .padding(.trailing, visibility.split ? MacTokens.space6 : PaneCorner.room(for: .note(path)))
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
            Text(page.title ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension)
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
        var before = "", fixed = ""
        handle.rewrite { text in
            before = text
            fixed = ConflictMarkers.resolve(text, keep: keep)
            return fixed
        }
        // A second click while the first is being saved.
        guard fixed != before else { return }
        let (handle, store, path) = (handle, store, path)
        session.notify(ConflictMarkers.kept(keep)) { [before, fixed] in
            guard handle.session == nil else { return handle.rewrite { ConflictMarkers.putBack(before, over: fixed, now: $0) } }
            // Its page is closed: the file itself.
            _ = try? store.vault.save(before, to: path, base: fixed)
            store.noteChangedOnDisk(path)
        }
    }
}
