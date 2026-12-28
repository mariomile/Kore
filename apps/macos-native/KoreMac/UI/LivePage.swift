import AppKit
import SwiftUI
import WebKit

/// A file of the vault in its own page: a web page that says it reads notes
/// (`LivePageFile`) live and edge to edge, every other file under its header.
struct VaultFilePage: View {
    let path: String
    @Environment(VaultStore.self) private var store
    /// The file as it was last read; nil until then.
    @State private var file: LivePageDocument?
    /// "Not now": the page as any other web file, until it is opened again.
    @State private var isDeclined = false

    private var isWeb: Bool { LivePageDocument.isWeb(path) }

    var body: some View {
        Group {
            if let file, case .live(let manifest) = file.kind, !isDeclined {
                LivePage(file: file, manifest: manifest) { isDeclined = true }
            } else if isWeb, file == nil {
                Color.clear
            } else {
                FilePage(path: path).overlay(alignment: .bottom) {
                    if let file, case .broken(let problem) = file.kind { LivePageNotice(file: file, problem: problem) }
                }
            }
        }
        .task { if isWeb { await read() } }
        .onReceive(NotificationCenter.default.publisher(for: .koreFilesChangedOnDisk)) { note in
            if isWeb, (note.object as? [String])?.contains(path) == true { Task { await read() } }
        }
    }

    private func read() async { file = await store.livePage(at: path) }
}

/// A live page on the Mac: its picture, then the page itself, and what Kore
/// has to say of it.
private struct LivePage: View {
    let file: LivePageDocument
    let manifest: LivePageManifest
    let decline: () -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @Environment(\.paneID) private var pane
    @Environment(\.colorScheme) private var scheme
    @State private var seat: LivePageSeat?
    /// The pane beside it that shows a note it opened.
    @State private var beside: MacPane.ID?
    @State private var width = 0

    private var theme: LivePageFrame.Theme { .mac(isDark: scheme == .dark) }

    var body: some View {
        ZStack(alignment: .top) {
            if let seat, let pause = seat.pause {
                LivePagePauseCard(pause: pause, resume: seat.resume, decline: decline)
            } else if let seat {
                let isShown = seat.host?.phase == .shown
                if !isShown, let picture = seat.picture {
                    // At its own size, from the top: where the page opens.
                    Image(decorative: picture, scale: CGFloat(picture.width) / CGFloat(max(1, width)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .clipped()
                }
                if let host = seat.host {
                    WebHost(view: host.view)
                        .opacity(isShown ? 1 : 0)
                        .accessibilityIdentifier("live-page")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A lone pane's buttons sit in the card's top right corner.
        .padding(.top, visibility.split ? 0 : MacTokens.titleBar)
        .overlay {
            if let seat, let question = seat.question {
                LivePageQuestionCard(question: question) { isAllowed in
                    store.letLivePage(file.path, manifest, act: isAllowed)
                    if !isAllowed { session.notify("It still only reads") }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let seat, let failure = seat.failure { LivePageNotice(file: file, problem: failure.message, line: failure.line) }
        }
        .animation(MacTokens.snappy, value: seat?.failure)
        .animation(MacTokens.smooth, value: seat?.question)
        .navigationTitle(manifest.name)
        .onGeometryChange(for: Int.self) { Int($0.size.width) } action: { width = $0; seat?.seen(visibility.front, width: $0) }
        .onChange(of: file.html) { seat?.change(html: file.html, manifest: manifest) }
        .onChange(of: theme) { seat?.follow(theme) }
        .onChange(of: store.revision) { seat?.notesChanged() }
        .onReceive(NotificationCenter.default.publisher(for: .koreLivePageAnswered)) { note in
            if note.object as? String == file.path { seat?.answered() }
        }
        .onChange(of: session.tabs) {
            // The note it opened gave way to something else, or its pane closed.
            guard let beside, let tab = session.tabs.first(where: { $0.pane(pane ?? beside) != nil }) else { return }
            if case .note? = tab.pane(beside)?.route { return }
            self.beside = nil
            seat?.host?.noteClosed()
        }
        .task {
            let made = store.livePageSeat(for: file, manifest, theme: theme)
            made.show = { [session, pane, beside = $beside] path, offset, follow in
                guard let pane else { return false }
                let shown = session.showNote(path, at: offset, beside: pane, in: beside.wrappedValue, follow: follow)
                if !follow || shown != nil { beside.wrappedValue = shown }
                return shown != nil
            }
            made.acts.tell = { [session] words, undo in
                if undo != nil { MacAppearance.knock() }
                session.notify(words, failed: undo == nil, undo: undo)
            }
            made.acts.remember = { undo in
                let once = UndoOnce(named: "Change from \(manifest.name)", undo)
                once.register()
                return once.expire
            }
            made.acts.pick = { [weak made] choice in
                guard let host = made?.host else { return nil }
                return await LivePageActions.pick(choice, on: host.view, at: host.touchedBox)
            }
            seat = made
            // The one in front in its pane is the one the menus speak of.
            let page = OpenLivePage(made)
            // Not from the view's own updates: out of the window it has none, and
            // hidden in it, it must not wait for one.
            for await isFront in Observations({ visibility.front }) {
                made.seen(isFront, width: width)
                if let pane { session.show(isFront ? page : nil, of: made, in: pane) }
            }
        }
        .onDisappear {
            seat?.seen(false, width: 0)
            if let pane, let seat { session.show(nil, of: seat, in: pane) }
        }
    }
}

/// Holds the page's web view, and swaps it when the page is made again.
private struct WebHost: NSViewRepresentable {
    let view: WKWebView

    final class Box: NSView {
        private weak var pane: PaneBox?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            pane = sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? PaneBox }.first
            pane?.staysInWindow = true
        }

        /// The page is let go of; its pane too, once this update is over.
        func empty() {
            DispatchQueue.main.async { [pane] in pane?.staysInWindow = false }
        }
    }

    func makeNSView(context: Context) -> Box { Box() }

    static func dismantleNSView(_ box: Box, coordinator: ()) { box.empty() }

    func updateNSView(_ box: Box, context: Context) {
        guard view.superview !== box else { return }
        box.subviews.forEach { $0.removeFromSuperview() }
        view.frame = box.bounds
        view.autoresizingMask = [.width, .height]
        box.addSubview(view)
    }
}

/// What stands in a page's place while it does not run.
private struct LivePagePauseCard: View {
    let pause: LivePagePause
    let resume: () -> Void
    let decline: () -> Void

    var body: some View {
        VStack(spacing: MacTokens.space3) {
            KoreIcon(name: pause.icon, size: 24).foregroundStyle(MacTokens.textMuted)
            Text(pause.title).font(MacTokens.headline).foregroundStyle(MacTokens.text)
            Text(pause.text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: MacTokens.space2) {
                if let title = pause.decline { SettingsButton(title: title, action: decline) }
                SettingsButton(title: pause.action, kind: .primary, action: resume)
            }
            .padding(.top, MacTokens.space1)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 360)
        .padding(MacTokens.space8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Kore's question over a page that wants to change notes: the page stands
/// behind it, still, until it is answered.
private struct LivePageQuestionCard: View {
    let question: LivePageQuestion
    let answer: (_ isAllowed: Bool) -> Void

    var body: some View {
        ZStack {
            KoreBackdrop().contentShape(Rectangle()).onTapGesture {}
            VStack(spacing: MacTokens.space2) {
                Text(question.title).font(MacTokens.headline).foregroundStyle(MacTokens.text)
                Text(question.text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                HStack(spacing: MacTokens.space2) {
                    SettingsButton(title: question.no) { answer(false) }.keyboardShortcut(.cancelAction)
                    SettingsButton(title: question.yes, kind: .primary) { answer(true) }.keyboardShortcut(.defaultAction)
                }
                .padding(.top, MacTokens.space2)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(MacTokens.space5)
            .frame(maxWidth: 340)
            .modifier(KoreDialogSurface())
            .padding(MacTokens.space4)
        }
        .transition(.opacity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live-page.question")
    }
}

/// A page's error in one line, with the two ways out of it.
private struct LivePageNotice: View {
    let file: LivePageDocument
    let problem: String
    /// Where in the file it went wrong; 0 when the page could not tell.
    var line = 0
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.paneID) private var pane

    var body: some View {
        NoticeBar(title: "This page has a problem", detail: problem) {
            if file.before != nil {
                NoticeButton(title: "Use previous version") { LivePageActions.bringBack(file, store: store) }
            }
            NoticeButton(title: "Ask to fix it") {
                session.ask(about: file.path, beside: pane, words: PageTools.fix(problem, line: line))
            }
        }
        .accessibilityIdentifier("live-page.problem")
    }
}

@MainActor enum LivePageActions {
    static func bringBack(_ page: LivePageDocument, store: VaultStore) {
        do { try store.bringBackLivePage(page) } catch { FileActions.fail(error, doing: "bring back the previous version") }
    }

    /// The values as a menu under what was clicked, `box` in the page's view;
    /// nil when it is put away.
    static func pick(_ choice: LivePageChoice, on view: NSView, at box: CGRect) async -> String? {
        await withCheckedContinuation { done in
            // Not in a task of the main thread's own: those wait for one
            // another, and the menu holds this one for as long as it is open.
            RunLoop.main.perform {
                MainActor.assumeIsolated {
                    let menu = NSMenu(choice.options.map { option in
                        .button(option, isOn: option == choice.current) { done.resume(returning: option) }
                    })
                    let isPicked = menu.popUp(positioning: nil, at: NSPoint(x: box.minX, y: box.maxY + MacTokens.space1), in: view)
                    if !isPicked { done.resume(returning: nil) }
                }
            }
        }
    }

    static func trash(_ path: String, store: VaultStore, session: MacSession) {
        do { try store.trashLivePage(path) } catch { FileActions.fail(error, doing: "move the page to Trash"); return }
        if session.route == .file(path) { session.go(.today) }
    }
}

extension LivePageFrame.Theme {
    /// Kore's tokens as the window draws them now. Read in a view's body, it
    /// follows a new accent or colour scheme.
    @MainActor static func mac(isDark: Bool) -> Self {
        _ = MacInks.shared.version
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua) ?? NSApp.effectiveAppearance
        return Self(isDark: isDark, size: Double((MacTokens.textSm * MacAppearance.textScale).rounded())) { ink in
            let token = switch ink {
            case .surface: MacTokens.ns(.surface)
            case .hover: MacTokens.ns(.surfaceHover)
            case .active: MacTokens.ns(.surfaceActive)
            case .text: MacTokens.ns(.text)
            case .textSecondary: MacTokens.ns(.textSecondary)
            case .textMuted: MacTokens.ns(.textMuted)
            case .accent: MacTokens.ns(.accent)
            case .accentSoft: MacTokens.ns(.accentSoft)
            case .line: MacTokens.borderNS
            case .lineStrong: MacTokens.borderStrongNS
            }
            var parts: Parts = (0, 0, 0, 1)
            appearance.performAsCurrentDrawingAppearance {
                guard let color = token.usingColorSpace(.sRGB) else { return }
                parts = (color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent)
            }
            return parts
        }
    }
}
