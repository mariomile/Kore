import SwiftUI

/// A row's note beside its table, to read and write in while the arrows walk
/// the rows: Close and Open on top, then the note's title, its properties and
/// its live editor.
struct CollectionPeek: View {
    let path: String
    let close: () -> Void
    let open: () -> Void
    @State private var arrived = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                RoundIconButton(icon: "Close", help: "Close  Esc", action: close)
                Spacer(minLength: 0)
                RoundIconButton(icon: "Maximize", help: "Open the note  ⌘↩", action: open)
            }
            .padding(.horizontal, MacTokens.space2)
            .padding(.top, MacTokens.space2)
            PeekedNote(path: path).id(path)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MacTokens.surface)
        .clipShape(card)
        .decoration(card.strokeBorder(MacTokens.border))
        .padding([.trailing, .bottom], MacTokens.space2)
        // The table makes room at once; only the card travels.
        .opacity(arrived ? 1 : 0)
        .offset(x: arrived || MacTokens.reduceMotion ? 0 : 18)
        .onAppear { withAnimation(MacTokens.arrive) { arrived = true } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("type.peek")
    }

    private var card: RoundedRectangle { RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous) }
}

/// One note in the peek: its editor, with its properties where the note's own
/// page has them.
private struct PeekedNote: View {
    let path: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var handle = EditorHandle()
    @State private var opensWithTitle = true
    /// The note's frontmatter, for its properties.
    @State private var head = ""

    var body: some View {
        let title = store.note(at: path)?.displayTitle ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        MacEditor(path: path, vault: store.vault, focus: false,
                  header: VStack(alignment: .leading, spacing: MacTokens.space3) {
                      if !opensWithTitle {
                          NoteTitleField(path: path, title: title)
                          properties
                      }
                  }
                  .environment(session).environment(store),
                  titleAccessory: opensWithTitle ? AnyView(properties.environment(session).environment(store)) : nil,
                  onLink: { session.openLink($0) },
                  onSaved: { store.didSave(path: path, text: $0) },
                  onText: read,
                  onTitle: { opensWithTitle = $0 },
                  handle: handle,
                  types: store.types,
                  onCreated: { store.noteChangedOnDisk($0) })
            // The editor's first text lands while the view is being made, when
            // SwiftUI drops state changes: read the head once here as well.
            .onAppear {
                guard let text = try? store.vault.read(path) else { return }
                read(text)
                opensWithTitle = MacMarkdownStyler.titleLine(text as NSString) != nil
            }
    }

    private var properties: some View {
        NoteProperties(path: path, text: head, handle: handle, reveal: false, holdsRoom: false)
    }

    private func read(_ text: String) {
        let next = MacSession.head(of: text)
        if next != head { head = next }
    }
}
