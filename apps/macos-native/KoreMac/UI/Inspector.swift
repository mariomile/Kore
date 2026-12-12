import SwiftUI

/// The right sidebar: the inspector of the open page (Mario 2026-12-10).
/// For a note or a day: its properties, outline, incoming backlinks and
/// details. Other pages show what the page is.
struct Inspector: View {
    let route: MacRoute
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var backlinks: [Backlink] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacTokens.space5) {
                if let path = notePath {
                    properties
                    outline
                    links(path)
                    details(path)
                } else {
                    Text(pageTitle)
                        .font(MacTokens.font(MacTokens.textSm, .semibold))
                        .foregroundStyle(MacTokens.text)
                    Text("\(store.notes.count) notes in \(session.vaultName)")
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textMuted)
                }
            }
            .padding(MacTokens.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .task(id: notePath) { await loadBacklinks() }
    }

    private var notePath: String? {
        switch route {
        case .note(let path): path
        case .today: store.daily.path(for: Date())
        case .day(let day): store.daily.path(for: day)
        default: nil
        }
    }

    private var pageTitle: String {
        switch route {
        case .allNotes: "All notes"
        case .tasks: "Tasks"
        case .folder(let f): (f as NSString).lastPathComponent
        case .type(let k): store.type(k)?.name ?? k
        case .tag(let t): "#" + t
        default: ""
        }
    }

    private var text: String { session.livePath == notePath ? session.liveText : "" }

    // MARK: Sections

    @ViewBuilder private var properties: some View {
        let values = NoteText.frontmatterValues(text)
        if !values.isEmpty {
            InspectorSection(title: "Properties") {
                ForEach(values, id: \.key) { item in
                    HStack(alignment: .firstTextBaseline, spacing: MacTokens.space3) {
                        Text(item.key)
                            .font(MacTokens.font(MacTokens.textXs))
                            .foregroundStyle(MacTokens.textMuted)
                            .frame(width: 88, alignment: .leading)
                            .lineLimit(1)
                        Text(item.value.text)
                            .font(MacTokens.font(MacTokens.textXs))
                            .foregroundStyle(MacTokens.text)
                            .lineLimit(3)
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    @ViewBuilder private var outline: some View {
        let headings = Self.headings(text)
        if headings.count > 1 {
            InspectorSection(title: "Outline") {
                ForEach(Array(headings.enumerated()), id: \.offset) { _, h in
                    Text(h.title)
                        .font(MacTokens.font(MacTokens.textXs, h.level == 1 ? .medium : .regular))
                        .foregroundStyle(h.level <= 2 ? MacTokens.textSecondary : MacTokens.textMuted)
                        .lineLimit(1)
                        .padding(.leading, CGFloat(max(0, h.level - 1)) * MacTokens.space3)
                        .padding(.vertical, 2)
                }
            }
        }
    }

    @ViewBuilder private func links(_ path: String) -> some View {
        InspectorSection(title: backlinks.isEmpty ? "No incoming links" : "Incoming links  \(backlinks.count)") {
            ForEach(backlinks) { link in
                Button { session.go(.note(link.note.path)) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(link.note.displayTitle)
                            .font(MacTokens.font(MacTokens.textXs, .medium))
                            .foregroundStyle(MacTokens.text)
                            .lineLimit(1)
                        if !link.context.isEmpty {
                            Text(Self.readable(link.context))
                                .font(MacTokens.font(MacTokens.text2xs))
                                .foregroundStyle(MacTokens.textSecondary)
                                .lineLimit(3)
                        }
                    }
                    .padding(MacTokens.space3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surfaceHover))
                    .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// A backlink's line as the editor shows it: `[[Target|alias]]` reads as
    /// its words in the link colour, never with its brackets.
    static func readable(_ context: String) -> AttributedString {
        var out = AttributedString()
        var rest = Substring(context)
        while let open = rest.range(of: "[["), let close = rest[open.upperBound...].range(of: "]]") {
            out += AttributedString(String(rest[..<open.lowerBound]))
            let inner = rest[open.upperBound..<close.lowerBound]
            let shown = inner.split(separator: "|", maxSplits: 1).last.map(String.init) ?? String(inner)
            var link = AttributedString(shown)
            link.foregroundColor = MacTokens.accent
            out += link
            rest = rest[close.upperBound...]
        }
        out += AttributedString(String(rest))
        return out
    }

    private func details(_ path: String) -> some View {
        InspectorSection(title: "Details") {
            let words = text.split { $0.isWhitespace || $0.isNewline }.count
            row("Words", "\(words)")
            row("Folder", (path as NSString).deletingLastPathComponent.isEmpty ? "Vault" : (path as NSString).deletingLastPathComponent)
            if let note = store.notes.first(where: { $0.path == path }) {
                row("Edited", note.modified.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.vault.url(for: path)]) }
                .buttonStyle(.plain)
                .font(MacTokens.font(MacTokens.textXs, .medium))
                .foregroundStyle(MacTokens.accent)
                .padding(.top, MacTokens.space1)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(spacing: MacTokens.space3) {
            Text(label).foregroundStyle(MacTokens.textMuted).frame(width: 88, alignment: .leading)
            Text(value).foregroundStyle(MacTokens.text).lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(MacTokens.font(MacTokens.textXs))
        .padding(.vertical, 2)
    }

    private func loadBacklinks() async {
        guard let path = notePath else { backlinks = []; return }
        let note = store.notes.first { $0.path == path }
            ?? NoteSummary(path: path, title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, preview: "", modified: Date(), folder: "")
        backlinks = await store.backlinks(to: note)
    }

    static func headings(_ text: String) -> [(level: Int, title: String)] {
        var inFence = false
        var out: [(level: Int, title: String)] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("```") { inFence.toggle(); continue }
            guard !inFence, let level = MacMarkdownStyler.headingLevel(String(line)) else { continue }
            out.append((level: level, title: String(line.dropFirst(level + 1))))
        }
        return out
    }
}

/// An inspector section: a muted label over its content.
private struct InspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Text(title)
                .font(MacTokens.font(MacTokens.text2xs, .medium))
                .foregroundStyle(MacTokens.textMuted)
            content
        }
    }
}
