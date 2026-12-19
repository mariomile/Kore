import SwiftUI

/// "Incoming backlinks (N)": the notes that link here, grouped by source, as
/// Kore's iPhone section (mobile/incoming-backlinks.tsx). The header folds
/// the linking lines away and keeps the titles; each source folds on its own;
/// the sources come a page at a time. A daily-note source opens in Daily at
/// its date; any other opens its page.
struct BacklinksFooter: View {
    let model: NoteChromeModel
    /// Closed at each launch, as Kore on the Mac: a toggle lasts the session.
    private let folds = SessionFolds.shared
    private var expanded: Bool {
        get { folds.backlinks }
        nonmutating set { folds.backlinks = newValue }
    }
    @AppStorage("kore.backlinks.sort") private var sort = BacklinkSort.initial
    @State private var shown = Self.page
    @State private var options = false
    /// Expand all / Collapse all: every group follows once per press.
    @State private var all = (open: true, count: 0)

    private static let page = 5

    var body: some View {
        if let unsorted = model.backlinks, !unsorted.isEmpty {
            let links = BacklinkSort.sorted(unsorted, by: sort)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Button {
                        withAnimation(.koreSnappy) { expanded.toggle() }
                    } label: {
                        HStack(spacing: Tokens.space2) {
                            KoreIcon(name: "ChevronRight", size: 16)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                            Text(links.count == 1 ? "Incoming backlink (1)" : "Incoming backlinks (\(links.count))")
                                .font(.kore(.control, .medium))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                    // Kore's ⋯: Expand all, Collapse all, then the sorts.
                    Button { options = true } label: {
                        KoreIcon(name: "MoreHorizontal", size: 16)
                            .foregroundStyle(Color(token: Tokens.textMuted))
                            .frame(width: KoreLayout.target, height: KoreLayout.target)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Backlinks options")
                }

                ForEach(links.prefix(shown)) { link in
                    // 16pt chevron + 8pt gap: titles line up with the header's label.
                    BacklinkGroup(link: link, model: model, sectionExpanded: expanded, all: all, first: link.id == links.first?.id)
                        .padding(.leading, 24)
                }
                if links.count > shown {
                    Button {
                        withAnimation(.koreSnappy) { shown += Self.page }
                    } label: {
                        Text("Show \(min(Self.page, links.count - shown)) more")
                            .font(.kore(.control, .semibold))
                            .foregroundStyle(Color(token: Tokens.accent))
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 24)
                }
            }
            .padding(.horizontal, Tokens.space4)
            .padding(.top, Tokens.space6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sheet(isPresented: $options) {
                BacklinksOptionsSheet(sort: $sort) { open in
                    withAnimation(.koreSnappy) {
                        expanded = true
                        all = (open, all.count + 1)
                    }
                    options = false
                }
            }
        }
    }
}

/// One source note: its title (opens it), a chevron that folds its lines.
private struct BacklinkGroup: View {
    let link: Backlink
    let model: NoteChromeModel
    let sectionExpanded: Bool
    var all: (open: Bool, count: Int) = (true, 0)
    let first: Bool
    @State private var open: Bool
    /// The block around each link here (Tauri's block context), read when the group opens.
    @State private var snippets: [String]?

    init(link: Backlink, model: NoteChromeModel, sectionExpanded: Bool, all: (open: Bool, count: Int), first: Bool) {
        self.link = link
        self.model = model
        self.sectionExpanded = sectionExpanded
        self.all = all
        self.first = first
        _open = State(initialValue: sectionExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !first { Color.clear.frame(height: Tokens.space3) }
            HStack(spacing: 0) {
                Button { model.openSource(link.note) } label: {
                    // The source's own name, as Tauri lists it ("2026-12-08").
                    Text(link.note.title)
                        .font(.kore(.control))
                        .foregroundStyle(Color(token: Tokens.accent))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if !link.context.isEmpty {
                    Button {
                        withAnimation(.koreSnappy) { open.toggle() }
                    } label: {
                        KoreIcon(name: "ChevronRight", size: 16)
                            .foregroundStyle(Color(token: Tokens.textMuted))
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(open ? "Collapse" : "Expand") references from \(link.note.displayTitle)")
                }
            }
            if open {
                // The context as Tauri renders it: the note's own Markdown,
                // styled as the editor styles it (headings, lists, X cards).
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array((snippets ?? [link.context]).enumerated()), id: \.offset) { _, snippet in
                        if let vault = model.vault {
                            StyledSnippet(markdown: snippet, vault: vault, folder: (link.note.path as NSString).deletingLastPathComponent)
                                .contentShape(Rectangle())
                                .onTapGesture { model.openSource(link.note) }
                        } else {
                            BacklinkSnippet(markdown: snippet)
                        }
                    }
                }
                .padding(.bottom, Tokens.space3)
                .transition(.opacity)
            }
        }
        .onChange(of: sectionExpanded) { _, now in withAnimation(.koreSnappy) { open = now } }
        .onChange(of: all.count) { _, _ in withAnimation(.koreSnappy) { open = all.open } }
        .task(id: open) {
            guard open, snippets == nil, let vault = model.vault else { return }
            let stem = ((model.path as NSString).lastPathComponent as NSString).deletingPathExtension
            let (source, title) = (link.note.path, model.title)
            let found = await Task.detached(priority: .userInitiated) { vault.linkContexts(in: source, stem: stem, title: title) }.value
            if !found.isEmpty { snippets = found }
        }
    }
}

/// Markdown drawn read-only by the editor's own styler and layout, so a
/// backlink's context looks as it does in its note: at Tauri's compact
/// snippet size (14 of the editor's 17), headings as plain lines.
private struct StyledSnippet: UIViewRepresentable {
    let markdown: String
    let vault: Vault
    let folder: String
    private static let scale: CGFloat = 14 / 17

    /// The text view drawn at the editor's size, scaled down as one piece.
    final class Host: UIView {
        let text = NoteTextView(usingTextLayoutManager: true)
        override init(frame: CGRect) {
            super.init(frame: frame)
            // Drawn flat at full size, then scaled as one picture: the card's
            // per-line pieces would show seams scaled one by one.
            text.layer.shouldRasterize = true
            text.layer.rasterizationScale = UIScreen.main.scale
            addSubview(text)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layoutSubviews() {
            super.layoutSubviews()
            text.transform = .identity
            text.frame = CGRect(x: 0, y: 0, width: bounds.width / StyledSnippet.scale, height: bounds.height / StyledSnippet.scale)
            text.transform = CGAffineTransform(scaleX: StyledSnippet.scale, y: StyledSnippet.scale)
            text.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    final class Coordinator {
        let styler = MarkdownStyler()
        let layout = EditorLayout()
        var images: EditorImages?
        var width: CGFloat = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Host {
        let host = Host()
        let view = host.text
        let c = context.coordinator
        host.isUserInteractionEnabled = false
        view.isEditable = false
        view.isSelectable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        let images = EditorImages(vault: vault, folder: folder)
        c.images = images
        c.styler.images = images
        view.images = images
        c.styler.plainHeadings = true
        view.textStorage.delegate = c.styler
        c.layout.host = view
        view.textLayoutManager?.delegate = c.layout
        images.onChange = { [weak view, weak c] in
            guard let view, let c else { return }
            view.textStorage.beginEditing()
            c.styler.restyleAll(view.textStorage)
            view.textStorage.endEditing()
        }
        images.onPixels = { [weak view] in view?.redrawText() }
        view.text = markdown
        return host
    }

    func updateUIView(_ host: Host, context: Context) {
        if host.text.text != markdown { host.text.text = markdown }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView host: Host, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        let inner = width / Self.scale
        let c = context.coordinator
        let view = host.text
        if abs(c.width - inner) > 0.5 {
            c.width = inner
            c.styler.contentWidth = inner
            view.textStorage.beginEditing()
            c.styler.restyleAll(view.textStorage)
            view.textStorage.endEditing()
        }
        var fit = view.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude)).height
        // A card that ends the snippet keeps its bottom padding, which the
        // fitted height leaves out with the last paragraph's spacing.
        let storage = view.textStorage
        if storage.length > 0, storage.attribute(.koreCard, at: storage.length - 1, effectiveRange: nil) != nil {
            fit += Tokens.space4
        }
        return CGSize(width: width, height: ceil(fit * Self.scale))
    }
}

/// One backlink's context: each line as the note shows it, lists with
/// their dots and nesting, headings and quotes as plain reading text.
private struct BacklinkSnippet: View {
    let markdown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(Self.rows(markdown).enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                    if row.bullet {
                        Circle().fill(Color(token: Tokens.textMuted)).frame(width: 5, height: 5)
                            .onFirstTextLine(capHeight: Tokens.inter(14).capHeight)
                    }
                    MetaLine(line: row.text, size: 14, color: Color(token: row.quote ? Tokens.textSecondary : Tokens.text))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, CGFloat(row.depth) * 18)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    struct Row { let text: String; let depth: Int; let bullet: Bool; let quote: Bool }

    static func rows(_ markdown: String) -> [Row] {
        markdown.split(separator: "\n", omittingEmptySubsequences: true).compactMap { raw in
            var line = String(raw)
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
            line = line.trimmingCharacters(in: .whitespaces)
            var quote = false
            if line.hasPrefix(">") { quote = true; line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces) }
            if let m = line.range(of: #"^#{1,6}\s+"#, options: .regularExpression) { line.removeSubrange(m) }
            var bullet = false
            // A task keeps its marker: `MetaLine` draws it.
            if line.range(of: #"^[-*+] \[[ xX]\] "#, options: .regularExpression) == nil,
               let m = line.range(of: #"^[-*+]\s+"#, options: .regularExpression) {
                line.removeSubrange(m)
                bullet = true
            }
            line = line.replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)|!\[\[[^\]]*\]\]"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\s\^[\w-]+$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return nil }
            return Row(text: line, depth: indent / 2, bullet: bullet, quote: quote)
        }
    }
}

extension Vault {
    /// The block around every `[[link]]` in `source` to the note (by file
    /// name or title), as Kore's backlinks read it (packages/core
    /// block-context.ts): a heading's whole section, a list item with its
    /// children (under its parent's line when nested), else the paragraph.
    /// Equal contexts show once; at most `limit`.
    func linkContexts(in source: String, stem: String, title: String, limit: Int = 12) -> [String] {
        guard let text = try? read(source) else { return [] }
        let names = Set([stem, title].filter { !$0.isEmpty }).map(NSRegularExpression.escapedPattern(for:))
        guard let pattern = try? NSRegularExpression(pattern: #"\[\[(?:"# + names.joined(separator: "|") + #")(?:[#|][^\]]*)?\]\]"#, options: [.caseInsensitive]) else { return [] }
        let lines = NoteText.splitFrontmatter(text).1.components(separatedBy: "\n")
        var out: [String] = []
        for (i, line) in lines.enumerated() where pattern.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil {
            let context = BlockContext.at(i, in: lines)
            if !context.isEmpty, !out.contains(context) { out.append(context) }
            if out.count == limit { break }
        }
        return out
    }
}

enum BlockContext {
    private static func indent(_ line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
    }
    private static func isHeading(_ line: String) -> Bool { line.range(of: #"^#{1,6}\s"#, options: .regularExpression) != nil }
    private static func isItem(_ line: String) -> Bool { line.range(of: #"^\s*(?:[-*+]|\d+[.)])\s"#, options: .regularExpression) != nil }
    private static func blank(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Lines `from..<to`, the first `prefix` columns of indent removed, trailing blanks cut.
    private static func slice(_ lines: [String], _ range: Range<Int>, dedent: Int) -> [String] {
        var out = lines[range].map { line -> String in
            var cut = 0, drop = 0
            for ch in line { guard cut < dedent, ch == " " || ch == "\t" else { break }; cut += ch == "\t" ? 2 : 1; drop += 1 }
            return String(line.dropFirst(drop))
        }
        while let last = out.last, blank(last) { out.removeLast() }
        return out
    }

    /// The end (exclusive) of the item at `i`: its deeper-indented lines,
    /// blank ones between them too (a saved post's quote follows one).
    private static func subtreeEnd(_ lines: [String], _ i: Int) -> Int {
        let base = indent(lines[i])
        var end = i + 1, j = end
        while j < lines.count, blank(lines[j]) || indent(lines[j]) > base {
            j += 1
            if !blank(lines[j - 1]) { end = j }
        }
        return end
    }

    static func at(_ i: Int, in lines: [String]) -> String {
        let line = lines[i]
        if isHeading(line) {
            // The note's leading title heading stands alone.
            if line.hasPrefix("# "), lines[..<i].allSatisfy(blank) { return line.trimmingCharacters(in: .whitespaces) }
            var end = i + 1
            while end < lines.count, !isHeading(lines[end]) { end += 1 }
            return slice(lines, i..<end, dedent: 0).joined(separator: "\n")
        }
        if isItem(line) {
            let own = indent(line)
            // The parent item: the nearest line above at a smaller indent.
            var p = i - 1
            while p >= 0, !blank(lines[p]), !(isItem(lines[p]) && indent(lines[p]) < own) { p -= 1 }
            if p >= 0, !blank(lines[p]), isItem(lines[p]) {
                let base = indent(lines[p])
                return (slice(lines, p..<(p + 1), dedent: base) + slice(lines, i..<subtreeEnd(lines, i), dedent: base)).joined(separator: "\n")
            }
            return slice(lines, i..<subtreeEnd(lines, i), dedent: own).joined(separator: "\n")
        }
        var start = i, end = i + 1
        while start > 0, !blank(lines[start - 1]), !isHeading(lines[start - 1]), !isItem(lines[start - 1]) { start -= 1 }
        while end < lines.count, !blank(lines[end]), !isHeading(lines[end]), !isItem(lines[end]) { end += 1 }
        return slice(lines, start..<end, dedent: indent(line)).joined(separator: "\n")
    }
}

extension VaultStore {
    /// The day a daily note's path is for, or nil for any other note.
    func dailyDate(of path: String) -> Date? { daily.date(of: path) }
}
