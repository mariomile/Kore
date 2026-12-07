import SwiftUI

/// "Incoming backlinks (N)": the notes that link here, grouped by source, as
/// Kore's iPhone section (mobile/incoming-backlinks.tsx). The header folds
/// the linking lines away and keeps the titles; each source folds on its own;
/// the sources come a page at a time. A daily-note source opens in Daily at
/// its date; any other opens its page.
struct BacklinksFooter: View {
    let model: NoteChromeModel
    @AppStorage("kore.backlinks.expanded") private var expanded = true
    @State private var shown = Self.page

    private static let page = 5

    var body: some View {
        if let links = model.backlinks, !links.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    HStack(spacing: Tokens.space1) {
                        KoreIcon(name: "ChevronRight", size: 16)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        Text(links.count == 1 ? "Incoming backlink (1)" : "Incoming backlinks (\(links.count))")
                            .font(.inter(14, .semibold))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")

                ForEach(links.prefix(shown)) { link in
                    BacklinkGroup(link: link, model: model, sectionExpanded: expanded)
                        .padding(.leading, Tokens.space5)
                }
                if links.count > shown {
                    Button {
                        withAnimation(.snappy) { shown += Self.page }
                    } label: {
                        Text("Show \(min(Self.page, links.count - shown)) more")
                            .font(.inter(14, .semibold))
                            .foregroundStyle(Color(token: Tokens.accent))
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, Tokens.space5)
                }
            }
            .padding(.horizontal, Tokens.space5)
            .padding(.top, Tokens.space5)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One source note: its title (opens it), a chevron that folds its lines.
private struct BacklinkGroup: View {
    let link: Backlink
    let model: NoteChromeModel
    let sectionExpanded: Bool
    @State private var open: Bool
    /// Every line of the source that links here, read when the group opens.
    @State private var lines: [String]?

    init(link: Backlink, model: NoteChromeModel, sectionExpanded: Bool) {
        self.link = link
        self.model = model
        self.sectionExpanded = sectionExpanded
        _open = State(initialValue: sectionExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space1) {
            HStack(spacing: 0) {
                Button { model.openSource(link.note) } label: {
                    Text(link.note.displayTitle)
                        .font(.inter(15, .medium))
                        .foregroundStyle(Color(token: Tokens.accent))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if !link.context.isEmpty {
                    Button {
                        withAnimation(.snappy) { open.toggle() }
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
                VStack(alignment: .leading, spacing: Tokens.space2) {
                    ForEach(Array((lines ?? [link.context]).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.inter(14))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Tokens.space3)
                            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
                    }
                }
                .padding(.bottom, Tokens.space3)
                .transition(.opacity)
            }
        }
        .onChange(of: sectionExpanded) { _, now in withAnimation(.snappy) { open = now } }
        .task(id: open) {
            guard open, lines == nil, let vault = model.vault else { return }
            let stem = ((model.path as NSString).lastPathComponent as NSString).deletingPathExtension
            let (source, title) = (link.note.path, model.title)
            let found = await Task.detached(priority: .userInitiated) { vault.linkLines(in: source, stem: stem, title: title) }.value
            if !found.isEmpty { lines = found }
        }
    }
}

extension Vault {
    /// Every line of `source` with a `[[link]]` to the note (by file name or
    /// title), as plain words, at most `limit`.
    func linkLines(in source: String, stem: String, title: String, limit: Int = 12) -> [String] {
        guard let text = try? read(source) else { return [] }
        let names = Set([stem, title].filter { !$0.isEmpty }).map(NSRegularExpression.escapedPattern(for:))
        guard let pattern = try? NSRegularExpression(pattern: #"\[\[(?:"# + names.joined(separator: "|") + #")(?:[#|][^\]]*)?\]\]"#, options: [.caseInsensitive]) else { return [] }
        let body = NoteText.splitFrontmatter(text).1
        var lines: [String] = []
        for raw in body.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw)
            guard pattern.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil else { continue }
            var plain = line.trimmingCharacters(in: .whitespaces)
            for prefix in ["- [ ] ", "- [x] ", "- [X] ", "- ", "* ", "> ", "### ", "## ", "# "] where plain.hasPrefix(prefix) {
                plain.removeFirst(prefix.count)
                break
            }
            lines.append(String(TaskText.plain(plain).prefix(240)))
            if lines.count == limit { break }
        }
        return lines
    }
}

extension VaultStore {
    /// The day a daily note's path is for, or nil for any other note.
    func dailyDate(of path: String) -> Date? {
        guard path.hasSuffix(".md") else { return nil }
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let digits = stem.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard digits.count >= 3 else { return nil }
        var components = DateComponents()
        (components.year, components.month, components.day) = (digits[0], digits[1], digits[2])
        guard let day = Calendar.current.date(from: components), daily.path(for: day) == path else { return nil }
        return day
    }
}
