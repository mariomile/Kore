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

    private func read() async {
        let url = store.vault.url(for: path)
        file = await Task.detached(priority: .userInitiated) { () -> (html: String, kind: LivePageFile) in
            // A file that is gone, or not text, is the sealed page's to explain.
            guard let html = try? String(contentsOf: url, encoding: .utf8) else { return ("", .sealed) }
            return (html, LivePageFile(html: html))
        }.value
    }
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
            if let seat, !seat.isAllowed {
                LivePageConsent(manifest: seat.manifest) { seat.allow() }
            } else if let seat, seat.isStopped {
                LivePageStopped(name: seat.manifest.name) { seat.reload() }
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
            made.show = { path, offset, follow in
                guard let pane else { return false }
                let shown = session.showNote(path, at: offset, beside: pane, in: beside, follow: follow)
                if !follow || shown != nil { beside = shown }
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

/// Before a page reads a note, once on each device.
private struct LivePageConsent: View {
    let manifest: LivePageManifest
    let allow: () -> Void

    var body: some View {
        LivePageCard(icon: "Lock", title: "Let “\(manifest.name)” read your notes?",
                     text: "It wants to read \(manifest.readsInWords). It can’t change them, and nothing it reads can leave this Mac.") {
            SettingsButton(title: "Let it read", kind: .primary, action: allow)
        }
    }
}

private struct LivePageStopped: View {
    let name: String
    let reload: () -> Void

    var body: some View {
        LivePageCard(icon: "AlertTriangle", title: "Kore stopped “\(name)”", text: "It stopped answering or used too much memory. Your notes are untouched.") {
            SettingsButton(title: "Reload", action: reload)
        }
    }
}

/// What stands in a page's place when it is not running.
private struct LivePageCard<Action: View>: View {
    let icon: String
    let title: String
    let text: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        VStack(spacing: MacTokens.space3) {
            KoreIcon(name: icon, size: 24).foregroundStyle(MacTokens.textMuted)
            Text(title).font(MacTokens.headline).foregroundStyle(MacTokens.text)
            Text(text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            action().padding(.top, MacTokens.space1)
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
        let before = LivePageMemory(page: path, vault: store.vaultID).version(before: html)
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
    /// Writes `html` over the page at `path`, and shows it.
    static func write(_ html: String, to path: String, store: VaultStore) {
        let url = store.vault.url(for: path)
        do { try html.write(to: url, atomically: true, encoding: .utf8) } catch { FileActions.fail(error, doing: "bring back the previous version"); return }
        Vault.wrote(url)
        // The vault's watcher skips what Kore writes itself.
        Vault.filesChanged([path])
    }

    static func trash(_ path: String, store: VaultStore, session: MacSession) {
        do { _ = try store.vault.trash(path) } catch { FileActions.fail(error, doing: "move the page to Trash"); return }
        LivePageMemory(page: path, vault: store.vaultID).forget()
        store.unpin(VaultPin(kind: .page, target: path).id)
        Vault.filesChanged([path])
        if session.route == .file(path) { session.go(.today) }
    }
}

extension LivePageFrame.Theme {
    /// Kore's tokens as the window draws them now. Read in a view's body, it
    /// follows a new accent or colour scheme.
    @MainActor static func mac(isDark: Bool) -> Self {
        _ = MacInks.shared.version
        var values = ["size": "\((MacTokens.textSm * MacAppearance.textScale).rounded())px", "font": "Inter, -apple-system, system-ui, sans-serif"]
        let inks: [(String, NSColor)] = [
            ("surface", MacTokens.ns(.surface)), ("hover", MacTokens.ns(.surfaceHover)), ("active", MacTokens.ns(.surfaceActive)),
            ("text", MacTokens.ns(.text)), ("text-secondary", MacTokens.ns(.textSecondary)), ("text-muted", MacTokens.ns(.textMuted)),
            ("accent", MacTokens.ns(.accent)), ("accent-soft", MacTokens.ns(.accentSoft)),
            ("line", MacTokens.borderNS), ("line-strong", MacTokens.borderStrongNS),
        ]
        NSAppearance(named: isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            for (name, ink) in inks {
                guard let ink = ink.usingColorSpace(.sRGB) else { continue }
                let parts = [ink.redComponent, ink.greenComponent, ink.blueComponent].map { String(Int(($0 * 255).rounded())) }
                values[name] = "rgb(\(parts.joined(separator: " ")) / \((ink.alphaComponent * 1000).rounded() / 1000))"
            }
        }
        return Self(isDark: isDark, values: values)
    }
}
