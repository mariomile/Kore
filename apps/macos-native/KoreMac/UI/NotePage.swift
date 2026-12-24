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
    @Environment(\.pageVisibility) private var visibility
    @State private var opensWithTitle = true
    @State private var backlinks: [Backlink] = []
    @State private var mentions: [UnlinkedMention] = []
    @State private var appearance = NoteAppearance()
    @State private var handle = EditorHandle()
    /// A box the page never reads, so a keystroke redraws the outline alone,
    /// not the page and the views it hosts in the editor (Astra 12).
    @State private var note = PageText()

    var body: some View {
        MacEditor(path: path, vault: store.vault, focus: false,
                  header: NoteHeader(path: path, title: opensWithTitle ? nil : summary.displayTitle, note: note, handle: handle,
                                     appearance: appearance, root: store.vault.root,
                                     set: { key, value in
                                         handle.rewrite { NoteText.settingFrontmatter($0, key: key, value: value) }
                                     },
                                     contactTitle: store.daily.date(of: path) == nil ? summary.displayTitle : nil,
                                     rewrite: { change in handle.rewrite(change) })
                    .environment(session)
                    .environment(store),
                  footer: AnyView(VStack(alignment: .leading, spacing: 0) {
                      IncomingBacklinks(links: backlinks)
                      UnlinkedMentionsPanel(mentions: mentions)
                  }
                  .environment(session).environment(store).environment(\.pageVisibility, visibility)),
                  // A note that opens with its own `# ` heading: its
                  // properties sit between that heading and the body.
                  titleAccessory: opensWithTitle
                      ? AnyView(TitleProperties(path: path, note: note, handle: handle).environment(session).environment(store))
                      : nil,
                  onLink: { session.openLink($0) },
                  // The live text follows onText alone: a pane saving behind the
                  // one in use must not pass its text off as the open note's.
                  onSaved: { store.didSave(path: path, text: $0) },
                  onText: { text in
                      if visibility.inUse { session.setLive(path, text, handle) }
                      note.read(text)
                      // From the frontmatter alone: reading it out of the
                      // whole note copied the text on every key.
                      let look = NoteAppearance(note.head)
                      if look != appearance { appearance = look }
                  },
                  onTitle: { opensWithTitle = $0 },
                  handle: handle,
                  types: store.types,
                  onCreated: { store.noteChangedOnDisk($0) })
            .opensNote(path, in: handle)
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
            // The headings as dashes along the pane's right edge, centred on it (Tauri's rail).
            .overlay(alignment: .trailing) {
                OutlineFromText(note: note, path: path, title: summary.title)
                    .padding(.trailing, MacTokens.space1)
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
            .task(id: "\(path)#\(store.revision)") {
                let found = await store.backlinks(to: summary)
                // A newer revision or another note took over while this read
                // ran: its answer is stale.
                guard !Task.isCancelled else { return }
                backlinks = found
                let named = await store.unlinkedMentions(to: summary)
                guard !Task.isCancelled else { return }
                mentions = named
            }
            // The editor's first text lands while the view is being made, when
            // SwiftUI drops state changes: read the head once here as well.
            .onAppear {
                guard let text = try? store.vault.read(path) else { return }
                appearance = NoteAppearance(text)
                opensWithTitle = MacMarkdownStyler.titleLine(text as NSString) != nil
            }
    }

    private var summary: NoteSummary {
        store.note(at: path)
            ?? NoteSummary(path: path, title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, preview: "", modified: Date(), folder: (path as NSString).deletingLastPathComponent)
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

    /// The cover's picture, read once per cover value (off the body pass):
    /// the vault file, or the https image fetched.
    func loadCover(root: URL?) async -> NSImage? {
        if let root, let image = coverImage(root: root) { return image }
        guard let url = remoteCover, let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return NSImage(data: data)
    }

    /// An https image link as the `cover:` value (note-cover-picker.tsx
    /// coverLinkValue), else nil: a cover is fetched every time the note opens.
    static func coverLinkValue(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("https://"), URL(string: trimmed)?.host != nil else { return nil }
        return trimmed
    }
}

/// The note's head (note-appearance.tsx): the cover band with the
/// breadcrumb on it, the icon, the inline title for a note whose text has no
/// `# ` line (#872). Add cover waits at the breadcrumb's right end until the
/// pointer comes by. An icon already in the note shows; Kore no longer offers
/// to pick one (Mario 2026-12-18: emoji icons "ad oggi non serve").
struct NoteHeader: View {
    let path: String
    let title: String?
    let note: PageText
    let handle: EditorHandle
    var appearance = NoteAppearance()
    var root: URL? = nil
    /// Sets one frontmatter key (nil removes it) through the editor.
    var set: (String, String?) -> Void = { _, _ in }
    /// The title a suggested contact must match; nil on daily notes.
    var contactTitle: String? = nil
    var rewrite: ((String) -> String) -> Void = { _ in }
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false
    /// The picture of the cover, loaded once per cover off the main thread.
    @State private var coverImage: NSImage?
    /// The cover position being dragged in Reposition mode (nil when not repositioning).
    @State private var coverDraft: Double?
    @State private var changingCover = false
    @State private var coverWidth: CGFloat = 0
    @State private var coverLink = ""
    @State private var coverLinkInvalid = false
    @State private var contact: ContactSuggestions.Match?
    /// Added or ignored here: stays hidden while the editor's save catches up.
    @State private var settledContact: String?

    private static let coverHeight: CGFloat = 160

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            if appearance.cover != nil {
                // The band starts below the pane's corner row (split, •••),
                // so those buttons never sit on the picture.
                coverBand
                    .padding(.top, MacTokens.titleBar - MacTokens.space6)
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
                MacWeekHeader(week: week, note: note)
            } else if let title {
                NoteTitleField(path: path, title: title)
            }
            // The note's properties under its title, as Tauri's note page
            // (under a note's own `# ` heading, the editor lays them out).
            if IsoWeek(path: path) == nil, title != nil {
                NoteProperties(path: path, text: note.head, handle: handle, reveal: hovering)
            }
            if let contact, contact.fullName != settledContact {
                SuggestedContactCard(contact: contact, path: path, rewrite: rewrite) { settledContact = contact.fullName }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onPointer { hovering = $0 }
        .animation(MacTokens.snappy, value: contact)
        .suggestedContact($contact, path: path, title: IsoWeek(path: path) == nil ? contactTitle : nil, store: store)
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
                CoverPicture(image: coverImage, position: coverDraft ?? appearance.coverY, height: Self.coverHeight,
                             draft: coverDraft == nil ? nil : $coverDraft)
                    .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
                    .onDrop(of: [.image, .fileURL], isTargeted: nil) { providers in
                        coverDraft == nil && dropCover(providers)
                    }
                HStack {
                    breadcrumb
                        .padding(.horizontal, MacTokens.space3)
                        .frame(height: 26)
                        .background(Capsule().fill(MacTokens.surface.opacity(0.9)))
                        .opacity((path as NSString).deletingLastPathComponent.isEmpty ? 0 : 1)
                    Spacer(minLength: 0)
                }
                .padding(MacTokens.space3)
                // note-cover.tsx: Change, Reposition and Remove at the band's
                // bottom-right while hovered; Reposition swaps them for Save
                // position and Cancel, and only Save writes `cover_y:`.
                HStack(spacing: MacTokens.space1) {
                    Spacer(minLength: 0)
                    if let draft = coverDraft {
                        pillAction("Save position") { set("cover_y", String(Int(draft.rounded()))); coverDraft = nil }
                        pillAction("Cancel") { coverDraft = nil }
                    } else {
                        pillAction("Change") { changingCover = true }
                            .accessibilityLabel("Change cover")
                            .popover(isPresented: $changingCover, arrowEdge: .bottom) { coverPanel }
                        if CoverPicture.slack(of: coverImage, width: coverWidth, height: Self.coverHeight) > 0 {
                            pillAction("Reposition") { coverDraft = appearance.coverY }
                                .accessibilityLabel("Reposition cover")
                        }
                        pillAction("Remove") { set("cover", nil); set("cover_y", nil) }
                            .accessibilityLabel("Remove cover")
                    }
                }
                .opacity(hovering || coverDraft != nil || changingCover ? 1 : 0)
                .padding(MacTokens.space3)
                .frame(height: Self.coverHeight, alignment: .bottom)
                if coverDraft != nil {
                    Text("Drag the image to reposition")
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textOnAccent)
                        .padding(.horizontal, MacTokens.space2)
                        .frame(height: 24)
                        .background(Capsule().fill(MacTokens.scrim.opacity(0.6)))
                        .frame(height: Self.coverHeight)
                        .allowsHitTesting(false)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { coverWidth = $0 }
            .task(id: appearance.cover) { coverImage = await appearance.loadCover(root: root) }
            if appearance.icon != nil {
                iconView
                    .padding(.leading, MacTokens.space2)
                    .padding(.top, -28)
            }
        }
    }

    /// note-cover-picker.tsx: upload an image (copied into the vault), paste
    /// an https link, or drop an image.
    private var coverPanel: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            VStack(spacing: MacTokens.space2) {
                SettingsButton(title: "Upload image", icon: "Image") { changingCover = false; pickCover() }
                Text("or drop an image here")
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, MacTokens.space4)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surfaceHover))
            .onDrop(of: [.image, .fileURL], isTargeted: nil) { dropCover($0) }
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                HStack(spacing: MacTokens.space2) {
                    SettingsTextField(placeholder: "Paste an image link…", text: $coverLink, width: nil)
                        .accessibilityLabel("Cover image link")
                        .onSubmit(useCoverLink)
                        .onChange(of: coverLink) { coverLinkInvalid = false }
                    SettingsButton(title: "Use link", disabled: coverLink.trimmingCharacters(in: .whitespaces).isEmpty, action: useCoverLink)
                }
                if coverLinkInvalid {
                    Text("Use an https link to an image.")
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.destructive)
                }
            }
        }
        .popoverCard(width: 320)
    }

    private func useCoverLink() {
        guard let value = NoteAppearance.coverLinkValue(coverLink) else { coverLinkInvalid = true; return }
        set("cover", value)
        set("cover_y", nil)
        coverLink = ""
        changingCover = false
    }

    /// A dropped image file (or image data) becomes the cover, copied into
    /// the vault's attachments.
    private func dropCover(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, let data = try? Data(contentsOf: url), NSImage(data: data) != nil else { return }
                Task { @MainActor in saveCover(data, named: url.lastPathComponent) }
            }
            return true
        }
        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
            guard let data, NSImage(data: data) != nil else { return }
            Task { @MainActor in saveCover(data, named: "cover.png") }
        }
        return true
    }

    private func saveCover(_ data: Data, named name: String) {
        guard let file = try? store.vault.saveAttachment(data, named: name) else { return }
        set("cover", "attachments/" + file)
        set("cover_y", nil)
        changingCover = false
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
            roundAction("Image", "Add cover") { changingCover = true }
                .popover(isPresented: $changingCover, arrowEdge: .bottom) { coverPanel }
                .opacity(hovering || changingCover ? 1 : 0)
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
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        saveCover(data, named: url.lastPathComponent)
    }

    /// `icon:rocket-launch` → the `Sym-rocket-launch` glyph Kore draws for it.
    static func symbolAsset(_ name: String) -> String { "Sym-" + name }
}

/// The cover cropped to its band at `position` (note-cover.tsx): the image
/// fills the width (or the height, when it is too wide) and slides
/// vertically by `position` percent of what the band crops off. With a
/// `draft`, dragging moves it; one full slack of travel spans 0 to 100.
struct CoverPicture: View {
    let image: NSImage?
    let position: Double
    let height: CGFloat
    var draft: Binding<Double?>? = nil
    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            if let image, image.size.width > 0, image.size.height > 0 {
                let scale = max(width / image.size.width, height / image.size.height)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                let slack = max(0, size.height - height)
                Image(nsImage: image)
                    .resizable()
                    .frame(width: size.width, height: size.height)
                    .offset(x: (width - size.width) / 2, y: -slack * position / 100)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        guard let draft, slack > 0 else { return }
                        let start = dragStart ?? position
                        dragStart = start
                        draft.wrappedValue = min(100, max(0, (start - value.translation.height / slack * 100).rounded()))
                    }.onEnded { _ in dragStart = nil }, including: draft == nil ? .subviews : .all)
            } else {
                MacTokens.surfaceHover
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipped()
        .pointerStyle(draft != nil ? .grabIdle : nil)
    }

    /// How many points the band crops off the image vertically (note-cover
    /// coverVerticalSlack): 0 means nothing to reposition.
    static func slack(of image: NSImage?, width: CGFloat, height: CGFloat) -> CGFloat {
        guard let image, image.size.width > 0, image.size.height > 0, width > 0 else { return 0 }
        let scale = max(width / image.size.width, height / image.size.height)
        return max(0, image.size.height * scale - height)
    }
}

/// What a page draws from its own note's text around the editor. Each page
/// has one, read off its own editor: two notes side by side, or a page that
/// comes back to the front, show theirs whichever note is the open one.
@MainActor @Observable final class PageText {
    /// For the outline rail.
    private(set) var text = ""
    /// The frontmatter block (`---` to `---`, as written), for the properties
    /// panel. It changes only when a property does, so typing in the body
    /// redraws nothing above the text.
    private(set) var head = ""
    /// No words in it so far (a week's note says so): it changes with the
    /// first word only.
    private(set) var isBlank = true

    func read(_ text: String) {
        let head = MacSession.head(of: text), isBlank = MacWeekHeader.isBlank(text)
        if head != self.head { self.head = head }
        if isBlank != self.isBlank { self.isBlank = isBlank }
        // Not during the view update that loads the note (SwiftUI drops it).
        if text != self.text { DispatchQueue.main.async { self.text = text } }
    }
}

extension View {
    /// Makes the note at `path` the app's open one while this page is the one
    /// in use: the ••• menu, the edits made from it and a flush before a
    /// vault-wide read follow the page, not the last note that was loaded.
    func opensNote(_ path: String, in handle: EditorHandle) -> some View { modifier(OpenNote(path: path, handle: handle)) }
}

private struct OpenNote: ViewModifier {
    let path: String
    let handle: EditorHandle
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility

    func body(content: Content) -> some View {
        content.onChange(of: visibility.inUse, initial: true) { _, inUse in
            if inUse, let text = handle.text { session.setLive(path, text, handle) }
        }
    }
}

private struct OutlineFromText: View {
    let note: PageText
    let path: String
    let title: String?

    var body: some View { NoteOutline(path: path, text: note.text, title: title) }
}

/// The drawn name of a note whose text has no `# ` line, edited in place
/// (Tauri's note-inline-title, `drawnNameSource`): what names the note
/// changes. Its frontmatter `title:`; else its file name in a vault that
/// names files after titles (Obsidian), renamed with the links that point at
/// it; else a new `# ` line opens the text. Enter or leaving the field
/// commits, Esc puts the name back.
struct NoteTitleField: View {
    let path: String
    let title: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var draft = ""
    /// The name committed and not yet read back as `title`: a rename takes a
    /// moment, and leaving the field meanwhile must not commit it twice.
    @State private var sent: String?
    @FocusState private var focused: Bool
    private var current: String { sent ?? title }

    var body: some View {
        TextField("Untitled", text: $draft, axis: .vertical)
            .textFieldStyle(.plain)
            .font(MacTokens.font(MacTokens.textSubject, .semibold))
            .kerning(-0.02 * MacTokens.textSubject)
            .foregroundStyle(MacTokens.text)
            .lineLimit(1...4)
            .focused($focused)
            .onSubmit { commit() }
            .onKeyPress(.escape) {
                draft = current
                focused = false
                return .handled
            }
            .onChange(of: focused) { _, now in if !now { commit() } }
            .onAppear { draft = title }
            .onChange(of: title) { _, now in
                sent = nil
                if !focused { draft = now }
            }
            .accessibilityLabel("Note title")
            .accessibilityIdentifier("note.title")
    }

    private func commit() {
        let name = draft.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != current else { draft = current; return }
        let text = session.livePath == path && !session.liveText.isEmpty ? session.liveText : (try? store.vault.read(path)) ?? ""
        switch NoteTitleField.source(text: text, path: path, naming: store.vault.naming) {
        case .frontmatter:
            write(name) { NoteText.settingProperty($0, key: "title", value: .string(name)) }
        case .titleLine:
            write(name) { NoteTitleField.addingTitleLine(name, to: $0) }
        case .fileName:
            guard let note = store.note(at: path) else { draft = title; return }
            sent = name
            // Refused (the name is taken) or cleaned (`/` reads `-`): the
            // field shows the name the note has, not the one typed.
            FileActions.rename(note, to: name, store: store, session: session) {
                sent = nil
                if !focused { draft = title }
            }
        }
    }

    /// Writes the name in the note's text, and the links by the old one follow.
    private func write(_ name: String, _ change: @escaping (String) -> String) {
        let old = current
        let wrote = FileActions.edit(path, store: store, session: session, change)
        sent = wrote ? name : nil
        guard wrote else { return }
        session.liveEditor(of: path)?.flush()
        Task { await store.followTitle(of: path, from: old) }
    }

    enum Source: Equatable { case frontmatter, fileName, titleLine }

    /// core `drawnNameSource`: what the drawn name is read from.
    static func source(text: String, path: String, naming: NoteNaming) -> Source {
        let fmTitle = NoteText.frontmatterValues(text).first { $0.key == "title" }?.value.text.trimmingCharacters(in: .whitespaces)
        if let fmTitle, !fmTitle.isEmpty { return .frontmatter }
        if naming.byFileName, naming.daily.day(of: path) == nil, !NoteNaming.hasPlaceholderFileName(path) { return .fileName }
        return .titleLine
    }

    /// The text with `# name` as its first line, under the frontmatter.
    static func addingTitleLine(_ name: String, to text: String) -> String {
        let (yaml, body) = NoteText.splitFrontmatter(text)
        var head = yaml == nil ? "" : String(text[..<body.startIndex])
        // A note that is only its frontmatter may end at the closing fence.
        if !head.isEmpty, !head.hasSuffix("\n") { head += "\n" }
        let rest = body.drop { $0 == "\n" || $0 == "\r" }
        return head + "# " + name + "\n" + (rest.isEmpty ? "" : "\n" + rest)
    }
}

/// The properties under a note's own `# ` title, from the text as typed:
/// only this view follows the keystrokes, not the page around it.
private struct TitleProperties: View {
    let path: String
    let note: PageText
    let handle: EditorHandle

    var body: some View { NoteProperties(path: path, text: note.head, handle: handle, reveal: false, holdsRoom: false) }
}

/// Tauri's "Incoming backlinks (N)" under the note: each source's title in
/// the link colour over the line that links here. Folded, the header line is
/// all there is (Mario 2026-12-23), as On this day.
struct IncomingBacklinks: View {
    let links: [Backlink]
    @Environment(MacSession.self) private var session
    /// backlink-sort.ts: "title" | "date" | "mentions", and its direction.
    @AppStorage("kore.mac.backlinks.sort") private var sortField = "date"
    @AppStorage("kore.mac.backlinks.ascending") private var ascending = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How many sources are drawn: the first ones open in the turn of the
    /// click, in one movement; a long list adds the rest a batch a frame, so
    /// no run-loop turn lays out all of them (150 took 255 ms in one turn).
    @State private var drawn = Self.batch
    private static let batch = 24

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
        // A plain button popping an AppKit menu: SwiftUI's Menu is an AppKit
        // view, measured by Auto Layout on every layout of the footer (most
        // of the time opening a long list took).
        Button {
            let items: [MenuAction] = [
                .button("Expand all") { PageFold.perform { session.backlinksOpen = true } },
                .button("Collapse all") { PageFold.perform { session.backlinksOpen = false } },
                .divider,
            ] + Self.sorts.map { field, label in
                .button(sortField == field ? label + (ascending ? "  ↑" : "  ↓") : label) {
                    if sortField == field { ascending.toggle() } else { sortField = field; ascending = field == "title" }
                }
            }
            let at = NSEvent.mouseLocation
            DispatchQueue.main.async { _ = NSMenu(items).popUp(positioning: nil, at: at, in: nil) }
        } label: {
            KoreIcon(name: "MoreHorizontal", size: 14).foregroundStyle(MacTokens.textMuted).frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .iconHelp("Backlinks options")
    }
    /// Folded at the start of each session (Tauri #1007, Mario 2026-12-13).
    /// Once opened it stays open across notes until Kore quits.
    ///
    /// A page kept out of sight reads the choice it last showed, not the
    /// session's: opening the list on one page no longer lays out the lists
    /// of every kept page (6 of them took 220 ms in the bench).
    private var open: Bool { visibility.front ? session.backlinksOpen : held }
    @Environment(\.pageVisibility) private var visibility
    @State private var held = false

    /// Bodies evaluated, for the bench.
    @MainActor static var bodies = 0

    var body: some View {
        let _ = Self.bodies += 1
        if links.isEmpty {
            Color.clear.frame(height: 1)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: MacTokens.space1) {
                Button { PageFold.perform { session.backlinksOpen.toggle() } } label: {
                    HStack(spacing: MacTokens.space2) {
                        KoreIcon(name: "ChevronDown", size: 12)
                            .rotationEffect(.degrees(open ? 0 : -90))
                            .animation(reduceMotion ? nil : MacTokens.snappy, value: open)
                        Text("Incoming backlinks (\(links.count))")
                            .font(MacTokens.font(MacTokens.textSm))
                    }
                    .foregroundStyle(MacTokens.textMuted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.korePlain)
                .accessibilityValue(open ? "Expanded" : "Collapsed")
                menu
                }
                if open {
                    // Equatable rows: adding a batch evaluates the new ones alone.
                    VStack(alignment: .leading, spacing: MacTokens.space4) {
                        ForEach(sorted.prefix(drawn)) { BacklinkRow(link: $0).equatable() }
                    }
                    .padding(.top, MacTokens.space4)
                    .transition(.foldReveal)
                }
            }
            .padding(.top, MacTokens.space8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: open ? links.count : -1) { await drawTheRest() }
        }
    }

    /// The sources past the first batch, one batch a frame while the list is open.
    private func drawTheRest() async {
        if visibility.front { held = session.backlinksOpen }
        guard open else { drawn = Self.batch; return }
        while drawn < links.count {
            try? await Task.sleep(for: .milliseconds(16))
            if Task.isCancelled || !open { return }
            drawn += Self.batch
        }
    }
}

/// One source in the incoming backlinks: its title over the line that links here.
private struct BacklinkRow: View, Equatable {
    let link: Backlink
    @Environment(MacSession.self) private var session

    nonisolated static func == (a: BacklinkRow, b: BacklinkRow) -> Bool { a.link == b.link }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            Button(link.note.displayTitle) { session.go(.note(link.note.path)) }
                .buttonStyle(.korePlain)
                .font(MacTokens.font(MacTokens.textSm))
                .foregroundStyle(MacTokens.accent)
            let (task, words) = IncomingBacklinks.unmarked(link.context)
            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                if let task {
                    KoreIcon(name: task ? "CheckCircle" : "Circle", size: 14)
                        .foregroundStyle(task ? MacTokens.accent : MacTokens.textMuted)
                        .onFirstTextLine(MacTokens.textSm)
                }
                Text(IncomingBacklinks.readable(words))
                    .font(MacTokens.font(MacTokens.textSm))
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(3)
            }
        }
        .padding(.leading, MacTokens.space5)
    }
}

extension IncomingBacklinks {
    /// The line without its list or task marker, and whether a task is done.
    static func unmarked(_ line: String) -> (task: Bool?, words: String) {
        if let marker = line.range(of: #"^[-*+] \#(TaskMarks.box) "#, options: .regularExpression) {
            return (TaskMarks.closed(in: line[marker]), String(line[marker.upperBound...]))
        }
        guard let marker = line.range(of: #"^[-*+] "#, options: .regularExpression) else { return (nil, line) }
        return (nil, String(line[marker.upperBound...]))
    }

    /// A backlink's line as the editor shows it: `[[Target|alias]]` reads as
    /// its words in the link colour, never with its brackets.
    @MainActor static func readable(_ context: String) -> AttributedString {
        if let known = readableMade[context] { return known }
        let made = makeReadable(context)
        if readableMade.count > 2000 { readableMade.removeAll(keepingCapacity: true) }
        readableMade[context] = made
        return made
    }

    /// Lines already made readable: the list draws again on every page change.
    @MainActor private static var readableMade: [String: AttributedString] = [:]

    private static func makeReadable(_ context: String) -> AttributedString {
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
