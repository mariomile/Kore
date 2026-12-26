import SwiftUI
import UIKit

/// Leave to read and write one file that another app handed over: iOS takes
/// it back once nothing holds this.
final class OutsideGrant: Hashable {
    let file: OutsideFile
    /// The address as iOS gave it, which is the one the leave is on.
    private let given: URL
    private let granted: Bool
    /// Mail and chat apps hand over a copy, which iOS leaves in the app's own
    /// inbox: there is no original here to edit.
    let isCopy: Bool

    /// Nil for a file Kore has no page for.
    init?(_ url: URL) {
        let granted = url.startAccessingSecurityScopedResource()
        guard let file = OutsideFile(url) else {
            if granted { url.stopAccessingSecurityScopedResource() }
            return nil
        }
        (self.file, given, self.granted) = (file, url, granted)
        let home = URL(fileURLWithPath: NSHomeDirectory())
        isCopy = ["Documents/Inbox", "tmp/\(Bundle.main.bundleIdentifier ?? "")-Inbox"].contains {
            home.appendingPathComponent($0).asOnDisk.path == file.folder.path
        }
    }

    deinit { if granted { given.stopAccessingSecurityScopedResource() } }

    // Each time a file is opened it gets a page of its own.
    static func == (one: OutsideGrant, other: OutsideGrant) -> Bool { one === other }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    /// Where the file is, in the words of the Files app.
    var place: String {
        if isCopy { return "Copy" }
        return switch file.folder.lastPathComponent {
        case "File Provider Storage": "On My \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")"
        case "com~apple~CloudDocs": "iCloud Drive"
        default: FileManager.default.displayName(atPath: file.folder.path)
        }
    }
}

/// A file opened from Files or another app, where it is, until "Add to vault"
/// turns this same page into the copy's own.
struct OutsideScreen: View {
    let grant: OutsideGrant
    @Environment(VaultStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The copy's path in the vault.
    @State private var added: String?
    @State private var toast: String?
    @State private var watch: OutsideWatch?
    /// Its folder in the vault, for a file that is in it already.
    @State private var vaultFolder: String?

    var body: some View {
        ZStack {
            if let added {
                vaultPage(added).transition(.opacity)
            } else if let watch {
                OutsideFilePage(grant: grant, watch: watch, vaultFolder: vaultFolder, add: add)
            } else {
                Color(token: Tokens.surfaceApp)
            }
        }
        // Made once per page, not each time its view is: it holds the file open.
        .onAppear {
            guard watch == nil else { return }
            vaultFolder = store.vault.path(holding: grant.file.url).map(Vault.folder(of:))
            watch = OutsideWatch(grant.file)
        }
        .overlay(alignment: .bottom) {
            if let toast {
                GlassToast(text: toast, icon: "CheckCircle")
                    .task {
                        guard (try? await Task.sleep(for: .seconds(4))) != nil else { return }
                        withAnimation(.koreSnappy) { self.toast = nil }
                    }
            }
        }
    }

    @ViewBuilder private func vaultPage(_ path: String) -> some View {
        // Text Kore can't read went in as the file it is.
        if path.hasSuffix(".md") || grant.file.kind == .canvas {
            NoteDestination(note: store.summary(at: path))
        } else if let copy = OutsideGrant(store.vault.url(for: path)) {
            OutsideScreen(grant: copy)
        }
    }

    /// Puts a copy in `folder`. `holding` is what the page shows now, for
    /// words not saved yet and a file that is gone.
    private func add(to folder: String, holding: Data?) async {
        let file = grant.file
        do {
            let path = try await store.add(file, to: folder, holding: holding)
            Haptics.notify(.success)
            withAnimation(reduceMotion ? nil : .koreSmooth) {
                added = path
                toast = "Added to \(folder.isEmpty ? "your vault" : FolderTree.name(of: folder)). This is the copy."
            }
            // The copy iOS made to hand the file over has done its work.
            if grant.isCopy { try? FileManager.default.removeItem(at: file.url) }
        } catch {
            Operations.shared.fail("Couldn’t add “\(file.name)” to your vault", error.localizedDescription)
        }
    }
}

private struct OutsideFilePage: View {
    let grant: OutsideGrant
    let watch: OutsideWatch
    let vaultFolder: String?
    let add: (_ folder: String, _ holding: Data?) async -> Void
    @Environment(\.tabFront) private var tabFront
    @Environment(\.scenePhase) private var scenePhase
    @State private var chrome = NoteChromeModel()
    @State private var blocks = BlockSelectionModel.shared
    @State private var choosing = false
    @State private var adding = false
    @State private var showsCode = false
    @State private var onScreen = false
    /// The bar's middle, from the back button to •••.
    @State private var titleRoom: CGFloat?
    /// The file was here while this page was open: once it goes, the page
    /// keeps showing it.
    @State private var shown = false

    private var file: OutsideFile { watch.file }
    private var lost: Bool { watch.state == .gone && !shown }
    private var addable: Bool { vaultFolder == nil && !lost }
    /// Words are taken only where they can be saved: not in a copy iOS will
    /// throw away, a locked file or one that is gone.
    private var editable: Bool { watch.state == .writable && !grant.isCopy && !adding }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
            .overlay(alignment: .top) { TopEdgeFade(shown: file.kind == .note && chrome.scrolled) }
            .navigationTitle(file.name)
            .navigationBarBackButtonHidden(true)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { bar }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { titleRoom = max(0, $0 - 2 * OutsideBarTitle.side) }
            .sheet(isPresented: $choosing) { FolderPicker(current: nil, pick: addToVault) }
            .onAppear { onScreen = true }
            .onDisappear {
                onScreen = false
                offerAdding(false)
            }
            .onChange(of: onScreen && tabFront?.isFront != false && addable, initial: true) { _, offered in offerAdding(offered) }
            .onChange(of: watch.state, initial: true) { if watch.state != .gone { shown = true } }
            // iOS may not say when a file in another app's folder changes.
            .onChange(of: scenePhase) { if scenePhase == .active { watch.check() } }
    }

    @ViewBuilder private var content: some View {
        if lost {
            EmptyState(title: "This file was moved or deleted", icon: "Paperclip", message: file.name)
        } else {
            switch file.kind {
            case .note: OutsideNote(grant: grant, watch: watch, chrome: chrome, editable: editable)
            case .canvas: CanvasContent(path: file.path, outside: file, revision: watch.revision)
            case .pdf: OutsidePDF(url: file.url, revision: watch.revision).ignoresSafeArea(.container, edges: .bottom)
            case .image: OutsidePicture(watch: watch)
            case .web: OutsideWebPage(watch: watch, showsCode: showsCode).ignoresSafeArea(.container, edges: .bottom)
            }
        }
    }

    // MARK: Add to vault

    private func offerAdding(_ offered: Bool) {
        guard offered else { return BarVisibility.shared.takeBack(from: watch) }
        BarVisibility.shared.yield(to: PageButton(id: ObjectIdentifier(watch), title: "Add to vault", icon: "Plus", identifier: "outside-add",
                                                  fadesPage: file.kind == .note) { if !adding { choosing = true } })
    }

    private func addToVault(_ folder: String) {
        guard !adding else { return }
        adding = true
        // The words typed last go in the file and in its copy.
        chrome.saveNow()
        let holding = chrome.shownText().map { Data($0.utf8) } ?? (watch.state == .gone ? watch.contents() : nil)
        Task {
            await add(folder, holding)
            adding = false
        }
    }

    // MARK: Bar

    @ToolbarContentBuilder private var bar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { BackHistoryButton() }
        ToolbarItem(placement: .principal) {
            OutsideBarTitle(name: file.name, place: place, room: titleRoom)
        }
        if blocks.active {
            ToolbarItem(placement: .topBarTrailing) { BlockSelectionDone() }
        } else if !lost {
            ToolbarItem(placement: .topBarTrailing) { menu }
        }
    }

    private var place: String {
        if watch.state == .gone { return "File moved or deleted" }
        if let vaultFolder { return FolderTree.breadcrumb(vaultFolder) }
        return "\(grant.place) · \(watch.state == .readOnly ? "Read only" : "Not in your vault")"
    }

    private var menu: some View {
        Menu {
            if watch.state != .gone {
                Button {
                    chrome.saveNow()
                    NoteShare.show([file.url])
                } label: { MenuLabel("Share or open in…", icon: "Share") }
            }
            Button { UIPasteboard.general.string = file.name } label: { MenuLabel("Copy name", icon: "Copy") }
            if file.kind == .note {
                Button { chrome.find() } label: { MenuLabel("Find in note", icon: "Search") }
            } else if file.kind == .web {
                Button { showsCode.toggle() } label: { MenuLabel(showsCode ? "Show page" : "Show code", icon: showsCode ? "Globe" : "Code") }
            }
        } label: {
            KoreIcon(name: "MoreHorizontal").foregroundStyle(Color(token: Tokens.text))
        }
        .accessibilityLabel("File actions")
    }
}

/// The file's name over where it is, from the bar's left: a file has no
/// folder to climb to.
private struct OutsideBarTitle: View {
    let name: String
    let place: String
    let room: CGFloat?
    /// The bar's margin, a round button and the gap after it.
    static let side = Tokens.space4 + KoreLayout.target + Tokens.space3

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name)
                .font(Font.koreBar(.headline, .semibold))
                .foregroundStyle(Color(token: Tokens.text))
                .truncationMode(.middle)
            Text(place)
                .font(Font.koreBar(.secondary, .regular))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .contentTransition(.opacity)
        }
        .lineLimit(1)
        // The bar gives its middle only the width it asks for, and centres it.
        .frame(minWidth: 0, idealWidth: room, maxWidth: .infinity, minHeight: KoreLayout.target, alignment: .leading)
        .animation(.koreFade, value: place)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("outside-bar-title")
    }
}
