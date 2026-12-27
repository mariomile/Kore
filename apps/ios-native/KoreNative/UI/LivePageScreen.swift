import SwiftUI
import WebKit

/// A live page of the vault pushed on a tab's stack, edge to edge under the
/// glass bar.
struct LivePageScreen: View {
    let path: String
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// The file as it was last read; nil until then.
    @State private var file: LivePageDocument?
    @State private var confirmDelete = false
    /// The person lets it change notes.
    @State private var acts = false
    /// The page while it is open, and the line over it.
    @State private var seat: LivePageSeat?
    @State private var news: LivePageNews?
    @State private var isMaking = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var entry: LivePageEntry {
        if case .live(let manifest)? = file?.kind { return LivePageEntry(path: path, manifest) }
        return store.pages.pinned(path)
    }

    private var name: String { entry.name }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(token: Tokens.surfaceApp))
            // Named in the back button's history, not in the bar: the page
            // opens with its own title.
            .navigationTitle(name)
            .navigationBarBackButtonHidden(true)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { BackHistoryButton() }
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
                ToolbarItem(placement: .topBarTrailing) { menu }
            }
            .confirmationDialog("Delete \(name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    do {
                        try store.trashLivePage(path)
                        dismiss()
                    } catch { Operations.shared.fail("Trashing page", error.localizedDescription) }
                }
            } message: {
                Text("It moves to the vault's trash, where you can still find it.")
            }
            .task { await read() }
            .onReceive(NotificationCenter.default.publisher(for: .koreFilesChangedOnDisk)) { note in
                if (note.object as? [String])?.contains(path) == true { Task { await read() } }
            }
            .onReceive(NotificationCenter.default.publisher(for: .koreLivePageAnswered)) { note in
                if note.object as? String == path { readAnswer() }
            }
    }

    @ViewBuilder private var content: some View {
        if let file {
            switch file.kind {
            case .live(let manifest): LivePage(file: file, manifest: manifest, decline: { dismiss() }, seat: $seat, news: $news)
            case .broken(let problem):
                EmptyState(title: "This page has a problem", icon: "AlertTriangle", message: problem,
                           action: ("Ask to fix it", { ChatArrival.page(entry, words: PageTools.fix(problem)).open() }), second: file.wayBack("Use previous version", in: store))
            case .sealed: EmptyState(title: "This page is gone", icon: "Globe", message: "It was moved, deleted, or is no longer a page that reads your notes.")
            }
        } else {
            Color.clear
        }
    }

    private var menu: some View {
        Menu {
            if case .live(let manifest)? = file?.kind {
                Section(manifest.about(acts: acts).joined(separator: "\n")) { ask; pin; share }
            } else {
                ask
                pin
            }
            if let back = file?.wayBack("Previous version", in: store) {
                Button(action: back.run) { Label(back.label, image: "History") }
            }
            if case .live(let manifest)? = file?.kind, !manifest.changes.isEmpty {
                Button { store.letLivePage(path, manifest, act: !acts) } label: {
                    Label(acts ? "Keep it read-only" : "Let it change notes", image: acts ? "Lock" : "CheckCircle")
                }
            }
            Divider()
            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", image: "Trash") }
        } label: {
            KoreIcon(name: "MoreHorizontal").foregroundStyle(Color(token: Tokens.text))
        }
        .accessibilityLabel("Page actions")
    }

    private var ask: some View {
        Button { ChatArrival.page(entry).open() } label: { Label("Ask to change it", image: "Sparkles") }
    }

    private var pin: some View {
        let isPinned = store.isPinned(page: path)
        return Button { store.togglePin(VaultPin(kind: .page, target: path)) } label: {
            Label(isPinned ? "Unpin" : "Pin", image: isPinned ? "PinOff" : "Pin")
        }
    }

    @ViewBuilder private var share: some View {
        if let sharing = seat?.sharing, sharing != .no {
            if let why = sharing.refusal() {
                item("Share", icon: "Share", why: why) {}
            } else {
                Menu {
                    Section(LivePageFormat.heading) {
                        ForEach(LivePageFormat.allCases, id: \.self) { format in
                            item(format.title, icon: format.icon, why: sharing.refusal(of: format)) { send(format) }
                        }
                    }
                } label: { Label("Share", image: "Share") }
            }
        }
    }

    /// A menu's item; one that can't be picked says why under its name.
    private func item(_ title: String, icon: String, why: LivePageRefusal?, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title)
            if let why { Text(why.words) }
            Image(icon)
        }
        .disabled(why != nil)
    }

    /// The page as it stands now, as a file for the system's share sheet.
    private func send(_ format: LivePageFormat) {
        guard !isMaking, let seat else { return }
        isMaking = true
        Task {
            defer { isMaking = false }
            // [DEBUG-share]
            (WebPagePicture.steps, WebPagePicture.began) = ([], Date())
            var cause = "none"
            defer { try? "\(cause); \(WebPagePicture.steps.joined(separator: ", "))".write(to: store.vault.root.appending(path: ".share-debug.txt"), atomically: true, encoding: .utf8) }
            do {
                let file = try await seat.file(format, light: .phone(isDark: false, typeSize: typeSize, top: 0), dark: .phone(isDark: true, typeSize: typeSize, top: 0))
                // Left meanwhile: a sheet over another screen is about nothing on it.
                guard seat.isSeen else { SentFile.remove(file); return }
                NoteShare.show([file]) { wasSent in if !wasSent { SentFile.remove(file) } }
            } catch {
                cause = "\(error)"
                guard seat.isSeen else { return }
                Haptics.notify(.warning)
                news = LivePageNews(words: "Couldn’t share the page", icon: "AlertTriangle", action: ("Try again", { send(format) }))
            }
        }
    }

    private func read() async {
        file = await store.livePage(at: path)
        readAnswer()
    }

    private func readAnswer() {
        guard case .live(let manifest)? = file?.kind else { return }
        acts = store.letsLivePage(path, manifest) == true
    }
}

private extension LivePageDocument {
    /// The button that puts back the version before; nil when there is none.
    @MainActor func wayBack(_ label: String, in store: VaultStore) -> (label: String, run: () -> Void)? {
        guard before != nil else { return nil }
        return (label, {
            do { try store.bringBackLivePage(self) } catch { Operations.shared.fail("Bringing back the page", error.localizedDescription) }
        })
    }
}

/// The live pages a search found, over its notes.
struct LivePageRows: View {
    let pages: [LivePageEntry]
    let open: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(pages) { page in
                Button { open(page.path) } label: {
                    KoreRow(glyph: page.symbol, title: page.name, subtitle: "Live page").padding(.horizontal, Tokens.cardPadding)
                }
                .buttonStyle(KorePressStyle())
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, Tokens.screenMargin)
    }
}

/// The page itself: its picture, then the live one, and what Kore has to say
/// of it.
private struct LivePage: View {
    let file: LivePageDocument
    let manifest: LivePageManifest
    let decline: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    @Environment(\.tabFront) private var tabFront
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var seat: LivePageSeat?
    @Binding var news: LivePageNews?
    /// On top of its stack: not under a note it opened.
    @State private var isOnTop = false
    @State private var isScrolled = false

    /// In the tab on screen and on top of it.
    private var isInSight: Bool { isOnTop && isTabInFront }
    private var isTabInFront: Bool { tabFront?.isFront != false }

    var body: some View {
        let isSeen = isInSight
        GeometryReader { space in
            let around = space.safeAreaInsets
            let width = space.size.width + around.leading + around.trailing
            let theme = LivePageFrame.Theme.phone(isDark: scheme == .dark, typeSize: typeSize, top: around.top)
            ZStack(alignment: .top) {
                if let seat { page(in: seat, width: width, around: around) }
            }
            .frame(width: width, height: space.size.height + around.top + around.bottom)
            .offset(x: -around.leading, y: -around.top)
            .onChange(of: theme) { seat?.follow(theme) }
            .onChange(of: isSeen, initial: true) {
                if seat == nil { seat = made(theme) }
                seat?.seen(isSeen, width: Int(width))
            }
            .onChange(of: width) { seat?.seen(isSeen, width: Int(width)) }
        }
        .ignoresSafeArea(.keyboard)
        .overlay(alignment: .top) { TopEdgeFade(shown: isScrolled) }
        .overlay(alignment: .bottom) { notice }
        .animation(.koreSnappy, value: seat?.failure)
        .animation(.koreSnappy, value: news?.id)
        .sheet(isPresented: asks) {
            if let question = seat?.question { LivePageQuestionCard(question: question, answer: answer) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .koreLivePageAnswered)) { note in
            if note.object as? String == file.path { seat?.answered() }
        }
        // At first too: the seat outlives this view when the page had a
        // problem and was put right.
        .onChange(of: file.html, initial: true) { seat?.change(html: file.html, manifest: manifest) }
        .onChange(of: store.revision) { seat?.notesChanged() }
        // Told at once: a page under another is out of the window, where no
        // change of its state reaches it.
        .onAppear {
            isOnTop = true
            seat?.seen(isTabInFront, width: 0)
            BarVisibility.shared.show()
        }
        .onDisappear {
            isOnTop = false
            seat?.seen(false, width: 0)
        }
    }

    @ViewBuilder private func page(in seat: LivePageSeat, width: CGFloat, around: EdgeInsets) -> some View {
        if let pause = seat.pause {
            EmptyState(title: pause.title, icon: pause.icon, message: pause.text, action: (pause.action, { seat.resume() }),
                       second: pause.decline.map { ($0, decline) })
                .padding(around)
        } else {
            let isShown = seat.host?.phase == .shown
            if !isShown, let picture = seat.picture {
                // At its own size, from the top: where the page opens.
                Image(decorative: picture, scale: CGFloat(picture.width) / max(1, width))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
            }
            if let host = seat.host {
                WebHost(view: host.view, bottom: around.bottom + KoreTabBar.clearance, isScrolled: $isScrolled)
                    .opacity(isShown ? 1 : 0)
                    .accessibilityIdentifier("live-page")
            }
        }
    }

    /// It asks only where it is seen: never over another screen.
    private var asks: Binding<Bool> {
        Binding { isInSight && seat?.question != nil } set: { _ in }
    }

    private func answer(_ isAllowed: Bool) {
        store.letLivePage(file.path, manifest, act: isAllowed)
        if !isAllowed { news = LivePageNews(words: "It still only reads") }
    }

    @ViewBuilder private var notice: some View {
        if let news {
            GlassToast(text: news.words, icon: news.icon, action: news.action.map { action in (action.label, { self.news = nil; action.run() }) })
                .environment(\.tabBarClearance, KoreTabBar.clearance)
                .id(news.id)
                .task(id: news.id) {
                    try? await Task.sleep(for: .seconds(LivePageActs.offered))
                    if !Task.isCancelled { self.news = nil }
                }
        } else if let failure = seat?.failure {
            GlassToast(text: "This page has a problem: \(failure.message)", icon: "AlertTriangle",
                       action: ("Ask to fix it", { ChatArrival.page(LivePageEntry(path: file.path, manifest), words: PageTools.fix(failure.message, line: failure.line)).open() }))
                .environment(\.tabBarClearance, KoreTabBar.clearance)
                .accessibilityIdentifier("live-page.problem")
        }
    }

    private func made(_ theme: LivePageFrame.Theme) -> LivePageSeat {
        let made = store.livePageSeat(for: file, manifest, theme: theme)
        made.show = { [weak made, openNote, store] path, offset, follow in
            // A note covers the page here, never beside it: a second tap on
            // the way there opens nothing more.
            if !follow, let made, made.isSeen {
                made.seen(false, width: 0)
                openNote(path: path, at: offset, in: store)
            }
            return false
        }
        made.acts.tell = { [news = $news] words, undo in
            Haptics.notify(undo == nil ? .warning : .success)
            news.wrappedValue = LivePageNews(words: words, action: undo.map { ("Undo", $0) })
        }
        made.acts.remember = { [weak made] undo in
            made?.host?.view.window?.undoManager?.remember("Change from \(manifest.name)", undo) ?? {}
        }
        made.acts.pick = { [weak made] choice in
            guard let host = made?.host else { return nil }
            return await LivePageValueMenu.pick(choice, on: host.view, at: host.touchedBox)
        }
        return made
    }
}

/// Holds the page's web view, and swaps it when the page is made again.
private struct WebHost: UIViewRepresentable {
    let view: WKWebView
    /// What the tab bar covers: the page's end scrolls above it.
    let bottom: CGFloat
    @Binding var isScrolled: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ box: UIView, context: Context) {
        context.coordinator.scrolled = { isScrolled = $0 }
        let scroll = view.scrollView
        if scroll.contentInset.bottom != bottom { scroll.contentInset.bottom = bottom }
        guard view.superview !== box else { return }
        box.subviews.forEach { $0.removeFromSuperview() }
        // The page draws under the bar itself, from `--kore-top`.
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.underPageBackgroundColor = Tokens.surfaceApp
        view.frame = box.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        box.addSubview(view)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var scrolled: (Bool) -> Void = { _ in }
        private var isScrolled = false

        func scrollViewDidScroll(_ scroll: UIScrollView) {
            scroll.reportToTabBar()
            let now = scroll.contentOffset.y > Tokens.space2
            if now != isScrolled { isScrolled = now; scrolled(now) }
        }
    }
}

extension LivePageFrame.Theme {
    /// Kore's tokens as this screen draws them now, `top` being what the bar
    /// covers. Read in a view's body, it follows a change made in Settings.
    @MainActor static func phone(isDark: Bool, typeSize: DynamicTypeSize, top: CGFloat) -> Self {
        _ = AppearanceSignal.shared.revision
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        return Self(isDark: isDark, size: Double(Tokens.scaledBody(UIContentSizeCategory(typeSize))), top: Double(top.rounded())) { ink in
            let token: ColorToken = switch ink {
            case .surface: .surfaceApp
            case .hover: .surfaceHover
            case .active: .surfaceActive
            case .text: .text
            case .textSecondary: .textSecondary
            case .textMuted: .textMuted
            case .accent: .accent
            case .accentSoft: .accentSoft
            case .line: .border
            case .lineStrong: .borderStrong
            }
            let color = Palette.value(token, traits)
            return (color.red, color.green, color.blue, color.alpha)
        }
    }
}
