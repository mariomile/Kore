import AppIntents
import PhotosUI
import SwiftUI
import UIKit

/// The note page: a TextKit 2 text view over the note's Markdown, styled live
/// by `MarkdownStyler`, saved to the vault 800 ms after the last keystroke and
/// again when the page goes away.
struct NoteEditorScreen: View {
    let note: NoteSummary
    /// This page's own menu is renaming or moving the note: it closes, and opens again at the new path.
    @Binding var leaving: Bool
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
    @State private var blocks = BlockSelectionModel.shared
    @State private var showAbout = false
    @State private var showVersions = false
    /// The file's text while it carries conflict markers.
    @State private var conflicted: String?
    /// An earlier version over the page (Kore Cloud's Versions).
    @State private var versionPreview: VersionPreview?
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(GitHubSync.self) private var github
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                    NoteVersionOverlay(path: note.path, preview: versionPreview, isPrivate: chrome.link.isPrivate) {
                        withAnimation(.snappy) { self.versionPreview = nil }
                    } restore: { source in
                        chrome.restoreVersion(source)
                    }
                    .transition(.opacity)
                }
            }
            .sheet(isPresented: $addingTag) {
                AddTagSheet(carried: chrome.tags) { tag in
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
        // Scrolled, the text fades out under the bar instead of reading
        // through its glass (the editor is UIKit: no system scroll edge).
        .overlay(alignment: .top) { TopEdgeFade(shown: chrome.scrolled) }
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
        // Selected blocks: how many and Done, in the place of the folder and ⋯.
        if blocks.active {
            ToolbarItem(placement: .principal) { BlockSelectionCount() }
            ToolbarItem(placement: .topBarTrailing) { BlockSelectionDone() }
        } else {
            noteItems
        }
    }

    /// The note's own items: where it lives, and its actions.
    @ToolbarContentBuilder private var noteItems: some ToolbarContent {
            // Where the note lives, centred in the bar (Tauri's two nearest
            // folders, #863).
            ToolbarItem(placement: .principal) {
                // As on Tauri (screens/note.tsx): the folder until the note's
                // own title scrolls away, then the title in its place. The
                // title rises into the bar with the scroll, as a large title
                // collapsing into it.
                let collapse = chrome.titleCollapse
                ZStack {
                    if !note.folder.isEmpty {
                        NoteBreadcrumb(folder: note.folder)
                            .opacity(1 - collapse)
                            .accessibilityHidden(chrome.pastTitle)
                            .allowsHitTesting(!chrome.pastTitle)
                    }
                    Text(note.displayTitle)
                        .font(.kore(.headline))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                        .opacity(collapse)
                        .offset(y: reduceMotion ? 0 : (1 - collapse) * Tokens.space2)
                        .accessibilityHidden(!chrome.pastTitle)
                        .allowsHitTesting(false)
                }
                .animation(.linear(duration: 0.08), value: collapse)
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
                        .foregroundStyle(Color(token: Tokens.text))
                }
                .accessibilityLabel("Note actions")
            }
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
        // A move rewrites links across the vault before the page closes: a
        // second tap meanwhile would act on a note that has already gone.
        guard !leaving else { return }
        leaving = true
        chrome.relocating = true
        Task {
            do {
                let moved = try await run()
                Haptics.notify(.success)
                dismiss()
                try? await Task.sleep(for: .milliseconds(350))
                openNote(moved)
            } catch {
                leaving = false
                chrome.relocating = false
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
    /// The empty room `pageHeader` ends with, which belongs to the text.
    var pageHeaderFoot: CGFloat = 0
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
        let c = context.coordinator
        let view = NoteTextView(usingTextLayoutManager: true)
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
                view.headerFoot = pageHeaderFoot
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
        c.taskMenu = TaskStateMenu(view: view)
        let looks = LinkLookMenu(view: view)
        looks.spot = { [weak c, weak view] point in
            guard let c, let view, c.post(at: point, in: view) == nil else { return nil }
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
        looks.title = { [weak c] url in c?.pageTitle(url) }
        c.linkLooks = looks
        (view as? NoteTextView)?.cardMenu = { [weak c, weak view, weak looks] point in
            guard let c, let view, let looks, let found = c.cardButton(at: point, in: view), found.appearance,
                  let spot = c.linkSpot(at: point, in: view)?.spot else { return nil }
            return (looks.menu(for: spot), found.rect)
        }
        let holdLink = HoldLink(view: view)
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
        let ink = AgentInkMarks(view: view, path: path, vault: vault, styler: c.styler, flush: { [weak c] in c?.flush() })
        c.inkMarks = ink
        let live = AgentLiveMarks(view: view, path: path)
        c.liveMarks = live
        // The away card in the day's header can grow or go: measure again.
        view.onChromeLaidOut = { [weak ink] in ink?.place() }
        DispatchQueue.main.async { [weak ink] in ink?.refresh() }
        c.observe(.koreAgentInkChanged) { [weak view] _ in
            view?.chromeChanged()
        }
        // A saved post lifts from anywhere on it, the keyboard up or not: there
        // is no text in it to place the caret in.
        c.blockDrag?.liftsAnywhere = { [weak c, weak view] point in
            guard let c, let view else { return false }
            return c.post(at: point, in: view) != nil
        }
        c.blockDrag?.willLift = { [weak c] in c?.postPress.end(animated: false) }
        view.onTouch = { [weak c, weak view] point in
            guard let c, let view else { return }
            guard let point else { return c.postPress.end() }
            c.pressPost(at: point, in: view)
        }
        view.selectedPost = { [weak c, weak view] in
            guard let c, let view, let post = c.selectedPost(in: view) else { return nil }
            return c.blockSelector?.postCard(post)
        }
        view.onPostAction = { [weak c, weak view] action in
            guard let c, let view, let post = c.selectedPost(in: view) else { return }
            switch action {
            case .open: c.open(post, in: view)
            case .editText: c.editWords(at: post.range.location)
            }
        }
        view.willMark = { [weak c, weak view] in
            guard let c, let view, let post = c.selectedPost(in: view) else { return }
            c.writeUnder(post, in: view)
        }
        c.blockDrag?.skip = { [weak c, weak view] point in
            guard let c, let view else { return false }
            // A post's words are open: no block moves under them.
            if view.postWords != nil { return true }
            // Selecting, a hold on any block carries the selection.
            if c.blockSelector?.active == true { return false }
            // A post is one block, its links too.
            if c.post(at: point, in: view) != nil { return false }
            // A hold on a task's box offers its states (TaskStateMenu); the words still lift it.
            return c.linkSpot(at: point, in: view) != nil || c.boxHeld(at: point, in: view) != nil
        }
        let selector = BlockSelector(view: view, editor: c)
        selector.needsFocus = folder == nil
        c.blockSelector = selector
        // A hold while blocks are selected carries them all (BlockSelector.group);
        // a hold let go in place selects the block, its menu over the page.
        c.blockDrag?.group = { [weak selector] range in selector?.group(holding: range) }
        c.blockDrag?.groupMoved = { [weak selector] starts in selector?.moved(to: starts) }
        c.blockDrag?.heldStill = { [weak selector] start in selector?.select(start) }
        let holdMenu = BlockHoldMenu()
        holdMenu.word = { [weak holdLink] point in holdLink?.word(at: point) }
        c.blockDrag?.holdMenu = holdMenu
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
        let c = context.coordinator
        // Read here so a day's "On this day" arriving lays the footer out again.
        let onThisDay = c.chrome.onThisDay
        guard onThisDay != c.shownOnThisDay || c.chrome.backlinks != backlinks else { return }
        c.shownOnThisDay = onThisDay
        if c.chrome.backlinks != backlinks { c.chrome.backlinks = backlinks }
        // The footer redraws on the next turn; then it can be measured.
        DispatchQueue.main.async { view.chromeChanged() }
    }

    static func dismantleUIView(_ view: NoteTextView, coordinator: Coordinator) {
        view.webEmbeds?.tearDown()
        coordinator.hideSlash()
        coordinator.liveMarks?.disappeared()
        coordinator.closePostWords()
        coordinator.flush()
        coordinator.closed = true
        coordinator.postReads.forEach { $0.cancel() }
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
        var keyTyped: UInt64?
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
        var playerLine = 0

        deinit {
            CaretMemory.flush()
            player?.stop()
            observers.forEach(NotificationCenter.default.removeObserver)
        }
        /// Swipe-selected blocks and the action bar's commands.
        var blockSelector: BlockSelector?
        /// The slash menu while it is open, the `/query` it answers, and the
        /// slash Esc closed (it stays closed until that slash is gone).
        var slashMenu: SlashMenu?
        var slash: (range: NSRange, query: String)?
        var slashClosed: Int?
        /// The live cards, the frames and diagrams the reader chose to show,
        /// the embedded notes read so far, and where the page stood before a zoom.
        var web: WebEmbeds?
        var shown: Set<String> = []
        var noteCache: [String: EmbedBlock.NoteContent] = [:]
        var beforeZoom: NoteTextView.Place?
        /// The templates `/query` can pick, read when the menu opens.
        var slashTemplates: [NoteTemplates.Entry]?
        /// Where "Image from Photos" puts the embed once a photo is picked.
        var imageInsertAt: Int?
        /// The keyboard's frame on screen, so the menu never opens under it.
        var keyboard: CGRect = .null

        /// The text as last read from or written to disk: the compare-before-write base.
        var base = ""
        /// The file ends its lines with CRLF (Windows): the editor shows
        /// plain newlines and every save writes CRLF again, never mixed.
        var crlf = false
        var pendingSave: DispatchWorkItem?
        /// What was renamed, moved or deleted and took the file along: the
        /// note's own path, or a folder it is in.
        var retiredBy: String?
        var retired: Bool { retiredBy != nil }
        /// Set once the page is gone: its last text is on its way to the file.
        var closed = false
        /// A redraw for the previews that arrived is on its way.
        var previewsDue = false
        /// The pasted X posts being read, and what reads them (a test's own).
        var postReads: [Task<Void, Never>] = []
        var pendingPosts = PendingSourceNotes.shared
        var readPost: (SourceNote, Vault) async throws -> SourceNote.Content? = LinkContent.read
        var waitForNetwork: (Int) async -> Bool = { await NetworkReturn.wait(after: $0) }
        let io = DispatchQueue(label: "app.kore.native.save", qos: .userInitiated)
        /// Keeps a write queued behind a failed one from merging its lines away.
        let saves = NoteSaveChain()

        /// The template text shown on a note that has no file yet.
        let seedProvider: (() -> String?)?
        var seedText: String?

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
        var arrived = false
        /// The title line's words when the note opened, and what to do with
        /// a different one when the page is left.
        var titleAtOpen: String?
        var onTitleSettled: ((String) -> Void)?

        /// A file change that arrived while a word was being composed,
        /// applied once it is committed.
        var diskChangeWaiting = false
        /// The other side of a clash, and the text both started from, while
        /// the prompt asks. This side stays saved meanwhile.
        var clash: (base: String, theirs: String)?

        /// The substitution just made, until the next key or caret move.
        var substitution: (range: NSRange, original: String)?

        var linkReads = 0
        var tints = 0

        /// The selection as last seen, to tell which edge a Shift-arrow moved.
        var lastSelection: NSRange?
        /// Code is moving a block and reads it from the caret, which may stand
        /// in a closed post meanwhile (`freely`).
        var placesFreely = false
        /// The card under the finger, a step smaller.
        lazy var postPress = PostPress()

        /// A tap in a task's gutter toggles it and wins over the text view's
        /// own tap, so ticking a box never opens the keyboard or the Markdown.
        weak var linkTap: UITapGestureRecognizer?
        weak var linkDoubleTap: UITapGestureRecognizer?

        var tagMenu: TagActionsMenu?
        var taskMenu: TaskStateMenu?
        /// The states a hold on a box offers when it lifts, read when it began.
        var heldTask: (() -> Void)?
        /// The line the tag menu was opened on, without its newline.
        var taggedLine: NSRange?

        /// A session is rewriting the note: no saves halfway through it.
        var rewriting = false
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
                    Task {
                        do {
                            _ = try await store.trash(note)
                            Haptics.notify(.success)
                            dismiss()
                        } catch {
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

