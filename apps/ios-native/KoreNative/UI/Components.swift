import SwiftUI

// Shared pieces, so every screen speaks the same language: Kore's tokens and
// icons on Apple's own materials and motion (Liquid Glass, springs).

/// One of Kore's own icons: the Solar linear glyphs the Tauri app draws
/// (`Resources/Icons.xcassets`, written by `scripts/generate-icons.mjs`),
/// tinted by the foreground style. SF Symbols stay only where the system
/// draws its own control (the search tab, Shortcuts).
struct KoreIcon: View {
    let name: String
    var size: CGFloat = 22

    var body: some View {
        Image(Self.asset(name, size: size))
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// The variant whose grid stroke draws near 1.5 pt at `size`.
    static func asset(_ name: String, size: CGFloat) -> String {
        size < 20 ? "\(name)-s" : size > 30 ? "\(name)-l" : name
    }
}

extension UIImage {
    /// A Kore icon for UIKit and the editor's drawing, `size` points square,
    /// as a template image so the tint colours it.
    /// Drawn once per name and size: the editor asks for a checkbox on
    /// every line it draws.
    static func kore(_ name: String, size: CGFloat) -> UIImage? {
        let key = "\(name)@\(size)" as NSString
        if let cached = koreCache.object(forKey: key) { return cached }
        guard let vector = UIImage(named: KoreIcon.asset(name, size: size)) else { return nil }
        let box = CGSize(width: size, height: size)
        let image = UIGraphicsImageRenderer(size: box, format: .preferred())
            .image { _ in vector.draw(in: CGRect(origin: .zero, size: box)) }
            .withRenderingMode(.alwaysTemplate)
        koreCache.setObject(image, forKey: key)
        return image
    }
}

private let koreCache = NSCache<NSString, UIImage>()

extension View {
    /// A quick spring pop when `trigger` changes: the bounce SF Symbols get
    /// from `symbolEffect`, for Kore's own icons.
    func pop<T: Equatable>(on trigger: T) -> some View {
        keyframeAnimator(initialValue: 1.0, trigger: trigger) { view, scale in
            view.scaleEffect(scale)
        } keyframes: { _ in
            SpringKeyframe(1.18, duration: 0.12, spring: .snappy)
            SpringKeyframe(1.0, duration: 0.28, spring: .bouncy)
        }
    }
}

/// A transient message on Liquid Glass at the bottom of the screen, with an
/// optional action (Undo). The way Apple's own apps confirm an action.
struct GlassToast: View {
    let text: String
    /// A Kore icon name (`KoreIcon`).
    var icon: String? = nil
    var action: (label: String, run: () -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Tokens.space2) {
            if let icon {
                KoreIcon(name: icon, size: 18)
                    .foregroundStyle(Color(token: Tokens.accent))
                    .pop(on: text)
            }
            Text(text)
                .font(.inter(14, .medium))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(2)
            if let action {
                Button(action.label, action: action.run)
                    .font(.inter(14, .semibold))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(.leading, Tokens.space4)
        .padding(.trailing, action == nil ? Tokens.space4 : Tokens.space2)
        .frame(minHeight: 48)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, Tokens.space4)
        .padding(.bottom, Tokens.space3)
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.92, anchor: .bottom)))
    }
}

/// An empty screen: Apple's ContentUnavailableView in Kore's type and inks.
struct EmptyState: View {
    let title: String
    /// A Kore icon name (`KoreIcon`).
    let icon: String
    var message: String? = nil

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
                    .font(.inter(17, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
            } icon: {
                KoreIcon(name: icon, size: 40)
                    .foregroundStyle(Color(token: Tokens.accent))
            }
        } description: {
            if let message {
                Text(message)
                    .font(.inter(14))
                    .foregroundStyle(Color(token: Tokens.textMuted))
            }
        }
    }
}

/// A note row that opens the note, grows into it (zoom transition) and,
/// on a long press, shows the note itself with quick actions.
struct NoteRowButton: View {
    let note: NoteSummary
    let zoom: Namespace.ID
    let open: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        Button {
            Perf.shared.begin("note_open")
            open(note)
        } label: {
            NoteRow(note: note)
        }
        .buttonStyle(RowPressStyle())
        .matchedTransitionSource(id: note.id, in: zoom)
        .contextMenu {
            Button {
                Perf.shared.begin("note_open")
                open(note)
            } label: { Label("Open", image: "ExternalLink") }
            Button {
                Task { await store.setPinned(!note.pinned, note: note) }
            } label: { Label(note.pinned ? "Unpin" : "Pin", image: note.pinned ? "PinOff" : "Pin") }
            NoteActions(note: note)
                .environment(store)
        } preview: {
            // The preview is hosted outside this view's environment: without
            // passing the store in, a long press crashed the app.
            NotePreview(note: note)
                .environment(store)
        }
        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.space1, bottom: 0, trailing: Tokens.space1))
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: Tokens.surface))
    }
}

/// What you can do with a note from anywhere: the long-press menu on a row
/// and the ••• menu on the note page share these.
struct NoteActions: View {
    let note: NoteSummary
    @Environment(VaultStore.self) private var store

    var body: some View {
        Button {
            UIPasteboard.general.string = "[[\(((note.path as NSString).lastPathComponent as NSString).deletingPathExtension)]]"
        } label: { Label("Copy Link", image: "Link") }
        ShareLink(item: store.vault.url(for: note.path)) {
            Label("Share", image: "Share")
        }
    }
}

/// The long-press preview: the note's first lines as a page, read from disk.
struct NotePreview: View {
    let note: NoteSummary
    @Environment(VaultStore.self) private var store

    var body: some View {
        let body = (try? store.vault.read(note.path)).map { String(NoteText.splitFrontmatter(String($0.prefix(1200))).1) } ?? note.preview
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Text(note.displayTitle)
                .font(.inter(22, .bold))
                .kerning(-0.02 * 22)
                .foregroundStyle(Color(token: Tokens.text))
            Text(Self.readable(body, title: note.title))
                .lineSpacing(4)
                .lineLimit(16)
        }
        .padding(Tokens.space5)
        // Hugs a short note instead of a fixed card with an empty half.
        .frame(width: 340, alignment: .topLeading)
        .background(Color(token: Tokens.surface))
    }

    /// Markdown marks off, the title line dropped (it is already above).
    /// Headings keep their weight and full ink so the page has a shape.
    private static func readable(_ markdown: String, title: String) -> AttributedString {
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> (text: String, heading: Bool) in
                var s = String(line)
                for prefix in ["### ", "## ", "# "] where s.hasPrefix(prefix) {
                    return (TaskText.plain(String(s.dropFirst(prefix.count))), true)
                }
                for prefix in ["- [ ] ", "- [x] ", "- ", "> "] where s.hasPrefix(prefix) {
                    s = (prefix.hasPrefix("- [") ? (prefix == "- [x] " ? "✓ " : "○ ") : prefix == "- " ? "• " : "") + s.dropFirst(prefix.count)
                    break
                }
                return (TaskText.plain(s), false)
            }
            .drop(while: { $0.text.trimmingCharacters(in: .whitespaces).isEmpty || $0.text == title })
        var out = AttributedString()
        for (i, line) in lines.enumerated() {
            var part = AttributedString((i == 0 ? "" : "\n") + line.text)
            part.font = .inter(15, line.heading ? .semibold : .regular)
            part.foregroundColor = Color(token: line.heading ? Tokens.text : Tokens.textSecondary)
            out += part
        }
        return out
    }
}

extension View {
    /// Kore's list: inset rounded groups on the app surface, no separators,
    /// space between groups (Craft, not the system's grey table).
    func koreList() -> some View {
        listStyle(.insetGrouped)
            .listSectionSpacing(Tokens.space4)
            .scrollContentBackground(.hidden)
            .background(Color(token: Tokens.surfaceApp))
    }
}
