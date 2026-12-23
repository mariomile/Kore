import PDFKit
import SwiftUI
import WebKit

/// A vault file read as a page of its own (components/file-screen): a PDF in
/// PDFKit (zoom, search, selection), an HTML page sandboxed (its scripts run,
/// but it can load nothing and reach nothing; Page or Code), a picture.
/// The header: its title, its path, and a pill that hands it to the Mac's app.
struct FilePage: View {
    let path: String
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @State private var code = false
    /// The sandboxed page has drawn: until then its placeholder stands in.
    @State private var drawn = false

    private var kind: VaultFile.Kind { VaultFile.Kind(extension: (path as NSString).pathExtension) }
    private var url: URL { store.vault.url(for: path) }
    private var title: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: MacTokens.space3) {
                HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                    Text(title).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
                        .layoutPriority(1)
                    Text(path).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: MacTokens.space3)
                if kind == .web {
                    HStack(spacing: 4) {
                        KoreIcon(name: "Lock", size: 14)
                        Text("Sandboxed").font(MacTokens.font(MacTokens.text2xs))
                    }
                    .foregroundStyle(MacTokens.textMuted)
                    .help("Its scripts run apart from Kore: they can’t read your notes or post data anywhere.")
                    PillToggle(options: ["Page", "Code"], selected: code ? 1 : 0) { code = $0 == 1; drawn = false }
                }
                Button { NSWorkspace.shared.open(url) } label: {
                    HStack(spacing: 6) {
                        KoreIcon(name: "ExternalLink", size: 14).foregroundStyle(MacTokens.textMuted)
                        Text(kind == .web ? "Open in browser" : kind == .pdf ? "Open in Preview" : "Open")
                            .font(MacTokens.secondary)
                    }
                    .foregroundStyle(MacTokens.textSecondary)
                    .padding(.horizontal, MacTokens.space3)
                    .frame(height: 28)
                    .background(Capsule().fill(MacTokens.surfaceHover))
                }
                .buttonStyle(.korePlain)
                .fixedSize()
            }
            .padding(.leading, NotesTable.inset)
            // A lone pane's split button sits in this corner: its controls
            // stop the same gap before it as a note's do.
            .padding(.trailing, visibility.split ? 28 : PaneCorner.room(for: .file(path)))
            .frame(height: 56)
            Group {
                if !FileManager.default.fileExists(atPath: url.path) {
                    EmptyState(icon: "Paperclip", title: "This file isn't in the vault", detail: path)
                } else {
                    switch kind {
                    case .pdf: PDFViewer(url: url)
                    case .web:
                        if code {
                            HTMLSource(url: url)
                        } else {
                            SandboxedPage(url: url, drawn: $drawn)
                                .opacity(drawn ? 1 : 0)
                                .overlay { if !drawn { FilePlaceholder(name: (path as NSString).lastPathComponent) } }
                        }
                    case .image:
                        if let image = NSImage(contentsOf: url) {
                            Image(nsImage: image).resizable().scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .padding(MacTokens.space4)
                        }
                    default:
                        EmptyState(icon: "Paperclip", title: "Kore can't show this file", detail: "Open it in its own app.")
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MacTokens.surface)
            .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.border).allowsHitTesting(false))
            .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
            .padding(.leading, NotesTable.inset)
            .padding(.trailing, 28)
            .padding(.bottom, MacTokens.space6)
        }
    }
}

/// Two or three choices in a pill, the lit one raised (Page | Code).
struct PillToggle: View {
    let options: [String]
    let selected: Int
    let pick: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, label in
                Button { pick(i) } label: {
                    Text(label).font(MacTokens.secondary)
                        .foregroundStyle(i == selected ? MacTokens.text : MacTokens.textMuted)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Capsule().fill(i == selected ? MacTokens.surface : .clear)
                            .shadow(color: .black.opacity(i == selected ? 0.08 : 0), radius: 1, y: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.korePlain)
            }
        }
        .padding(2)
        .background(Capsule().fill(MacTokens.surfaceHover))
        .fixedSize()
    }
}

struct PDFViewer: NSViewRepresentable {
    let url: URL
    /// Goes up when the file changed on disk: it is read again, on the page
    /// that was showing.
    var revision = 0

    /// The file and the version of it in the view.
    final class Shown { var url: URL?, revision = 0 }

    func makeCoordinator() -> Shown { Shown() }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .clear
        view.document = PDFDocument(url: url)
        (context.coordinator.url, context.coordinator.revision) = (url, revision)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let shown = context.coordinator
        guard shown.url != url || shown.revision != revision else { return }
        // Half written or gone: the one on screen stays.
        guard let next = PDFDocument(url: url) else { return }
        let page = shown.url == url ? view.currentPage.flatMap { view.document?.index(for: $0) } : nil
        (shown.url, shown.revision) = (url, revision)
        view.document = next
        if let page, let same = next.page(at: min(page, next.pageCount - 1)) { view.go(to: same) }
    }
}

/// The page with its scripts on and every load off: it is read as a string
/// with no base URL, and a content rule blocks any request it makes.
struct SandboxedPage: NSViewRepresentable {
    let url: URL
    @Binding var drawn: Bool

    func makeCoordinator() -> Coordinator { Coordinator(drawn: $drawn) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.underPageBackgroundColor = .white
        let html = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        Task {
            // With no rules nothing is drawn: a page never loads unguarded.
            guard let rules = await WebSandbox.blockEveryLoad() else { return }
            view.configuration.userContentController.add(rules)
            view.loadHTMLString(html, baseURL: nil)
        }
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}

    /// The page stays the page: a link it follows opens nowhere.
    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var drawn: Bool
        init(drawn: Binding<Bool>) { _drawn = drawn }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            withAnimation(MacTokens.fade) { drawn = true }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.request.url?.absoluteString == "about:blank" ? .allow : .cancel
        }
    }
}

/// What stands in while a page draws: its name on the theme's surface,
/// never a white rectangle.
struct FilePlaceholder: View {
    let name: String

    var body: some View {
        VStack(spacing: MacTokens.space2) {
            KoreIcon(name: "Globe", size: 20).foregroundStyle(MacTokens.textMuted)
            Text(name).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MacTokens.surface)
    }
}

struct HTMLSource: View {
    let url: URL

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            Text((try? String(contentsOf: url, encoding: .utf8)) ?? "")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(MacTokens.text)
                .textSelection(.enabled)
                .padding(MacTokens.space4)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}
