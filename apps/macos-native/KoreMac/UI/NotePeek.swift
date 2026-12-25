import AppKit
import SwiftUI

/// Force click a `[[link]]` (Mac signature interactions; Mario 2026-12-20,
/// Native UX pass): the note it names opens beside the link in a peek you
/// can write in, saved as you type like any editor. ⌘↩ or the split button
/// docks it in a split beside the page; the arrow opens it in place. Esc or
/// a click away closes it. Resting the pointer on a link still shows the
/// read-only `LinkPeek`.
@MainActor
final class NotePeek: NSObject, NSPopoverDelegate {
    static let shared = NotePeek()
    private var popover: NSPopover?
    private var anchor: NSView?
    private var keys: Any?
    /// The page the peek shows.
    private var shown: MacRoute?

    static let size = CGSize(width: 520, height: 420)

    /// Opens `target` beside `rect` (the link's glyphs in `view`). A link to
    /// a file that is not a note, which has no editor, opens as a click would.
    func show(_ target: String, at rect: NSRect, in view: NSView) {
        guard let session = MacSession.current, let store = session.store,
              let window = view.window, let content = window.contentView else { return }
        guard let path = Self.path(of: target, in: session, store: store) else {
            session.openLink(target)
            return
        }
        LinkPeek.shared.close()
        popover?.close()
        let route = MacRoute.note(path)
        shown = route
        let card = NotePeekCard(path: path,
                                open: { [weak self] in self?.leave { session.go(route) } },
                                dock: { [weak self] in self?.dock() },
                                follow: { [weak self] link in self?.leave { session.openLink(link) } })
            .environment(session)
            .environment(store)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentSize = Self.size
        popover.contentViewController = NSHostingController(rootView: card)
        self.popover = popover
        // A stand-in over the link in the window's own content view, as `LinkPeek` anchors.
        let anchor = self.anchor ?? NSView()
        if anchor.superview !== content { anchor.removeFromSuperview(); content.addSubview(anchor) }
        anchor.frame = content.convert(view.convert(rect, to: nil), from: nil)
        self.anchor = anchor
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        // The keys go to the peek's editor at once: it is for writing in.
        popover.contentViewController?.view.window?.makeKey()
        watchKeys()
    }

    var isOpen: Bool { popover?.isShown == true }

    func close() { popover?.performClose(nil) }

    /// ⌘↩: the peeked note in a split beside the page (or the pane already showing it).
    func dock() {
        guard let shown else { return }
        leave { MacSession.current?.openToTheRight(shown) }
    }

    /// Closes the peek, then does what took the note somewhere else.
    private func leave(_ then: @escaping () -> Void) {
        close()
        DispatchQueue.main.async(execute: then)
    }

    /// The note a link names: an existing note, a day's note, or the note a
    /// click would make for a name nothing goes by yet. Nil for a file link.
    private static func path(of target: String, in session: MacSession, store: VaultStore) -> String? {
        let bare = MacSession.linkName(target).bare
        guard !bare.isEmpty else { return nil }
        if let day = MacSession.dayFormatter.date(from: bare) { return store.daily.path(for: day) }
        let ext = (bare as NSString).pathExtension.lowercased()
        if ext == "pdf" { return nil } // Resolve files, including missing PDFs, through openLink.
        if !ext.isEmpty, ext != "md", store.vault.attachmentURL(bare) != nil { return nil }
        return (session.linkedNote(bare) ?? store.createLinkedNote(bare))?.path
    }

    /// ⌘↩ docks and Esc closes while the peek is up.
    private func watchKeys() {
        if let keys { NSEvent.removeMonitor(keys) }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.popover?.isShown == true else { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            // Esc closes the peek, as Quick Look's does (inside it, Esc would select the block).
            if flags.isEmpty, event.keyCode == 53 { self.close(); return nil }
            // Return or the keypad's Enter, wherever the keys are while the peek is up.
            guard flags == .command, event.keyCode == 36 || event.keyCode == 76 else { return event }
            self.dock()
            return nil
        }
    }

    func popoverDidClose(_ notification: Notification) {
        // The peek this one took the place of closes after it has opened.
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        shown = nil
        popover = nil
    }
}

/// The peek: where the note lives and the two ways to take it further, over
/// the note's own live editor.
private struct NotePeekCard: View {
    let path: String
    let open: () -> Void
    let dock: () -> Void
    let follow: (String) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var handle = EditorHandle()

    private var folder: String { (path as NSString).deletingLastPathComponent }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: MacTokens.space1) {
                KoreIcon(name: folder.isEmpty ? "Note" : "Folder", size: 14).foregroundStyle(MacTokens.textMuted)
                Text(folder.isEmpty ? "Note" : folder.replacingOccurrences(of: "/", with: " › "))
                    .font(MacTokens.meta)
                    .foregroundStyle(MacTokens.textMuted)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: MacTokens.space2)
                RoundIconButton(icon: "SplitRight", help: "Open in split  ⌘↩", action: dock)
                    .accessibilityLabel("Open in split")
                RoundIconButton(icon: "PopOut", help: "Open", action: open)
                    .accessibilityLabel("Open note")
            }
            .padding(.leading, MacTokens.space4)
            .padding(.trailing, MacTokens.space2)
            .frame(height: MacTokens.space10)
            MacEditor(path: path, vault: store.vault, focus: true, header: EmptyView(),
                      onLink: follow,
                      onSaved: { store.didSave(path: path, text: $0) },
                      handle: handle,
                      types: store.types,
                      onCreated: { store.noteChangedOnDisk($0) })
                .modifier(AsksWhichVersion(path: path, title: store.note(at: path)?.displayTitle ?? NoteNaming.stem(path), handle: handle, host: .peek))
        }
        // The note moved or was deleted under it: this editor was of its old path.
        .onChange(of: session.departures) { before, now in
            let page = MacRoute.note(path)
            if page.after(now.dropFirst(before.count)) != page { NotePeek.shared.close() }
        }
        .panelWidth(NotePeek.size.width).frame(height: NotePeek.size.height)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("note.peek")
    }
}
