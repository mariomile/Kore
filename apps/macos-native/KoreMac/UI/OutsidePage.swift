import AppKit
import SwiftUI

/// The page of a file that is not in the vault, opened from Finder where it
/// is: its name, where it lives, and "Add to vault" on one line over the file
/// itself, all on one surface.
struct OutsidePage: View {
    /// From the disk's top.
    let path: String
    @Environment(\.pageVisibility) private var visibility
    @State private var watch: OutsideWatch?

    var body: some View {
        Group {
            if let watch {
                OutsideFilePage(watch: watch)
            } else if OutsideFile(path: path) == nil {
                EmptyState(icon: "Paperclip", title: "Kore can\u{2019}t show this file", detail: "Open it in its own app.")
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Made once per page, not each time its view is: it holds the file open.
        .onAppear { if watch == nil { watch = OutsideFile(path: path).map(OutsideWatch.init) } }
        // A network folder tells nobody of a change: look again on the way back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in watch?.check() }
    }
}

private struct OutsideFilePage: View {
    let watch: OutsideWatch
    @Environment(MacSession.self) private var session
    @State private var showsCode = false
    @State private var handle = EditorHandle()
    /// The file was here while this page was open: once it goes, the page
    /// keeps showing it.
    @State private var shown = false

    private var file: OutsideFile { watch.file }

    var body: some View {
        let lost = watch.state == .gone && !shown
        VStack(spacing: 0) {
            OutsideHeader(watch: watch, lost: lost, showsCode: $showsCode) { folder in
                // The words typed last go in the file and in its copy.
                handle.flush()
                let holding = handle.session?.textView.map { Data($0.string.utf8) } ?? (watch.state == .gone ? watch.contents() : nil)
                Task { await session.addToVault(file, in: folder, holding: holding) }
            }
            .padding(.bottom, file.kind == .note ? 0 : MacTokens.space2)
            if lost {
                EmptyState(icon: "Paperclip", title: "This file was moved or deleted", detail: file.url.path)
                    .frame(maxHeight: .infinity)
            } else {
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // A board has its own ground: its header stands on the same one.
        .background(file.kind == .canvas ? MacTokens.surfaceApp : .clear)
        .navigationTitle(file.name)
        .onChange(of: watch.state, initial: true) { if watch.state != .gone { shown = true } }
    }

    @ViewBuilder private var content: some View {
        switch file.kind {
        case .note:
            OutsideNote(watch: watch, handle: handle).pageFade()
        case .canvas:
            CanvasPage(path: file.path, outside: file, editable: watch.state != .readOnly, revision: watch.revision)
        case .pdf:
            PDFViewer(url: file.url, revision: watch.revision).pageFade()
        case .image:
            OutsidePicture(watch: watch)
        case .web:
            OutsideWebPage(watch: watch, showsCode: showsCode && watch.state != .gone)
                .padding([.horizontal, .bottom], MacTokens.space4)
        }
    }
}

private extension View {
    /// What scrolls under the header goes out softly, with no line there.
    func pageFade() -> some View {
        overlay(alignment: .top) {
            LinearGradient(colors: [MacTokens.surface, MacTokens.surface.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 14)
                .allowsHitTesting(false)
        }
    }
}

// MARK: The files

private struct OutsidePicture: View {
    let watch: OutsideWatch
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(maxWidth: image.size.width, maxHeight: image.size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(MacTokens.border).allowsHitTesting(false))
                    .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
                    .accessibilityLabel(watch.file.name)
            } else if failed {
                EmptyState(icon: "Image", title: "Kore can\u{2019}t read this picture", detail: "Open it in its own app.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding([.horizontal, .bottom], MacTokens.space6)
        .task(id: watch.revision) {
            let url = watch.file.url
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            guard !Task.isCancelled else { return }
            // Half written by the app that saves it: the one shown stays.
            if let next = data.flatMap(NSImage.init(data:)) { (image, failed) = (next, false) } else { failed = image == nil }
        }
    }
}

private struct OutsideWebPage: View {
    let watch: OutsideWatch
    let showsCode: Bool
    /// The page has drawn: until then its placeholder stands in.
    @State private var drawn = false

    var body: some View {
        ZStack {
            // The page stays under its code: scripts and scroll go on.
            SandboxedPage(url: watch.file.url, drawn: $drawn)
                .id(watch.revision)
                .opacity(drawn && !showsCode ? 1 : 0)
            if showsCode {
                HTMLSource(url: watch.file.url).id(watch.revision)
            } else if !drawn {
                FilePlaceholder(name: watch.file.name)
            }
        }
        .background(MacTokens.surface)
        .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.border).allowsHitTesting(false))
    }
}

// MARK: The note

/// A Markdown or text file edited in place with the vault's editor. No
/// backlinks and no history: those are the vault's.
private struct OutsideNote: View {
    let watch: OutsideWatch
    let handle: EditorHandle
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var opening: Opening?
    @State private var outline = OutlineText()

    /// What the file said as the page opened it.
    private enum Opening: Equatable {
        case text(opensWithTitle: Bool)
        case trouble(OutsideFile.Trouble)
    }

    private var file: OutsideFile { watch.file }

    var body: some View {
        ZStack {
            switch opening {
            case .text(let opensWithTitle): editor(opensWithTitle)
            case .trouble(let trouble): notice(trouble)
            case nil: Color.clear
            }
        }
        .onAppear { if opening == nil { read() } }
        .onChange(of: watch.revision) {
            if case .text = opening { handle.checkDisk() } else { read() }
        }
    }

    private func editor(_ opensWithTitle: Bool) -> some View {
        let properties = OutsideProperties(path: file.path, editable: watch.state != .readOnly).environment(session).environment(store)
        return MacEditor(path: file.path, vault: store.vault, outside: file, editable: watch.state != .readOnly,
                         header: opensWithTitle ? AnyView(EmptyView()) : AnyView(properties),
                         titleAccessory: opensWithTitle ? AnyView(properties) : nil,
                         onLink: { session.openLink($0, from: file) },
                         onText: { text in
                             session.setLive(file.path, text, handle)
                             // Not during the view update that loads the note (SwiftUI drops it).
                             if text != outline.text { DispatchQueue.main.async { outline.text = text } }
                             let next = Opening.text(opensWithTitle: NotePage.opensWithHeading(text))
                             if next != opening { opening = next }
                         },
                         handle: handle,
                         types: store.types,
                         onCreated: { store.noteChangedOnDisk($0) })
            .overlay(alignment: .bottom) {
                if NoteClashes.shared.open.contains(file.path) {
                    ClashBanner { handle.resolveClash($0) }
                }
            }
            .animation(MacTokens.snappy, value: NoteClashes.shared.open.contains(file.path))
            .overlay(alignment: .trailing) {
                OutlineFromText(outline: outline, path: file.path, title: nil).padding(.trailing, MacTokens.space1)
            }
    }

    private func notice(_ trouble: OutsideFile.Trouble) -> some View {
        switch trouble {
        case .missing: EmptyState(icon: "Paperclip", title: "This file was moved or deleted", detail: file.url.path)
        case .unreadable: EmptyState(icon: "Note", title: "Kore can\u{2019}t read this file", detail: "It isn\u{2019}t text, or this Mac doesn\u{2019}t let Kore open it.")
        case .tooLong: EmptyState(icon: "Note", title: "This file is too long to open here", detail: "Kore opens text files up to 5 MB.")
        }
    }

    private func read() {
        do {
            opening = .text(opensWithTitle: NotePage.opensWithHeading(try file.text()))
        } catch {
            opening = .trouble(error as? OutsideFile.Trouble ?? .unreadable)
        }
    }
}

/// The file's own properties, when it has any. Its tags come from its text:
/// the vault's list has never seen it.
private struct OutsideProperties: View {
    let path: String
    let editable: Bool
    @Environment(MacSession.self) private var session

    var body: some View {
        if session.livePath == path, !session.liveHead.isEmpty {
            NoteProperties(path: path, text: session.liveHead, reveal: false, holdsRoom: false, ownTags: tags)
                .disabled(!editable)
        }
    }

    private var tags: [String] {
        NoteText.frontmatterValues(session.liveHead).first { $0.key == "tags" }?.value.items.filter { !$0.isEmpty } ?? []
    }
}
