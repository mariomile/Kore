import SwiftUI

/// Markdown for chat, canvas cards and read-only notes.
struct MacMarkdownText: View {
    let markdown: String
    /// The body size: the chat's setting, or a preview's own.
    var size = MacAppearance.chatSize
    /// The running text's ink; headings stay in the full one.
    var ink = MacTokens.text
    /// Off where a press on the words belongs to what they sit on (a canvas card).
    var selectable = true
    /// The text is still arriving.
    var streaming = false
    /// Its pictures and note cards are the vault's; a file from elsewhere
    /// shows their names.
    var embeds = true
    /// The notes named after the words stand in a row under them: an answer's
    /// sources, never the user's own notes.
    var sources = false

    @ViewBuilder var body: some View {
        if selectable { content.textSelection(.enabled) } else { content.textSelection(.disabled) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            MacMarkdownRows(blocks: Self.blocks(markdown, streaming: streaming, embeds: embeds),
                            size: size, ink: ink, streaming: streaming, embeds: embeds, sources: sources)
        }
        .tint(MacTokens.accent)
    }

    enum Block: Sendable {
        case heading(String, Int), bullet(String, Int, String), quote(String), callout(kind: String, title: String, text: String), code(String), collection(CollectionFence), table(ReplyTable), embed(ReplyEmbed), rule, paragraph(String)
        var isBullet: Bool { if case .bullet = self { true } else { false } }
        var isParagraph: Bool { if case .paragraph = self { true } else { false } }
    }

    nonisolated static func blocks(_ source: String, streaming: Bool = false, embeds: Bool = true) -> [Block] {
        var blocks: [Block] = [], paragraph: [String] = [], code: [String]? = nil, language = ""
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
        }
        let lines = source.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let raw = lines[index]
            var line = raw.trimmingCharacters(in: .whitespaces)
            if code == nil, let reading = ReplyTable.read(lines, at: &index, streaming: streaming) {
                flush()
                if case .table(let table) = reading { blocks.append(.table(table)) }
                continue
            }
            index += 1
            if line.hasPrefix("```") {
                if let open = code {
                    let body = open.joined(separator: "\n")
                    // A collection fence reads as its card, as in the editor.
                    if language == "collection", let fence = CollectionFence.parse(body) { blocks.append(.collection(fence)) } else { blocks.append(.code(body)) }
                    code = nil
                } else {
                    flush(); code = []
                    language = line.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
                }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if streaming, index == lines.count { line = ReplyEmbed.settled(line) }
            if line.isEmpty { flush(); continue }
            if embeds, let embed = ReplyEmbed.read(line) { flush(); blocks.append(.embed(embed)); continue }
            if line.wholeMatch(of: /(?:-\s*){3,}|(?:\*\s*){3,}|(?:_\s*){3,}/) != nil { flush(); blocks.append(.rule); continue }
            let indent = raw.prefix(while: { $0 == " " || $0 == "\t" }).count / 2
            if let level = ["# ", "## ", "### ", "#### "].firstIndex(where: { line.hasPrefix($0) }) {
                flush(); blocks.append(.heading(String(line.dropFirst(level + 2)), level + 1))
            } else if let box = line.range(of: #"^[-*+] \#(TaskMarks.box) "#, options: .regularExpression) {
                flush(); blocks.append(.bullet(String(line[box.upperBound...]), indent, (NoteMarks.TaskState(marker: line[box]) ?? .todo).sign))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flush(); blocks.append(.bullet(String(line.dropFirst(2)), indent, "•"))
            } else if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty, line[line.index(after: dot)...].hasPrefix(" ") {
                flush(); blocks.append(.bullet(String(line[line.index(dot, offsetBy: 2)...]), indent, String(line[...dot])))
            } else if line.hasPrefix(">") {
                // Consecutive `>` lines are one quote; `[!kind] Title` makes it a callout.
                flush()
                let words = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                switch blocks.last {
                case .quote(let open)?: blocks[blocks.count - 1] = .quote(open + "\n" + words)
                case .callout(let kind, let title, let open)?: blocks[blocks.count - 1] = .callout(kind: kind, title: title, text: open.isEmpty ? words : open + "\n" + words)
                default:
                    if let match = words.firstMatch(of: #/^\[!(\w+)\][+-]?\s*(.*)$/#) {
                        let title = String(match.2)
                        let kind = String(match.1).lowercased()
                        blocks.append(.callout(kind: kind, title: title.isEmpty ? kind.capitalized : title, text: ""))
                    } else {
                        blocks.append(.quote(words))
                    }
                }
            } else {
                paragraph.append(line)
            }
        }
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        flush()
        return blocks
    }
}

/// The host chooses how to lay out the rows and when to parse the source.
struct MacMarkdownRows: View {
    let blocks: [MacMarkdownText.Block]
    let size: CGFloat
    var ink = MacTokens.text
    var streaming = false
    var embeds = true
    var sources = false
    var marks: [String] = []
    @State private var titles = ReplyTitles()
    @State private var read = Reading()

    @MainActor private final class Reading {
        private var lines: [String: AttributedString] = [:]

        func inline(_ text: String, make: () -> AttributedString) -> AttributedString {
            if let line = lines[text] { return line }
            let line = make()
            lines[text] = line
            return line
        }
    }

    var body: some View {
        ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
            view(block, arriving: streaming && index == blocks.count - 1)
                .padding(.top, index > 0 && block.isParagraph && blocks[index - 1].isBullet ? MacTokens.space2 : 0)
        }
    }

    @ViewBuilder private func view(_ block: MacMarkdownText.Block, arriving: Bool) -> some View {
        switch block {
        case .heading(let text, let level):
            Text(inline(text))
                .font(MacTokens.font(size * (level == 1 ? 9 : 8) / 7, .semibold))
                .foregroundStyle(MacTokens.text)
                .padding(.top, MacTokens.space1)
        case .bullet(let text, let depth, let marker):
            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                Text(marker).font(MacTokens.font(size)).foregroundStyle(MacTokens.textMuted).frame(minWidth: 12, alignment: .leading)
                words(text, arriving: arriving, lineSpacing: 4)
            }
            .padding(.leading, CGFloat(depth) * MacTokens.space4)
        case .quote(let text):
            Text(inline(text))
                .font(MacTokens.font(size))
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.horizontal, MacTokens.space3)
                .padding(.vertical, MacTokens.space2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        case .callout(let kind, let title, let text):
            // An Obsidian callout (`> [!tip] Title`), as the editor draws it:
            // the kind's tint, its icon and title in that ink, then its words.
            let tint = Color(nsColor: MacTokens.calloutNS(kind))
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: MacBlock.icon(for: kind), size: 16)
                    Text(inline(title)).font(MacTokens.font(size, .semibold))
                }
                .foregroundStyle(tint)
                if !text.isEmpty {
                    Text(inline(text)).font(MacTokens.font(size)).foregroundStyle(ink)
                }
            }
            .padding(.horizontal, MacTokens.space3)
            .padding(.vertical, MacTokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(tint.opacity(0.09)))
        case .code(let text):
            ScrollView(.horizontal) {
                Text(text).font(Font(MacTokens.mono(size * 0.89))).foregroundStyle(MacTokens.text).padding(MacTokens.space3)
            }
            .scrollIndicators(.hidden)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        case .collection(let fence):
            CollectionPreview(fence: fence)
        case .table(let table):
            ReplyTableView(table: table, style: ReplyTableStyle(
                band: MacTokens.surfaceHover, radius: MacTokens.radiusLg,
                headFont: MacTokens.font(size - 1, .semibold), headInk: MacTokens.textSecondary,
                font: MacTokens.font(size - 1), ink: MacTokens.text), inline: inline)
                .equatable()
                // Its cells are compared by the table alone: other marks are another table.
                .id(marks)
        case .embed(.note(let path)):
            ChatContextNoteRow(path: path, card: true)
        case .embed(.pictures(let pictures)):
            ReplyPicturesView(pictures: pictures, radius: MacTokens.radiusXl, font: MacTokens.font(size - 1), ink: MacTokens.textMuted)
        case .rule:
            // A pause in the answer: a short tone mark, never a full-width line.
            Capsule().fill(MacTokens.surfaceHover).frame(width: 32, height: 4).padding(.vertical, MacTokens.space2)
        case .paragraph(let text):
            words(text, arriving: arriving, lineSpacing: 5)
        }
    }

    /// A paragraph's or a point's words, the notes named after them in a row
    /// below. While it is still `arriving` they wait: the next word may make
    /// them part of a sentence.
    private func words(_ text: String, arriving: Bool, lineSpacing: CGFloat) -> some View {
        let words = ReplyEmbed.words(text)
        let sources = sources ? ReplySources(words, isDay: { MacMarkdownStyler.isoDay($0) != nil }, path: path) : ReplySources(words: words)
        return VStack(alignment: .leading, spacing: 3) {
            if !sources.text.isEmpty {
                Text(inline(sources.text)).font(MacTokens.font(size)).foregroundStyle(ink).lineSpacing(lineSpacing)
            }
            if !sources.notes.isEmpty, !arriving {
                ReplySourcesRow(sources: sources, size: size - 1) { ReplyLinks.name($0, title: title) }
                    // The next point stays further off than its own notes.
                    .padding(.bottom, MacTokens.space1)
            }
        }
    }

    /// The vault whose notes it names: none for a file from elsewhere.
    private var store: VaultStore? { embeds ? MacSession.current?.store : nil }
    private func title(_ target: String) -> String? { store.flatMap { titles.title(target, in: $0) } }
    private func path(_ target: String) -> String? { store.flatMap { titles.path(target, in: $0) } }

    private func inline(_ text: String) -> AttributedString {
        guard !marks.isEmpty else { return Self.inline(text, title: title) }
        return read.inline(text) { Self.inline(text, title: title) }.marking(marks)
    }

    /// `#tag`, as the editor finds it (it looks behind, which Swift's Regex can't).
    private static let hashtag = try! NSRegularExpression(pattern: #"(?<![\w/#&])#[\p{L}\p{N}_][\p{L}\p{N}_/-]*"#)

    /// Inline Markdown, its notes and days as links that open them.
    private static func inline(_ text: String, title: (String) -> String?) -> AttributedString {
        let linked = ReplyLinks.markdown(ReplyEmbed.words(text), dayLabel: { MacMarkdownStyler.isoDay($0).map(MacMarkdownStyler.chipLabel) }, title: title)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var out = (try? AttributedString(markdown: linked, options: options)) ?? AttributedString(text)
        for run in out.runs where run.link != nil {
            out[run.range].foregroundColor = MacTokens.accent
            out[run.range].underlineStyle = MacTokens.linkLine
        }
        // `#tags` in the accent, as the editor draws them.
        let plain = String(out.characters)
        for match in hashtag.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let range = Range(match.range, in: plain) else { continue }
            let lower = plain.distance(from: plain.startIndex, to: range.lowerBound)
            let length = plain.distance(from: range.lowerBound, to: range.upperBound)
            let start = out.characters.index(out.startIndex, offsetBy: lower)
            let end = out.characters.index(start, offsetBy: length)
            out[start..<end].foregroundColor = MacTokens.accent
        }
        return out
    }
}

// MARK: Notes

/// A collection fence in a preview: the editor card's head (the type, its
/// count) and its first notes, read only.
private struct CollectionPreview: View {
    let fence: CollectionFence

    var body: some View {
        if let store = MacSession.current?.store {
            let source = store.selection(of: fence)
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                HStack(spacing: MacTokens.space2) {
                    if let type = source.types.first { TypeGlyph(type: type, size: 16) } else { KoreIcon(name: "Sym-database", size: 16).foregroundStyle(MacTokens.textSecondary) }
                    Text(source.title).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
                    Text("\(source.notes.count)").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted).monospacedDigit()
                }
                ForEach(source.notes.prefix(3), id: \.path) { note in
                    Text(note.displayTitle).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                }
            }
            .padding(.horizontal, MacTokens.space3)
            .padding(.vertical, MacTokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        }
    }
}
