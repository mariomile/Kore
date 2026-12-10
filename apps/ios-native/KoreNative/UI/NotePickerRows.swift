import SwiftUI
import UIKit

/// How a note reads in the editor's pickers (the `[[` and `@` chips and the
/// Link sheet), as the Tauri app's `note-picker-row.tsx`: the type's icon,
/// the title, and a second line with the type and the folder
/// (`Person · CRM › People`), so two notes with one name read apart.
enum NotePickerRows {
    /// The folders a note sits in, outermost first; none at the vault root
    /// or in the plain `notes/` folder (core's `noteFolderCrumbs`).
    static func crumbs(_ path: String) -> [String] {
        let segments = path.split(separator: "/").dropLast().map(String.init)
        if segments.isEmpty || segments == ["notes"] { return [] }
        return segments
    }

    /// At most `max` crumbs: the first, an ellipsis, then the last ones
    /// (core's `foldCrumbs`).
    static func fold(_ crumbs: [String], max: Int = 3) -> [String] {
        guard crumbs.count > max else { return crumbs }
        return [crumbs[0], "…"] + crumbs.suffix(max - 1)
    }

    /// The row's second line; nil for a root note with no type, which
    /// keeps a one-line row.
    static func detail(path: String, typeName: String?) -> String? {
        var parts: [String] = []
        if let typeName { parts.append(typeName) }
        let folded = fold(crumbs(path))
        if !folded.isEmpty { parts.append(folded.joined(separator: " › ")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The web address a query names, or nil when it reads as a search: one
    /// word with a scheme, a `www.` prefix or a dotted domain (a bare domain
    /// gets `https://`). Spaces always mean a search (core's `urlFromQuery`).
    static func url(fromQuery query: String) -> String? {
        let value = query.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty, value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        if value.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:\S+$"#, options: .regularExpression) != nil,
           value.range(of: #"^[A-Za-z]:\\"#, options: .regularExpression) == nil { return value }
        let domain = #"^(?:www\.)?[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)*\.\p{L}{2,}(?:[/:?#]\S*)?$"#
        return value.range(of: domain, options: .regularExpression) != nil ? "https://" + value : nil
    }

    /// The wikilink that puts `text` on a picked note: `[[stem|text]]`, or
    /// just `[[stem]]` when the text already reads as the note's name.
    /// Characters a wikilink cannot hold leave the label, never the target.
    static func wikiLink(stem: String, title: String, text: String) -> String {
        let label = text.replacingOccurrences(of: #"[\[\]|\n\\]"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        func key(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }
        if label.isEmpty || key(label) == key(stem) || key(label) == key(title) { return "[[\(stem)]]" }
        return "[[\(stem)|\(label)]]"
    }

    /// The Markdown link a picked web address makes of `text`.
    static func webLink(url: String, text: String) -> String {
        "[\(text.replacingOccurrences(of: "]", with: ""))](\(url))"
    }

    /// The type's glyph as an image for UIKit (an emoji or a Kore symbol);
    /// nil for a type with no icon, which keeps the note glyph.
    @MainActor
    static func image(for type: NoteType?, size: CGFloat) -> UIImage? {
        if let symbol = type?.symbol { return UIImage.kore(symbol, size: size) }
        guard let emoji = type?.glyph else { return nil }
        let font = UIFont.systemFont(ofSize: size * 0.85)
        let box = CGSize(width: size, height: size)
        return UIGraphicsImageRenderer(size: box).image { _ in
            let text = NSAttributedString(string: emoji, attributes: [.font: font])
            let bounds = text.size()
            text.draw(at: CGPoint(x: (box.width - bounds.width) / 2, y: (box.height - bounds.height) / 2))
        }.withRenderingMode(.alwaysOriginal)
    }
}

/// The type's icon, or the note glyph, muted like every list glyph.
struct NotePickerIcon: View {
    let type: NoteType?
    var size: CGFloat = 20

    var body: some View {
        if let glyph = type?.glyph {
            Text(glyph).font(.system(size: size * 0.85)).frame(width: size, height: size)
        } else {
            KoreIcon(name: type?.symbol ?? "Note", size: size).foregroundStyle(Color(token: Tokens.textMuted))
        }
    }
}

/// Craft's "select, then Link": the selected words become a link to a note
/// (`[[Note|words]]`) or a web page (`[words](url)`).
struct LinkSelectionSheet: View {
    let selection: String
    let search: (String) -> [NoteSummary]
    let typeOf: (String) -> NoteType?
    let pickNote: (NoteSummary) -> Void
    let pickURL: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query: String
    @FocusState private var focused: Bool

    init(selection: String, search: @escaping (String) -> [NoteSummary], typeOf: @escaping (String) -> NoteType?,
         pickNote: @escaping (NoteSummary) -> Void, pickURL: @escaping (String) -> Void) {
        self.selection = selection
        self.search = search
        self.typeOf = typeOf
        self.pickNote = pickNote
        self.pickURL = pickURL
        _query = State(initialValue: selection)
    }

    var body: some View {
        let url = NotePickerRows.url(fromQuery: query)
        let notes = search(query)
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: Tokens.space1) {
                    if let url {
                        row(icon: AnyView(KoreIcon(name: "Link", size: 20).foregroundStyle(Color(token: Tokens.textMuted))),
                            title: "Link to web page", detail: url, id: "link-web") {
                            pickURL(url)
                            dismiss()
                        }
                    }
                    ForEach(notes) { note in
                        let type = typeOf(note.path)
                        row(icon: AnyView(NotePickerIcon(type: type)), title: note.displayTitle,
                            detail: NotePickerRows.detail(path: note.path, typeName: type?.name), id: "link-note-\(note.title)") {
                            pickNote(note)
                            dismiss()
                        }
                    }
                    if url == nil, notes.isEmpty {
                        Text("No notes match. Paste a link to point at a web page.")
                            .font(.inter(15)).foregroundStyle(Color(token: Tokens.textMuted))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Tokens.space4)
                    }
                }
                .padding(.horizontal, Tokens.space3)
                .padding(.top, Tokens.space2)
            }
            .safeAreaInset(edge: .top) {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "Search", size: 18).foregroundStyle(Color(token: Tokens.textMuted))
                    TextField("Search notes or paste a link", text: $query)
                        .font(.inter(16))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($focused)
                        .accessibilityIdentifier("link-search")
                    if !query.isEmpty {
                        Button { query = "" } label: { KoreIcon(name: "Close", size: 16) }
                            .foregroundStyle(Color(token: Tokens.textMuted))
                            .frame(width: 44, height: 44)
                            .accessibilityLabel("Clear")
                    }
                }
                .padding(.leading, Tokens.space3)
                .frame(minHeight: 44)
                .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
                .padding(.horizontal, Tokens.space3)
                .padding(.bottom, Tokens.space1)
                .background(Color(token: Tokens.surfaceApp))
            }
            .background(Color(token: Tokens.surfaceApp))
            .navigationTitle("Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { focused = true }
    }

    private func row(icon: AnyView, title: String, detail: String?, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.space3) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    if let detail {
                        Text(detail).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: 52)
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(PickerRowStyle())
        .accessibilityIdentifier(id)
    }
}

/// A rounded row whose press is a step in the surface ramp.
private struct PickerRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 14).fill(configuration.isPressed ? Color(token: Tokens.surfaceActive) : .clear))
    }
}
