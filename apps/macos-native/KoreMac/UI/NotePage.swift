import SwiftUI

/// A note: its folder path, its title when the text does not open with one,
/// and the live editor. The inspector beside it shows the note's details.
struct NotePage: View {
    let path: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var opensWithTitle = true

    var body: some View {
        MacEditor(path: path, vault: store.vault, focus: false,
                  header: NoteHeader(path: path, title: opensWithTitle ? nil : summary.displayTitle)
                    .environment(session),
                  onLink: { session.openLink($0) },
                  onSaved: { store.didSave(path: path, text: $0); session.liveText = $0 },
                  onText: { text in
                      session.livePath = path
                      session.liveText = text
                      let opens = NotePage.opensWithHeading(text)
                      if opens != opensWithTitle { opensWithTitle = opens }
                  })
            .navigationTitle(summary.displayTitle)
    }

    private var summary: NoteSummary {
        store.notes.first { $0.path == path }
            ?? NoteSummary(path: path, title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, preview: "", modified: Date(), folder: (path as NSString).deletingLastPathComponent)
    }

    /// The text's first line after the frontmatter is a `# ` heading.
    static func opensWithHeading(_ text: String) -> Bool {
        let (_, body) = NoteText.splitFrontmatter(text)
        let first = body.drop { $0 == "\n" || $0 == "\r" }.prefix { $0 != "\n" }
        return first.hasPrefix("# ")
    }
}

/// The note's breadcrumb (its folders, each a link), and the inline title for
/// a note whose text has no `# ` line (#872: the name is the file's).
struct NoteHeader: View {
    let path: String
    let title: String?
    @Environment(MacSession.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            let folders = (path as NSString).deletingLastPathComponent.split(separator: "/").map(String.init)
            if !folders.isEmpty {
                HStack(spacing: MacTokens.space1) {
                    ForEach(Array(folders.enumerated()), id: \.offset) { i, name in
                        if i > 0 { KoreIcon(name: "ChevronRight", size: 12).foregroundStyle(MacTokens.textMuted) }
                        Button(name) { session.go(.folder(folders[...i].joined(separator: "/"))) }
                            .buttonStyle(.plain)
                            .font(MacTokens.font(MacTokens.textXs))
                            .foregroundStyle(MacTokens.textMuted)
                    }
                }
            }
            if let title {
                Text(title)
                    .font(MacTokens.font(MacTokens.textSubject, .semibold))
                    .kerning(-0.02 * MacTokens.textSubject)
                    .foregroundStyle(MacTokens.text)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
