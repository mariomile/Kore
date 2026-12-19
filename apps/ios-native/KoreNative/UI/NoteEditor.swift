import AppIntents
import PhotosUI
import UniformTypeIdentifiers
import SwiftUI
import UIKit

/// The note page: a TextKit 2 text view over the note's Markdown, styled live
/// by `MarkdownStyler`, saved to the vault 800 ms after the last keystroke and
/// again when the page goes away.
struct NoteEditorScreen: View {
    let note: NoteSummary
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    @State private var backlinks: [Backlink]?
    @State private var showBacklinks = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var moving = false
    @State private var confirmDelete = false
    @State private var addingTag = false
    @State private var chrome = NoteChromeModel()
    @State private var showAbout = false
    @State private var showVersions = false
    /// The file's text while it carries conflict markers.
    @State private var conflicted: String?
    /// An earlier version over the page (Kore Cloud's Versions).
    @State private var versionPreview: VersionPreview?
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(GitHubSync.self) private var github
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        page
            .modifier(NoteChromeSheets(model: chrome, note: note))
            .modifier(LineAuthorsLoader(path: note.path, chrome: chrome))
            .modifier(NoteFileActions(note: note, renaming: $renaming, newName: $newName, moving: $moving, confirmDelete: $confirmDelete, run: fileAction))
            .sheet(isPresented: $showBacklinks) {
                BacklinksSheet(note: note, links: backlinks ?? []) { target in
                    Perf.shared.begin("note_open")
                    openNote(target)
                }
            }
            .sheet(isPresented: $showAbout) { NoteAboutSheet(note: note) }
            .sheet(isPresented: $showVersions) {
                NoteVersionsSheet(path: note.path) { picked in
                    withAnimation(.snappy) { versionPreview = picked }
                }
            }
            .overlay {
                if let versionPreview {
                    NoteVersionOverlay(path: note.path, preview: versionPreview) {
                        withAnimation(.snappy) { self.versionPreview = nil }
                    } restore: { source in
                        chrome.restoreVersion(source)
                    }
                    .transition(.opacity)
                }
            }
            .sheet(isPresented: $addingTag) {
                AddTagSheet(carried: carriedTags) { tag in
                    NotificationCenter.default.post(name: .koreAddTag, object: note.path, userInfo: ["tag": tag])
                }
            }
            .onAppear {
                PerfBench.lap("screen_appear")
                configureChrome()
                PerfBench.lap("chrome_configured")
            }
            .task(id: "\(note.path)|\(store.revision)") {
                let vault = store.vault, path = note.path
                let found = await Task.detached(priority: .userInitiated) { () -> String? in
                    guard let text = try? vault.read(path), ConflictMarkers.present(in: text) else { return nil }
                    return text
                }.value
                if found != conflicted { conflicted = found }
            }
            .task {
                // After the page is on screen: the lists sorted by last
                // opened redraw for it, and that work must not delay the note.
                try? await Task.sleep(for: .milliseconds(500))
                store.recordOpen(note.path)
            }
            .onChange(of: store.types) { _, types in chrome.fileTypes = types }
            .task {
                let found = await store.backlinks(to: note)
                withAnimation(.snappy) { backlinks = found }
            }
            .overlay(alignment: .bottom) {
                if chrome.clash { ClashBanner(chrome: chrome) }
            }
    }

    /// A file that already holds git conflict markers (from the Mac or
    /// another tool) opens as Tauri's protected view: both sides, and what
    /// to keep. The editor would not round-trip the markers.
    @ViewBuilder private var editorOrConflict: some View {
        if let conflicted {
            ConflictNoteView(text: conflicted, path: note.path) { resolved in
                store.didSave(path: note.path, text: resolved)
                withAnimation(.snappy) { self.conflicted = nil }
            }
            .environment(store)
        } else {
            NoteEditor(path: note.path, vault: store.vault, folder: note.folder, backlinks: backlinks, chrome: chrome, onOpenLink: { openNote(link: $0, in: store) }, suggest: { store.suggestions(for: $0) }, suggestTags: { store.tagSuggestions(for: $0) }, typeOf: { store.types(of: $0).first }, onTag: { addingTag = true }, resolve: { store.resolve($0) }, seed: { NoteTemplates.seed(forPath: note.path, dailyDate: store.dailyDate(of: note.path), vault: store.vault) }, onSaved: { text, outcome in
                store.didSave(path: note.path, text: text)
            }, onTitleSettled: { title in
                // The page was left with a new title line: the file takes it.
                let vault = store.vault, note = note
                guard !NoteTemplates.isTemplate(note.path, in: vault),
                      let stem = TitleRename.stem(for: title, currentStem: NoteNaming.stem(note.path), byFileName: vault.naming.byFileName, taken: { name in
                          let folder = (note.path as NSString).deletingLastPathComponent
                          return FileManager.default.fileExists(atPath: vault.url(for: (folder.isEmpty ? "" : folder + "/") + name + ".md").path)
                      }) else { return }
                Task { _ = try? await store.rename(note, to: stem) }
            })
        }
    }

    private var page: some View {
        editorOrConflict
        .ignoresSafeArea(.container, edges: .bottom)
        .background(Color(token: Tokens.surfaceApp))
        // On-screen awareness: "summarize this", "share this" mean this note.
        .appEntityIdentifier(EntityIdentifier(for: NoteEntity.self, identifier: note.path))
        // Never shown (the folder is the bar's middle): it names this note
        // in the back button's long-press history (BackHistoryButton).
        .navigationTitle(note.displayTitle)
        // Our own back button, with the history on a long press (BackHistory).
        .navigationBarBackButtonHidden(true)
        .navigationBarTitleDisplayMode(.inline)
        // The bar stays: back, the outline and the note's actions are always one tap away.
        .toolbar { toolbarItems }
        // Focus mode: the header steps away; its small bar keeps the way out.
        .toolbar(FocusMode.shared.active ? .hidden : .automatic, for: .navigationBar)
        .overlay(alignment: .topTrailing) { FocusModeBar().padding(.trailing, Tokens.space4).padding(.top, Tokens.space2) }
        .onDisappear { FocusMode.shared.set(false) }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
            ToolbarItem(placement: .topBarLeading) { BackHistoryButton() }
            // Where the note lives, centred in the bar (Tauri's two nearest
            // folders, #863).
            ToolbarItem(placement: .principal) {
                // As on Tauri (screens/note.tsx): the folder until the note's
                // own title scrolls away, then the title in its place.
                if note.folder.isEmpty || chrome.pastTitle {
                    Text(note.displayTitle)
                        .font(.kore(.headline))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                        .opacity(chrome.pastTitle ? 1 : 0)
                        .accessibilityHidden(!chrome.pastTitle)
                        .animation(.easeOut(duration: 0.15), value: chrome.pastTitle)
                } else {
                    NoteBreadcrumb(folder: note.folder)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                // One button, as on Tauri: the outline and the notes linking
                // here are in its menu with the note's actions.
                Menu {
                    if !NoteTemplates.isTemplate(note.path, in: store.vault) {
                        Button { showAbout = true } label: { Label("About this note", image: "Info") }
                        Divider()
                    }
                    if chrome.hasOutline {
                        Button { chrome.present(.outline) } label: { Label("Outline", image: "List") }
                    }
                    Button { chrome.find() } label: { Label("Find in Note", image: "Search") }
                    // As Tauri's iPhone: the page goes quiet, the keyboard
                    // stays down, and the pill reads "Focus" until you type.
                    Button {
                        withAnimation(.snappy) { FocusMode.shared.set(true) }
                    } label: { Label("Focus mode", image: "Locate") }
                    if cloud.connected || VersionsDemo.on {
                        Button { showVersions = true } label: { Label("Versions", image: "History") }
                    }
                    Button { showBacklinks = true } label: {
                        Label(backlinks.map { $0.isEmpty ? "Linked from" : "Linked from \($0.count) \($0.count == 1 ? "note" : "notes")" } ?? "Linked from", image: "WikiLink")
                    }
                    Divider()
                    // Pin, Rename and Move share one row, and the note's
                    // shape (type, tag, properties, icon, cover) sits one
                    // level down, so every action fits on screen at once.
                    ControlGroup {
                        Button {
                            Task { await store.setPinned(!pinned, note: note) }
                        } label: { Label(pinned ? "Unpin" : "Pin", image: pinned ? "PinOff" : "Pin") }
                        Button {
                            newName = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
                            renaming = true
                        } label: { Label("Rename", image: "Pencil") }
                        Button { moving = true } label: { Label("Move", image: "FolderMove") }
                    }
                    .controlGroupStyle(.compactMenu)
                    Menu {
                        Button { chrome.present(.types) } label: { Label(chrome.types.isEmpty ? "Add a type" : "Add another type", image: "Sym-widget") }
                        Button { addingTag = true } label: { Label("Add tag", image: "Hash") }
                        Button { chrome.present(.properties(nil)) } label: { Label("Properties", image: "Sliders") }
                        NoteChromeMenuItems.Appearance(model: chrome, periodic: store.dailyDate(of: note.path) != nil || chrome.week != nil)
                    } label: { Label("Type, tags and look", image: "Sliders") }
                    NoteChromeMenuItems.Lock(model: chrome)
                    NoteChromeMenuItems.PrivateLink(model: chrome, signedIn: github.signedIn)
                    NoteChromeMenuItems.ExportHTML(model: chrome)
                    if cloud.connected || VersionsDemo.on { NoteChromeMenuItems.LineAuthors() }
                    NoteActions(note: note)
                    Divider()
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", image: "Trash") }
                } label: {
                    KoreIcon(name: "MoreHorizontal")
                }
                .accessibilityLabel("Note actions")
            }
    }

    /// The tags in the note's frontmatter now, so Add tag never offers them.
    private var carriedTags: [String] {
        let text = (try? store.vault.read(note.path)) ?? ""
        return NoteProperty.parse(text).first { $0.key == "tags" }?.value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
    }

    /// What the page's header, footer and sheets need to reach the vault and the stack.
    private func configureChrome() {
        chrome.path = note.path
        chrome.title = note.title
        chrome.vault = store.vault
        chrome.store = store
        chrome.fileTypes = store.types
        chrome.addTag = { addingTag = true }
        let current = note
        chrome.moveTo = { folder in
            let store = self.store
            fileAction("Moving note") { try await store.move(current, toFolder: folder) }
        }
        let store = self.store, open = openNote
        chrome.openNote = { target in
            Perf.shared.begin("note_open")
            open(target)
        }
        chrome.openSource = { source in
            if let day = store.dailyDate(of: source.path) {
                NotificationCenter.default.post(name: .koreOpenDay, object: day)
            } else {
                Perf.shared.begin("note_open")
                open(source)
            }
        }
        let adding = $addingTag
        chrome.addTag = { adding.wrappedValue = true }
        chrome.reloadSchemas(force: true)
    }

    private var pinned: Bool { store.note(at: note.path)?.pinned ?? note.pinned }

    /// Renames or moves the file, then shows the note again at its new path.
    private func fileAction(_ label: String, _ run: @escaping () async throws -> NoteSummary) {
        NotificationCenter.default.post(name: .koreRetireEditor, object: note.path)
        Task {
            do {
                let moved = try await run()
                Haptics.notify(.success)
                dismiss()
                try? await Task.sleep(for: .milliseconds(350))
                openNote(moved)
            } catch {
                // The file stayed: the editor goes back to saving it.
                NotificationCenter.default.post(name: .koreRetireEditor, object: note.path, userInfo: ["revive": true])
                Operations.shared.fail(label, error.localizedDescription)
            }
        }
    }
}

extension EnvironmentValues {
    /// The editor's tab is the one on screen: a long note behind another tab
    /// waits to fill in (`PageFill`).
    @Entry var editorTabActive: Bool = true
}

struct NoteEditor: UIViewRepresentable {
    let path: String
    let vault: Vault
    var placeholder: String? = nil
    /// The page colour: Kore's app surface, as the Tauri note page.
    var background: UIColor = Tokens.surfaceApp
    /// The note page's header and footer (folder, properties, "Linked
    /// from"); nil for a bare editor such as the daily note.
    var folder: String? = nil
    var backlinks: [Backlink]? = nil
    /// The header and footer's model: the page owns it to open sheets and edit the text through it.
    var chrome = NoteChromeModel()
    /// A footer of backlinks without a header (a day in Daily).
    var withBacklinks = false
    /// What scrolls above the text on a page without a folder header (the
    /// day's title and events in Daily, which scroll away as on Tauri).
    var pageHeader: AnyView? = nil
    /// Called with a `[[link]]` target when one is tapped.
    var onOpenLink: (String) -> Void = { _ in }
    /// Notes to offer while typing `[[query`.
    var suggest: (String) -> [NoteSummary] = { _ in [] }
    /// Tags to offer while typing `#query`.
    var suggestTags: (String) -> [String] = { _ in [] }
    /// A note's type (its first typed frontmatter tag), for the pickers' rows.
    var typeOf: (String) -> NoteType? = { _ in nil }
    /// The toolbar's `#`: opens the note's tag picker where there is one
    /// (a note page), else types a `#` (the daily note), as on Tauri.
    var onTag: (() -> Void)? = nil
    /// The note a `[[link]]` names, for embedded notes and link previews.
    var resolve: (String) -> NoteSummary? = { _ in nil }
    /// What a note with no file yet starts from (a periodic note's template);
    /// shown, never written until the note is edited.
    var seed: (() -> String?)? = nil
    let onSaved: (String, Vault.SaveOutcome) -> Void
    /// The note page was left with a changed title line (the words).
    var onTitleSettled: ((String) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        let c = Coordinator(path: path, vault: vault, chrome: chrome, onOpenLink: onOpenLink, suggest: suggest, suggestTags: suggestTags, typeOf: typeOf, onTag: onTag, resolve: resolve, seed: seed, onSaved: onSaved)
        c.onTitleSettled = onTitleSettled
        return c
    }

    func makeUIView(context: Context) -> NoteTextView {
        PerfBench.lap("make_view")
        PerfBench.stamp("editor_make")
        let view = NoteTextView(usingTextLayoutManager: true)
        let c = context.coordinator
        ScrollProbe.log("make_view \(path)")
        // The tag list loads off the main thread: start it now so the `#` picker has it by the first keystroke.
        _ = suggestTags("")
        view.delegate = c
        view.backgroundColor = background
        view.tintColor = Tokens.accent
        // Tauri's phone gutter: 16pt, the title's and the body's left edge alike.
        view.baseInsets = UIEdgeInsets(top: Tokens.space2, left: Tokens.space4 - 5, bottom: 120, right: Tokens.space4 - 5)
        view.textContainerInset = view.baseInsets
        if folder != nil || withBacklinks {
            // Below the text, and its links arrive later anyway: made once
            // the note is on screen, not before its first frame.
            c.addFooter = { [weak c, weak view] in
                guard let c, let view else { return }
                // Pinned to the top of its frame, and measured again whenever its
                // height changes (a section folding, "On this day" arriving):
                // otherwise SwiftUI centres shorter content in the old frame, and
                // the sections drift down into empty room.
                let footer = UIHostingController(rootView: VStack(spacing: 0) {
                    BacklinksFooter(model: c.chrome)
                    OnThisDayFooter(model: c.chrome)
                }
                // Its own height, whatever room the frame gives it: that is what is measured.
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { [weak view] _, _ in
                    DispatchQueue.main.async { view?.chromeChanged() }
                }
                .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                .repaintsWithAppearance().ignoresSafeArea(.keyboard))
                footer.view.backgroundColor = .clear
                // Laid in the text, not the screen: the keyboard must not push it up.
                footer.safeAreaRegions = []
                c.hosts.append(footer)
                view.footer = footer.view
            }
            // Tauri's note screen and day slide: `min-h-[30dvh]` on the editor.
            view.bodyMinHeight = UIScreen.main.bounds.height * 0.3
            if folder == nil, let pageHeader {
                // Measured again when its height changes, as the footer.
                let header = UIHostingController(rootView: pageHeader
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { [weak view] _, _ in
                        DispatchQueue.main.async { view?.chromeChanged() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                    .repaintsWithAppearance().ignoresSafeArea(.keyboard))
                header.view.backgroundColor = .clear
                // Laid in the text, not the screen: the keyboard must not push it up.
                header.safeAreaRegions = []
                c.hosts.append(header)
                view.header = header.view
            }
            if let folder {
                c.chrome.isPage = true
                c.styler.hidesTagMembership = true
                c.chrome.titleFoldChanged = { [weak c, weak view] in
                    guard let c, let view else { return }
                    c.styler.setTitleFold(c.chrome.titleFold, in: view.textStorage)
                }
                c.chrome.relayout = { [weak view] in
                    guard let view, view.window != nil else { return }
                    view.chromeChanged()
                    view.layoutIfNeeded()
                }
                let header = UIHostingController(rootView: NoteHeader(folder: folder, model: c.chrome).repaintsWithAppearance())
                header.view.backgroundColor = .clear
                // Laid in the text, not the screen: the keyboard must not push it up.
                header.safeAreaRegions = []
                c.hosts.append(header)
                view.header = header.view
                let fields = UIHostingController(rootView: NoteHeader(folder: folder, model: c.chrome, part: .fields).repaintsWithAppearance())
                fields.view.backgroundColor = .clear
                // Laid in the text, not the screen: the keyboard must not push it up.
                fields.safeAreaRegions = []
                c.hosts.append(fields)
                view.belowTitle = fields.view
                // The room under the title is its spacing after, set by the
                // styler; on the next turn, not inside the layout pass asking.
                view.onTitleRoom = { [weak c, weak view] height in
                    DispatchQueue.main.async {
                        guard let c, let view else { return }
                        c.styler.setTitleRoom(height, in: view.textStorage)
                        // Settle the body after the title spacing changes, before
                        // the next interaction asks TextKit for line positions.
                        view.setNeedsLayout()
                        view.layoutIfNeeded()
                    }
                }
            }
        }
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.autocorrectionType = EditorPrefs.autocorrect ? .default : .no
        view.spellCheckingType = EditorPrefs.spellCheck ? .default : .no
        view.useSmoothCaret(EditorPrefs.smoothCaret)
        view.smartDashesType = .no
        view.smartQuotesType = .no
        view.typingAttributes = c.styler.baseAttributes
        view.textStorage.delegate = c.styler
        view.fill = PageFill(view: view, styler: c.styler)
        view.fill?.isActive = context.environment.editorTabActive
        c.observe(UIContentSizeCategory.didChangeNotification) { [weak c, weak view] _ in
            MainActor.assumeIsolated {
                Tokens.bodySize = Tokens.scaledBody()
                guard let c, let view else { return }
                c.styler.resize(view.textStorage)
                (view as? NoteTextView)?.chromeChanged()
            }
        }
        c.styler.images = c.images
        c.styler.folded = HeadingFolds.read(path)
        c.styler.contentWidth = UIScreen.main.bounds.width - view.baseInsets.left - view.baseInsets.right - 2 * view.textContainer.lineFragmentPadding
        view.images = c.images
        c.images.onChange = { [weak c] in c?.restyleEmbeds() }
        c.images.onPixels = { [weak c] in (c?.textView as? NoteTextView)?.redrawText() }
        c.setUpEmbeds(in: view)
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.previewArrived), name: LinkPreviews.changed, object: nil)
        view.onTextWidth = { [weak c] width in c?.textWidthChanged(width) }
        view.onFullEdit = { [weak c] in c?.styler.needsFullRestyle = true }
        view.onPaste = { [weak c, weak view] in
            guard let c, let view else { return false }
            return c.paste(in: view)
        }
        c.layout.host = view
        let rail = OutlineRail()
        rail.onJump = { [weak view] in view?.reveal($0) }
        rail.current = { [weak view] in view?.currentSection() }
        view.outline = rail
        view.textLayoutManager?.delegate = c.layout

        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = c
        view.addGestureRecognizer(tap)
        // A double tap on a link selects its word instead of opening it.
        let linkDoubleTap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.linkDoubleTapped(_:)))
        linkDoubleTap.numberOfTapsRequired = 2
        linkDoubleTap.delegate = c
        view.addGestureRecognizer(linkDoubleTap)
        c.linkTap = tap
        c.linkDoubleTap = linkDoubleTap

        view.makeBar = { [weak c] in
            let bar = FormatBar { [weak c] action in c?.apply(action) }
            c?.bar = bar
            return bar
        }
        view.onEscape = { [weak c] in c?.closeSlash() ?? false }
        view.onCommand = { [weak c] command in c?.run(command) }
        // ⌘F, and Find in Note from the page's menu: UIKit's find bar, with replace.
        view.enableFind()
        c.chrome.resolveClash = { [weak c] choice in c?.resolveClash(choice) }
        c.chrome.find = { [weak view] in
            guard let view else { return }
            // After the menu closes, or the find bar has no window to sit in.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                view.findInteraction?.presentFindNavigator(showingReplace: true)
            }
        }
        // Focus mode ended (its bar, or leaving the note): every block lit again.
        c.observe(FocusMode.changed) { [weak view] _ in
            guard let view else { return }
            MainActor.assumeIsolated { FocusMode.light(view, active: FocusMode.shared.active) }
        }
        c.blockDrag = BlockDrag(view: view) { [weak c] in c?.didMoveBlock() }
        let tags = TagActionsMenu(view: view)
        tags.open = { [weak c] tag in c?.openTagFromMenu(tag) }
        tags.convert = { [weak c] tag in c?.convertTaggedLineFromMenu(tag) }
        c.tagMenu = tags
        let looks = LinkLookMenu(view: view)
        looks.spot = { [weak c, weak view] point in
            guard let c, let view else { return nil }
            return c.linkSpot(at: point, in: view)
        }
        looks.replace = { [weak c, weak view] range, markdown in
            guard let c, let view else { return }
            let url = LinkLooks.spot(in: view.textStorage.string as NSString, at: range.location)?.url
            view.edit(range, markdown)
            c.textViewDidChange(view)
            if let url { c.readPostCard(url, head: markdown, near: range.location, in: view) }
        }
        looks.open = { [weak c] url in c?.openExternally(url) }
        c.linkLooks = looks
        (view as? NoteTextView)?.cardMenu = { [weak c, weak view, weak looks] point in
            guard let c, let view, let looks, let found = c.cardButton(at: point, in: view), found.appearance,
                  let spot = c.linkSpot(at: point, in: view)?.spot else { return nil }
            return (looks.menu(for: spot), found.rect)
        }
        let holdLink = HoldLink(view: view)
        holdLink.carry = c.blockDrag
        holdLink.allows = { [weak c, weak view] range in
            guard let c, let view, c.blockSelector?.active != true else { return false }
            return c.linkable(range, in: view)
        }
        holdLink.candidates = { [weak c] words in c?.linkCandidates(words) ?? [] }
        holdLink.commit = { [weak c, weak view] range, words, note in
            guard let c, let view else { return }
            c.link(range, words: words, to: note, in: view)
        }
        c.holdLink = holdLink
        let ink = AgentInkMarks(view: view, path: path, vault: vault, styler: c.styler)
        c.inkMarks = ink
        let live = AgentLiveMarks(view: view, path: path)
        c.liveMarks = live
        // The away card in the day's header can grow or go: measure again.
        view.onChromeLaidOut = { [weak ink] in ink?.place() }
        DispatchQueue.main.async { [weak ink] in ink?.refresh() }
        c.observe(.koreAgentInkChanged) { [weak view] _ in
            view?.chromeChanged()
        }
        c.blockDrag?.skip = { [weak c, weak view, weak holdLink] point in
            guard let c, let view else { return false }
            // Selecting, a hold on any block carries the selection.
            if c.blockSelector?.active == true { return false }
            return c.linkSpot(at: point, in: view) != nil || holdLink?.claims(point) == true
        }
        let selector = BlockSelector(view: view, editor: c)
        selector.needsFocus = folder == nil
        c.blockSelector = selector
        // A hold while blocks are selected carries them all (BlockSelector.group);
        // a hold let go in place selects the block.
        c.blockDrag?.group = { [weak selector] range in selector?.group(holding: range) }
        c.blockDrag?.groupMoved = { [weak selector] starts in selector?.moved(to: starts) }
        c.blockDrag?.heldStill = { [weak selector] start in selector?.select(start) }
        // The page laid out again: the selected blocks' cards follow their blocks.
        let laidOut = view.onChromeLaidOut
        view.onChromeLaidOut = { [weak selector] in
            laidOut?()
            selector?.relayout()
        }

        if let placeholder {
            let label = UILabel()
            label.text = placeholder
            label.font = Tokens.prose(Tokens.bodySize)
            label.textColor = Tokens.textMuted
            label.isUserInteractionEnabled = false
            label.accessibilityIdentifier = "editor-placeholder"
            view.placeholderLabel = label
            c.placeholder = label
        }

        c.textView = view
        PerfBench.lap("view_built")
        c.load()
        c.observeDiskChanges()
        return view
    }

    func updateUIView(_ view: NoteTextView, context: Context) {
        view.fill?.isActive = context.environment.editorTabActive
        guard folder != nil || withBacklinks else { return }
        // Read here so a day's "On this day" arriving lays the footer out again.
        let onThisDay = context.coordinator.chrome.onThisDay
        if onThisDay != context.coordinator.shownOnThisDay {
            context.coordinator.shownOnThisDay = onThisDay
            DispatchQueue.main.async { view.chromeChanged() }
        }
        guard context.coordinator.chrome.backlinks != backlinks else { return }
        context.coordinator.chrome.backlinks = backlinks
        // The footer redraws on the next turn; then it can be measured.
        DispatchQueue.main.async { view.chromeChanged() }
    }

    static func dismantleUIView(_ view: NoteTextView, coordinator: Coordinator) {
        view.webEmbeds?.tearDown()
        coordinator.hideSlash()
        coordinator.liveMarks?.disappeared()
        coordinator.flush()
        coordinator.closed = true
        coordinator.settleTitle()
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate, PHPickerViewControllerDelegate {
        /// Focus mode's word count, once typing pauses (300 ms), never per key.
        private var focusTimer: Timer?
        func focusCount(_ view: UITextView) {
            focusTimer?.invalidate()
            focusTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak view] _ in
                guard let view else { return }
                MainActor.assumeIsolated { FocusMode.shared.report(String(NoteText.splitFrontmatter(view.textStorage.string).1)) }
            }
        }

        let path: String
        let vault: Vault
        let onSaved: (String, Vault.SaveOutcome) -> Void
        let onOpenLink: (String) -> Void
        let suggest: (String) -> [NoteSummary]
        let suggestTags: (String) -> [String]
        let typeOf: (String) -> NoteType?
        let onTag: (() -> Void)?
        let resolve: (String) -> NoteSummary?
        weak var bar: FormatBar?
        let styler = MarkdownStyler()
        /// When a key reached `shouldChangeTextIn` (the next-frame timer's
        /// start); its edit is timed from the storage edit.
        private var keyTyped: UInt64?
        /// What this editor listens to, until it goes.
        private var observers: [NSObjectProtocol] = []
        func observe(_ name: Notification.Name, _ heard: @escaping @Sendable (Notification) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main, using: heard))
        }
        let layout = EditorLayout()
        lazy var images = EditorImages(vault: vault, folder: (path as NSString).deletingLastPathComponent)
        /// What the page's header and footer show.
        let chrome: NoteChromeModel
        /// The header's and footer's hosting controllers, kept alive here.
        var hosts: [UIViewController] = []
        /// Puts the backlinks and "On this day" under the note, once.
        var addFooter: (() -> Void)?
        /// The "On this day" the footer was last laid out with.
        var shownOnThisDay: OnThisDay?
        weak var textView: UITextView?
        weak var placeholder: UILabel?
        var blockDrag: BlockDrag?
        var linkLooks: LinkLookMenu?
        var holdLink: HoldLink?
        var inkMarks: AgentInkMarks?
        var liveMarks: AgentLiveMarks?
        /// The YouTube preview playing in this note, if any.
        var player: InlinePlayer?
        /// Where the playing video's preview line was last found.
        private var playerLine = 0

        deinit {
            CaretMemory.flush()
            player?.stop()
            observers.forEach(NotificationCenter.default.removeObserver)
        }
        /// Swipe-selected blocks and the action bar's commands.
        var blockSelector: BlockSelector?
        /// The slash menu while it is open, the `/query` it answers, and the
        /// slash Esc closed (it stays closed until that slash is gone).
        private var slashMenu: SlashMenu?
        private var slash: (range: NSRange, query: String)?
        private var slashClosed: Int?
        /// The live cards, the frames and diagrams the reader chose to show,
        /// the embedded notes read so far, and where the page stood before a zoom.
        var web: WebEmbeds?
        var shown: Set<String> = []
        var noteCache: [String: EmbedBlock.NoteContent] = [:]
        var beforeZoom: NoteTextView.Place?
        /// The templates `/query` can pick, read when the menu opens.
        private var slashTemplates: [NoteTemplates.Entry]?
        /// Where "Image from Photos" puts the embed once a photo is picked.
        private var imageInsertAt: Int?
        /// The keyboard's frame on screen, so the menu never opens under it.
        private var keyboard: CGRect = .null

        /// The text as last read from or written to disk: the compare-before-write base.
        private var base = ""
        /// The file ends its lines with CRLF (Windows): the editor shows
        /// plain newlines and every save writes CRLF again, never mixed.
        private var crlf = false
        private func toDisk(_ text: String) -> String { crlf ? text.replacingOccurrences(of: "\n", with: "\r\n") : text }
        private func fromDisk(_ text: String) -> String { text.replacingOccurrences(of: "\r\n", with: "\n") }
        private var pendingSave: DispatchWorkItem?
        /// Set once the file was renamed, moved or deleted from the menu.
        private var retired = false
        /// Set once the page is gone: its last text is on its way to the file.
        var closed = false
        private let io = DispatchQueue(label: "app.kore.native.save", qos: .userInitiated)

        /// The template text shown on a note that has no file yet.
        private let seedProvider: (() -> String?)?
        private var seedText: String?

        init(path: String, vault: Vault, chrome: NoteChromeModel, onOpenLink: @escaping (String) -> Void, suggest: @escaping (String) -> [NoteSummary], suggestTags: @escaping (String) -> [String], typeOf: @escaping (String) -> NoteType?, onTag: (() -> Void)?, resolve: @escaping (String) -> NoteSummary?, seed: (() -> String?)?, onSaved: @escaping (String, Vault.SaveOutcome) -> Void) {
            self.resolve = resolve
            self.seedProvider = seed
            self.path = path
            self.vault = vault
            self.chrome = chrome
            self.onOpenLink = onOpenLink
            self.suggest = suggest
            self.suggestTags = suggestTags
            self.typeOf = typeOf
            self.onTag = onTag
            self.onSaved = onSaved
        }

        /// The note has opened once: later loads (a reload from disk) keep the caret.
        private var arrived = false
        /// The title line's words when the note opened, and what to do with
        /// a different one when the page is left.
        private var titleAtOpen: String?
        var onTitleSettled: ((String) -> Void)?

        /// The page is going away: a title line that changed names the file.
        func settleTitle() {
            guard let onTitleSettled, !retired, chrome.inlineName == nil, vault.naming.daily.date(of: path) == nil,
                  let text = textView?.textStorage.string, let title = TitleRename.title(of: text),
                  NoteNaming.fold(title) != NoteNaming.fold(titleAtOpen ?? "") else { return }
            // After the save in flight: the queue is serial.
            io.async { DispatchQueue.main.async { onTitleSettled(title) } }
        }

        @discardableResult
        func load() -> TextChange? {
            guard let view = textView else { return nil }
            ScrollProbe.log("note_load \(path) offset=\(view.contentOffset.y)")
            let disk = (try? vault.read(path)) ?? ""
            PerfBench.lap("read")
            base = disk
            // A private note never asks the web about its links (Kore's note pane).
            styler.previewsAllowed = !NoteText.isPrivate(disk)
            crlf = disk.contains("\r\n")
            let stored = fromDisk(disk)
            seedText = stored.isEmpty ? seedProvider?() : nil
            let text = seedText ?? Self.seeded(stored)
            // Decided on load, never per keystroke: typing a new title would
            // otherwise flash the old name above it until the rename settles.
            let naming = vault.naming
            let summary = NoteText.summarize(head: String(stored.prefix(NoteText.headLength)), path: path, naming: naming) { stored }
            var inlineName = naming.inlineTitle(text: stored, name: summary.title, path: path)
            // A daily note opened as a page (from its folder, a search) has
            // no Daily header above it: its date is its title, as on Tauri.
            if inlineName == nil, chrome.isPage, let day = naming.daily.date(of: path) {
                inlineName = DatePrefs.mobileDayTitle(day)
            }
            if chrome.inlineName != inlineName { chrome.inlineName = inlineName }
            styler.demotesTitleLine = inlineName != nil
            let storage = view.textStorage
            // Only the lines that changed are replaced: on a reload the page
            // keeps its layout, and its place. The styler styles the edit.
            let change = TextChange(from: storage.string, to: text)
            // Appending lines below the reader is a local edit. Restyling
            // the viewport here discards TextKit's anchor during a sync.
            if storage.length == 0 || change.range.location < storage.length { styler.needsFullRestyle = true }
            storage.replaceCharacters(in: change.range, with: NSAttributedString(string: change.string, attributes: styler.baseAttributes))
            PerfBench.lap("styled")
            // A new text from disk: nothing typed before it can be undone into it.
            view.undoManager?.removeAllActions()
            placeTitleLine()
            placeholder?.isHidden = !text.isEmpty
            view.setNeedsLayout()
            PerfBench.lap("placed")
            refreshProperties(text)
            readLink(stored)
            PerfBench.lap("properties")
            refreshOutline()
            inkMarks?.refresh()
            tintLines()
            guardWritingTools(text, in: view)
            PerfBench.lap("load_done")
            PerfBench.stamp("editor_loaded")
            if text == "# " {
                view.selectedRange = NSRange(location: 2, length: 0)
                view.becomeFirstResponder()
            } else if text != stored, seedText == nil {
                // The seeded bullet: the caret waits inside it.
                view.selectedRange = NSRange(location: (text as NSString).length, length: 0)
            } else if !arrived, seedText == nil, !text.isEmpty {
                // Back in a note: the caret where it was left, else the end of
                // its title line (a daily note has none: it starts at the top).
                let length = (text as NSString).length
                if let saved = CaretMemory.saved(path) {
                    view.selectedRange = CaretMemory.clamped(saved, to: length)
                } else if chrome.inlineName == nil, let line = styler.titleLineRange(in: text as NSString) {
                    view.selectedRange = NSRange(location: CaretMemory.titleEnd(of: line, in: text as NSString), length: 0)
                }
                // No restyle here: the line shows its markup once editing begins.
            }
            if !arrived { titleAtOpen = TitleRename.title(of: text) }
            arrived = true
            // First frame on screen: the next runloop turn, after layout and commit.
            DispatchQueue.main.async { [weak self] in
                PerfBench.lap("next_turn")
                view.layoutIfNeeded()
                PerfBench.lap("laid_out")
                // The frame itself as well: the display refresh after it was committed.
                let opened = Perf.shared.elapsed("note_open").map { DispatchTime.now().uptimeNanoseconds - UInt64($0 * 1_000_000) }
                Perf.shared.end("note_open")
                if let opened {
                    PerfBench.afterNextFrame { Perf.shared.record("note_open_frame", ms: Double(DispatchTime.now().uptimeNanoseconds - opened) / 1_000_000) }
                }
                PerfBench.launchMark("launch_first_note")
                PerfBench.afterNextFrame {
                    (view as? NoteTextView)?.fill?.start()
                    self?.addFooter?()
                    self?.addFooter = nil
                }
                self?.revealAnchor(in: view)
                self?.liveMarks?.appeared()
            }
            return change
        }

        /// A link into this note named a heading or a block: scroll to it, once.
        private func revealAnchor(in view: UITextView) {
            guard let anchor = IntentInbox.shared.anchor, anchor.path == path, let page = view as? NoteTextView else { return }
            IntentInbox.shared.anchor = nil
            if anchor.find { showMatch(anchor.target, in: page) } else { _ = jumpToHeading("#" + anchor.target, in: page) }
        }

        /// A search result opened: its words scroll into view under a soft
        /// accent wash that fades, as the result row marks them (Tauri's
        /// `searchText`). The whole query first, else its longest word.
        private func showMatch(_ query: String, in view: NoteTextView) {
            let text = view.textStorage.string as NSString
            let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            var range = text.range(of: query, options: options)
            if range.location == NSNotFound,
               let word = query.split(separator: " ").map(String.init).filter({ $0.count > 1 && !$0.contains(":") }).max(by: { $0.count < $1.count }) {
                range = text.range(of: word, options: options)
            }
            guard range.location != NSNotFound else { return }
            view.reveal(range.location)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak view] in
                guard let view, let start = view.position(from: view.beginningOfDocument, offset: range.location),
                      let end = view.position(from: start, offset: range.length),
                      let span = view.textRange(from: start, to: end) else { return }
                for rect in view.selectionRects(for: span).map(\.rect) where rect.width > 0 {
                    let wash = UIView(frame: rect.insetBy(dx: -2, dy: 0))
                    wash.backgroundColor = Tokens.accentSoft
                    wash.layer.cornerRadius = 4
                    wash.isUserInteractionEnabled = false
                    // Under the text, never over it.
                    view.insertSubview(wash, at: 0)
                    UIView.animate(withDuration: 0.6, delay: 1.8, options: [.curveEaseOut]) { wash.alpha = 0 } completion: { _ in wash.removeFromSuperview() }
                }
            }
        }

        /// Another writer in this app (a Shortcut, Siri) changed the note:
        /// reload it when nothing typed here is waiting to be saved, keeping
        /// the caret where it was. With unsaved typing, compare-before-write
        /// still protects both versions.
        func observeDiskChanges() {
            observe(UIResponder.keyboardWillChangeFrameNotification) { [weak self] note in
                self?.keyboard = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .null
            }
            observe(UIResponder.keyboardWillHideNotification) { [weak self] _ in
                self?.keyboard = .null
            }
            // Leaving the app saves what is typed now, not 800 ms later: the
            // system may suspend or kill it before the timer fires.
            observe(UIApplication.didEnterBackgroundNotification) { [weak self] _ in
                CaretMemory.flush()
                guard let self, self.pendingSave != nil else { return }
                let task = UIApplication.shared.beginBackgroundTask(withName: "kore.save")
                self.flush()
                self.io.async { DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(task) } }
            }
            // A rename, move or delete is about to take the file: save what
            // is typed now, wait for it, and never write to this path again.
            observe(.koreRetireEditor) { [weak self] note in
                guard let self, note.object as? String == self.path else { return }
                // The action failed and the file stayed: write again.
                if note.userInfo?["revive"] as? Bool == true { self.retired = false; return }
                self.flush()
                self.io.sync {}
                self.retired = true
            }
            observe(.koreWriteAtEnd) { [weak self] note in
                guard let self, note.object as? String == self.path, let view = self.textView else { return }
                view.selectedRange = NSRange(location: (view.textStorage.string as NSString).length, length: 0)
                if !view.isFirstResponder { view.becomeFirstResponder() }
                view.scrollRangeToVisible(view.selectedRange)
            }
            observe(.koreAddTag) { [weak self] note in
                guard let self, note.object as? String == self.path, let tag = note.userInfo?["tag"] as? String else { return }
                // The fields are read off the main thread: a type that numbers
                // its notes looks through them all for the next one.
                let vault = self.vault
                Task { @MainActor [weak self] in
                    let fields = await Task.detached(priority: .userInitiated) { vault.startingFields(for: tag) }.value
                    self?.transformText { NoteText.joining($0, tag: tag, fields: fields) }
                    Haptics.notify(.success)
                }
            }
            // The header, the property sheets and the note menu change the text through here.
            chrome.edit = { [weak self] change in self?.transformText(change) }
            chrome.settle = { [weak self] change in
                guard let self, !self.closed else { return }
                self.transformText(undoable: false, change)
            }
            let io = self.io
            chrome.written = { await withCheckedContinuation { done in io.async { done.resume() } } }
            chrome.tintLines = { [weak self] in self?.tintLines() }
            chrome.headings = { [weak self] in
                guard let text = self?.textView?.textStorage.string else { return [] }
                return OutlineRail.headings(in: text)
            }
            chrome.currentSection = { [weak self] in
                guard let view = self?.textView as? NoteTextView else { return nil }
                view.outline?.show(OutlineRail.headings(in: view.textStorage.string))
                view.outlineChanged()
                return view.currentSection()
            }
            chrome.jump = { [weak self] location in (self?.textView as? NoteTextView)?.reveal(location) }
            observe(.koreNoteChangedOnDisk) { [weak self] note in
                guard let self, let changed = note.object as? String, changed == self.path else { return }
                self.diskChanged()
            }
        }

        /// A file change that arrived while a word was being composed,
        /// applied once it is committed.
        private var diskChangeWaiting = false
        /// The other side of a clash, and the text both started from, while
        /// the prompt asks. This side stays saved meanwhile.
        private var clash: (base: String, theirs: String)?

        /// The prompt's answer. Keep mine: the file already holds it. Load
        /// theirs: their text replaces this page. Keep both: the clashing
        /// lines twice, this side's first, as sync merges them.
        func resolveClash(_ choice: ClashChoice) {
            guard let clash, let view = textView else { chrome.clash = false; return }
            self.clash = nil
            chrome.clash = false
            switch choice {
            case .mine:
                Haptics.selection()
            case .theirs:
                // After any save still on its way: the queue is serial.
                pendingSave?.cancel()
                pendingSave = nil
                let vault = vault, path = path, theirs = clash.theirs
                io.async { [weak self] in
                    let written = (try? vault.save(theirs, to: path, base: (try? vault.read(path)) ?? "")) != nil
                    DispatchQueue.main.async {
                        guard let self else { return }
                        guard written else {
                            IntentInbox.shared.notice = "Couldn\u{2019}t load the other version. Yours is still saved."
                            return
                        }
                        self.base = theirs
                        if let view = self.textView { self.reloadKeepingPlace(caret: view.selectedRange) }
                        self.onSaved(theirs, .saved)
                    }
                }
            case .both:
                let mine = saved(view.textStorage.string)
                let both = NoteMerge.merge(base: fromDisk(clash.base), ours: mine, theirs: fromDisk(clash.theirs), newer: .ours)
                    ?? NoteMerge.keepBoth(base: fromDisk(clash.base), ours: mine, theirs: fromDisk(clash.theirs), newer: .ours)
                guard both != mine else { return }
                let caret = view.selectedRange.location
                styler.needsFullRestyle = true
                view.undoManager?.removeAllActions()
                let change = TextChange(from: view.textStorage.string, to: both)
                view.textStorage.replaceCharacters(in: change.range, with: change.string)
                view.selectedRange = NSRange(location: min(caret, view.textStorage.length), length: 0)
                textViewDidChange(view)
            }
        }

        private func diskChanged() {
            guard let view = self.textView else { return }
            // Never under marked text (Japanese, Chinese, dictation):
            // reloading or merging there broke the composition.
            if view.markedTextRange != nil { diskChangeWaiting = true; return }
            diskChangeWaiting = false
            // Sync and the lists say a note changed when its file was only
            // touched, or rewritten with what this page already shows (a
            // pull of our own push, a retried run). Reloading then threw
            // the whole layout away under the reader's finger: blank
            // stretches, and the page back at the top.
            // A file that is gone reads as empty, as load() reads it: a
            // note deleted elsewhere must leave this page, or the next
            // keystroke would write it back on every device.
            let disk = (try? self.vault.read(self.path)) ?? ""
            guard disk != self.base else {
                ScrollProbe.log("disk_change_ignored \(self.path)")
                return
            }
            let caret = view.selectedRange
            if toDisk(saved(view.textStorage.string)) == self.base {
                self.reloadKeepingPlace(caret: caret)
            } else {
                self.mergeFromDisk(caret: caret.location)
            }
        }

        /// The file really changed and nothing typed here waits: show the
        /// new text where the reader was, not back at the top.
        private func reloadKeepingPlace(caret: NSRange) {
            guard let view = textView as? NoteTextView else { return }
            chrome.outsideChanges += 1
            let place = view.contentOffset.y > -view.adjustedContentInset.top ? view.place() : nil
            let length = view.textStorage.length
            guard let change = load() else { return }
            let selection = NSRange(location: min(caret.location, view.textStorage.length), length: 0)
            if view.selectedRange != selection { view.selectedRange = selection }
            if length > 0, change.range.location == length { return }
            view.chromeChanged()
            view.layoutIfNeeded()
            if var place {
                place.offset = change.moved(place.offset)
                view.go(to: place)
            }
        }

        /// The file changed under typing not saved yet (a task added from
        /// New, a Shortcut): both land, merged line by line as sync merges,
        /// instead of the next save sending this page to a conflict copy.
        private func mergeFromDisk(caret: Int) {
            guard let view = textView, let disk = try? vault.read(path), disk != base else { return }
            chrome.outsideChanges += 1
            let mine = view.textStorage.string
            // The same lines changed two ways: ask, never double them silently.
            // Saving this side now finds the clash and shows the prompt.
            if NoteMerge.clashes(base: fromDisk(base), ours: saved(mine), theirs: fromDisk(disk)) {
                flush()
                return
            }
            let merged = NoteMerge.merge(base: fromDisk(base), ours: saved(mine), theirs: fromDisk(disk), newer: .ours) ?? mine
            base = disk
            // A private note never asks the web about its links (Kore's note pane).
            styler.previewsAllowed = !NoteText.isPrivate(disk)
            guard merged != mine else { return }
            let prefix = zip(mine.utf16, merged.utf16).prefix { $0 == $1 }.count
            let shift = (merged as NSString).length - (mine as NSString).length
            styler.needsFullRestyle = true
            // Another writer's lines are not this page's typing: Undo starts over.
            view.undoManager?.removeAllActions()
            let change = TextChange(from: mine, to: merged)
            view.textStorage.replaceCharacters(in: change.range, with: change.string)
            view.selectedRange = NSRange(location: min(max(0, caret > prefix ? caret + shift : caret), view.textStorage.length), length: 0)
            textViewDidChange(view)
        }

        // MARK: Typing

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            keyTyped = DispatchTime.now().uptimeNanoseconds
            // Dictation and Japanese or Chinese input compose in marked text:
            // nothing rewrites or restyles it until the words are committed.
            styler.composing = textView.markedTextRange != nil
            if styler.composing { return true }
            let justTyped = substitution
            substitution = nil
            // UIKit's own Undo and Redo put text back through this delegate:
            // a restored newline is not a Return, a restored character not a
            // Backspace. Continuing the list there wrote `- ` twice.
            if let undo = textView.undoManager, undo.isUndoing || undo.isRedoing {
                // Styling offscreen suppresses UIKit's automatic scroll. Once
                // undo has restored the selection, reveal that edit explicitly.
                DispatchQueue.main.async { [weak textView] in (textView as? NoteTextView)?.revealCaret() }
                if text.contains("\n") || (textView.textStorage.string as NSString).substring(with: range).contains("\n") { styler.needsFullRestyle = true }
                return true
            }
            let storage = textView.textStorage.string as NSString
            let replaced = storage.substring(with: range)
            // Deleting a fence or the frontmatter fence reshapes blocks below
            // it, also one backtick of it (the line held the fence before).
            let touchedLines = storage.lineRange(for: range)
            if replaced.contains("```") || replaced.contains("---") || storage.substring(with: touchedLines).contains("```") { styler.needsFullRestyle = true }
            // A select-all over the collapsed properties replaces the body,
            // never the properties above it.
            if range.location == 0, let fm = BlockDrag.protectedRanges(storage).frontmatter, NSMaxRange(range) > NSMaxRange(fm) {
                let body = NSRange(location: NSMaxRange(fm), length: NSMaxRange(range) - NSMaxRange(fm))
                textView.edit(body, text)
                textView.selectedRange = NSRange(location: body.location + (text as NSString).length, length: 0)
                textViewDidChange(textView)
                return false
            }
            if text == "\n", range.length == 0 {
                // Return while the link or mention picker offers notes picks
                // the first, as Enter does in Tauri's picker.
                if let query = linkQuery(in: textView), let first = suggest(query.text).first(where: { $0.path != path }) {
                    complete(with: first)
                    return false
                }
                if let query = mentionQuery(in: textView), let first = suggest(query.text).first(where: { $0.path != path }) {
                    completeMention(with: first)
                    return false
                }
            }
            if text == "\n" {
                // Return over a selection: the selection goes, then Return acts where it was.
                var at = NSRange(location: range.location, length: 0)
                if range.length > 0 { textView.edit(range, ""); textView.selectedRange = at }
                if applyTypingRule(TypingRules.atReturn, typing: "", at: at.location, in: textView) { at = textView.selectedRange }
                if leaveCode(in: textView, at: at.location) || continueList(in: textView, at: at) { return false }
                // Each Return is its own undo step: UIKit's typing undo ran
                // a burst of them together, so one Undo took them all back.
                textView.edit(at, "\n")
                textView.selectedRange = NSRange(location: at.location + 1, length: 0)
                textViewDidChange(textView)
                return false
            }
            if text == " " || text == "\t", range.length == 0, applyTypingRule(TypingRules.afterSpace, typing: text, at: range.location, in: textView) {
                textViewDidChange(textView)
                return false
            }
            // Backspace right after a substitution puts back what was typed.
            if text.isEmpty, let justTyped, range.length == 1, NSMaxRange(range) == NSMaxRange(justTyped.range), textView.selectedRange == NSRange(location: NSMaxRange(range), length: 0) {
                textView.edit(justTyped.range, justTyped.original)
                textView.selectedRange = NSRange(location: justTyped.range.location + (justTyped.original as NSString).length, length: 0)
                textViewDidChange(textView)
                return false
            }
            if text.isEmpty, range.length == 1, textView.selectedRange.length == 0, handleDelete(range, forward: textView.selectedRange.location == range.location, in: textView) {
                return false
            }
            // A deletion across lines of a numbered list: the rest counts on.
            if text.isEmpty, replaced.contains("\n"), storage.substring(with: touchedLines).range(of: #"(^|\n)\s*\d+\. "#, options: .regularExpression) != nil {
                textView.edit(range, "")
                textView.selectedRange = NSRange(location: range.location, length: 0)
                renumber(around: range.location, in: textView)
                textViewDidChange(textView)
                return false
            }
            return true
        }

        /// The substitution just made, until the next key or caret move.
        private var substitution: (range: NSRange, original: String)?

        /// Applies one of Meowdown's typing rules to the caret's line with
        /// `typing` at its end; true when the line changed. Never in code or
        /// in the properties.
        private func applyTypingRule(_ rule: (String) -> TypingRules.Edit?, typing: String, at caret: Int, in view: UITextView) -> Bool {
            let text = view.textStorage.string as NSString
            let line = text.lineRange(for: NSRange(location: caret, length: 0)).location
            guard let edit = rule(text.substring(with: NSRange(location: line, length: caret - line)) + typing) else { return false }
            let protected = BlockDrag.protectedRanges(text)
            guard !protected.fences.contains(where: { NSLocationInRange(line, $0) }),
                  protected.frontmatter.map({ NSLocationInRange(line, $0) }) != true else { return false }
            let start = line + edit.range.location
            view.edit(NSRange(location: start, length: caret - start), edit.replacement)
            let typed = NSRange(location: start, length: (edit.replacement as NSString).length)
            view.selectedRange = NSRange(location: NSMaxRange(typed), length: 0)
            if edit.undoable { substitution = (typed, edit.original) }
            return true
        }

        /// The third Return at the end of a code block leaves it, as Tauri's:
        /// the two empty lines go and the caret lands below the closing fence.
        private func leaveCode(in view: UITextView, at caret: Int) -> Bool {
            let text = view.textStorage.string as NSString
            guard caret >= 2, caret < text.length, text.substring(with: NSRange(location: caret - 2, length: 3)) == "\n\n\n",
                  let fence = BlockDrag.protectedRanges(text).fences.first(where: { NSLocationInRange(caret, $0) }) else { return false }
            let closing = text.lineRange(for: NSRange(location: caret + 1, length: 0))
            guard NSMaxRange(closing) == NSMaxRange(fence), text.substring(with: closing).hasPrefix("```") else { return false }
            let close = text.substring(with: closing).trimmingCharacters(in: .newlines)
            view.edit(NSRange(location: caret - 1, length: NSMaxRange(closing) - caret + 1), close + "\n\n")
            view.selectedRange = NSRange(location: caret + (close as NSString).length, length: 0)
            textViewDidChange(view)
            revealCaret(in: view)
            return true
        }

        /// Backspace (or forward delete) of one character, where the blocks
        /// decide what goes: a block's marker as a whole, a nested item one
        /// level up, never a fence into its neighbour. True when handled.
        private func handleDelete(_ range: NSRange, forward: Bool, in view: UITextView) -> Bool {
            let text = view.textStorage.string as NSString
            let removed = text.substring(with: range)
            if forward {
                // The newline goes with the next line's hidden list marker.
                guard removed == "\n", NSMaxRange(range) < text.length,
                      let marker = listMarker(around: NSMaxRange(range), in: view), marker.location == NSMaxRange(range) else { return false }
                view.edit(NSRange(location: range.location, length: 1 + marker.length), "")
                view.selectedRange = NSRange(location: range.location, length: 0)
                renumber(around: range.location, in: view)
                textViewDidChange(view)
                return true
            }
            let caret = NSMaxRange(range)
            // Backspace right after a block's marker: the marker as a whole.
            if let marker = listMarker(around: caret, in: view), NSMaxRange(marker) == caret {
                let markerText = text.substring(with: marker)
                if markerText.first == " " || markerText.first == "\t" {
                    // A nested item lifts one level, as Tauri's lists do.
                    shiftIndent(by: -1, in: view)
                } else {
                    view.edit(marker, "")
                    view.selectedRange = NSRange(location: marker.location, length: 0)
                }
                renumber(around: view.selectedRange.location, in: view)
                textViewDidChange(view)
                revealCaret(in: view)
                return true
            }
            let protected = BlockDrag.protectedRanges(text)
            if removed == "\n" {
                let above = text.lineRange(for: NSRange(location: range.location, length: 0))
                let aboveText = text.substring(with: above).trimmingCharacters(in: .whitespacesAndNewlines)
                // Never into the properties' closing fence.
                if let fm = protected.frontmatter, NSMaxRange(fm) == caret { return true }
                if aboveText.hasPrefix("```"), let fence = protected.fences.first(where: { $0.location == above.location }) {
                    // An empty code block goes as a whole; else the first
                    // code line never joins its opening fence.
                    let inner = text.substring(with: NSRange(location: NSMaxRange(above), length: max(0, NSMaxRange(fence) - NSMaxRange(above))))
                    let lines = inner.components(separatedBy: "\n").filter { !$0.isEmpty }
                    if lines.count == 1, lines[0].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        styler.needsFullRestyle = true
                        view.edit(fence, "")
                        view.selectedRange = NSRange(location: fence.location, length: 0)
                        textViewDidChange(view)
                    }
                    return true
                }
                // Nor a body line into a code block's closing fence.
                if aboveText.hasPrefix("```"), protected.fences.contains(where: { NSMaxRange($0) == caret }) { return true }
            }
            // A table's pipes stay: Backspace at a cell's start only moves left.
            if removed == "|", EditorSyntax.table(text, text.lineRange(for: range)) != nil {
                view.selectedRange = NSRange(location: range.location, length: 0)
                return true
            }
            return false
        }

        /// The block marker of the line holding `offset`: a list item's
        /// (`- [ ] `, `- `, `1. `), a heading's or a quote's.
        private func listMarker(around offset: Int, in view: UITextView, listsOnly: Bool = false) -> NSRange? {
            let text = view.textStorage.string as NSString
            guard text.length > 0 else { return nil }
            let line = text.lineRange(for: NSRange(location: min(max(0, offset), text.length - 1), length: 0))
            let lineText = text.substring(with: line)
            let pattern = listsOnly ? #"^\s*[-*+] (\[[ xX]\] )?"# : #"^(\s*([-*+] (\[[ xX]\] )?|\d+\. )|#{1,6} |> ?)"#
            guard let m = lineText.range(of: pattern, options: .regularExpression) else { return nil }
            return NSRange(location: line.location, length: (String(lineText[m]) as NSString).length)
        }

        func textViewDidChange(_ textView: UITextView) {
            if styler.composing, textView.markedTextRange == nil { styler.finishComposing(textView.textStorage) }
            if diskChangeWaiting, textView.markedTextRange == nil { DispatchQueue.main.async { [weak self] in self?.diskChanged() } }
            web?.textChanged()
            if let player { DispatchQueue.main.async { player.follow() } }
            refreshMoments(in: textView)
            placeholder?.isHidden = !textView.textStorage.string.isEmpty
            if FocusMode.shared.active { focusCount(textView) }
            if let start = keyTyped, styler.editStarted >= start {
                keyTyped = nil
                // Main-thread work for this key alone (edit + styling), which a
                // burst of keys cannot inflate the way the next-turn timer can.
                Perf.shared.record("keystroke_work", ms: Double(DispatchTime.now().uptimeNanoseconds - styler.editStarted) / 1_000_000)
                DispatchQueue.main.async {
                    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                    Perf.shared.record("keystroke", ms: ms)
                }
            }
            // The styler's caret follows the real selection after every
            // change. During an edit it can only guess where the caret
            // lands, and when the selection ends where it stood (a task
            // ticked, `1. ` made a heading) no selection change corrects it:
            // the caret's line stayed styled as away, its marks collapsed
            // under the caret (EditorFuzzTests seeds 5313666, 4474252).
            // Only with a caret: an edit made while reading or selecting blocks
            // (a tick, a drag, Turn into) leaves a stale selection behind, and
            // its line would show its Markdown with no caret on it.
            if textView.isFirstResponder, blockSelector?.active != true {
                moveCaret(to: textView.selectedRange.location, in: textView)
            }
            updateSuggestions(in: textView)
            placeTitleLine()
            inkMarks?.textChanged()
            liveMarks?.typed()
            scheduleSave()
        }

        /// The note's own `#` title line, which the type, tags and fields sit
        /// under (vault v2: the title first). A note with an inline title has
        /// them under that instead, above the text.
        private func placeTitleLine() {
            guard let view = textView as? NoteTextView, view.belowTitle != nil else { return }
            let line = chrome.inlineName == nil ? styler.titleLineRange(in: view.textStorage.string as NSString) : nil
            if view.titleLine != line { view.titleLine = line }
            if chrome.fieldsBelowTitle != (line != nil) { chrome.fieldsBelowTitle = line != nil }
            placeTitleIcon()
        }

        /// The note's icon sits in its own `#` title line when it has one,
        /// above the text otherwise (Tauri's note-title-icon).
        private func placeTitleIcon() {
            guard let view = textView else { return }
            styler.setTitleFold(chrome.titleFold, in: view.textStorage)
            styler.setTitleGlyph(chrome.fieldsBelowTitle ? chrome.appearance.glyph : nil, in: view.textStorage)
        }

        // MARK: Link suggestions

        /// The `[[query` being typed before the caret, if any: its range
        /// (after the brackets, up to the caret) and its text.
        private func linkQuery(in view: UITextView) -> (range: NSRange, text: String)? {
            let caret = view.selectedRange
            guard caret.length == 0 else { return nil }
            let text = view.textStorage.string as NSString
            let line = text.lineRange(for: NSRange(location: min(caret.location, max(0, text.length - 1)), length: 0))
            guard caret.location >= line.location else { return nil }
            let before = text.substring(with: NSRange(location: line.location, length: caret.location - line.location))
            guard let open = before.range(of: "[[", options: .backwards) else { return nil }
            let query = String(before[open.upperBound...])
            guard !query.contains("]"), !query.contains("|"), !query.contains("#"), query.count <= 60 else { return nil }
            let length = (query as NSString).length
            return (NSRange(location: caret.location - length, length: length), query)
        }

        /// The `#query` being typed before the caret: its range (after the
        /// `#`, up to the caret) and its text.
        private func tagQuery(in view: UITextView) -> (range: NSRange, text: String)? {
            let caret = view.selectedRange
            guard caret.length == 0, view.isFirstResponder else { return nil }
            let text = view.textStorage.string as NSString
            let line = caretLine(text, caret.location)
            guard caret.location >= line.location else { return nil }
            let before = text.substring(with: NSRange(location: line.location, length: caret.location - line.location))
            guard let m = before.range(of: #"(?<![\w#/])#[\p{L}\p{N}_/-]{0,40}$"#, options: .regularExpression) else { return nil }
            let query = String(before[m].dropFirst())
            let length = (query as NSString).length
            return (NSRange(location: caret.location - length, length: length), query)
        }

        private func updateSuggestions(in view: UITextView) {
            updateSlash(in: view)
            guard let bar else { return }
            // A word still being composed is not the query yet: the chips
            // wait for it (they come back as it commits).
            if view.markedTextRange != nil {
                bar.show([])
            } else if let query = linkQuery(in: view) {
                let name = query.text.trimmingCharacters(in: .whitespaces)
                // A date phrase ("tomorrow", "next fri", "12/25") offers its
                // daily notes first (core date-suggestions.ts).
                let days = DateSuggestions.suggestions(name, context: .now())
                var chips = days.map { day in
                    let long = Self.longDay(day.date)
                    return FormatBar.Suggestion(id: "day:" + day.date, title: day.phrase ?? long, icon: "Calendar", label: "Link to \(long)",
                                                detail: day.phrase == nil ? nil : long) { [weak self] in self?.completeDay(day.date) }
                }
                let notes = suggest(name)
                chips += noteChips(notes) { [weak self] note in self?.complete(with: note) }
                // Apple Contacts with no note of that name yet (Tauri's link menu).
                chips += ContactSuggestions.matches(name).filter { contact in
                    !notes.contains { $0.title.caseInsensitiveCompare(contact.fullName) == .orderedSame }
                }.map { contact in
                    .init(id: "contact:" + contact.fullName, title: contact.fullName, icon: "Sym-user", label: "Link to \(contact.fullName), from Contacts",
                          detail: contact.emails.first ?? contact.phones.first ?? "Contact") { [weak self] in self?.completeWithContact(contact) }
                }
                // No note by that name: one to make it, as Tauri's picker
                // offers, unless the words read as a date.
                if !name.isEmpty, days.isEmpty, !notes.contains(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) {
                    chips.append(.init(id: "new:" + name, title: name, icon: "NotePlus", label: "New note named \(name)",
                                       detail: "New note") { [weak self] in self?.completeWithNewNote(named: name) })
                }
                bar.show(chips)
            } else if let query = mentionQuery(in: view) {
                bar.show(noteChips(suggest(query.text)) { [weak self] note in self?.completeMention(with: note) })
            } else if let query = tagQuery(in: view) {
                bar.show(suggestTags(query.text).filter { $0.caseInsensitiveCompare(query.text) != .orderedSame }.map { tag in
                    .init(id: "#" + tag, title: tag, icon: "Hash", label: "Tag \(tag)") { [weak self] in self?.completeTag(tag) }
                })
            } else {
                bar.show([])
            }
        }

        /// The notes a query offers as chips: the type's glyph, the title,
        /// and `Type · Folder` under it (Tauri's note-picker rows).
        private func noteChips(_ notes: [NoteSummary], pick: @escaping (NoteSummary) -> Void) -> [FormatBar.Suggestion] {
            notes.filter { $0.path != path }.map { note in
                let type = typeOf(note.path)
                return .init(id: note.path, title: note.title, icon: "Note", label: "Link to \(note.title)",
                             detail: NotePlace.detail(path: note.path, typeName: type?.name),
                             image: NotePickerRows.image(for: type, size: 16)) { pick(note) }
            }
        }

        /// The `@query` before the caret: an `@` at the start of the line or
        /// after a space, then a name that starts with a letter (so an email,
        /// `@09:30` and `@repeat(…)` never open it). The range includes the `@`.
        private func mentionQuery(in view: UITextView) -> (range: NSRange, text: String)? {
            let caret = view.selectedRange
            guard caret.length == 0, view.isFirstResponder else { return nil }
            let text = view.textStorage.string as NSString
            let line = caretLine(text, caret.location)
            guard caret.location >= line.location else { return nil }
            let before = text.substring(with: NSRange(location: line.location, length: caret.location - line.location)) as NSString
            let at = before.range(of: "@", options: .backwards)
            guard at.location != NSNotFound else { return nil }
            if at.location > 0, let c = Unicode.Scalar(before.character(at: at.location - 1)), !CharacterSet.whitespaces.contains(c) { return nil }
            let query = before.substring(from: at.location + 1)
            guard query.isEmpty || query.range(of: #"^\p{L}[\p{L}\p{N}'.-]*( [\p{L}\p{N}'.-]+){0,2}$"#, options: .regularExpression) != nil else { return nil }
            return (NSRange(location: line.location + at.location, length: before.length - at.location), query)
        }

        /// Puts the picked note's link in place of `@query`.
        func completeMention(with note: NoteSummary) {
            guard let view = textView, let query = mentionQuery(in: view) else { return }
            let name = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
            let link = "[[\(name)]]"
            view.edit(query.range, link)
            view.selectedRange = NSRange(location: query.range.location + (link as NSString).length, length: 0)
            Haptics.selection()
            bar?.show([])
            textViewDidChange(view)
        }

        /// Puts the picked tag in place of the query, with a space after it.
        func completeTag(_ tag: String) {
            guard let view = textView, let query = tagQuery(in: view) else { return }
            view.edit(query.range, tag + " ")
            view.selectedRange = NSRange(location: query.range.location + (tag as NSString).length + 1, length: 0)
            Haptics.selection()
            bar?.show([])
            textViewDidChange(view)
        }

        /// Puts the picked note's link in place of the query: `[[Name]]`,
        /// by file name, the way Kore and Obsidian resolve it.
        func complete(with note: NoteSummary) {
            guard let view = textView, let query = linkQuery(in: view) else { return }
            let stem = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
            // Two notes share the name: the link names the folder, so it
            // opens the one picked (Tauri writes the shortest unique path).
            let twin = suggest(stem).contains { $0.path != note.path && (($0.path as NSString).lastPathComponent as NSString).deletingPathExtension.caseInsensitiveCompare(stem) == .orderedSame }
            let name = twin ? (note.path as NSString).deletingPathExtension : stem
            let text = view.textStorage.string as NSString
            let after = NSMaxRange(query.range)
            let closed = after + 2 <= text.length && text.substring(with: NSRange(location: after, length: 2)) == "]]"
            let insert = closed ? name : name + "]]"
            view.edit(query.range, insert)
            view.selectedRange = NSRange(location: query.range.location + (name as NSString).length + 2, length: 0)
            Haptics.selection()
            bar?.show([])
            textViewDidChange(view)
        }

        /// Puts a daily-note link (`[[yyyy-MM-dd]]`, a date chip) in place of the query.
        func completeDay(_ iso: String) {
            guard let view = textView, let query = linkQuery(in: view) else { return }
            let text = view.textStorage.string as NSString
            let after = NSMaxRange(query.range)
            let closed = after + 2 <= text.length && text.substring(with: NSRange(location: after, length: 2)) == "]]"
            view.edit(query.range, closed ? iso : iso + "]]")
            view.selectedRange = NSRange(location: query.range.location + (iso as NSString).length + 2, length: 0)
            Haptics.selection()
            bar?.show([])
            textViewDidChange(view)
        }

        /// "Tuesday, December 15" for a `yyyy-MM-dd` day.
        static func longDay(_ iso: String) -> String {
            guard let date = TaskDates.iso.date(from: iso) else { return iso }
            return DatePrefs.mobileDayTitle(date)
        }

        /// Makes the note `[[name` asks for, at the vault's root as Tauri
        /// does, and links it.
        /// A contact's person note, born with their details as bullets, then linked.
        func completeWithContact(_ contact: ContactSuggestions.Match) {
            guard let path = try? vault.createNote(named: contact.fullName) else { return }
            let details = ContactSuggestions.details(contact)
            if !details.isEmpty, let text = try? vault.read(path) {
                let joined = text.hasSuffix("\n") || text.isEmpty ? text : text + "\n"
                _ = try? vault.save(joined + (joined.isEmpty ? "" : "\n") + details + "\n", to: path, base: text)
            }
            guard let note = vault.summary(of: path) else { return }
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
            complete(with: note)
        }

        func completeWithNewNote(named name: String) {
            guard let path = try? vault.createNote(named: name), let note = vault.summary(of: path) else { return }
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
            complete(with: note)
        }

        // MARK: Slash menu

        /// The `/query` before the caret: a slash at the start of the line or
        /// after a space, then up to two words of letters and digits.
        private func slashQuery(in view: UITextView) -> (range: NSRange, query: String)? {
            let caret = view.selectedRange
            guard caret.length == 0 else { return nil }
            return SlashCommand.query(in: view.textStorage.string as NSString, caret: caret.location)
        }

        private func updateSlash(in view: UITextView) {
            let found = view.isFirstResponder ? slashQuery(in: view) : nil
            if let closed = slashClosed, found?.range.location != closed { slashClosed = nil }
            guard let found, found.range.location != slashClosed else { hideSlash(); return }
            if !found.query.isEmpty, slashTemplates == nil { slashTemplates = NoteTemplates.list(in: vault) }
            let types = (chrome.store?.types ?? []).map { SlashMenu.Command.collection($0.tag, $0.name) }
            let commands = (SlashMenu.Command.allCases + (slashTemplates ?? []).map { .template($0.path, $0.title) } + types).filter { $0.matches(found.query) }
            guard !commands.isEmpty else { hideSlash(); return }
            slash = found
            let menu: SlashMenu
            let appearing = slashMenu == nil
            if let slashMenu { menu = slashMenu } else {
                guard let window = view.window else { return }
                menu = SlashMenu { [weak self] command in self?.run(command) }
                // On the window, so it floats over the page's own chrome too.
                window.addSubview(menu)
                slashMenu = menu
                (view as? NoteTextView)?.overlay = menu
            }
            menu.show(commands)
            place(menu, in: view)
            guard appearing else { return }
            menu.alpha = 0
            menu.transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(scaleX: 0.92, y: 0.92)
            UIView.animate(springDuration: 0.32, bounce: 0.18) {
                menu.alpha = 1
                menu.transform = .identity
            }
        }

        /// Above the caret, on screen and clear of the keyboard; below it when
        /// there is more room there. A card taller than the room scrolls.
        private func place(_ menu: SlashMenu, in view: UITextView) {
            guard let slash, let window = view.window,
                  let start = view.position(from: view.beginningOfDocument, offset: slash.range.location) else { return }
            let caret = view.convert(view.caretRect(for: start), to: window)
            let page = view.convert(view.bounds, to: window)
            let top = window.safeAreaInsets.top + Tokens.space2
            var bottom = page.maxY - Tokens.space2
            if !keyboard.isNull { bottom = min(bottom, window.convert(keyboard, from: nil).minY - Tokens.space2) }
            let above = caret.minY - Tokens.space2 - top
            let below = bottom - caret.maxY - Tokens.space2
            let preferred = menu.preferredHeight
            let height: CGFloat
            let y: CGFloat
            if above >= preferred || above >= below {
                height = max(min(preferred, above), 44 + 2 * (Tokens.space1 + 2))
                y = caret.minY - Tokens.space2 - height
            } else {
                height = max(min(preferred, below), 44 + 2 * (Tokens.space1 + 2))
                y = caret.maxY + Tokens.space2
            }
            let x = min(max(caret.minX - Tokens.space4, page.minX + Tokens.space3), page.maxX - SlashMenu.width - Tokens.space3)
            let frame = CGRect(x: x, y: y, width: SlashMenu.width, height: height)
            // Resize without the open spring scaling it.
            let transform = menu.transform
            menu.transform = .identity
            menu.frame = frame
            menu.transform = transform
        }

        /// The card stays by its slash while the page scrolls.
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if ScrollProbe.on, let tlm = (scrollView as? UITextView)?.textLayoutManager {
                let vp = tlm.textViewportLayoutController.viewportBounds
                ScrollProbe.log(String(format: "tick offset=%.0f size=%.0f usage=%.0f viewport=%.0f..%.0f tracking=%d gap=%.0f", scrollView.contentOffset.y, scrollView.contentSize.height, tlm.usageBoundsForTextContainer.maxY, vp.minY, vp.maxY, scrollView.isTracking || scrollView.isDecelerating ? 1 : 0, ScrollProbe.blankGap(in: scrollView as! UITextView)))
            }
            scrollView.reportToTabBar()
            player?.follow()
            // Past the title (below the header) the bar shows it.
            let past = scrollView.contentOffset.y + scrollView.adjustedContentInset.top > (textView?.textContainerInset.top ?? 0) + 40
            if chrome.pastTitle != past { chrome.pastTitle = past }
            guard let menu = slashMenu, let view = textView else { return }
            place(menu, in: view)
        }

        func hideSlash() {
            slash = nil
            slashTemplates = nil
            guard let menu = slashMenu else { return }
            slashMenu = nil
            (textView as? NoteTextView)?.overlay = nil
            UIView.animate(withDuration: 0.12, animations: { menu.alpha = 0 }, completion: { _ in menu.removeFromSuperview() })
        }

        /// Esc: the menu closes and this slash stays plain text.
        func closeSlash() -> Bool {
            guard let slash, slashMenu != nil else { return false }
            slashClosed = slash.range.location
            hideSlash()
            return true
        }

        private func run(_ command: SlashMenu.Command) {
            guard let view = textView, let slash else { return }
            hideSlash()
            view.edit(slash.range, "")
            let at = slash.range.location
            view.selectedRange = NSRange(location: at, length: 0)
            switch command {
            case .heading1: setBlockPrefix("# ", in: view)
            case .heading2: setBlockPrefix("## ", in: view)
            case .heading3: setBlockPrefix("### ", in: view)
            case .todo: setBlockPrefix("- [ ] ", in: view)
            case .bullet: setBlockPrefix("- ", in: view)
            case .numbered: setBlockPrefix("\(nextNumber(in: view)). ", in: view)
            case .quote: setBlockPrefix("> ", in: view)
            case .code: insertCodeBlock(in: view)
            case .math: insertCodeBlock(language: "math", in: view)
            case .link: insert("[[]]", caretAfter: 2, in: view)
            case .date:
                let name = ((vault.todayPath() as NSString).lastPathComponent as NSString).deletingPathExtension
                insert("[[\(name)]] ", caretAfter: nil, in: view)
            case .image:
                imageInsertAt = at
                pickImage(from: view)
            case .file:
                view.selectedRange = NSRange(location: at, length: 0)
                pickFiles(from: view)
            case .callout(let kind):
                // Tauri's formatCalloutBlock, the caret on its body line.
                let block = "> [!\(kind.uppercased())]\n> "
                insertBlock(block, caret: (block as NSString).length, in: view)
            case .now:
                insert(DatePrefs.time(Date()) + " ", caretAfter: nil, in: view)
            case .divider:
                // A blank line under text first: `---` right below a line would make it a heading.
                insertBlock("---\n", caret: 4, gap: true, in: view)
            case .table:
                let block = "| Column 1 | Column 2 |\n| --- | --- |\n|  |  |"
                insertBlock(block, caret: 2, gap: true, in: view)
                view.selectedRange.length = 8
            case .page:
                togglePage(in: view)
            case .embedLink:
                insertBlock(EmbedSyntax.urlFence, caret: 17, gap: true, in: view)
            case .embedHTML:
                insertBlock(EmbedSyntax.htmlFence, caret: 22, gap: true, in: view)
            case .template(let path, _):
                insertTemplate(path, in: view)
            case .collection(let tag, _):
                let block = CollectionFence(selection: .tag(tag)).block + "\n"
                insertBlock(block, caret: (block as NSString).length, gap: true, in: view)
            }
            textViewDidChange(view)
        }

        /// `/template`: the template's body at the caret with its placeholders
        /// expanded, its properties merged into the note's.
        private func insertTemplate(_ path: String, in view: UITextView) {
            guard let source = try? vault.read(path) else { Haptics.notify(.error); return }
            let values = NoteTemplates.values(title: chrome.title, root: vault.root)
            let result = NoteTemplates.inserting(source, into: view.textStorage.string, at: view.selectedRange.location, values: values)
            styler.needsFullRestyle = true
            view.editWhole(result.text)
            view.selectedRange = NSRange(location: min(result.caret, view.textStorage.length), length: 0)
            placeTitleLine()
            revealCaret(in: view)
        }

        /// Makes the caret's line a heading, list item or quote, in place of
        /// whatever block marker it had, keeping its indent and its text.
        private func setBlockPrefix(_ prefix: String, in view: UITextView) {
            let text = view.textStorage.string as NSString
            let caret = view.selectedRange.location
            let line = caretLine(text, caret)
            let lineText = line.length > 0 ? text.substring(with: line) : ""
            let indent = String(lineText.prefix { $0 == " " || $0 == "\t" })
            let indentLength = (indent as NSString).length
            let rest = (lineText as NSString).substring(from: indentLength)
            var marker = 0
            if let m = rest.range(of: #"^(#{1,6} |[-*+] \[[ xX]\] |[-*+] |\d+\. |> ?)"#, options: .regularExpression) {
                marker = (String(rest[m]) as NSString).length
            }
            let old = NSRange(location: line.location + indentLength, length: marker)
            view.edit(old, prefix)
            let delta = (prefix as NSString).length - marker
            view.selectedRange = NSRange(location: max(old.location + (prefix as NSString).length, caret + delta), length: 0)
        }

        /// The line holding `caret`; an empty range at the end on the empty
        /// last line after a final newline (lineRange would give the line above).
        private func caretLine(_ text: NSString, _ caret: Int) -> NSRange {
            if caret >= text.length, text.length == 0 || text.hasSuffix("\n") { return NSRange(location: text.length, length: 0) }
            return text.lineRange(for: NSRange(location: min(caret, max(0, text.length - 1)), length: 0))
        }

        /// One more than the numbered item just above at the same indent, else 1.
        private func nextNumber(in view: UITextView) -> Int {
            let text = view.textStorage.string as NSString
            let line = caretLine(text, view.selectedRange.location)
            guard line.location > 0 else { return 1 }
            let above = text.substring(with: text.lineRange(for: NSRange(location: line.location - 1, length: 0)))
            guard let m = above.range(of: #"^\s*\d+(?=\. )"#, options: .regularExpression) else { return 1 }
            return (Int(above[m].trimmingCharacters(in: .whitespaces)) ?? 0) + 1
        }

        /// A fenced block with the caret inside it.
        private func insertCodeBlock(language: String = "", in view: UITextView) {
            styler.needsFullRestyle = true
            insertBlock("```\(language)\n\n```", caret: 4 + (language as NSString).length, in: view)
        }

        /// A block of lines with the caret `caret` characters into it: on
        /// this line when the line is empty, else on the lines below. With
        /// `gap`, a blank line keeps it apart from text right above it.
        private func insertBlock(_ block: String, caret: Int, gap: Bool = false, in view: UITextView) {
            let text = view.textStorage.string as NSString
            let line = caretLine(text, view.selectedRange.location)
            let content = line.length > 0 ? text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let end = line.length > 0 && text.substring(with: line).hasSuffix("\n") ? NSMaxRange(line) - 1 : NSMaxRange(line)
            if content.isEmpty {
                let above = line.location > 0 ? text.substring(with: text.lineRange(for: NSRange(location: line.location - 1, length: 0))) : ""
                let lead = gap && !above.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "\n" : ""
                view.edit(NSRange(location: line.location, length: end - line.location), lead + block)
                view.selectedRange = NSRange(location: line.location + (lead as NSString).length + caret, length: 0)
            } else {
                let lead = gap ? "\n\n" : "\n"
                view.edit(NSRange(location: end, length: 0), lead + block)
                view.selectedRange = NSRange(location: end + (lead as NSString).length + caret, length: 0)
            }
        }

        /// `/page`: a new note linked from here, named by the words before
        /// the slash on this line (else "Untitled"), made where Tauri makes
        /// linked notes. The words become the link.
        private func insertPage(in view: UITextView) {
            let text = view.textStorage.string as NSString
            let caret = view.selectedRange.location
            let line = caretLine(text, caret)
            let before = text.substring(with: NSRange(location: line.location, length: caret - line.location))
            let marker = before.range(of: #"^\s*(#{1,6} |[-*+] \[[ xX]\] |[-*+] |\d+\. |> ?)?"#, options: .regularExpression)
                .map { (String(before[$0]) as NSString).length } ?? 0
            let words = (before as NSString).substring(from: marker).trimmingCharacters(in: .whitespaces)
            let title = words.isEmpty ? "Untitled" : words
            guard let path = try? vault.createLinkedNote(titled: title) else {
                Haptics.notify(.error)
                return
            }
            // The list learns of the note as of any note written beside the editor.
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
            let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            // A name already taken got a numbered file: the link names the file.
            let free = stem == Vault.slug(title) || stem == Vault.titleStem(title)
            let link = free ? "[[\(title)]]" : "[[\(stem)|\(title)]]"
            let replaced = NSRange(location: line.location + marker, length: caret - line.location - marker)
            view.edit(replaced, link)
            view.selectedRange = NSRange(location: replaced.location + (link as NSString).length, length: 0)
            Haptics.notify(.success)
        }

        private func insert(_ string: String, caretAfter: Int?, in view: UITextView) {
            let at = view.selectedRange.location
            view.edit(NSRange(location: at, length: 0), string)
            view.selectedRange = NSRange(location: at + (caretAfter ?? (string as NSString).length), length: 0)
            revealCaret(in: view)
        }

        /// Keeps the caret's line in view now and once UIKit has finished its
        /// own adjustments for this edit.
        private func revealCaret(in view: UITextView) {
            guard let view = view as? NoteTextView else { return }
            view.revealCaret()
            DispatchQueue.main.async { [weak view] in view?.revealCaret() }
        }

        // MARK: Pictures

        /// A picture's size or pixels, or a link's preview, arrived: lay out
        /// the lines with embeds and web links again.
        func restyleEmbeds() {
            guard let view = textView else { return }
            let text = view.textStorage.string as NSString
            var offsets: Set<Int> = []
            for needle in ["![", "://"] {
                var search = NSRange(location: 0, length: text.length)
                while true {
                    let found = text.range(of: needle, options: [], range: search)
                    guard found.location != NSNotFound else { break }
                    offsets.insert(text.lineRange(for: found).location)
                    let next = NSMaxRange(text.lineRange(for: found))
                    search = NSRange(location: next, length: text.length - next)
                }
            }
            web?.textChanged()
            styler.restyleBlocks(view.textStorage)
            guard !offsets.isEmpty else { (view as? NoteTextView)?.chromeChanged(); return }
            styler.restyleLines(view.textStorage, at: Array(offsets))
            // Pictures change the page's height: the headings moved.
            (view as? NoteTextView)?.outlineChanged()
        }

        @objc func previewArrived() { restyleEmbeds() }

        func textWidthChanged(_ width: CGFloat) {
            guard abs(width - styler.contentWidth) > 0.5 else { return }
            styler.contentWidth = width
            DispatchQueue.main.async { [weak self] in self?.restyleEmbeds() }
        }

        /// The picture drawn under `point`, by its source as written.
        private func image(at point: CGPoint, in view: UITextView) -> String? {
            fragment(at: point, in: view).flatMap { $0.fragment.imageSource(at: $0.point) }
        }

        /// A stacked link card's appearance or open button under `point`,
        /// and where it draws in the text view.
        func cardButton(at point: CGPoint, in view: UITextView) -> (appearance: Bool, rect: CGRect, url: String)? {
            guard let hit = fragment(at: point, in: view), let card = hit.fragment.linkCard,
                  let frame = hit.fragment.linkCardFrame, let buttons = card.buttons else { return nil }
            let origin = hit.fragment.layoutFragmentFrame.origin
            let shift = CGPoint(x: frame.minX, y: frame.minY)
            for (rect, appearance) in [(buttons.appearance, true), (buttons.open, false)] {
                let local = rect.offsetBy(dx: shift.x, dy: shift.y)
                if local.contains(hit.point) {
                    return (appearance, local.offsetBy(dx: origin.x + view.textContainerInset.left, dy: origin.y + view.textContainerInset.top), card.url)
                }
            }
            return nil
        }

        /// The page of the link card drawn under `point`.
        private func linkCard(at point: CGPoint, in view: UITextView) -> String? {
            fragment(at: point, in: view).flatMap { $0.fragment.linkCardURL(at: $0.point) }
        }

        /// Cmd-Shift-J: Ask AI about the selected words.
        private func askAIOnSelection(in view: UITextView) {
            let text = view.textStorage.string as NSString
            let range = view.selectedRange
            guard range.length > 0, NSMaxRange(range) <= text.length, AskAI.available(text: text as String) else { Haptics.notify(.warning); return }
            askAI(text.substring(with: range), range: range, in: view)
        }

        /// Cmd-Option-Return: folds the heading the caret is on or under.
        private func foldHeadingAtCaret(in view: UITextView) {
            let caret = view.selectedRange.location
            let text = view.textStorage.string as NSString
            if let title = styler.titleLineRange(in: text), NSLocationInRange(caret, title), styler.titleFold != nil { toggleFold(HeadingFolds.properties, in: view); return }
            let sections = styler.sections(text)
                .filter { NSLocationInRange(caret, $0.line) || NSLocationInRange(caret, $0.body) || caret == NSMaxRange($0.body) && caret == view.textStorage.length }
            guard let inner = sections.max(by: { $0.line.location < $1.line.location }) else { Haptics.notify(.warning); return }
            toggleFold(inner.key, in: view)
        }

        /// Cmd-Shift-M: the branch at the caret (a heading with its section, a
        /// list item with its children, else the block) to another note.
        private func moveBranchOfCaret(in view: UITextView) {
            let text = view.textStorage.string as NSString
            guard text.length > 0 else { return }
            let location = min(view.selectedRange.location, text.length - 1)
            let head = text.substring(with: text.lineRange(for: NSRange(location: location, length: 0)))
            let range = head.range(of: #"^#{1,6} "#, options: .regularExpression) != nil
                ? BlockZoomPath.zoomRange(in: text, at: location)
                : blockRange(at: location)
            guard let range, range.length > 0 else { return }
            view.endEditing(true)
            let sheet = MoveBlockSheet(notes: { [weak self] in self?.notes(matching: $0) ?? [] }, pick: { [weak self] note in self?.moveBranch(range, to: note) })
            let host = UIHostingController(rootView: sheet)
            host.modalPresentationStyle = .pageSheet
            var top = view.window?.rootViewController
            while let presented = top?.presentedViewController { top = presented }
            top?.present(host, animated: true)
        }

        /// Folds or unfolds a heading's section, remembered for this note.
        private func toggleFold(_ key: String, in view: UITextView) {
            if key == HeadingFolds.properties {
                chrome.toggleProperties()
                return
            }
            if styler.folded.contains(key) { styler.folded.remove(key) } else { styler.folded.insert(key) }
            HeadingFolds.write(styler.folded, for: path)
            Haptics.selection()
            view.textStorage.beginEditing()
            styler.restyleAll(view.textStorage)
            view.textStorage.endEditing()
        }

        /// The web link under `point` for "Show link as", and where it draws
        /// in the text view: a card's frame, a mention's or address's words.
        func linkSpot(at point: CGPoint, in view: UITextView) -> (spot: LinkSpot, rect: CGRect)? {
            let text = view.textStorage.string as NSString
            if let hit = fragment(at: point, in: view), let frame = hit.fragment.linkCardFrame, frame.contains(hit.point),
               let element = hit.fragment.textElement?.elementRange, let content = view.textLayoutManager?.textContentManager {
                let offset = content.offset(from: content.documentRange.location, to: element.location)
                guard let spot = LinkLooks.spot(in: text, at: offset) else { return nil }
                let origin = hit.fragment.layoutFragmentFrame.origin
                return (spot, frame.offsetBy(dx: origin.x + view.textContainerInset.left, dy: origin.y + view.textContainerInset.top))
            }
            guard link(at: point, in: view, key: .koreURL) != nil, let position = view.closestPosition(to: point) else { return nil }
            let offset = view.offset(from: view.beginningOfDocument, to: position)
            guard let spot = LinkLooks.spot(in: text, at: offset),
                  let start = view.position(from: view.beginningOfDocument, offset: spot.range.location),
                  let end = view.position(from: start, offset: spot.range.length),
                  let range = view.textRange(from: start, to: end) else { return nil }
            // The drawn words (hidden syntax has no width): the pill's room around them.
            let rects = view.selectionRects(for: range).map(\.rect).filter { $0.width > 1 }
            guard let first = rects.first else { return nil }
            let union = rects.dropFirst().reduce(first) { $0.union($1) }
            let pad: CGFloat = spot.look == .mention ? 8 : 4
            return (spot, union.insetBy(dx: -pad, dy: -4))
        }

        // MARK: Video

        /// Plays `id` in its preview card, from `seconds`; the same video seeks.
        func play(_ id: String, from seconds: Int, in view: UITextView) {
            Haptics.selection()
            if let player, player.id == id {
                player.seek(seconds)
                return
            }
            player?.stop()
            let made = InlinePlayer(id: id, start: seconds, in: view)
            made.locate = { [weak self, weak view] in
                guard let self, let view else { return nil }
                return self.playerRect(for: id, in: view)
            }
            made.reveal = { [weak self, weak view] in
                guard let self, let view, let rect = self.playerRect(for: id, in: view) else { return }
                view.scrollRectToVisible(rect.insetBy(dx: 0, dy: -80), animated: true)
            }
            made.stopped = { [weak self, weak made] in
                if let self, self.player === made { self.player = nil }
            }
            player = made
            made.follow()
        }

        /// The line holding `id`'s preview (`![](youtube…)`), checked where it was last.
        func previewLine(of id: String, in text: NSString) -> NSRange? {
            func isPreview(_ offset: Int) -> NSRange? {
                guard offset < text.length, let spot = LinkLooks.spot(in: text, at: offset), spot.look == .preview,
                      LinkIDs.youtube(spot.url) == id else { return nil }
                return text.lineRange(for: NSRange(location: offset, length: 0))
            }
            if let line = isPreview(playerLine) { return line }
            var search = NSRange(location: 0, length: text.length)
            while true {
                let found = text.range(of: id, options: [], range: search)
                guard found.location != NSNotFound else { return nil }
                if let line = isPreview(found.location) {
                    playerLine = line.location
                    return line
                }
                search = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
            }
        }

        /// Typing a saved moment's words updates its chip on the video's card.
        private func refreshMoments(in view: UITextView) {
            let text = view.textStorage.string as NSString
            let at = view.selectedRange.location
            guard text.length > 0 else { return }
            let line = text.substring(with: text.lineRange(for: NSRange(location: min(at, text.length - 1), length: 0)))
            guard line.contains("youtu.be/"), let url = EditorSyntax.bareURL.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length))
                .map({ (line as NSString).substring(with: $0.range) }) ?? line.components(separatedBy: "(").dropFirst().first?.components(separatedBy: ")").first,
                  let id = LinkIDs.youtube(url), let preview = previewLine(of: id, in: text) else { return }
            styler.restyleLines(view.textStorage, at: [preview.location])
        }

        /// Where `id`'s preview picture draws now, in the text view.
        private func playerRect(for id: String, in view: UITextView) -> CGRect? {
            guard let line = previewLine(of: id, in: view.textStorage.string as NSString),
                  let layout = view.textLayoutManager,
                  let location = layout.location(layout.documentRange.location, offsetBy: line.location),
                  let fragment = layout.textLayoutFragment(for: location) as? MarkerFragment,
                  let card = fragment.linkCard, let cardFrame = fragment.linkCardFrame, let picture = card.playerRect else { return nil }
            let origin = fragment.layoutFragmentFrame.origin
            return picture.offsetBy(dx: origin.x + cardFrame.minX + view.textContainerInset.left, dy: origin.y + cardFrame.minY + view.textContainerInset.top)
        }

        /// Writes the moment playing now under the video, as a line to name it:
        /// `- [7:05](https://youtu.be/ID?t=425) `. Not playing yet: it starts.
        func saveMoment(_ id: String, in view: UITextView) {
            guard let player, player.id == id else {
                play(id, from: 0, in: view)
                return
            }
            let text = view.textStorage.string as NSString
            guard let line = previewLine(of: id, in: text) else { return }
            let (at, prefix) = LinkLooks.momentInsertion(in: text, after: line, id: id)
            let added = prefix + LinkLooks.momentLine(id: id, seconds: player.seconds)
            view.edit(NSRange(location: at, length: 0), added)
            view.selectedRange = NSRange(location: at + (added as NSString).length, length: 0)
            if !view.isFirstResponder { view.becomeFirstResponder() }
            Haptics.notify(.success)
            textViewDidChange(view)
        }

        /// The drawn paragraph under `point`, and the point in its own coordinates.
        private func fragment(at point: CGPoint, in view: UITextView) -> (fragment: MarkerFragment, point: CGPoint)? {
            guard let layout = view.textLayoutManager else { return nil }
            let inContainer = CGPoint(x: point.x - view.textContainerInset.left, y: point.y - view.textContainerInset.top)
            guard let fragment = layout.textLayoutFragment(for: inContainer) as? MarkerFragment else { return nil }
            let frame = fragment.layoutFragmentFrame
            return (fragment, CGPoint(x: inContainer.x - frame.minX, y: inContainer.y - frame.minY))
        }

        /// A web link opens in the browser; nothing else leaves the app this way.
        func openExternally(_ address: String) {
            guard let url = URL(string: address), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return }
            flush()
            UIApplication.shared.open(url)
        }

        private func openLightbox(_ source: String, from view: UITextView) {
            guard let image = images.fullImage(source) else { return }
            ImageLightbox.present(image, from: view)
        }

        private func pickImage(from view: UITextView) {
            var config = PHPickerConfiguration()
            config.filter = .images
            config.selectionLimit = 1
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = self
            var top = view.window?.rootViewController
            while let next = top?.presentedViewController { top = next }
            top?.present(picker, animated: true)
        }

        /// Attach file: any files from Files, as Tauri's picker takes them.
        private func pickFiles(from view: UITextView) {
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
            picker.allowsMultipleSelection = true
            picker.delegate = self
            var top = view.window?.rootViewController
            while let next = top?.presentedViewController { top = next }
            top?.present(picker, animated: true)
        }

        /// Puts the picker's own copies of the files in the vault and their
        /// embeds at the caret, which follows the note if a sync changes it
        /// meanwhile. A picture goes where pictures go; any other file is
        /// moved off the main thread, never read into memory.
        func attach(_ urls: [URL]) {
            let vault = vault
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let placed: [() -> Void] = urls.map { url in
                    let name = url.lastPathComponent
                    if EditorSyntax.imageExtensions.contains(url.pathExtension.lowercased()), let data = try? Data(contentsOf: url) {
                        try? FileManager.default.removeItem(at: url)
                        return { self?.dropFile(data, named: name) }
                    }
                    let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                    guard let saved = try? vault.moveAttachment(from: url) else { return { Haptics.notify(.error) } }
                    return {
                        self?.warnIfLarge(name, bytes: bytes)
                        self?.embedAttachment(saved)
                    }
                }
                // Together, so one undo takes them all back.
                DispatchQueue.main.async { placed.forEach { $0() } }
            }
        }

        /// The picked photo goes into the vault's attachments and its embed
        /// where the slash or the caret was.
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else {
                imageInsertAt = nil
                return
            }
            // A PNG (a screenshot) stays a PNG; photos (HEIC) become JPEG,
            // which every Kore surface and Obsidian can show.
            if provider.hasItemConformingToTypeIdentifier(UTType.png.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { [weak self] data, _ in
                    guard let data else { return }
                    DispatchQueue.main.async { self?.insertImage(data, extension: "png") }
                }
                return
            }
            provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                guard let data = (object as? UIImage)?.jpegData(compressionQuality: 0.85) else { return }
                DispatchQueue.main.async { self?.insertImage(data, extension: "jpg") }
            }
        }

        private func insertImage(_ data: Data, extension ext: String) {
            guard let view = textView, let at = imageInsertAt else { return }
            imageInsertAt = nil
            view.selectedRange = NSRange(location: min(at, view.textStorage.length), length: 0)
            embedImage(data, extension: ext, in: view)
        }

        /// Paste as Tauri pastes: a picture is saved to the vault's
        /// attachments and embedded; a web address over selected words
        /// links them (`[words](url)`). Anything else pastes as text, so a
        /// lone address stays bare (and draws as a link card on its own line).
        func paste(in view: UITextView) -> Bool {
            let board = UIPasteboard.general
            if board.hasImages {
                if let png = board.data(forPasteboardType: UTType.png.identifier) {
                    embedImage(png, extension: "png", in: view)
                } else if let jpeg = board.image?.jpegData(compressionQuality: 0.85) {
                    embedImage(jpeg, extension: "jpg", in: view)
                } else {
                    return false
                }
                return true
            }
            if let type = PastedFile.type(board.types), let provider = board.itemProviders.first {
                var name = provider.suggestedName ?? "Pasted file"
                if (name as NSString).pathExtension.isEmpty, let ext = type.preferredFilenameExtension { name += "." + ext }
                _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { [weak self] data, _ in
                    guard let data else { return }
                    DispatchQueue.main.async { self?.dropFile(data, named: name) }
                }
                return true
            }
            let selection = view.selectedRange
            // An address pasted on an empty line takes its site's look (Settings, Links).
            if selection.length == 0, let address = board.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               address.range(of: #"^https?://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                let text = view.textStorage.string as NSString
                let line = caretLine(text, selection.location)
                if text.length == 0 || text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let spot = LinkSpot(url: address, title: nil, range: selection, look: .card, ownLine: true, marked: false)
                    let markdown = LinkLooks.markdown(spot, as: LinkLooks.defaultLook(for: address), title: LinkPreviews.shared.preview(address)?.title)
                    view.edit(selection, markdown)
                    view.selectedRange = NSRange(location: selection.location + (markdown as NSString).length, length: 0)
                    textViewDidChange(view)
                    readPostCard(address, head: markdown, near: selection.location, in: view)
                    return true
                }
                var item = line
                while item.length > 0, text.character(at: NSMaxRange(item) - 1) == 10 { item.length -= 1 }
                // In an empty bullet a post's card takes the bullet's place, as deep.
                if LinkLooks.defaultLook(for: address) == .preview, let head = XPostCard.head(address),
                   let indent = XPostCard.indent(ofEmptyBullet: text.substring(with: item)), !isProtected(selection.location, in: view) {
                    view.edit(item, indent + head)
                    view.selectedRange = NSRange(location: item.location + ((indent + head) as NSString).length, length: 0)
                    textViewDidChange(view)
                    readPostCard(address, head: head, indent: indent, near: item.location, in: view)
                    return true
                }
            }
            if selection.length > 0, let address = board.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               address.range(of: #"^https?://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                let words = (view.textStorage.string as NSString).substring(with: selection)
                guard !words.contains("\n"), !words.contains("]") else { return false }
                let link = "[\(words)](\(address))"
                view.edit(selection, link)
                view.selectedRange = NSRange(location: selection.location + (link as NSString).length, length: 0)
                textViewDidChange(view)
                return true
            }
            let text = view.textStorage.string as NSString
            // In a code block everything pastes as plain text.
            if BlockDrag.protectedRanges(text).fences.contains(where: { NSLocationInRange(selection.location, $0) && $0.location != text.lineRange(for: NSRange(location: selection.location, length: 0)).location }),
               let plain = board.string {
                view.edit(selection, plain)
                view.selectedRange = NSRange(location: selection.location + (plain as NSString).length, length: 0)
                textViewDidChange(view)
                return true
            }
            // Kore's own copy (or Obsidian's) brings its Markdown, which the
            // clean plain-text flavour beside it would lose; rich text from
            // Safari, Mail, Notes or Pages arrives as Markdown.
            let own = board.data(forPasteboardType: RichText.markdownType).flatMap { String(data: $0, encoding: .utf8) }
            let incoming = own ?? RichText.markdown(from: board)
            // Lines pasted into a list item stay in that item.
            if let lines = incoming ?? board.string, !isProtected(selection.location, in: view), let (range, listed) = listPaste(lines, at: selection, in: view) {
                view.edit(range, listed)
                view.selectedRange = NSRange(location: range.location + (listed as NSString).length, length: 0)
                renumber(around: range.location, in: view)
                styler.needsFullRestyle = true
                textViewDidChange(view)
                return true
            }
            guard let markdown = incoming else { return false }
            view.edit(selection, markdown)
            view.selectedRange = NSRange(location: selection.location + (markdown as NSString).length, length: 0)
            styler.needsFullRestyle = true
            textViewDidChange(view)
            Haptics.selection()
            return true
        }

        /// Several lines pasted on a list item (`TypingRules.pasteInItem`):
        /// what they replace and what goes there. Nil for any other paste.
        private func listPaste(_ pasted: String, at selection: NSRange, in view: UITextView) -> (NSRange, String)? {
            let text = view.textStorage.string as NSString
            let line = caretLine(text, selection.location)
            var lineText = line.length > 0 ? text.substring(with: line) : ""
            if lineText.hasSuffix("\n") { lineText.removeLast() }
            guard let paste = TypingRules.pasteInItem(pasted, line: lineText, caret: selection.location - line.location) else { return nil }
            return (paste.replacesItem ? NSRange(location: line.location, length: (lineText as NSString).length) : selection, paste.text)
        }

        /// An X post's first line just written (`XPostCard.head`): once the
        /// post is read, its whole card takes that line's place, as the
        /// share sheet's card does. Offline the line stays, the post's link.
        func readPostCard(_ url: String, head: String, indent: String = "", near: Int, in view: UITextView) {
            guard XPostCard.head(url) == head else { return }
            let vault = vault
            Task { @MainActor [weak self, weak view] in
                guard let card = await XPostCard.read(url, keepingImagesIn: vault), let self, !self.closed, let view,
                      let at = XPostCard.place(of: indent + head, in: view.textStorage.string as NSString, near: near) else { return }
                // The page goes with a caret left on the line, as after any
                // paste; a reader who moved on stays where they are.
                let follows = view.isFirstResponder && view.selectedRange.location > at.location && view.selectedRange.location <= NSMaxRange(at)
                let page = view as? NoteTextView
                var shown = page?.place()
                let landed = XPostCard.landing(XPostCard.indented(card, by: indent), over: at, caret: view.selectedRange)
                self.styler.needsFullRestyle = true
                view.edit(at, landed.text)
                view.selectedRange = landed.caret
                self.textViewDidChange(view)
                if let top = shown?.offset, top >= NSMaxRange(at) { shown?.offset += (landed.text as NSString).length - at.length }
                if !follows {
                    if let page, let shown { page.go(to: shown) }
                    return
                }
                // The photos above the caret are laid out first, or it stops short.
                page?.revealCaret(afterResize: true)
                DispatchQueue.main.async { [weak page] in page?.revealCaret(afterResize: true) }
            }
        }

        /// Saves the picture as Kore names pasted files (`assets/pasted-<ms>.png`)
        /// and puts `![](path)` on a line of its own at the caret.
        /// An X post's first line just written (`XPostCard.head`): once the
        /// post is read, its whole card takes that line's place, as the
        /// share sheet's card does. Offline the line stays, the post's link.
        func readPostCard(_ url: String, head: String, near: Int, in view: UITextView) {
            guard XPostCard.head(url) == head else { return }
            let vault = vault
            Task { @MainActor [weak self, weak view] in
                guard let card = await XPostCard.read(url, keepingImagesIn: vault), let self, !self.closed, let view,
                      let at = XPostCard.place(of: head, in: view.textStorage.string as NSString, near: near) else { return }
                let selection = view.selectedRange
                view.edit(at, card)
                let grown = (card as NSString).length - at.length
                if selection.location >= NSMaxRange(at) {
                    view.selectedRange = NSRange(location: selection.location + grown, length: selection.length)
                } else if selection.location > at.location {
                    view.selectedRange = NSRange(location: at.location + (card as NSString).length, length: 0)
                }
                self.styler.needsFullRestyle = true
                self.textViewDidChange(view)
            }
        }

        func embedImage(_ data: Data, extension ext: String, in view: UITextView) {
            guard let path = try? vault.saveAsset(data, extension: ext) else {
                Haptics.notify(.error)
                return
            }
            warnIfLarge((path as NSString).lastPathComponent, bytes: data.count)
            let text = view.textStorage.string as NSString
            let at = view.selectedRange.location
            let before = at > 0 ? text.character(at: at - 1) : 10
            let after = at < text.length ? text.character(at: at) : 10
            let embed = "![](\(path.replacingOccurrences(of: " ", with: "%20")))"
            insert((before == 10 ? "" : "\n") + embed + (after == 10 ? "" : "\n"), caretAfter: nil, in: view)
            Haptics.notify(.success)
            textViewDidChange(view)
        }

        // MARK: Moving blocks

        /// A block was dropped somewhere else: restyle and save as any edit.
        func didMoveBlock() {
            guard let view = textView else { return }
            view.textStorage.beginEditing()
            styler.restyleAll(view.textStorage)
            view.textStorage.endEditing()
            textViewDidChange(view)
            refreshOutline()
        }

        /// Return in a list item starts the next item; on an empty nested item it
        /// goes up a level, and on an empty top-level item it ends the list.
        private func continueList(in view: UITextView, at range: NSRange) -> Bool {
            let text = view.textStorage.string as NSString
            let line = text.lineRange(for: NSRange(location: range.location, length: 0))
            let current = text.substring(with: NSRange(location: line.location, length: range.location - line.location))
            let rest = text.substring(with: NSRange(location: range.location, length: NSMaxRange(line) - range.location))
            let atEnd = rest.trimmingCharacters(in: .newlines).isEmpty
            let protected = BlockDrag.protectedRanges(text)
            // Code and the properties take a plain newline: no list goes on there.
            if protected.fences.contains(where: { NSLocationInRange(line.location, $0) && $0.location != line.location })
                || protected.frontmatter.map({ NSLocationInRange(line.location, $0) }) == true {
                return false
            }
            // A table row stays whole: Return leaves the table below it.
            if let table = EditorSyntax.table(text, line) {
                let end = NSMaxRange(table.block)
                let lastLine = text.substring(with: table.rows.last!)
                let close = lastLine.hasSuffix("\n") ? end - 1 : end
                if end >= text.length, !lastLine.hasSuffix("\n") {
                    view.edit(NSRange(location: end, length: 0), "\n")
                    view.selectedRange = NSRange(location: end + 1, length: 0)
                } else {
                    view.selectedRange = NSRange(location: min(close + 1, view.textStorage.length), length: 0)
                }
                textViewDidChange(view)
                revealCaret(in: view)
                return true
            }
            // An empty heading: Return makes it a paragraph.
            if range.length == 0, atEnd, current.range(of: #"^#{1,6} $"#, options: .regularExpression) != nil {
                view.edit(NSRange(location: line.location, length: (current as NSString).length), "")
                view.selectedRange = NSRange(location: line.location, length: 0)
                textViewDidChange(view)
                return true
            }
            // Return at the end of a heading starts a bullet (Bullet after a heading).
            if EditorPrefs.bulletAfterHeading, range.length == 0, atEnd,
               current.range(of: #"^#{1,6} \S"#, options: .regularExpression) != nil {
                view.edit(range, "\n- ")
                view.selectedRange = NSRange(location: range.location + 3, length: 0)
                textViewDidChange(view)
                revealCaret(in: view)
                return true
            }
            let patterns = [#"^(\s*)([-*+]) \[[ xX]\] "#, #"^(\s*)([-*+]) "#, #"^(\s*)(\d+)\. "#, #"^(\s*)> ?"#]
            for (kind, pattern) in patterns.enumerated() {
                guard let m = current.range(of: pattern, options: .regularExpression) else { continue }
                let marker = String(current[m])
                // An item with nothing in it (before or after the caret) ends the list.
                let empty = current.count == marker.count && atEnd
                if empty, kind < 3, marker.first == " " || marker.first == "\t" {
                    // Empty nested item: up a level, as Tauri's lists do.
                    shiftIndent(by: -1, in: view)
                } else if empty {
                    // Empty top-level item or quote line: drop the marker.
                    view.edit(NSRange(location: line.location, length: (marker as NSString).length), "")
                    view.selectedRange = NSRange(location: line.location, length: 0)
                } else {
                    let indent = String(marker.prefix { $0 == " " || $0 == "\t" })
                    let next: String
                    switch kind {
                    // The same bullet: a recurring `+ [ ]` task continues as one.
                    case 0: next = indent + (marker.contains("+") ? "+" : "-") + " [ ] "
                    case 1: next = marker
                    case 2:
                        let n = Int(marker.filter(\.isNumber)) ?? 0
                        next = indent + "\(n + 1). "
                    default: next = indent + "> "
                    }
                    view.edit(range, "\n" + next)
                    view.selectedRange = NSRange(location: range.location + 1 + (next as NSString).length, length: 0)
                }
                renumber(around: view.selectedRange.location, in: view)
                textViewDidChange(view)
                revealCaret(in: view)
                return true
            }
            return false
        }

        /// Numbered items count by position, as Tauri's ordered lists do:
        /// each depth of the list around `location` counts up from its first
        /// item's number (a nested list from 1), after any edit that adds,
        /// removes, moves or re-nests an item. `starts` keeps a top-level
        /// list's first number from before a move.
        func renumber(around location: Int, in view: UITextView, start: Int? = nil) {
            let text = view.textStorage.string as NSString
            guard text.length > 0 else { return }
            let isItem = { (t: String) in t.range(of: Self.listPattern, options: .regularExpression) != nil }
            let isNested = { (t: String) in !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (t.first == " " || t.first == "\t") }
            var first = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
            guard isItem(text.substring(with: first)) || isNested(text.substring(with: first)) || first.location > 0 else { return }
            // The run of list lines (items and their nested lines) around the caret.
            if !isItem(text.substring(with: first)), !isNested(text.substring(with: first)), first.location > 0 {
                first = text.lineRange(for: NSRange(location: first.location - 1, length: 0))
                guard isItem(text.substring(with: first)) || isNested(text.substring(with: first)) else { return }
            }
            while first.location > 0 {
                let prev = text.lineRange(for: NSRange(location: first.location - 1, length: 0))
                let t = text.substring(with: prev)
                guard isItem(t) || isNested(t) else { break }
                first = prev
            }
            var lines: [NSRange] = []
            var cursor = first.location
            while cursor < text.length {
                let l = text.lineRange(for: NSRange(location: cursor, length: 0))
                let t = text.substring(with: l)
                guard isItem(t) || isNested(t) else { break }
                lines.append(l)
                cursor = NSMaxRange(l)
            }
            guard !lines.isEmpty else { return }
            let top = lines.map { Self.width(text.substring(with: $0).prefix { $0 == " " || $0 == "\t" }) }.min() ?? 0
            var counters: [Int: Int] = [:]
            var edits: [(NSRange, String)] = []
            for l in lines {
                let t = text.substring(with: l)
                let width = Self.width(t.prefix { $0 == " " || $0 == "\t" })
                counters = counters.filter { $0.key <= width }
                guard let m = t.range(of: #"^\s*\d+(?=\. )"#, options: .regularExpression) else {
                    if isItem(t) { counters[width] = nil }
                    continue
                }
                let digits = t[m].drop { $0 == " " || $0 == "\t" }
                let own = Int(digits) ?? 1
                let n = counters[width] ?? (width == top ? (start ?? own) : 1)
                counters[width] = n + 1
                if n != own {
                    let indentLength = (String(t[m].prefix { $0 == " " || $0 == "\t" }) as NSString).length
                    edits.append((NSRange(location: l.location + indentLength, length: (String(digits) as NSString).length), "\(n)"))
                }
            }
            guard !edits.isEmpty else { return }
            var caret = view.selectedRange.location
            for (range, number) in edits.reversed() {
                view.edit(range, number)
                if caret > range.location { caret += (number as NSString).length - range.length }
            }
            view.selectedRange = NSRange(location: min(caret, view.textStorage.length), length: 0)
        }

        /// Tab and Shift-Tab from a hardware keyboard, as on Tauri: a list
        /// item sinks under the one above or lifts a level (with its
        /// children, and every item in a selection), a code line takes or
        /// gives a tab, a table moves cell to cell; elsewhere nothing, never
        /// a stray tab in prose.
        private func handleTab(shift: Bool, in view: UITextView) {
            let text = view.textStorage.string as NSString
            let selection = view.selectedRange
            let line = caretLine(text, selection.location)
            let lineText = line.length > 0 ? text.substring(with: line) : ""
            let protected = BlockDrag.protectedRanges(text)
            if protected.fences.contains(where: { NSLocationInRange(line.location, $0) && $0.location != line.location }) {
                if shift {
                    let lead = lineText.hasPrefix("\t") ? 1 : min(4, lineText.prefix { $0 == " " }.count)
                    guard lead > 0 else { return }
                    view.edit(NSRange(location: line.location, length: lead), "")
                    view.selectedRange = NSRange(location: max(line.location, selection.location - lead), length: 0)
                } else {
                    view.edit(selection, "\t")
                    view.selectedRange = NSRange(location: selection.location + 1, length: 0)
                }
                textViewDidChange(view)
                return
            }
            if let table = EditorSyntax.table(text, line) {
                // The next (or previous) cell's text, row after row.
                let starts = table.rows.flatMap { row -> [Int] in
                    let rowText = text.substring(with: row)
                    let pipes = EditorSyntax.tableCells(rowText).pipes
                    guard text.substring(with: row).range(of: #"^\s*\|[\s:|-]+\|?\s*$"#, options: .regularExpression) == nil else { return [] }
                    return pipes.dropLast().map { pipe in
                        var at = row.location + pipe + 1
                        if at < text.length, text.character(at: at) == 32 { at += 1 }
                        return at
                    }
                }
                let target = shift ? starts.last { $0 < selection.location - 1 } : starts.first { $0 > selection.location }
                if let target { view.selectedRange = NSRange(location: target, length: 0); textViewDidChangeSelection(view) }
                return
            }
            if selection.length > 0, text.substring(with: selection).contains("\n") {
                let lines = text.lineRange(for: selection)
                var out: [String] = []
                let unit = indentUnit(text)
                for l in text.substring(with: lines).components(separatedBy: "\n") {
                    guard l.range(of: Self.listPattern, options: .regularExpression) != nil else { out.append(l); continue }
                    if !shift { out.append(unit + l) }
                    else if l.hasPrefix("\t") { out.append(String(l.dropFirst())) }
                    else { out.append(String(l.dropFirst(min(unit == "\t" ? 2 : unit.count, l.prefix { $0 == " " }.count)))) }
                }
                let joined = out.joined(separator: "\n")
                view.edit(lines, joined)
                let trailing = joined.hasSuffix("\n") ? 1 : 0
                view.selectedRange = NSRange(location: lines.location, length: (joined as NSString).length - trailing)
                renumber(around: lines.location, in: view)
                view.selectedRange = NSRange(location: lines.location, length: min(view.textStorage.length - lines.location, (joined as NSString).length - trailing))
                textViewDidChange(view)
                return
            }
            guard lineText.range(of: Self.listPattern, options: .regularExpression) != nil else { return }
            if shift {
                guard lineText.first == " " || lineText.first == "\t" else { return }
                shiftIndent(by: -1, in: view)
            } else {
                guard canIndent(line, lineText, in: text) else { return }
                shiftIndent(by: 1, in: view)
            }
            renumber(around: view.selectedRange.location, in: view)
            textViewDidChange(view)
            updateCapabilities(in: view)
        }

        /// The bullets, numbers or checklist command over a selection of
        /// lines: every line that has text takes the marker (numbered by
        /// position), or every line loses it when all had it already.
        private func prefixLines(_ kind: NoteTextView.Command, in view: UITextView) -> Bool {
            let text = view.textStorage.string as NSString
            let selection = view.selectedRange
            guard selection.length > 0, text.substring(with: selection).contains("\n") else { return false }
            let lines = text.lineRange(for: selection)
            let rows = text.substring(with: lines).components(separatedBy: "\n")
            let marker = #"^(\s*)([-*+] \[[ xX]\] |[-*+] |\d+\. )?"#
            let has: (String) -> Bool = { l in
                switch kind {
                case .numbers: return l.range(of: #"^\s*\d+\. "#, options: .regularExpression) != nil
                case .checklist: return l.range(of: #"^\s*[-*+] \[[ xX]\] "#, options: .regularExpression) != nil
                default: return l.range(of: #"^\s*[-*+] (?!\[[ xX]\] )"#, options: .regularExpression) != nil
                }
            }
            let filled = rows.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let off = !filled.isEmpty && filled.allSatisfy(has)
            var n = 0
            let out = rows.map { l -> String in
                guard !l.trimmingCharacters(in: .whitespaces).isEmpty, let m = l.range(of: marker, options: .regularExpression) else { return l }
                let indent = String(l.prefix { $0 == " " || $0 == "\t" })
                let body = String(l[m.upperBound...])
                if off { return indent + body }
                n += 1
                switch kind {
                case .numbers: return indent + "\(n). " + body
                case .checklist: return indent + "- [ ] " + body
                default: return indent + "- " + body
                }
            }
            let joined = out.joined(separator: "\n")
            view.edit(lines, joined)
            view.selectedRange = NSRange(location: lines.location, length: (joined as NSString).length - (joined.hasSuffix("\n") ? 1 : 0))
            return true
        }

        // MARK: Properties

        /// The note menu's private link, read when the text is loaded or
        /// saved; the body is compared with the published one off the main thread.
        private func readLink(_ text: String) {
            linkReads += 1
            var link = NoteChromeModel.Link(gist: NoteGist.record(in: text), isPrivate: NoteText.isPrivate(text))
            if link.gist == chrome.link.gist { link.stale = chrome.link.stale }
            if chrome.link != link { chrome.link = link }
            guard let gist = link.gist else { return }
            let turn = linkReads
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let stale = gist.hash != NoteGist.bodyHash(String(NoteText.splitFrontmatter(text).1))
                DispatchQueue.main.async {
                    guard let self, self.linkReads == turn, self.chrome.link.stale != stale else { return }
                    self.chrome.link.stale = stale
                }
            }
        }
        private var linkReads = 0

        private func refreshProperties(_ text: String) {
            guard !hosts.isEmpty else { return }
            let body = NoteText.splitFrontmatter(text).1
            let head = String(text[..<body.startIndex])
            guard head != chrome.head else { return }
            chrome.head = head
            placeTitleIcon()
            styler.previewsAllowed = !NoteText.isPrivate(text)
            DispatchQueue.main.async { [weak self] in (self?.textView as? NoteTextView)?.chromeChanged() }
        }

        /// The agents' lines in their own washes (Tauri's line authors), in
        /// the text as it is now: what changed since has no agent.
        private func tintLines() {
            guard let view = textView else { return }
            tints += 1
            guard let known = chrome.lineAgents else { return styler.setLineWash([:], in: view.textStorage) }
            // Compared line by line off the main thread; only the latest counts.
            let turn = tints, text = view.textStorage.string
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let found = known.carried(to: text).byWords
                DispatchQueue.main.async {
                    guard let self, self.tints == turn, let view = self.textView else { return }
                    self.styler.setLineWash(found.mapValues { UIColor(hue: LineAgents.hue($0), saturation: 0.65, brightness: 0.82, alpha: 0.1) }, in: view.textStorage)
                }
            }
        }
        private var tints = 0

        /// Replaces the text with what `change` makes of it (nil keeps it), the
        /// caret where it was, and saves like typing. Not `undoable`: Undo
        /// never takes it back, and it is saved at once.
        func transformText(undoable: Bool = true, _ change: (String) -> String?) {
            // A file renamed, moved or deleted takes no more text from here.
            guard !retired, let view = textView else { return }
            // It comes when it comes, also mid-composition: the word so far is kept.
            if !undoable, view.markedTextRange != nil { view.unmarkText() }
            guard let next = change(view.textStorage.string), next != view.textStorage.string else { return }
            let caret = view.selectedRange.location
            let grown = (next as NSString).length - view.textStorage.length
            styler.needsFullRestyle = true
            if undoable { view.editWhole(next) } else { view.settleWhole(next) }
            view.selectedRange = NSRange(location: min(max(caret + grown, 0), view.textStorage.length), length: 0)
            textViewDidChange(view)
            if !undoable, !rewriting { flush() }
            // Changed from outside the keyboard (a restore, a property
            // sheet): no line is the caret's, so no marker opens up.
            if !view.isFirstResponder, let old = styler.caret {
                styler.caret = nil
                styler.restyleLines(view.textStorage, at: [old])
            }
        }

        // MARK: Format bar

        func apply(_ action: FormatBar.Action) {
            guard let view = textView else { return }
            switch action {
            case .slash: insertTrigger("/", in: view)
            case .list: cycleList(in: view)
            case .task: cycleTask(in: view)
            case .link: insertTrigger("[[", in: view)
            case .tag:
                if let onTag { onTag(); return }
                insertTrigger("#", in: view)
            case .outdent: shiftIndent(by: -1, in: view); renumber(around: view.selectedRange.location, in: view)
            case .indent: shiftIndent(by: 1, in: view); renumber(around: view.selectedRange.location, in: view)
            case .moveUp: moveBlock(up: true, in: view)
            case .moveDown: moveBlock(up: false, in: view)
            case .image:
                imageInsertAt = view.selectedRange.location
                pickImage(from: view)
                return
            case .bold: format(.bold, in: view); return
            case .italic: format(.italic, in: view); return
            case .strike: format(.strike, in: view); return
            case .code: format(.code, in: view); return
            case .highlight: format(.highlight, in: view); return
            case .webLink: linkSelection(in: view); return
            case .dismiss: view.resignFirstResponder(); return
            }
            textViewDidChange(view)
            updateCapabilities(in: view)
        }

        /// A hardware shortcut, through the bar's own code.
        func run(_ command: NoteTextView.Command) {
            guard let view = textView else { return }
            switch command {
            case .tab: handleTab(shift: false, in: view); return
            case .shiftTab: handleTab(shift: true, in: view); return
            case .bullets, .numbers, .checklist:
                if prefixLines(command, in: view) { Haptics.selection(); textViewDidChange(view); return }
            default: break
            }
            switch command {
            case .tab, .shiftTab: return
            case .askAI: askAIOnSelection(in: view); return
            case .zoomIn: zoomBlock(at: view.selectedRange.location); return
            case .zoomOut: zoomUp(); return
            case .moveBranch: moveBranchOfCaret(in: view); return
            case .foldHeading: foldHeadingAtCaret(in: view); return
            case .makePage: makePage(at: view.selectedRange.location); return
            case .format(let kind): format(kind, in: view); return
            case .link: linkSelection(in: view); return
            case .wikiLink: insertWikiLink(in: view); return
            case .heading(let level): setBlockPrefix(level == 0 ? "" : String(repeating: "#", count: level) + " ", in: view)
            case .bullets: setBlockPrefix(lineParts(view).marker.hasPrefix("- ") && !lineParts(view).marker.contains("[") ? "" : "- ", in: view)
            case .numbers: setBlockPrefix(lineParts(view).marker.range(of: #"^\d+\. $"#, options: .regularExpression) != nil ? "" : "\(nextNumber(in: view)). ", in: view)
            case .checklist: cycleTask(in: view)
            case .toggleDone:
                let parts = lineParts(view)
                guard parts.marker.contains("[") else { cycleTask(in: view); break }
                let before = view.textStorage.string
                setBlockPrefix(parts.marker.contains("[ ]") ? "- [x] " : "- [ ] ", in: view)
                addOccurrences(since: before, in: view)
            case .circleTask:
                guard !isProtected(view.selectedRange.location, in: view) else { Haptics.notify(.warning); return }
                let before = view.textStorage.string
                setBlockPrefix(TypingRules.circled(lineParts(view).marker), in: view)
                addOccurrences(since: before, in: view)
            case .indent: shiftIndent(by: 1, in: view); renumber(around: view.selectedRange.location, in: view)
            case .outdent: shiftIndent(by: -1, in: view); renumber(around: view.selectedRange.location, in: view)
            case .moveUp: moveBlock(up: true, in: view)
            case .moveDown: moveBlock(up: false, in: view)
            }
            Haptics.selection()
            textViewDidChange(view)
            updateCapabilities(in: view)
        }

        /// Wraps or unwraps the selection's Markdown, as one undoable edit.
        func format(_ kind: InlineFormat, in view: UITextView) {
            commit(kind.toggle(in: view.textStorage.string as NSString, selection: view.selectedRange), in: view)
        }

        /// `[words](url)`: the copied address when there is one, else the
        /// caret waits where the address goes.
        func linkSelection(in view: UITextView) {
            // The caret is inside a link already: no link in a link. Its
            // words are selected (Tauri edits the link here; Kore Native
            // has no link editor yet).
            if view.selectedRange.length == 0, let label = linkLabel(around: view.selectedRange.location, in: view) {
                view.selectedRange = label
                Haptics.selection()
                return
            }
            if let range = selectionLinkRange(in: view) {
                presentLinkSheet(range, in: view)
                return
            }
            let copied = UIPasteboard.general.hasURLs ? UIPasteboard.general.url?.absoluteString : nil
            let address = copied.flatMap { $0.hasPrefix("http") ? $0 : nil }
            commit(InlineFormat.link(in: view.textStorage.string as NSString, selection: view.selectedRange, address: address), in: view)
        }

        /// In code or in the properties, where Markdown's own rules do not run.
        private func isProtected(_ location: Int, in view: UITextView) -> Bool {
            let protected = BlockDrag.protectedRanges(view.textStorage.string as NSString)
            return protected.fences.contains { NSLocationInRange(location, $0) }
                || protected.frontmatter.map { NSLocationInRange(location, $0) } == true
        }

        /// Cmd-Shift-K: `[[` before the selected words, the note suggestions
        /// open on them. Never in code or in the properties.
        private func insertWikiLink(in view: UITextView) {
            let text = view.textStorage.string as NSString
            var selection = view.selectedRange
            let isSpace = { (i: Int) in text.character(at: i) == 0x20 }
            // The spaces around the words stay outside the link.
            while selection.length > 0, isSpace(selection.location) { selection = NSRange(location: selection.location + 1, length: selection.length - 1) }
            while selection.length > 0, isSpace(NSMaxRange(selection) - 1) { selection.length -= 1 }
            let raw = text.substring(with: selection)
            guard !isProtected(selection.location, in: view), !raw.contains("\n"), let link = TypingRules.wikilink(over: EmbedSyntax.plain(raw)) else { Haptics.notify(.warning); return }
            commit(InlineFormat.Edit(range: selection, text: link, selection: NSRange(location: selection.location + (link as NSString).length, length: 0)), in: view)
        }

        /// The words of the `[label](url)` or `[[target|label]]` holding `offset`, if any.
        private func linkLabel(around offset: Int, in view: UITextView) -> NSRange? {
            let text = view.textStorage.string as NSString
            let line = text.lineRange(for: NSRange(location: min(offset, text.length), length: 0))
            let lineText = text.substring(with: line)
            let patterns = [#"(?<!!)\[([^\]\n]*)\]\((?:[^()\n]|\([^()\n]*\))*\)"#, #"\[\[(?:[^\]|\n]*\|)?([^\]\n]*)\]\]"#]
            for pattern in patterns {
                let re = try! NSRegularExpression(pattern: pattern)
                for m in re.matches(in: lineText, range: NSRange(location: 0, length: (lineText as NSString).length)) {
                    let whole = NSRange(location: line.location + m.range.location, length: m.range.length)
                    guard offset > whole.location, offset < NSMaxRange(whole) else { continue }
                    return NSRange(location: line.location + m.range(at: 1).location, length: m.range(at: 1).length)
                }
            }
            return nil
        }

        /// The selected words a link would wrap: inside one line, not code,
        /// not already a link, trimmed of spaces (Tauri's `selectionLinkRange`).
        private func selectionLinkRange(in view: UITextView) -> (range: NSRange, text: String)? {
            let text = view.textStorage.string as NSString
            let selection = view.selectedRange
            guard selection.length > 0, NSMaxRange(selection) <= text.length else { return nil }
            let raw = text.substring(with: selection)
            guard !raw.contains("\n") else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            let lead = (raw as NSString).range(of: trimmed).location
            let range = NSRange(location: selection.location + lead, length: (trimmed as NSString).length)
            if view.textStorage.attribute(.koreURL, at: range.location, effectiveRange: nil) != nil
                || view.textStorage.attribute(.koreLink, at: range.location, effectiveRange: nil) != nil { return nil }
            if InlineFormat.code.isApplied(in: text, selection: range) { return nil }
            return (range, trimmed)
        }

        /// Words a hold may link: plain prose, not a link, tag, code,
        /// frontmatter or code fence, and not a link to this note's own name.
        func linkable(_ range: NSRange, in view: UITextView) -> Bool {
            let text = view.textStorage.string as NSString
            guard NSMaxRange(range) <= text.length else { return false }
            let protected = BlockDrag.protectedRanges(text)
            if let frontmatter = protected.frontmatter, NSIntersectionRange(frontmatter, range).length > 0 { return false }
            if protected.fences.contains(where: { NSIntersectionRange($0, range).length > 0 }) { return false }
            for key in [NSAttributedString.Key.koreLink, .koreURL, .koreTag] {
                var hit = false
                view.textStorage.enumerateAttribute(key, in: range) { value, _, stop in if value != nil { hit = true; stop.pointee = true } }
                if hit { return false }
            }
            return !InlineFormat.code.isApplied(in: text, selection: range)
        }

        /// The notes a held word could mean, with their types.
        func linkCandidates(_ words: String) -> [HoldLink.Candidate] {
            suggest(words.trimmingCharacters(in: .whitespaces)).filter { $0.path != path }.prefix(3).map { .init(note: $0, type: typeOf($0.path)) }
        }

        /// Makes the held words a link to `note`, or to a new note named by
        /// them (made where Tauri makes linked notes), while the words still
        /// read the same.
        func link(_ range: NSRange, words: String, to note: NoteSummary?, in view: UITextView) {
            let text = view.textStorage.string as NSString
            guard NSMaxRange(range) <= text.length, text.substring(with: range) == words else { return }
            let markdown: String
            if let note {
                let stem = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
                markdown = NotePickerRows.wikiLink(stem: stem, title: note.title, text: words)
            } else {
                guard let created = try? vault.createLinkedNote(titled: words) else { return Haptics.notify(.error) }
                NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: created)
                let stem = ((created as NSString).lastPathComponent as NSString).deletingPathExtension
                let free = stem == Vault.slug(words) || stem == Vault.titleStem(words)
                markdown = free ? "[[\(words)]]" : "[[\(stem)|\(words)]]"
            }
            view.edit(range, markdown)
            textViewDidChange(view)
        }

        /// The Link sheet over the selected words; a pick writes the link only
        /// while the range still holds those words.
        private func presentLinkSheet(_ target: (range: NSRange, text: String), in view: UITextView) {
            let write: (String) -> Void = { [weak self, weak view] markdown in
                guard let self, let view else { return }
                let text = view.textStorage.string as NSString
                guard NSMaxRange(target.range) <= text.length, text.substring(with: target.range) == target.text else { return }
                Haptics.selection()
                view.edit(target.range, markdown)
                view.selectedRange = NSRange(location: target.range.location + (markdown as NSString).length, length: 0)
                self.textViewDidChange(view)
                self.textViewDidChangeSelection(view)
            }
            let current = path
            let sheet = LinkSelectionSheet(selection: target.text,
                search: { [weak self] q in (self?.suggest(q) ?? []).filter { $0.path != current } },
                typeOf: { [weak self] in self?.typeOf($0) },
                pickNote: { note in
                    let stem = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
                    write(NotePickerRows.wikiLink(stem: stem, title: note.title, text: target.text))
                },
                pickURL: { url in write(NotePickerRows.webLink(url: url, text: target.text)) })
            let host = UIHostingController(rootView: sheet.repaintsWithAppearance())
            host.modalPresentationStyle = .pageSheet
            var top = view.window?.rootViewController
            while let next = top?.presentedViewController { top = next }
            top?.present(host, animated: true)
        }

        private func commit(_ edit: InlineFormat.Edit, in view: UITextView) {
            Haptics.selection()
            view.edit(edit.range, edit.text)
            view.selectedRange = edit.selection
            textViewDidChange(view)
            textViewDidChangeSelection(view)
        }

        /// Types a trigger at the caret, with a space before it when it would
        /// otherwise stick to a word (the slash menu and tags need one).
        private func insertTrigger(_ trigger: String, in view: UITextView) {
            let text = view.textStorage.string as NSString
            let at = view.selectedRange.location
            let before = at > 0 ? text.substring(with: NSRange(location: at - 1, length: 1)) : "\n"
            let needsSpace = trigger != "[[" && !(before == " " || before == "\n" || before == "\t")
            insert((needsSpace ? " " : "") + trigger + (trigger == "[[" ? "]]" : ""), caretAfter: (needsSpace ? 1 : 0) + (trigger as NSString).length, in: view)
        }

        /// The caret line's indent, its block marker and the rest of its text.
        private func lineParts(_ view: UITextView) -> (line: NSRange, indent: String, marker: String, body: String) {
            let text = view.textStorage.string as NSString
            let line = caretLine(text, view.selectedRange.location)
            var lineText = line.length > 0 ? text.substring(with: line) : ""
            if lineText.hasSuffix("\n") { lineText.removeLast() }
            let indent = String(lineText.prefix { $0 == " " || $0 == "\t" })
            let rest = String(lineText.dropFirst(indent.count))
            var marker = ""
            if let m = rest.range(of: #"^(#{1,6} |[-*+] \[[ xX]\] |[-*+] |\d+\. |> ?)"#, options: .regularExpression) {
                marker = String(rest[m])
            }
            return (line, indent, marker, String(rest.dropFirst(marker.count)))
        }

        /// Plain, then bullet, then numbered, then plain again.
        private func cycleList(in view: UITextView) {
            let marker = lineParts(view).marker
            if marker.range(of: #"^[-*+] $"#, options: .regularExpression) != nil {
                setBlockPrefix("\(nextNumber(in: view)). ", in: view)
            } else if marker.range(of: #"^\d+\. $"#, options: .regularExpression) != nil {
                setBlockPrefix("", in: view)
            } else {
                setBlockPrefix("- ", in: view)
            }
        }

        /// A to-do, and back to the text it was.
        private func cycleTask(in view: UITextView) {
            let marker = lineParts(view).marker
            setBlockPrefix(marker.contains("[") ? "" : "- [ ] ", in: view)
        }

        /// The note's own indent step: a tab when its lists nest with tabs
        /// (Obsidian), four spaces when they only use four, else two spaces,
        /// what Kore's editor writes.
        private func indentUnit(_ text: NSString) -> String {
            let s = text as String
            if s.range(of: #"(^|\n)\t+([-*+]|\d+\.) "#, options: .regularExpression) != nil { return "\t" }
            if s.range(of: #"(^|\n) {4}([-*+]|\d+\.) "#, options: .regularExpression) != nil,
               s.range(of: #"(^|\n) {2}([-*+]|\d+\.) "#, options: .regularExpression) == nil { return "    " }
            return "  "
        }

        private static func width(_ indent: Substring) -> Int {
            indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        }

        /// The caret's block: its line and the deeper lines under it, or the
        /// table or code block that starts there.
        private func block(at line: NSRange, in text: NSString) -> NSRange {
            if let whole = styler.wholeBlock(at: line, in: text), whole.location == line.location { return whole }
            let first = text.substring(with: line)
            let width = Self.width(first.prefix { $0 == " " || $0 == "\t" })
            var end = NSMaxRange(line)
            while end < text.length {
                let next = text.lineRange(for: NSRange(location: end, length: 0))
                let t = text.substring(with: next)
                let blank = t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                guard !blank, Self.width(t.prefix { $0 == " " || $0 == "\t" }) > width else { break }
                end = NSMaxRange(next)
            }
            return NSRange(location: line.location, length: end - line.location)
        }

        /// Indents or outdents the caret's block, children included.
        private func shiftIndent(by step: Int, in view: UITextView) {
            let text = view.textStorage.string as NSString
            let caret = view.selectedRange.location
            let line = caretLine(text, caret)
            guard line.length > 0 else {
                if step > 0 { insert(indentUnit(text), caretAfter: nil, in: view) }
                return
            }
            let range = block(at: line, in: text)
            let unit = indentUnit(text)
            var lines = text.substring(with: range).components(separatedBy: "\n")
            let trailing = lines.last == ""
            if trailing { lines.removeLast() }
            var caretDelta = 0
            for (i, l) in lines.enumerated() {
                var new = l
                // A card's blank lines stay blank.
                if i > 0, l.isEmpty { continue }
                if step > 0 { new = unit + l }
                else if l.hasPrefix("\t") { new = String(l.dropFirst()) }
                else { new = String(l.dropFirst(min(unit == "\t" ? 2 : unit.count, l.prefix { $0 == " " }.count))) }
                if i == 0 { caretDelta = (new as NSString).length - (l as NSString).length }
                lines[i] = new
            }
            let joined = lines.joined(separator: "\n") + (trailing ? "\n" : "")
            view.edit(range, joined)
            view.selectedRange = NSRange(location: max(line.location, caret + caretDelta), length: 0)
        }

        /// Swaps the caret's block with the sibling block above or below.
        private func moveBlock(up: Bool, in view: UITextView) {
            let text = view.textStorage.string as NSString
            let caret = view.selectedRange.location
            let line = caretLine(text, caret)
            guard line.length > 0, let sibling = siblingBlock(of: line, up: up, in: text) else { return }
            let mine = block(at: line, in: text)
            // A numbered list keeps its first number; the items count on by position.
            let firstOfRun = text.substring(with: NSUnionRange(sibling, mine)).range(of: #"^\s*\d+(?=\. )"#, options: .regularExpression)
            let start = firstOfRun.flatMap { Int(text.substring(with: NSUnionRange(sibling, mine))[$0].trimmingCharacters(in: .whitespaces)) }
            var a = text.substring(with: up ? sibling : mine)
            var b = text.substring(with: up ? mine : sibling)
            // The last line of the note may have no newline.
            if !b.hasSuffix("\n") { b += "\n"; a = a.hasSuffix("\n") ? String(a.dropLast()) : a }
            let whole = NSUnionRange(sibling, mine)
            view.edit(whole, b + a)
            let offsetInBlock = caret - mine.location
            let newStart = up ? sibling.location : whole.location + (b as NSString).length
            view.selectedRange = NSRange(location: newStart + offsetInBlock, length: 0)
            if start != nil { renumber(around: whole.location, in: view, start: start) }
            view.scrollRangeToVisible(view.selectedRange)
            styler.needsFullRestyle = true
        }

        private static let listPattern = #"^\s*([-*+]( \[[ xX]\])?|\d+\.) "#

        /// The block next to the caret's one that it swaps with: the closest
        /// line above or below at the same depth and of the same kind (list
        /// item or not), with its children. A blank line, a shallower line or
        /// a different kind ends the run, so an item never leaves its list.
        private func siblingBlock(of line: NSRange, up: Bool, in text: NSString) -> NSRange? {
            let mineText = text.substring(with: line)
            let width = Self.width(mineText.prefix { $0 == " " || $0 == "\t" })
            let isList = mineText.range(of: Self.listPattern, options: .regularExpression) != nil
            let matches = { (t: String) -> Bool? in
                // nil: keep walking (a child of the sibling); true/false: found or stop.
                if t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
                let w = Self.width(t.prefix { $0 == " " || $0 == "\t" })
                if w > width { return nil }
                return w == width && (t.range(of: Self.listPattern, options: .regularExpression) != nil) == isList
            }
            if up {
                var cursor = line.location
                while cursor > 0 {
                    let prev = text.lineRange(for: NSRange(location: cursor - 1, length: 0))
                    cursor = prev.location
                    // A table or code block above is passed whole, never split.
                    if let whole = styler.wholeBlock(at: prev, in: text), NSMaxRange(whole) <= line.location { cursor = whole.location }
                    let head = text.lineRange(for: NSRange(location: cursor, length: 0))
                    guard let found = matches(text.substring(with: head)) else { continue }
                    return found ? NSRange(location: cursor, length: line.location - cursor) : nil
                }
                return nil
            }
            let start = NSMaxRange(block(at: line, in: text))
            guard start < text.length else { return nil }
            let next = text.lineRange(for: NSRange(location: start, length: 0))
            return matches(text.substring(with: next)) == true ? block(at: next, in: text) : nil
        }

        func updateCapabilities(in view: UITextView) {
            guard let bar else { return }
            let text = view.textStorage.string as NSString
            let line = caretLine(text, view.selectedRange.location)
            guard line.length > 0 else { bar.update(.init(outdent: false, indent: false, moveUp: false, moveDown: false)); return }
            let lineText = text.substring(with: line)
            let lead = lineText.prefix { $0 == " " || $0 == "\t" }
            bar.update(.init(outdent: !lead.isEmpty, indent: canIndent(line, lineText, in: text),
                             moveUp: siblingBlock(of: line, up: true, in: text) != nil,
                             moveDown: siblingBlock(of: line, up: false, in: text) != nil))
        }

        /// A list item nests under the item above it: indent needs one at
        /// the same depth or deeper, as Tauri's sink-list-item.
        private func canIndent(_ line: NSRange, _ lineText: String, in text: NSString) -> Bool {
            let list = Self.listPattern
            guard lineText.range(of: list, options: .regularExpression) != nil, line.location > 0 else { return false }
            let width = Self.width(lineText.prefix { $0 == " " || $0 == "\t" })
            var cursor = line.location
            while cursor > 0 {
                let prev = text.lineRange(for: NSRange(location: cursor - 1, length: 0))
                let t = text.substring(with: prev)
                cursor = prev.location
                if t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                return t.range(of: list, options: .regularExpression) != nil && Self.width(t.prefix { $0 == " " || $0 == "\t" }) >= width
            }
            return false
        }

        // MARK: Caret line

        /// The caret's line shows its Markdown; when the caret changes line,
        /// the old line goes clean and the new one opens up.
        /// The selection as last seen, to tell which edge a Shift-arrow moved.
        private var lastSelection: NSRange?

        func textViewDidChangeSelection(_ textView: UITextView) {
            PerfBench.enter()
            defer { PerfBench.leave() }
            if styler.composing, textView.markedTextRange == nil { styler.finishComposing(textView.textStorage) }
            // An empty last line takes its look from the typing attributes,
            // which keep the line above's (a list's indent): plain text there.
            let length = textView.textStorage.length
            if textView.selectedRange == NSRange(location: length, length: 0),
               length == 0 || (textView.textStorage.string as NSString).character(at: length - 1) == 10 {
                textView.typingAttributes = styler.baseAttributes
            }
            if let substitution, textView.selectedRange != NSRange(location: NSMaxRange(substitution.range), length: 0) { self.substitution = nil }
            (textView as? NoteTextView)?.updateCaret()
            if FocusMode.shared.active { FocusMode.light(textView, active: true) }
            let selected = textView.selectedRange
            bar?.showFormats(selected.length > 0)
            if selected.length > 0 {
                let text = textView.textStorage.string as NSString
                let tools: [(InlineFormat, FormatBar.Action)] = [(.bold, .bold), (.italic, .italic), (.strike, .strike), (.code, .code), (.highlight, .highlight)]
                bar?.setActive(Set(tools.filter { $0.0.isApplied(in: text, selection: selected) }.map(\.1)))
            }
            guard textView.isFirstResponder else { return }
            CaretMemory.remember(textView.selectedRange, for: path)
            // The caret never rests inside a hidden list marker.
            let selection = textView.selectedRange
            defer { lastSelection = textView.selectedRange }
            // Nor does a selection's moving edge: Shift-arrows step over it,
            // forward to the item's text, back to the line start.
            if selection.length > 0, let last = lastSelection {
                let end = NSMaxRange(selection)
                let movedEnd = selection.location == last.location
                let edge = movedEnd ? end : selection.location
                let previous = movedEnd ? NSMaxRange(last) : last.location
                if let marker = listMarker(around: edge, in: textView, listsOnly: true), edge > marker.location, edge < NSMaxRange(marker) {
                    let snapped = edge >= previous ? NSMaxRange(marker) : marker.location
                    let next = movedEnd
                        ? NSRange(location: selection.location, length: snapped - selection.location)
                        : NSRange(location: snapped, length: end - snapped)
                    // A selection wholly inside the marker has no edge to move.
                    if next.length > 0, NSMaxRange(next) <= textView.textStorage.length {
                        textView.selectedRange = next
                        return
                    }
                }
            }
            if selection.length == 0, let marker = listMarker(around: selection.location, in: textView, listsOnly: true),
               selection.location < NSMaxRange(marker), selection.location >= marker.location {
                textView.selectedRange = NSRange(location: NSMaxRange(marker), length: 0)
                return
            }
            // Nor inside a numbered item's indent, which draws as the
            // paragraph's indent and is collapsed text under it.
            if selection.length == 0, selection.location < textView.textStorage.length {
                let text = textView.textStorage.string as NSString
                let line = caretLine(text, selection.location)
                let lineText = text.substring(with: line)
                if let m = lineText.range(of: #"^[ \t]+(?=\d+\. )"#, options: .regularExpression) {
                    let end = line.location + (String(lineText[m]) as NSString).length
                    if selection.location < end {
                        textView.selectedRange = NSRange(location: end, length: 0)
                        return
                    }
                }
            }
            moveCaret(to: textView.selectedRange.location, in: textView)
            updateSuggestions(in: textView)
            updateCapabilities(in: textView)
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            PerfBench.enter()
            defer { PerfBench.leave() }
            moveCaret(to: textView.selectedRange.location, in: textView)
        }

        /// The outline rail's headings, read again when nobody is typing
        /// (the rail is away while the keyboard is up).
        func refreshOutline() {
            guard let view = textView as? NoteTextView, let rail = view.outline else { return }
            rail.show(OutlineRail.headings(in: view.textStorage.string))
            view.outlineChanged()
            let has = rail.entries.count >= 2
            if chrome.hasOutline != has { chrome.hasOutline = has }
        }

        /// `[[#Heading]]`: scrolls to that section of this note.
        private func jumpToHeading(_ target: String, in view: NoteTextView) -> Bool {
            guard target.hasPrefix("#") else { return false }
            let name = target.dropFirst().trimmingCharacters(in: .whitespaces)
            let found = name.hasPrefix("^")
                ? Self.blockLocation(String(name.dropFirst()), in: view.textStorage.string)
                : OutlineRail.headings(in: view.textStorage.string).first { $0.text.caseInsensitiveCompare(name) == .orderedSame }?.location
            guard let found else {
                Haptics.notify(.warning)
                return true
            }
            Haptics.selection()
            view.reveal(found)
            return true
        }

        /// The start of the line a `^id` block marker ends (Obsidian block ids).
        static func blockLocation(_ id: String, in text: String) -> Int? {
            guard !id.isEmpty else { return nil }
            let ns = text as NSString
            var found: Int?
            ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byLines) { line, range, _, stop in
                guard let line = line?.trimmingCharacters(in: .whitespaces) else { return }
                if line == "^" + id || line.hasSuffix(" ^" + id) { found = range.location; stop.pointee = true }
            }
            return found
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            // The keyboard went down: what was typed is saved now.
            if pendingSave != nil { flush() }
            refreshOutline()
            hideSlash()
            guard let old = styler.caret else { return }
            styler.caret = nil
            styler.restyleLines(textView.textStorage, at: [old])
        }

        private func moveCaret(to offset: Int, in view: UITextView) {
            let text = view.textStorage.string as NSString
            // A word still being composed (Japanese, Chinese, dictation):
            // restyling under the keyboard's marked text breaks it.
            guard view.markedTextRange == nil else { return }
            let old = styler.caret
            styler.caret = offset
            guard text.length > 0 else { return }
            // The empty line after a final newline is a line of its own:
            // clamping it into the line above skipped the restyle when the
            // caret moved between them (an empty heading's `# ` stayed
            // collapsed under the caret, a blank line kept its 2 pt height).
            if let old, caretLine(text, old) == caretLine(text, offset) { return }
            styler.restyleLines(view.textStorage, at: [old, offset].compactMap { $0 })
        }

        // MARK: Checkboxes

        /// A tap in a task's gutter toggles it and wins over the text view's
        /// own tap, so ticking a box never opens the keyboard or the Markdown.
        weak var linkTap: UITapGestureRecognizer?
        weak var linkDoubleTap: UITapGestureRecognizer?
        /// A double tap on a wiki link: its word is selected, as on any text
        /// (Tauri opens a link on a single click only), and it does not open.
        @objc func linkDoubleTapped(_ g: UITapGestureRecognizer) {
            guard let view = textView, view.isEditable else { return }
            let point = g.location(in: view)
            guard let position = view.closestPosition(to: point) else { return }
            if !view.isFirstResponder { _ = view.becomeFirstResponder() }
            let word = view.tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.forward))
                ?? view.tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.backward))
            if let word { view.selectedTextRange = word }
        }

        /// On a link the single tap waits for the double tap to fail, judged
        /// by UIKit on the touches' own times (a timer of ours lost that race
        /// when the main thread was busy). Elsewhere a tap acts at once.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            guard g === linkTap, other === linkDoubleTap, let view = textView else { return false }
            return blockSelector?.active != true && link(at: g.location(in: view), in: view) != nil
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let view = textView else { return false }
            if g === linkDoubleTap { return blockSelector?.active != true && link(at: g.location(in: view), in: view) != nil }
            // While blocks are selected every tap adds or drops one.
            if blockSelector?.active == true { return true }
            let point = g.location(in: view)
            if let hit = fragment(at: point, in: view), hit.fragment.foldKey(at: hit.point) != nil { return true }
            return checkbox(at: point, in: view) != nil || link(at: point, in: view) != nil || image(at: point, in: view) != nil
                || blockTap(at: point, in: view) != nil
                || linkCard(at: point, in: view) != nil || link(at: point, in: view, key: .koreURL) != nil
                || link(at: point, in: view, key: .koreTag) != nil
        }

        /// The `[[link]]` target (or, by `key`, the web address) under `point`.
        /// On the line being edited a tap places the caret instead, so the
        /// link stays editable.
        func link(at point: CGPoint, in view: UITextView, key: NSAttributedString.Key = .koreLink) -> String? {
            guard let position = view.closestPosition(to: point) else { return nil }
            let offset = view.offset(from: view.beginningOfDocument, to: position)
            let storage = view.textStorage
            for candidate in [offset, offset - 1] where candidate >= 0 && candidate < storage.length {
                var range = NSRange()
                guard let target = storage.attribute(key, at: candidate, effectiveRange: &range) as? String,
                      let start = view.position(from: view.beginningOfDocument, offset: range.location),
                      let end = view.position(from: start, offset: range.length),
                      let textRange = view.textRange(from: start, to: end) else { continue }
                // Editing this line (caret anywhere on it): the tap places the caret.
                if view.isFirstResponder, let caret = styler.caret {
                    let text = storage.string as NSString
                    let line = text.paragraphRange(for: NSRange(location: range.location, length: 0))
                    if NSLocationInRange(caret, line) || caret == NSMaxRange(line) && caret == text.length { return nil }
                }
                let hit = view.selectionRects(for: textRange).contains { $0.rect.insetBy(dx: -4, dy: -6).contains(point) }
                return hit ? target : nil
            }
            return nil
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            (other is UITapGestureRecognizer && other.view === textView) || (g is UILongPressGestureRecognizer && other is UILongPressGestureRecognizer && other.view === textView)
        }

        /// The `[ ]` box of the task line under `point`, if the point is in its gutter.
        private func checkbox(at point: CGPoint, in view: UITextView) -> NSRange? {
            guard let position = view.closestPosition(to: point) else { return nil }
            let offset = view.offset(from: view.beginningOfDocument, to: position)
            let text = view.textStorage.string as NSString
            guard text.length > 0 else { return nil }
            let line = text.lineRange(for: NSRange(location: min(offset, text.length - 1), length: 0))
            let lineText = text.substring(with: line)
            guard let m = lineText.range(of: #"^\s*[-*+] \[[ xX]\] "#, options: .regularExpression) else { return nil }
            let markerEnd = line.location + (String(lineText[m]) as NSString).length
            guard let textStart = view.position(from: view.beginningOfDocument, offset: markerEnd) else { return nil }
            guard point.x < view.caretRect(for: textStart).minX + 2 else { return nil }
            return NSRange(location: markerEnd - 3, length: 1)
        }

        /// The line start of the bullet or numbered item whose marker `point` is on.
        private func bulletMarker(at point: CGPoint, in view: UITextView) -> Int? {
            guard let position = view.closestPosition(to: point) else { return nil }
            let text = view.textStorage.string as NSString
            guard text.length > 0 else { return nil }
            let offset = view.offset(from: view.beginningOfDocument, to: position)
            let line = text.lineRange(for: NSRange(location: min(offset, text.length - 1), length: 0))
            let lineText = text.substring(with: line)
            guard let m = lineText.range(of: #"^[ \t]*([-*+]|\d+\.) (?!\[[ xX]\] )"#, options: .regularExpression) else { return nil }
            let indent = lineText.prefix { $0 == " " || $0 == "\t" }.count
            let textStart = line.location + (String(lineText[m]) as NSString).length
            guard let a = view.position(from: view.beginningOfDocument, offset: line.location + indent),
                  let b = view.position(from: view.beginningOfDocument, offset: textStart) else { return nil }
            let left = view.caretRect(for: a)
            let right = view.caretRect(for: b)
            guard abs(point.y - left.midY) < max(left.height, 20) / 2 + 6 else { return nil }
            return point.x >= left.minX - 10 && point.x < max(right.minX, left.minX + 26) + 2 ? line.location : nil
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let view = textView else { return }
            let point = g.location(in: view)
            if let selector = blockSelector, selector.active {
                selector.toggle(at: point)
                return
            }
            if let hit = fragment(at: point, in: view), let key = hit.fragment.foldKey(at: hit.point) {
                toggleFold(key, in: view)
                return
            }
            if let source = image(at: point, in: view) {
                openLightbox(source, from: view)
                return
            }
            if let hit = blockTap(at: point, in: view) {
                openBlock(hit.tap, at: hit.offset, in: view)
                return
            }
            if let target = link(at: point, in: view) {
                if let page = view as? NoteTextView, jumpToHeading(target, in: page) { return }
                flush()
                onOpenLink(target)
                return
            }
            if let hit = fragment(at: point, in: view), let card = hit.fragment.linkCard, let frame = hit.fragment.linkCardFrame,
               frame.contains(hit.point), card.preview.kind == .video, card.layout == .large, let id = LinkIDs.youtube(card.url) {
                let local = CGPoint(x: hit.point.x - frame.minX, y: hit.point.y - frame.minY)
                switch card.chips.first(where: { $0.rect.insetBy(dx: -4, dy: -6).contains(local) })?.chip {
                case .moment(let seconds)?: play(id, from: seconds, in: view)
                case .save?: saveMoment(id, in: view)
                case nil where player?.id != id: play(id, from: 0, in: view)
                case nil: break
                }
                return
            }
            if let address = link(at: point, in: view, key: .koreURL), let moment = LinkLooks.moment(address),
               previewLine(of: moment.id, in: view.textStorage.string as NSString) != nil {
                // A saved moment plays in the note's own video.
                play(moment.id, from: moment.seconds, in: view)
                return
            }
            if let button = cardButton(at: point, in: view), !button.appearance {
                openExternally(button.url)
                return
            }
            // As Tauri's card: a press on a card with an Open button puts the
            // caret on its link, to edit or delete it.
            if let hit = fragment(at: point, in: view), let card = hit.fragment.linkCard, card.buttons != nil,
               let frame = hit.fragment.linkCardFrame, frame.contains(hit.point),
               let element = hit.fragment.textElement?.elementRange, let content = view.textLayoutManager?.textContentManager {
                let start = content.offset(from: content.documentRange.location, to: element.location)
                let end = content.offset(from: content.documentRange.location, to: element.endLocation)
                let text = view.textStorage.string as NSString
                let lineEnd = max(start, end > start && end <= text.length && text.character(at: end - 1) == 10 ? end - 1 : end)
                if !view.isFirstResponder { view.becomeFirstResponder() }
                view.selectedRange = NSRange(location: min(lineEnd, text.length), length: 0)
                return
            }
            if let address = linkCard(at: point, in: view) ?? link(at: point, in: view, key: .koreURL) {
                openExternally(address)
                return
            }
            if let tag = link(at: point, in: view, key: .koreTag) {
                // A daily note asks first (Tauri's tag actions menu); any
                // other note goes straight to the tag.
                if vault.naming.daily.date(of: path) != nil {
                    Haptics.selection()
                    let line = tagLine(at: point, in: view)
                    tagMenu?.show(tag: tag, canConvert: line != nil, at: point)
                    taggedLine = line
                    return
                }
                openTag(tag)
                return
            }
            if let start = bulletMarker(at: point, in: view) {
                // A tap on a bullet or number zooms into the item (Tauri's
                // tap-to-zoom; a to-do's box keeps ticking).
                Haptics.impact(.light)
                zoomBlock(at: start)
                return
            }
            guard let box = checkbox(at: point, in: view) else { return }
            let checked = setDone(box, in: view)
            (view as? NoteTextView)?.animateTick(at: (view.textStorage.string as NSString).lineRange(for: box).location)
            if checked {
                Haptics.impact(.light)
            } else {
                Haptics.notify(.success)
            }
            scheduleSave()
        }

        /// Ticks the box at `box`, or clears it. Returns whether it was ticked.
        func setDone(_ box: NSRange, in view: UITextView) -> Bool {
            let before = view.textStorage.string
            let checked = (before as NSString).substring(with: box) != " "
            view.edit(box, checked ? " " : "x")
            addOccurrences(since: before, in: view)
            return checked
        }

        /// A `@repeat` task just ticked leaves its next occurrence at the end
        /// of the note; one Undo takes back both.
        private func addOccurrences(since before: String, in view: UITextView) {
            guard let added = TaskRepeats.occurrences(from: before, to: view.textStorage.string) else { return }
            let selection = view.selectedRange
            view.edit(added.range, added.text)
            view.selectedRange = NSRange(location: min(selection.location, added.range.location), length: 0)
            blocksEdited()
        }

        // MARK: Tag actions

        var tagMenu: TagActionsMenu?
        /// The line the tag menu was opened on, without its newline.
        private var taggedLine: NSRange?

        func openTagFromMenu(_ tag: String) { openTag(tag) }
        func convertTaggedLineFromMenu(_ tag: String) { convertTaggedLine(tag) }

        private func openTag(_ tag: String) {
            flush()
            Haptics.selection()
            IntentInbox.shared.tag = tag
        }

        private func tagLine(at point: CGPoint, in view: UITextView) -> NSRange? {
            guard let position = view.closestPosition(to: point) else { return nil }
            let text = view.textStorage.string as NSString
            guard text.length > 0 else { return nil }
            let offset = min(view.offset(from: view.beginningOfDocument, to: position), text.length - 1)
            var line = text.lineRange(for: NSRange(location: offset, length: 0))
            while line.length > 0, text.character(at: NSMaxRange(line) - 1) == 10 { line.length -= 1 }
            return line
        }

        /// "Turn this line into a #tag note": the line's words name a new
        /// note that carries the tag; the line becomes a link to it and keeps
        /// the tag, so the day stays in the collection. Then the note opens.
        private func convertTaggedLine(_ tag: String) {
            guard let view = textView, let line = taggedLine, NSMaxRange(line) <= view.textStorage.length else { return }
            let text = view.textStorage.string as NSString
            let converted = TagLineConversion.convert(line: text.substring(with: line), tag: tag)
            guard let created = try? vault.createLinkedNote(titled: converted.title) else {
                Haptics.notify(.error)
                return
            }
            // The tag lives in the new note's Type field, never as a body line.
            if let source = try? vault.read(created) {
                let tagged = NoteText.settingProperty(source, key: "tags", value: .list([tag]))
                try? tagged.write(to: vault.url(for: created), atomically: true, encoding: .utf8)
                Vault.wrote(vault.url(for: created))
            }
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: created)
            // A name already taken got a numbered file: the link names the file.
            let stem = ((created as NSString).lastPathComponent as NSString).deletingPathExtension
            let free = stem == Vault.slug(converted.title) || stem == Vault.titleStem(converted.title)
            let target = free ? converted.title : stem
            let replacement = free ? converted.replacement : converted.replacement.replacingOccurrences(of: "[[\(converted.title)]]", with: "[[\(stem)|\(converted.title)]]")
            view.edit(line, replacement)
            Haptics.notify(.success)
            flush()
            onOpenLink(target)
        }

        // MARK: Ask AI

        /// The selection menu's Ask AI entry (never in a private note).
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            let text = textView.textStorage.string as NSString
            // In a table, its rows and columns come first, caret or selection.
            let table = tableMenu(at: range.location, in: textView)
            if range.length == 0, let table { return UIMenu(children: [table] + suggestedActions) }
            guard range.length > 0, NSMaxRange(range) <= text.length else { return nil }
            // Format writes Markdown; the system's own Format panel edits
            // attributes the file never sees, so it gives way.
            let kept = suggestedActions.filter { ($0 as? UIMenu)?.identifier != .format && ($0 as? UIMenu)?.identifier != .textStyle }
            let formats = UIMenu(title: "Format", image: UIImage.kore("Bold", size: 20), children:
                InlineFormat.allCases.map { kind in
                    UIAction(title: kind.title, image: UIImage.kore(kind.icon, size: 20)) { [weak self, weak textView] _ in
                        guard let self, let textView else { return }
                        textView.selectedRange = range
                        self.format(kind, in: textView)
                    }
                } + [UIAction(title: "Link", image: UIImage.kore("Link", size: 20)) { [weak self, weak textView] _ in
                    guard let self, let textView else { return }
                    textView.selectedRange = range
                    self.linkSelection(in: textView)
                }])
            let lead: [UIMenuElement] = table.map { [$0] } ?? []
            guard AskAI.available(text: text as String) else { return UIMenu(children: lead + [formats] + kept) }
            let selected = text.substring(with: range)
            let ask = UIAction(title: "Ask AI", image: UIImage.kore("Sparkles", size: 20)) { [weak self, weak textView] _ in
                guard let self, let textView else { return }
                self.askAI(selected, range: range, in: textView)
            }
            return UIMenu(children: lead + [ask, formats] + kept)
        }

        /// The Table submenu for a caret inside a table, or nil.
        private func tableMenu(at location: Int, in view: UITextView) -> UIMenu? {
            let text = view.textStorage.string as NSString
            guard location <= text.length, text.length > 0 else { return nil }
            let line = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
            guard let table = EditorSyntax.table(text, line) else { return nil }
            let rowText = text.substring(with: line).trimmingCharacters(in: .newlines)
            let column = TableEdit.column(in: rowText, at: location - line.location)
            let columns = TableEdit.cells(text.substring(with: table.block)).map(\.count).max() ?? 1
            let actions = TableEdit.available(row: table.row, columns: columns).map { command in
                UIAction(title: command.title, image: UIImage.kore(command.icon, size: 20), attributes: command == .deleteRow || command == .deleteColumn ? .destructive : []) { [weak self, weak view] _ in
                    guard let self, let view else { return }
                    self.edit(table: table.block, command, row: table.row, column: column, in: view)
                }
            }
            return UIMenu(title: "Table", image: UIImage.kore("TableView", size: 20), children: actions)
        }

        /// One table command as one undoable edit, the caret in its cell.
        private func edit(table block: NSRange, _ command: TableEdit, row: Int, column: Int, in view: UITextView) {
            let text = view.textStorage.string as NSString
            guard NSMaxRange(block) <= text.length,
                  let (rewritten, caret) = command.apply(to: text.substring(with: block), row: row, column: column) else { return }
            view.edit(block, rewritten)
            view.selectedRange = NSRange(location: block.location + caret, length: 0)
            styler.needsFullRestyle = true
            Haptics.selection()
            textViewDidChange(view)
        }

        func askAI(_ selected: String, range: NSRange, in view: UITextView) {
            let vault = self.vault, path = self.path
            AskAI.present(from: view, selection: selected, isPrivate: { [weak view] in
                // The live flag, failing closed: the text on screen, and the file when it can be read.
                if NoteText.isPrivate(view?.textStorage.string ?? "") { return true }
                return (try? vault.read(path)).map(NoteText.isPrivate) ?? false
            }, apply: { [weak self, weak view] result, mode in
                guard let self, let view else { return false }
                return self.applyAskAI(selected, near: range, result: result, mode: mode, in: view)
            }, dismissed: {})
        }

        /// Puts an accepted answer in the note as one undoable edit.
        private func applyAskAI(_ selected: String, near range: NSRange, result: String, mode: AIPrompt.Mode, in view: UITextView) -> Bool {
            let text = view.textStorage.string
            guard let located = SelectionEdit.locate(selected, near: range, in: text) else { return false }
            let edit = SelectionEdit.edit(in: text, range: located, result: result, mode: mode)
            guard let start = view.position(from: view.beginningOfDocument, offset: edit.range.location),
                  let end = view.position(from: start, offset: edit.range.length),
                  let span = view.textRange(from: start, to: end) else { return false }
            view.replace(span, withText: edit.replacement)
            view.selectedRange = NSRange(location: edit.range.location + (edit.replacement as NSString).length, length: 0)
            view.becomeFirstResponder()
            return true
        }

        // MARK: Save

        /// An empty body opens on one empty bullet when Start with a bullet
        /// is on (`default-bullet.ts`). A new titled note (`# `) keeps its heading.
        static func seeded(_ stored: String) -> String {
            guard EditorPrefs.startWithBullet, stored != "# " else { return stored }
            let (yaml, body) = NoteText.splitFrontmatter(stored)
            guard body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return stored }
            let head = yaml == nil ? "" : String(stored[..<body.startIndex])
            return head + "- "
        }

        /// What is saved: a body that is only an empty bullet reads as empty,
        /// so an untouched note (or a day not yet written) stays empty.
        /// What is saved of `shown`: an untouched template seed is not.
        private func saved(_ shown: String) -> String {
            shown == seedText ? "" : Self.unseeded(shown)
        }

        static func unseeded(_ shown: String) -> String {
            let (yaml, body) = NoteText.splitFrontmatter(shown)
            if body.range(of: #"^\s*[-*+]\s*$"#, options: .regularExpression) != nil {
                return yaml == nil ? "" : String(shown[..<body.startIndex])
            }
            // An item Return just started and nothing was typed in: not written
            // (Tauri saves no empty last item).
            if let empty = shown.range(of: #"\n[ \t]*([-*+]( \[[ xX]\])?|\d+\.) $"#, options: .regularExpression) {
                return String(shown[..<empty.lowerBound]) + "\n"
            }
            return shown
        }

        // MARK: Writing Tools

        /// Writing Tools rewrite prose in place, as plain text so lists come
        /// back as Markdown; never in a private note, as Ask AI refuses those.
        private func guardWritingTools(_ text: String, in view: UITextView) {
            let wanted: UIWritingToolsBehavior = NoteText.isPrivate(text) ? .none : .complete
            if view.writingToolsBehavior != wanted { view.writingToolsBehavior = wanted }
            view.allowedWritingToolsResultOptions = [.plainText]
        }

        /// A session is rewriting the note: no saves halfway through it.
        private var rewriting = false

        func textViewWritingToolsWillBegin(_ textView: UITextView) {
            rewriting = true
            pendingSave?.cancel()
        }

        func textViewWritingToolsDidEnd(_ textView: UITextView) {
            rewriting = false
            styler.needsFullRestyle = true
            textViewDidChange(textView)
        }

        func textView(_ textView: UITextView, writingToolsIgnoredRangesInEnclosingRange enclosingRange: NSRange) -> [NSValue] {
            WritingToolsGuard.ignored(in: textView.textStorage.string as NSString, within: enclosingRange).map { NSValue(range: $0) }
        }

        /// After the last keystroke (editor-autosave.ts).
        private static let saveDelay = 0.8

        private func scheduleSave() {
            guard !rewriting else { return }
            pendingSave?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.flush() }
            pendingSave = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveDelay, execute: work)
        }

        func flush() {
            pendingSave?.cancel()
            pendingSave = nil
            guard !retired, let shown = textView?.textStorage.string else { return }
            // A word still being composed is not text yet: save once it is.
            if textView?.markedTextRange != nil { scheduleSave(); return }
            // What load showed for the file, untouched: nothing to write (a
            // whitespace-only file shown as an empty bullet stays as it is).
            guard shown != Self.seeded(fromDisk(base)) || seedText != nil else { return }
            let lf = saved(shown)
            let text = toDisk(lf)
            guard text != base else { return }
            // The note has a file from here on: the seed is its text, not a stand-in.
            seedText = nil
            refreshProperties(lf)
            readLink(lf)
            if let view = textView { guardWritingTools(lf, in: view) }
            let base = self.base
            self.base = text
            let vault = self.vault, path = self.path, onSaved = self.onSaved
            io.async { [weak self] in
                let start = DispatchTime.now().uptimeNanoseconds
                var failure: Error?
                let outcome: Vault.EditOutcome?
                // Once more at once when it fails: most failures pass.
                do { outcome = try (try? vault.saveEdit(text, to: path, base: base)) ?? vault.saveEdit(text, to: path, base: base) } catch { failure = error; outcome = nil }
                let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                DispatchQueue.main.async {
                    Perf.shared.record("save", ms: ms)
                    guard let outcome else {
                        // The write failed (the folder went away, a full
                        // disk): the file still holds the old text, so the
                        // next save compares against that and retries,
                        // instead of sending the typing to a conflict copy.
                        if self?.base == text { self?.base = base }
                        // Said, as Tauri's note pane says it, never silent.
                        // Short enough for the toast; the system's reason goes to the log.
                        print("[kore-native] save failed \(path): \(failure?.localizedDescription ?? "-")")
                        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                        IntentInbox.shared.notice = "Couldn\u{2019}t save \u{201C}\(name)\u{201D}. Your edits stay here and save on the next try."
                        return
                    }
                    MainActor.assumeIsolated { AgentInk.shared.ownerWrote() }
                    switch outcome {
                    case .saved:
                        onSaved(text, .saved)
                    case .merged(let merged):
                        // Their lines landed beside ours: the page takes them
                        // in, merged with anything typed since this save.
                        onSaved(merged, .saved)
                        guard let self, let view = self.textView else { return }
                        self.mergeFromDisk(caret: view.selectedRange.location)
                    case .clash(let theirs):
                        onSaved(text, .saved)
                        guard let self else { return }
                        self.clash = (base: self.clash?.base ?? base, theirs: theirs)
                        if !self.chrome.clash { withAnimation(.snappy) { self.chrome.clash = true } }
                        Haptics.notify(.warning)
                    }
                }
            }
        }
    }
}

// MARK: - Attach file

extension NoteEditor.Coordinator: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        attach(urls)
    }
}

// MARK: - Block selection

extension NoteEditor.Coordinator: BlockEditing {
    func blockRange(at location: Int) -> NSRange {
        guard let view = textView else { return NSRange(location: location, length: 0) }
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return NSRange(location: 0, length: 0) }
        return wholeBlock(at: location) ?? block(at: text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0)), in: text)
    }

    func wholeBlock(at location: Int) -> NSRange? {
        guard let text = textView.map({ $0.textStorage.string as NSString }), text.length > 0 else { return nil }
        return styler.wholeBlock(at: text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0)), in: text)
    }

    func canMoveBlock(at location: Int, up: Bool) -> Bool {
        guard let view = textView else { return false }
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return false }
        let line = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
        return siblingBlock(of: line, up: up, in: text) != nil
    }

    func runOnBlock(_ action: FormatBar.Action, at location: Int) -> Int {
        guard let view = textView else { return location }
        view.selectedRange = NSRange(location: location, length: 0)
        apply(action)
        let text = view.textStorage.string as NSString
        return text.lineRange(for: NSRange(location: min(view.selectedRange.location, max(0, text.length - 1)), length: 0)).location
    }

    func makePage(at location: Int) {
        guard let view = textView else { return }
        togglePage(in: view, at: location)
    }

    func blocksEdited() {
        web?.textChanged()
        guard let view = textView else { return }
        styler.needsFullRestyle = true
        textViewDidChange(view)
        refreshOutline()
    }

    func notes(matching query: String) -> [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return vault.titled(q, limit: 60).filter { $0.path != path }
    }

    func hideCaretLine() {
        guard let view = textView, let old = styler.caret else { return }
        styler.caret = nil
        styler.restyleLines(view.textStorage, at: [old])
    }

    func moveBranch(_ range: NSRange, to note: NoteSummary) { moveBranches([range], to: note) }

    /// Cuts the branches here (in text order, not overlapping) and adds them,
    /// in that order, to the end of `note`; links to their block ids
    /// (`[[This#^id]]`) follow them to the new note (move-branch.ts).
    func moveBranches(_ ranges: [NSRange], to note: NoteSummary) {
        guard let view = textView, !ranges.isEmpty else { return }
        let text = view.textStorage.string as NSString
        let moved = ranges.map { range -> String in
            let piece = text.substring(with: range)
            return piece.hasSuffix("\n") ? piece : piece + "\n"
        }.joined()
        do {
            let target = try vault.read(note.path)
            let joined = target.isEmpty || target.hasSuffix("\n") ? target + moved : target + "\n" + moved
            _ = try vault.save(joined, to: note.path, base: target)
        } catch {
            Haptics.notify(.error)
            return
        }
        for range in ranges.reversed() { view.edit(range, "") }
        blocksEdited()
        flush()
        let ids = moved.matches(of: /\^([A-Za-z0-9-]+)\s*$/.anchorsMatchLineEndings()).map { String($0.1) }
        guard !ids.isEmpty else { Haptics.notify(.success); return }
        let from = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let to = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
        Haptics.notify(.success)
        let vault = self.vault, path = self.path
        Task.detached(priority: .userInitiated) {
            for other in vault.linkSources(of: path) {
                guard let text = try? vault.read(other) else { continue }
                var next = text
                for id in ids { next = next.replacingOccurrences(of: "[[\(from)#^\(id)", with: "[[\(to)#^\(id)") }
                if next != text { _ = try? vault.save(next, to: other, base: text) }
            }
        }
    }
}

/// The note menu's file actions as one modifier: Rename (an alert), Move
/// (the folder picker), Delete (a confirmation), and the error they may end in.
private struct NoteFileActions: ViewModifier {
    let note: NoteSummary
    @Binding var renaming: Bool
    @Binding var newName: String
    @Binding var moving: Bool
    @Binding var confirmDelete: Bool
    let run: (String, @escaping () async throws -> NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .alert("Rename note", isPresented: $renaming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { run("Renaming note") { try await store.rename(note, to: newName) } }
            } message: {
                Text("Links to this note are updated too.")
            }
            .sheet(isPresented: $moving) {
                FolderPicker(current: note.folder) { folder in
                    run("Moving note") { try await store.move(note, toFolder: folder) }
                }
            }
            .confirmationDialog("Delete \(note.displayTitle)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    NotificationCenter.default.post(name: .koreRetireEditor, object: note.path)
                    Task {
                        do {
                            _ = try await store.trash(note)
                            Haptics.notify(.success)
                            dismiss()
                        } catch {
                            // The note stays: its editor goes back to saving it.
                            NotificationCenter.default.post(name: .koreRetireEditor, object: note.path, userInfo: ["revive": true])
                            Operations.shared.fail("Trashing note", error.localizedDescription)
                        }
                    }
                }
            } message: {
                Text("It moves to the vault's trash, where you can still find it.")
            }
    }
}

/// The note's two nearest folders, centred in the note bar: parents muted,
/// the nearest semibold, "/" between them (Tauri's NoteFolderBreadcrumb).
struct NoteBreadcrumb: View {
    let folder: String

    var body: some View {
        let all = folder.split(separator: "/").map(String.init)
        // Each crumb with the folder path it opens.
        let crumbs = all.indices.suffix(2).map { (name: all[$0], path: all[...$0].joined(separator: "/")) }
        // Tauri's NoteFolderBreadcrumb with `nearest={2}`: the two nearest
        // folders, all quiet, a fainter slash between them; each opens its folder.
        HStack(spacing: 0) {
            ForEach(Array(crumbs.enumerated()), id: \.offset) { index, crumb in
                if index > 0 { Text("/").foregroundStyle(Color(token: Tokens.textMuted).opacity(0.5)).accessibilityHidden(true) }
                Button {
                    NotificationCenter.default.post(name: .koreOpenFolder, object: crumb.path)
                } label: {
                    Text(crumb.name)
                        .lineLimit(1)
                        .padding(.horizontal, Tokens.space1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open folder \(crumb.name)")
            }
        }
        .font(.kore(.secondary))
        .foregroundStyle(Color(token: Tokens.textMuted))
    }
}

