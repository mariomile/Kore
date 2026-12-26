import SwiftUI

/// A Kore list row: the title with the day on the right, then what the note
/// is and its opening line.
struct NoteRow: View {
    let note: NoteSummary
    /// The words searched, marked in the title and the preview.
    var words: [String] = []
    /// The note's type, named before the opening line.
    var type: NoteType? = nil
    /// The note's folder, shown only when another row shares its name (#872).
    var folderHint: String? = nil
    /// Where the note lives and what it is (`Active · Project`), as its own
    /// line: global search reads every row on its own this way. With it, the
    /// opening line shows only when the words searched are in it and not
    /// already in the title. Empty for a root note with no type: no line, the
    /// same rule for its opening line.
    var place: String? = nil
    /// The label of the group of days it is in, which already says some of it.
    var group: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                Text(marked(note.displayTitle))
                    .font(.kore(.row, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                if let folderHint {
                    // Never squeezed out by a long title, never longer than ~112 pt (Kore's max-w-28).
                    Text(folderHint.count > 18 ? folderHint.prefix(17) + "…" : folderHint)
                        .font(.kore(.meta))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityLabel("in \(folderHint)")
                }
                if note.pinned, group != DayGroups.pinned {
                    KoreIcon(name: "Pin", size: 14)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                }
                Spacer(minLength: Tokens.space2)
                RowDate(date: note.modified, group: group)
            }
            if let place, !place.isEmpty {
                Text(place)
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            let shown = opening
            if type != nil || !shown.isEmpty {
                HStack(spacing: Tokens.space2) {
                    if let type { RowKind(name: type.name, icon: type.symbol ?? "Note", glyph: type.glyph).accessibilityLabel("Type \(type.name)") }
                    if words.isEmpty {
                        MetaLine(line: shown, size: Tokens.role(.secondary).pointSize)
                    } else {
                        Text(marked(shown)).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                }
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Tokens.rowMinHeight, alignment: .leading)
        .padding(.horizontal, Tokens.cardPadding)
        .padding(.vertical, Tokens.space3)
        .contentShape(Rectangle())
    }

    /// The opening line without its tags. A list row always shows it; a row
    /// with its place only when it says the words searched and the title
    /// doesn't. A search opens it near the first of them.
    private var opening: String {
        let line = PreviewLine.withoutTags(note.preview)
        guard !words.isEmpty || place != nil else { return line }
        if place != nil, SearchHelp.marks(in: line, words: words).isEmpty || !SearchHelp.marks(in: note.displayTitle, words: words).isEmpty { return "" }
        return SearchHelp.opening(of: line, words: words)
    }

    /// The words searched, on the accent's soft tone.
    private func marked(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        for found in SearchHelp.marks(in: text, words: words) {
            guard let range = Range<AttributedString.Index>(found, in: out) else { continue }
            out[range].backgroundColor = Color(token: Tokens.accentSoft)
            out[range].foregroundColor = Color(token: Tokens.text)
        }
        return out
    }
}

/// A file among the notes: its name with the day on the right, then what
/// kind it is and where it lives.
struct FileRow: View {
    let file: VaultFile
    var group: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                Text(file.name).font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                Spacer(minLength: Tokens.space2)
                RowDate(date: file.modified, group: group)
            }
            HStack(spacing: Tokens.space2) {
                RowKind(name: file.kind.noun.prefix(1).uppercased() + file.kind.noun.dropFirst(), icon: file.kind.icon)
                Text([file.folder.isEmpty ? nil : FolderTree.breadcrumb(file.folder), file.bytes.formatted(.byteCount(style: .file))].compactMap(\.self).joined(separator: ", "))
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .truncationMode(.head)
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: Tokens.rowMinHeight, alignment: .leading)
        .padding(.horizontal, Tokens.cardPadding)
        .padding(.vertical, Tokens.space3)
        .contentShape(Rectangle())
    }
}

/// When a row last changed; under Yesterday, which says the day, the hour,
/// and under Last 7 days the date.
private struct RowDate: View {
    let date: Date
    let group: String?

    var body: some View {
        Text(said)
            .font(.kore(.meta))
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
    }

    private var said: String {
        switch group {
        case DayGroups.yesterday: DatePrefs.time(date)
        case DayGroups.lastDays: DatePrefs.shortDate(date)
        default: date.koreShort
        }
    }
}

/// What a row's note or file is: its small icon and the name.
private struct RowKind: View {
    let name: String
    let icon: String
    var glyph: String? = nil

    var body: some View {
        HStack(spacing: Tokens.space1) {
            if let glyph {
                Text(glyph).font(.kore(.meta))
            } else {
                KoreIcon(name: icon, size: 14).foregroundStyle(Color(token: Tokens.textSecondary))
            }
            Text(name).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.text))
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}
