import AppKit
import SwiftUI
import WebKit

/// A file of the vault in its own page: a web page that says it reads notes
/// (`LivePageFile`) live and edge to edge, every other file under its header.
struct VaultFilePage: View {
    let path: String
    @Environment(VaultStore.self) private var store
    /// The file as it was last read; nil until then.
    @State private var file: (html: String, kind: LivePageFile)?

    private var isWeb: Bool { VaultFile.Kind(extension: (path as NSString).pathExtension) == .web }

    var body: some View {
        Group {
            switch file?.kind {
            case .live(let manifest)?: LivePage(path: path, html: file?.html ?? "", manifest: manifest)
            case .broken(let problem)?:
                FilePage(path: path).overlay(alignment: .bottom) { LivePageNotice(path: path, problem: problem, html: file?.html ?? "") }
            case .sealed?: FilePage(path: path)
            case nil: if isWeb { Color.clear } else { FilePage(path: path) }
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
    let path: String
    let html: String
    let manifest: LivePageManifest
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
                LivePagePauseCard(pause: pause) { seat.resume() }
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
        .overlay(alignment: .bottom) {
            if let seat, let failure = seat.failure { LivePageNotice(path: path, problem: failure.message, html: html) }
        }
        .animation(MacTokens.snappy, value: seat?.failure)
        .navigationTitle(manifest.name)
        .onGeometryChange(for: Int.self) { Int($0.size.width) } action: { width = $0; seat?.seen(visibility.front, width: $0) }
        .onChange(of: html) { seat?.change(html: html, manifest: manifest) }
        .onChange(of: theme) { seat?.follow(theme) }
        .onChange(of: store.revision) { seat?.notesChanged() }
        .onChange(of: session.tabs) {
            // The note it opened gave way to something else, or its pane closed.
            guard let beside, let tab = session.tabs.first(where: { $0.pane(pane ?? beside) != nil }) else { return }
            if case .note? = tab.pane(beside)?.route { return }
            self.beside = nil
            seat?.host?.noteClosed()
        }
        .task {
            let made = LivePageSeat(path: path, html: html, manifest: manifest, root: store.vault.root, index: store.vault.index,
                                    memory: LivePageMemory(page: path, vault: store.vaultID), theme: theme)
            made.show = { [session, pane, beside = $beside] path, offset, follow in
                guard let pane else { return false }
                let shown = session.showNote(path, at: offset, beside: pane, in: beside.wrappedValue, follow: follow)
                if !follow || shown != nil { beside.wrappedValue = shown }
                return shown != nil
            }
            seat = made
            // Not from the view's own updates: out of the window it has none.
            for await isFront in Observations({ visibility.front }) { made.seen(isFront, width: width) }
        }
        .onDisappear { seat?.seen(false, width: 0) }
    }
}

/// Holds the page's web view, and swaps it when the page is made again.
private struct WebHost: NSViewRepresentable {
    let view: WKWebView

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ box: NSView, context: Context) {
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

    var body: some View {
        VStack(spacing: MacTokens.space3) {
            KoreIcon(name: pause.icon, size: 24).foregroundStyle(MacTokens.textMuted)
            Text(pause.title).font(MacTokens.headline).foregroundStyle(MacTokens.text)
            Text(pause.text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            SettingsButton(title: pause.action, kind: .primary, action: resume).padding(.top, MacTokens.space1)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 360)
        .padding(MacTokens.space8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A page's error in one line, with the two ways out of it.
private struct LivePageNotice: View {
    let path: String
    let problem: String
    let html: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.paneID) private var pane

    var body: some View {
        let before = store.livePage(at: path, before: html)
        NoticeBar(icon: "AlertTriangle", text: "This page has a problem: \(problem)") {
            if let before {
                NoticeButton(title: "Use previous version") { LivePageActions.write(before, to: path, store: store) }
            }
            NoticeButton(title: "Ask to fix it") {
                AskSubject.page(path, store: store).ask(in: session, beside: pane)
                session.chat.send("This page has a problem: \(problem)\nFix it.", vault: store.vault) { store.noteChangedOnDisk($0) }
            }
        }
        .accessibilityIdentifier("live-page.problem")
    }
}

@MainActor enum LivePageActions {
    static func write(_ html: String, to path: String, store: VaultStore) {
        do { try store.writeLivePage(html, to: path) } catch { FileActions.fail(error, doing: "bring back the previous version") }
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
        var values = ["size": "\((MacTokens.textSm * MacAppearance.textScale).rounded())px", "font": font]
        let inks: [(String, NSColor)] = [
            ("surface", MacTokens.ns(.surface)), ("hover", MacTokens.ns(.surfaceHover)), ("active", MacTokens.ns(.surfaceActive)),
            ("text", MacTokens.ns(.text)), ("text-secondary", MacTokens.ns(.textSecondary)), ("text-muted", MacTokens.ns(.textMuted)),
            ("accent", MacTokens.ns(.accent)), ("accent-soft", MacTokens.ns(.accentSoft)),
            ("line", MacTokens.borderNS), ("line-strong", MacTokens.borderStrongNS),
        ]
        NSAppearance(named: isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            for (name, ink) in inks {
                guard let ink = ink.usingColorSpace(.sRGB) else { continue }
                values[name] = css(red: ink.redComponent, green: ink.greenComponent, blue: ink.blueComponent, alpha: ink.alphaComponent)
            }
        }
        return Self(isDark: isDark, values: values)
    }
}
