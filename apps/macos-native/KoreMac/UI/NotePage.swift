import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A note: its folder path, its title when the text does not open with one,
/// and the live editor: its properties under the title, its headings as
/// dashes in the margin, its actions and versions in the pane's ••• menu.
struct NotePage: View {
    let path: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var opensWithTitle = true
    @State private var backlinks: [Backlink] = []
    @State private var embeds: [EmbedSyntax.NoteEmbed] = []
    @State private var appearance = NoteAppearance()
    @State private var handle = EditorHandle()

    var body: some View {
        MacEditor(path: path, vault: store.vault, focus: false,
                  header: NoteHeader(path: path, title: opensWithTitle ? nil : summary.displayTitle,
                                     appearance: appearance, root: store.vault.root,
                                     set: { key, value in
                                         handle.rewrite { NoteText.settingFrontmatter($0, key: key, value: value) }
                                     })
                    .environment(session)
                    .environment(store),
                  footer: AnyView(VStack(alignment: .leading, spacing: 0) {
                      NoteEmbeds(embeds: embeds, path: path)
                      IncomingBacklinks(links: backlinks)
                  }
                  .environment(session).environment(store)),
                  // A note that opens with its own `# ` heading: its
                  // properties sit between that heading and the body.
                  titleAccessory: opensWithTitle && session.livePath == path
                      ? AnyView(NoteProperties(path: path, text: session.liveText, reveal: false, holdsRoom: false)
                          .environment(session).environment(store))
                      : nil,
                  onLink: { session.openLink($0) },
                  onSaved: { store.didSave(path: path, text: $0); session.liveText = $0 },
                  onText: { text in
                      session.livePath = path
                      session.liveText = text
                      session.liveHandle = handle
                      let opens = NotePage.opensWithHeading(text)
                      if opens != opensWithTitle { opensWithTitle = opens }
                      let look = NoteAppearance(text)
                      if look != appearance { appearance = look }
                      let found = EmbedSyntax.noteEmbeds(in: text)
                      if found != embeds { embeds = found }
                  },
                  handle: handle,
                  types: store.types,
                  onCreated: { store.noteChangedOnDisk($0) })
            .navigationTitle(summary.displayTitle)
            .overlay(alignment: .bottom) {
                if NoteClashes.shared.open.contains(path) {
                    ClashBanner { handle.resolveClash($0) }
                }
            }
            .animation(MacTokens.snappy, value: NoteClashes.shared.open.contains(path))
            // Handoff: the iPhone's Kore Native offers this note in its app
            // switcher (type and key agreed with the iPhone app).
            .userActivity(Handoff.noteType) { activity in
                activity.title = summary.displayTitle
                activity.userInfo = ["path": path]
                activity.isEligibleForHandoff = true
            }
            // The headings as dashes in the right margin, under the pane's corner row.
            .overlay(alignment: .topTrailing) {
                if session.livePath == path {
                    NoteOutline(path: path, text: session.liveText, title: summary.title)
                        .padding(.top, MacTokens.space12 + MacTokens.space8)
                        .padding(.trailing, MacTokens.space2)
                }
            }
            // ••• > Version history covers the editor, which stays mounted
            // under it: nothing typed is lost.
            .overlay {
                if session.historyPath == path {
                    VersionHistoryView(path: path) { text in handle.rewrite { _ in text } }
                        .transition(.opacity)
                }
            }
            .animation(MacTokens.smooth, value: session.historyPath == path)
            .task(id: "\(path)#\(store.revision)") { backlinks = await store.backlinks(to: summary) }
            // The editor's first text lands while the view is being made, when
            // SwiftUI drops state changes: read the head once here as well.
            .onAppear {
                guard let text = try? store.vault.read(path) else { return }
                appearance = NoteAppearance(text)
                opensWithTitle = NotePage.opensWithHeading(text)
                embeds = EmbedSyntax.noteEmbeds(in: text)
            }
    }

    private var summary: NoteSummary {
        store.note(at: path)
            ?? NoteSummary(path: path, title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, preview: "", modified: Date(), folder: (path as NSString).deletingLastPathComponent)
    }

    /// The text's first line after the frontmatter is a `# ` heading.
    static func opensWithHeading(_ text: String) -> Bool {
        let (_, body) = NoteText.splitFrontmatter(text)
        let first = body.drop { $0 == "\n" || $0 == "\r" }.prefix { $0 != "\n" }
        return first.hasPrefix("# ")
    }
}

/// A note's `icon:` and `cover:` (note-appearance.ts): an emoji or a Kore
/// symbol (`icon:rocket`), and a vault image or https picture shown as a band
/// at `cover_y:` (0 top, 100 bottom). Markdown stays the source of truth.
struct NoteAppearance: Equatable {
    var icon: String?
    var cover: String?
    var coverY: Double = 50

    init() {}

    init(_ text: String) {
        guard text.hasPrefix("---") else { return }
        let values = NoteText.frontmatterValues(text)
        func value(_ key: String) -> String? {
            values.first { $0.key == key }.map { $0.value.text.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
        }
        icon = value("icon").flatMap { $0.isEmpty || $0.contains("/") || $0.count > 16 ? nil : $0 }
        cover = value("cover").map(Self.unwrap).flatMap { $0.isEmpty ? nil : $0 }
        if let y = value("cover_y").flatMap(Double.init) { coverY = min(100, max(0, y)) }
    }

    /// `![[photo.png]]` and `[[photo.png]]` name the file inside.
    static func unwrap(_ raw: String) -> String {
        var v = raw.trimmingCharacters(in: .whitespaces)
        if v.hasPrefix("!") { v.removeFirst() }
        if v.hasPrefix("[["), v.hasSuffix("]]") { v = String(v.dropFirst(2).dropLast(2)) }
        return v.split(separator: "|").first.map(String.init) ?? v
    }

    /// The cover's picture: a vault file (as written, or under attachments/
    /// or assets/, as wiki embeds resolve) or an https image.
    func coverImage(root: URL) -> NSImage? {
        guard let cover, !cover.contains("://") else { return nil }
        for candidate in [cover, "attachments/" + cover, "assets/" + cover] {
            if let image = NSImage(contentsOf: root.appendingPathComponent(candidate)) { return image }
        }
        return nil
    }

    var remoteCover: URL? { cover.flatMap { $0.hasPrefix("https://") ? URL(string: $0) : nil } }
}

/// The note's head (note-appearance.tsx): the cover band with the
/// breadcrumb on it, the icon, the inline title for a note whose text has no
/// `# ` line (#872). Add cover waits at the breadcrumb's right end until the
/// pointer comes by. An icon already in the note shows; Kore no longer offers
/// to pick one (Mario 2026-12-18: emoji icons "ad oggi non serve").
struct NoteHeader: View {
    let path: String
    let title: String?
    var appearance = NoteAppearance()
    var root: URL? = nil
    /// Sets one frontmatter key (nil removes it) through the editor.
    var set: (String, String?) -> Void = { _, _ in }
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false

    private static let coverHeight: CGFloat = 160

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            if appearance.cover != nil {
                coverBand
            } else {
                HStack(alignment: .center, spacing: MacTokens.space2) {
                    breadcrumb
                    Spacer(minLength: 0)
                    addActions
                }
                .frame(minHeight: 20)
                if appearance.icon != nil { iconView }
            }
            if let week = IsoWeek(path: path) {
                // A weekly note's subject: the week, its days, ‹ This week ›.
                MacWeekHeader(week: week)
            } else if let title {
                Text(title)
                    .font(MacTokens.font(MacTokens.textSubject, .semibold))
                    .kerning(-0.02 * MacTokens.textSubject)
                    .foregroundStyle(MacTokens.text)
                    .textSelection(.enabled)
            }
            // The note's properties under its title, as Tauri's note page
            // (under a note's own `# ` heading, the editor lays them out).
            if IsoWeek(path: path) == nil, title != nil, session.livePath == path {
                NoteProperties(path: path, text: session.liveText, reveal: hovering)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { hovering = $0 }
    }

    // MARK: Pieces

    @ViewBuilder private var breadcrumb: some View {
        let folders = (path as NSString).deletingLastPathComponent.split(separator: "/").map(String.init)
        if !folders.isEmpty {
            HStack(spacing: MacTokens.space1) {
                ForEach(Array(folders.enumerated()), id: \.offset) { i, name in
                    if i > 0 { KoreIcon(name: "ChevronRight", size: 12).foregroundStyle(MacTokens.textMuted) }
                    Button(name) { session.go(.folder(folders[...i].joined(separator: "/"))) }
                        .buttonStyle(.korePlain)
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textMuted)
                }
            }
        }
    }

    private var coverBand: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .top) {
                // The picture fills a band the column sizes; it never sizes the column.
                Color.clear
                    .frame(height: Self.coverHeight)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: coverAlignment) { coverPicture }
                    .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
                HStack {
                    breadcrumb
                        .padding(.horizontal, MacTokens.space3)
                        .frame(height: 26)
                        .background(Capsule().fill(MacTokens.surface.opacity(0.9)))
                        .opacity((path as NSString).deletingLastPathComponent.isEmpty ? 0 : 1)
                    Spacer(minLength: 0)
                    HStack(spacing: MacTokens.space1) {
                        pillAction("Change") { pickCover() }
                        pillAction("Remove") { set("cover", nil); set("cover_y", nil) }
                    }
                    .opacity(hovering ? 1 : 0)
                }
                .padding(MacTokens.space3)
            }
            if appearance.icon != nil {
                iconView
                    .padding(.leading, MacTokens.space2)
                    .padding(.top, -28)
            }
        }
    }

    private var coverAlignment: Alignment { UnitPoint(x: 0.5, y: appearance.coverY / 100).alignment }

    @ViewBuilder private var coverPicture: some View {
        if let root, let image = appearance.coverImage(root: root) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else if let url = appearance.remoteCover {
            AsyncImage(url: url) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                MacTokens.surfaceHover
            }
        } else {
            MacTokens.surfaceHover
        }
    }

    @ViewBuilder private var iconView: some View {
        Group {
            if let icon = appearance.icon, icon.hasPrefix("icon:") {
                KoreIcon(name: Self.symbolAsset(String(icon.dropFirst(5))), size: 40).foregroundStyle(MacTokens.textSecondary)
            } else {
                Text(appearance.icon ?? "").font(.system(size: 44))
            }
        }
        .frame(width: 56, height: 56)
    }

    @ViewBuilder private var addActions: some View {
        if appearance.cover == nil {
            roundAction("Image", "Add cover") { pickCover() }
                .opacity(hovering ? 1 : 0)
        }
    }

    private func roundAction(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 16)
                .foregroundStyle(MacTokens.textMuted)
                .frame(width: 28, height: 28)
                .background(Circle().fill(appearance.cover != nil ? MacTokens.surface.opacity(0.9) : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .iconHelp(help)
    }

    private func pillAction(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(MacTokens.font(MacTokens.textXs))
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.horizontal, MacTokens.space2)
                .frame(height: 26)
                .background(Capsule().fill(MacTokens.surface.opacity(0.9)))
        }
        .buttonStyle(.korePlain)
    }

    /// An image from disk into the vault's attachments, named as the cover.
    private func pickCover() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a cover picture"
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url),
              let file = try? store.vault.saveAttachment(data, named: url.lastPathComponent) else { return }
        set("cover", "attachments/" + file)
    }

    /// `icon:rocket-launch` → the `Sym-rocket-launch` glyph Kore draws for it.
    static func symbolAsset(_ name: String) -> String { "Sym-" + name }
}

private extension UnitPoint {
    var alignment: Alignment { y < 0.34 ? .top : y > 0.66 ? .bottom : .center }
}

/// Tauri's "Incoming backlinks (N)" under the note: each source's title in
/// the link colour over the line that links here; the header folds them.
struct IncomingBacklinks: View {
    let links: [Backlink]
    @Environment(MacSession.self) private var session
    /// backlink-sort.ts: "title" | "date" | "mentions", and its direction.
    @AppStorage("kore.mac.backlinks.sort") private var sortField = "date"
    @AppStorage("kore.mac.backlinks.ascending") private var ascending = false

    private static let sorts = [("title", "Sort alphabetically"), ("date", "Sort by date"), ("mentions", "Sort by number of mentions")]

    private var sorted: [Backlink] {
        let up: [Backlink]
        switch sortField {
        case "title": up = links.sorted { $0.note.displayTitle.localizedStandardCompare($1.note.displayTitle) == .orderedAscending }
        case "mentions": up = links.sorted { ($0.mentions, $1.note.displayTitle) < ($1.mentions, $0.note.displayTitle) }
        default: up = links.sorted { $0.date < $1.date }
        }
        return ascending ? up : up.reversed()
    }

    /// The "⋯" beside the heading (backlinks-menu.tsx): Expand all / Collapse
    /// all, then the sorts; choosing the active sort again flips it.
    private var menu: some View {
        Menu {
            Button("Expand all") { withAnimation(MacTokens.snappy) { session.backlinksOpen = true } }
            Button("Collapse all") { withAnimation(MacTokens.snappy) { session.backlinksOpen = false } }
            Divider()
            ForEach(Self.sorts, id: \.0) { field, label in
                Button {
                    if sortField == field { ascending.toggle() } else { sortField = field; ascending = field == "title" }
                } label: {
                    Text(sortField == field ? label + (ascending ? "  ↑" : "  ↓") : label)
                }
            }
        } label: {
            KoreIcon(name: "MoreHorizontal", size: 14).foregroundStyle(MacTokens.textMuted).frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .iconHelp("Backlinks options")
    }
    /// Folded at the start of each session (Tauri #1007, Mario 2026-12-13):
    /// titles only. Once opened it stays open across notes until Kore quits.
    private var open: Bool { session.backlinksOpen }

    var body: some View {
        if links.isEmpty {
            Color.clear.frame(height: 1)
        } else {
            VStack(alignment: .leading, spacing: MacTokens.space4) {
                HStack(spacing: MacTokens.space1) {
                Button { withAnimation(MacTokens.snappy) { session.backlinksOpen.toggle() } } label: {
                    HStack(spacing: MacTokens.space2) {
                        KoreIcon(name: "ChevronDown", size: 12)
                            .rotationEffect(.degrees(open ? 0 : -90))
                        Text("Incoming backlinks (\(links.count))")
                            .font(MacTokens.font(MacTokens.textSm))
                    }
                    .foregroundStyle(MacTokens.textMuted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.korePlain)
                menu
                }
                // Folded: the source titles alone; open: each with its line.
                ForEach(sorted) { link in
                    VStack(alignment: .leading, spacing: MacTokens.space1) {
                        Button(link.note.displayTitle) { session.go(.note(link.note.path)) }
                            .buttonStyle(.korePlain)
                            .font(MacTokens.font(MacTokens.textSm))
                            .foregroundStyle(MacTokens.accent)
                        if open {
                            Text(Self.readable(link.context))
                                .font(MacTokens.font(MacTokens.textSm))
                                .foregroundStyle(MacTokens.text)
                                .lineLimit(3)
                                .transition(.opacity)
                        }
                    }
                    .padding(.leading, MacTokens.space5)
                }
            }
            .padding(.top, MacTokens.space8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension IncomingBacklinks {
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
}
