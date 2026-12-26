import PDFKit
import SwiftUI
import UIKit
import WebKit

// What the page of a file outside the vault shows, one view per kind; a
// canvas is the vault's own board (CanvasContent). What scrolls hides the system’s
// edge at the bottom: over a file's own colours it is a band behind "Add to vault".

// MARK: The note

/// A Markdown or text file edited in place with the vault's editor. No
/// backlinks, versions or rename: those are the vault's.
struct OutsideNote: View {
    let grant: OutsideGrant
    let watch: OutsideWatch
    let chrome: NoteChromeModel
    let editable: Bool
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    @State private var opening: Opening?
    @State private var addingTag = false

    /// What the file said as the page opened it.
    private enum Opening: Equatable { case text, trouble(OutsideFile.Trouble) }

    private var file: OutsideFile { watch.file }

    var body: some View {
        ZStack {
            switch opening {
            case .text: editor
            case .trouble(let trouble): notice(trouble)
            case nil: Color.clear
            }
        }
        .onAppear {
            guard opening == nil else { return }
            chrome.path = file.path
            chrome.title = file.name
            chrome.vault = store.vault
            chrome.isOutside = true
            chrome.addTag = { addingTag = true }
            read()
        }
        .onChange(of: editable, initial: true) { chrome.readOnly = !editable }
        .onChange(of: watch.revision) { if opening == .text { chrome.checkDisk() } else { read() } }
    }

    private var editor: some View {
        NoteEditor(path: file.path, vault: store.vault, outside: grant, editable: editable, folder: "", chrome: chrome,
                   onOpenLink: { openNote(link: $0, from: file, in: store) },
                   suggest: { store.suggestions(for: $0) }, suggestTags: { store.tagSuggestions(for: $0) },
                   typeOf: { store.types(of: $0).first }, onTag: { addingTag = true }, resolve: { store.resolve($0) },
                   onSaved: { _, _ in })
            .ignoresSafeArea(.container, edges: .bottom)
            .modifier(NoteChromeSheets(model: chrome))
            .sheet(isPresented: $addingTag) {
                AddTagSheet(carried: chrome.tags) { tag in
                    NotificationCenter.default.post(name: .koreAddTag, object: file.path, userInfo: ["tag": tag])
                }
            }
            .overlay(alignment: .bottom) { if chrome.clash { ClashBanner(chrome: chrome) } }
    }

    private func notice(_ trouble: OutsideFile.Trouble) -> some View {
        switch trouble {
        case .missing: EmptyState(title: "This file was moved or deleted", icon: "Paperclip", message: file.name)
        case .unreadable: EmptyState(title: "Kore can’t read this file", icon: "Note", message: "It isn’t text, or iOS doesn’t let Kore open it.")
        case .tooLong: EmptyState(title: "This file is too long to open here", icon: "Note", message: "Kore opens text files up to 5 MB.")
        }
    }

    private func read() {
        do {
            _ = try file.text()
            opening = .text
        } catch {
            opening = .trouble(error as? OutsideFile.Trouble ?? .unreadable)
        }
    }
}

extension OpenNoteAction {
    /// A link in a file outside the vault: the file beside it, else a note or
    /// file of the vault. A tap never makes a note, as one in the vault does.
    @MainActor func callAsFunction(link: String, from file: OutsideFile, in store: VaultStore) {
        let target = VaultStore.linkTarget(link)
        if let beside = file.linked(link) {
            let path = store.vault.path(holding: beside.url)
            if let path, path.hasSuffix(".md") {
                push(store.summary(at: path))
            } else if let path, FileRoute.opens(path) {
                route(FileRoute.of(path))
            } else if let grant = OutsideGrant(beside.url) {
                route(.outside(grant))
            }
        } else if store.resolve(link) != nil || TaskDates.iso.date(from: target) != nil {
            callAsFunction(link: link, in: store)
        } else if !target.isEmpty, let path = store.filePath(target) {
            if FileRoute.opens(path) { callAsFunction(link: link, in: store) } else if let found = OutsideGrant(store.vault.url(for: path)) { route(.outside(found)) }
        } else {
            Haptics.notify(.warning)
            if !target.isEmpty { IntentInbox.shared.notice = "There is no “\(target)” beside this file or in your vault" }
        }
    }
}

// MARK: PDF

struct OutsidePDF: UIViewRepresentable {
    let url: URL
    /// Goes up when the file changed on disk.
    let revision: Int

    final class Shown { var revision = 0 }

    func makeCoordinator() -> Shown { Shown() }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = Tokens.surfaceApp
        view.document = PDFDocument(url: url)
        for case let pages as UIScrollView in view.subviews { pages.bottomEdgeEffect.isHidden = true }
        context.coordinator.revision = revision
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        // Half written or gone: the one on screen stays.
        guard context.coordinator.revision != revision, let next = PDFDocument(url: url) else { return }
        context.coordinator.revision = revision
        let page = view.currentPage.flatMap { view.document?.index(for: $0) }
        view.document = next
        if let page, let same = next.page(at: min(page, next.pageCount - 1)) { view.go(to: same) }
    }
}

// MARK: Picture

struct OutsidePicture: View {
    let watch: OutsideWatch
    @State private var image: UIImage?
    @State private var failed = false

    /// More pixels than any screen shows at once: past it a photo only costs memory.
    private nonisolated static let largest: CGFloat = 3000

    private var isDrawing: Bool { watch.file.url.pathExtension.lowercased() == "svg" }

    var body: some View {
        if isDrawing {
            PageSource(watch: watch) { SandboxedPage(html: Self.page(drawing: $0)) }
        } else {
            ZStack {
                if let image {
                    Button(action: zoom) {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(maxWidth: image.size.width, maxHeight: image.size.height)
                            .clipShape(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous))
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel(watch.file.name)
                    .accessibilityHint("Shows it full screen")
                } else if failed {
                    EmptyState(title: "Kore can’t read this picture", icon: "Image", message: "Open it in its own app.")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, Tokens.space4)
            .task(id: watch.revision) {
                let url = watch.file.url
                let next = await Task.detached(priority: .userInitiated) { Self.read(url) }.value
                guard !Task.isCancelled else { return }
                // Half written by the app that saves it: the one shown stays.
                if let next { (image, failed) = (next, false) } else { failed = image == nil }
            }
        }
    }

    private nonisolated static func read(_ url: URL) -> UIImage? {
        guard let data = try? Data(contentsOf: url), let whole = UIImage(data: data) else { return nil }
        let long = max(whole.size.width, whole.size.height)
        guard long > largest else { return whole.preparingForDisplay() ?? whole }
        let scale = largest / long
        return whole.preparingThumbnail(of: CGSize(width: whole.size.width * scale, height: whole.size.height * scale)) ?? whole
    }

    private func zoom() {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        if let image, let view = window?.rootViewController?.view { ImageLightbox.present(image, from: view) }
    }

    private static func page(drawing source: String) -> String {
        "<meta name=viewport content='width=device-width'><style>body{margin:16px;min-height:calc(100vh - 32px);display:grid;place-items:center}svg{max-width:100%;height:auto}</style>" + source
    }
}

// MARK: Web page

struct OutsideWebPage: View {
    let watch: OutsideWatch
    let showsCode: Bool

    var body: some View {
        PageSource(watch: watch) { source in
            // The page stays under its code: scripts and scroll go on.
            SandboxedPage(html: source)
                .opacity(showsCode ? 0 : 1)
                .accessibilityHidden(showsCode)
            if showsCode {
                ScrollView([.vertical, .horizontal]) {
                    Text(source)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(Color(token: Tokens.text))
                        .textSelection(.enabled)
                        .padding(Tokens.space4)
                }
                .defaultScrollAnchor(.topLeading)
                .scrollEdgeEffectHidden(true, for: .bottom)
                .accessibilityIdentifier("outside-code")
            }
        }
    }
}

/// A page made of the file's text, made again when the file changes. Half
/// written or gone, the one on screen stays.
private struct PageSource<Page: View>: View {
    let watch: OutsideWatch
    @ViewBuilder let page: (String) -> Page
    @State private var read: (revision: Int, text: String)?

    var body: some View {
        ZStack {
            if let read { ZStack { page(read.text) }.id(read.revision) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: watch.revision) {
            let url = watch.file.url, revision = watch.revision
            let text = await Task.detached(priority: .userInitiated) { try? String(contentsOf: url, encoding: .utf8) }.value
            if !Task.isCancelled, let text { read = (revision, text) }
        }
    }
}

/// A page with its scripts on and every load off: it is read as a string
/// with no base URL, and a content rule blocks any request it makes.
private struct SandboxedPage: UIViewRepresentable {
    let html: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = Tokens.surfaceApp
        view.scrollView.bottomEdgeEffect.isHidden = true
        view.alpha = 0
        let html = html
        Task {
            // With no rules nothing is drawn: a page never loads unguarded.
            guard let rules = await WebSandbox.blockEveryLoad() else { return }
            view.configuration.userContentController.add(rules)
            view.loadHTMLString(html, baseURL: nil)
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    /// The page stays the page: a link it follows opens nowhere.
    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // The paper a page with no ground of its own expects.
            webView.backgroundColor = .white
            UIView.animate(withDuration: KoreTokensGen.Motion.fade) { webView.alpha = 1 }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.request.url?.absoluteString == "about:blank" ? .allow : .cancel
        }
    }
}
