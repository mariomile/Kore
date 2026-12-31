import SwiftUI

/// What a page about one note is called: "Around “Offline first”", then how
/// many notes it shows.
struct AboutNote: Equatable {
    let title: String
    let count: String?

    @MainActor init(lead: String, path: String, in store: VaultStore, count: String?) {
        title = "\(lead) “\(store.note(at: path)?.displayTitle ?? NoteNaming.stem(path))”"
        self.count = count
    }

    /// Up to the split pane's bar (PaneRoot), which says it for the page.
    struct Key: PreferenceKey {
        static let defaultValue: AboutNote? = nil
        static func reduce(value: inout AboutNote?, nextValue: () -> AboutNote?) { value = value ?? nextValue() }
    }
}

/// A page about one note, its title said once: on the split pane's bar when
/// it has one, else on the page's own top line.
struct AboutNotePage<Content: View>: View {
    let about: AboutNote
    @ViewBuilder let content: () -> Content
    @Environment(\.pageVisibility) private var visibility

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            if !visibility.split {
                AboutNoteTitle(about: about)
                    .frame(minHeight: 32)
                    .clearsWindowControls()
                    .padding(.leading, NotesTable.inset)
                    .padding(.trailing, PaneCorner.room)
            }
            content()
        }
        .padding(.top, visibility.split ? MacTokens.space1 : MacTokens.space3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .preference(key: AboutNote.Key.self, value: about)
    }
}

/// A long note name gives way, never the count.
struct AboutNoteTitle: View {
    let about: AboutNote
    var ink = MacTokens.text

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
            Text(about.title).font(MacTokens.headline).foregroundStyle(ink)
                .truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            if let count = about.count {
                Text(count).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).monospacedDigit().fixedSize()
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
