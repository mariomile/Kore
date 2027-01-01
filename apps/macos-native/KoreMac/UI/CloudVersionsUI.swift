import AppKit
import SwiftUI

// Kore Cloud's pieces on the Mac: a version's text with what it changed, and Recently deleted (PR #1000, trash-list.tsx; spec
// /mnt/project-files/specs/kore-cloud-versions-trash.md, Mario 2026-12-13).
// Version history itself is VersionHistory.swift. The model is shared with
// the iPhone: Sync/CloudVersions.swift.

// MARK: Version text

/// A version's text, styled as the editor styles a note, read-only. At rest
/// what it changed is on its washes; under the hand its words are written, or
/// taken out, down to where the hand has come.
struct VersionText: NSViewRepresentable {
    let step: VersionStep
    /// Which step it is: another one is another text.
    let id: String
    let edge: Int?
    /// The note is private: nothing in its versions asks the web either.
    let isPrivate: Bool

    final class Coordinator {
        let styler = MacMarkdownStyler()
        let layout = MacEditorLayout()
        var shown: (id: String, edge: Int?)?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let text = MacNoteTextView(usingTextLayoutManager: true)
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.drawsBackground = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineFragmentPadding = 0
        text.selectedTextAttributes = [.backgroundColor: MacTokens.ns(.accentSoft)]
        context.coordinator.styler.titleFromFirstHeading = false
        context.coordinator.styler.drawsCards = false
        // What changed inside a page shows here, not its card.
        context.coordinator.styler.cardsPages = false
        text.textStorage?.delegate = context.coordinator.styler
        text.textLayoutManager?.delegate = context.coordinator.layout
        context.coordinator.layout.host = text
        text.setAccessibilityLabel("Earlier version")
        let scroll = NSScrollView()
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? MacNoteTextView, let storage = text.textStorage else { return }
        let old = context.coordinator.shown, styler = context.coordinator.styler
        guard old?.id != id || old?.edge != edge else { return }
        context.coordinator.shown = (id, edge)
        styler.isPrivateExcerpt = isPrivate
        styler.overlays = overlays
        if old?.id != id {
            let stood = scroll.contentView.bounds.origin
            text.string = step.diff.text
            text.layoutSubtreeIfNeeded()
            scroll.contentView.scroll(to: old == nil ? .zero : scroll.contentView.constrainBoundsRect(NSRect(origin: stood, size: scroll.contentView.bounds.size)).origin)
        } else if let changed = old?.edge.flatMap({ from in edge.map { step.changed(from: from, to: $0) } }) ?? step.changed(from: 0, to: (step.diff.text as NSString).length) {
            styler.restyle((storage.string as NSString).paragraphRange(for: changed), in: storage)
        }
        // What changes is in sight: on a long page it can be far below.
        if let start = step.start { bring(edge ?? start, in: text, scroll) }
    }

    private var overlays: [(range: NSRange, attributes: [NSAttributedString.Key: Any])] {
        guard let edge else {
            let added = MacTokens.calloutNS("success").withAlphaComponent(0.16), removed = MacTokens.calloutNS("failure").withAlphaComponent(0.14)
            return step.diff.added.map { ($0, [.backgroundColor: added]) }
                + step.diff.removed.map { ($0, [.backgroundColor: removed, .foregroundColor: MacTokens.ns(.textSecondary),
                                                .strikethroughStyle: NSUnderlineStyle.single.rawValue]) }
        }
        // Their room stays while the hand moves, or every line would jump.
        let words = step.words(at: edge), unseen: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.clear, .backgroundColor: NSColor.clear, .underlineColor: NSColor.clear, .strikethroughColor: NSColor.clear]
        return words.written.map { ($0, [.backgroundColor: MacTokens.ns(.accentSoft)]) } + (words.unwritten + words.gone).map { ($0, unseen) }
    }

    /// The line at `place` comes into sight, a third down the page, unless it is there.
    private func bring(_ place: Int, in text: MacNoteTextView, _ scroll: NSScrollView) {
        let length = (text.string as NSString).length
        guard length > 0, let line = text.glyphRect(for: NSRange(location: min(place, length - 1), length: 1)) else { return }
        let shown = scroll.contentView.bounds
        guard line.minY < shown.minY || line.maxY > shown.maxY - MacTokens.space6 else { return }
        let there = scroll.contentView.constrainBoundsRect(NSRect(x: 0, y: line.minY - shown.height / 3, width: shown.width, height: shown.height))
        scroll.contentView.scroll(to: there.origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}

// MARK: Recently deleted

extension MacSession {
    /// Kore Cloud keeps what was deleted, so there is a page to bring it back from.
    var hasRecentlyDeleted: Bool { cloud?.connected == true || VersionsDemo.on }
}

/// "Recently deleted" as a trash button in the vault footer, beside
/// Settings, only with Kore Cloud on.
struct SidebarTrashButton: View {
    @Environment(MacSession.self) private var session

    var body: some View {
        if session.hasRecentlyDeleted {
            StripButton(icon: "Trash", help: "Recently deleted", active: session.route == .trash) { session.go(.trash) }
                .accessibilityIdentifier("sidebar.trash")
        }
    }
}

/// Notes deleted on any device that Kore Cloud still keeps, by the day they
/// went, each brought back with one click.
struct TrashPage: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @State private var notes: [CloudKeptVersion] = []
    @State private var devices: [CloudDevice] = []
    @State private var state = LoadState.loading
    /// Why a note couldn't come back, on its own row.
    @State private var failures: [CloudKeptVersion.ID: String] = [:]
    private enum LoadState { case loading, loaded, failed }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                PageTitle("Recently deleted", count: notes.isEmpty ? nil : notes.count.formatted())
                Spacer(minLength: 0)
            }
            .clearsWindowControls()
            .padding(.leading, NotesTable.inset)
            .padding(.trailing, visibility.split ? MacTokens.space6 : PaneCorner.room(for: .trash))
            .frame(height: MacTokens.pageBar)
            if !notes.isEmpty {
                list
            } else {
                Group {
                    switch state {
                    case .loading: ProgressView().controlSize(.small)
                    case .loaded: EmptyState(icon: "Trash", title: "Nothing deleted", detail: "Notes you delete on any device stay here for 12 months.")
                    case .failed:
                        EmptyState(icon: "CloudOff", title: "Kore Cloud didn’t answer", detail: "So Kore can’t show your deleted notes right now.",
                                   action: ("Try again", { state = .loading; Task { await load() } }))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, MacTokens.pageBar)
            }
        }
        .task { await load() }
    }

    private var list: some View {
        PageScroll {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Kore Cloud keeps deleted notes for 12 months. Restore puts a note back in its folder and opens it. If the name is taken, it comes back with “(restored)” beside it.")
                    .font(MacTokens.row)
                    .foregroundStyle(MacTokens.textSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, MacTokens.space3)
                    .padding(.bottom, MacTokens.space2)
                ForEach(NoteVersions.byDay(notes)) { day in
                    Text(day.label)
                        .font(MacTokens.meta)
                        .foregroundStyle(MacTokens.textSecondary)
                        .padding(.horizontal, MacTokens.space3)
                        .padding(.top, MacTokens.space5)
                        .padding(.bottom, MacTokens.space1)
                    ForEach(day.notes) { note in
                        TrashRow(note: note, detail: detail(note), failure: failures[note.id]) { await restore(note) }
                    }
                }
            }
            // The rows' icons stand under the title, their tone reaches out of it.
            .padding(.leading, NotesTable.inset - MacTokens.space3)
            .padding(.trailing, MacTokens.space5)
            .padding(.bottom, MacTokens.space8)
        }
        .scrollIndicators(.never)
    }

    /// "Projects, deleted on your iPhone", "Deleted on this Mac", "Inbox, deleted by Claude".
    private func detail(_ note: CloudKeptVersion) -> String {
        let me = VersionsDemo.on ? VersionsDemo.me : VersionsSelf(session.cloud?.access)
        let how = ["deleted", NoteVersions.deleter(of: note, devices: devices, me: me).phrase].compactMap { $0 }.joined(separator: " ")
        let folder = (note.path as NSString).deletingLastPathComponent
        return folder.isEmpty ? how.capitalizedFirst : "\(folder), \(how)"
    }

    private func load() async {
        if VersionsDemo.on { notes = VersionsDemo.trash; devices = VersionsDemo.devices; state = .loaded; return }
        guard let client = session.cloud?.client else { state = .failed; return }
        do {
            async let found = client.trash()
            async let known = client.devices()
            notes = try await found
            devices = (try? await known)?.devices ?? []
            state = .loaded
        } catch {
            state = .failed
        }
    }

    /// Back at its own path, or `X (restored).md` beside it if the name is taken; then opened.
    private func restore(_ note: CloudKeptVersion) async {
        failures[note.id] = nil
        guard let client = session.cloud?.client else {
            failures[note.id] = "Couldn’t restore it: Kore Cloud isn’t connected."
            return
        }
        do {
            let kept = note.source != nil ? note : try await client.keptVersion(id: note.id)
            guard let source = kept.source else {
                failures[note.id] = "Couldn’t restore it: Kore Cloud no longer has its text."
                return
            }
            for attempt in 0..<NoteVersions.restoreAttempts {
                let path = NoteVersions.restoredPath(note.path, attempt: attempt)
                guard !FileManager.default.fileExists(atPath: store.vault.url(for: path).path) else { continue }
                _ = try store.vault.save(source, to: path, base: "")
                store.noteChangedOnDisk(path)
                notes.removeAll { $0.id == note.id }
                session.go(.note(path))
                return
            }
            failures[note.id] = "Couldn’t restore it: every name beside it is taken."
        } catch {
            failures[note.id] = "Couldn’t restore it: \(error.localizedDescription)"
        }
    }
}

private struct TrashRow: View {
    let note: CloudKeptVersion
    let detail: String
    let failure: String?
    let restore: () async -> Void
    @State private var hovering = false
    @State private var busy = false

    private var title: String { NoteNaming.stem(note.path) }

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: "Note", size: 16).foregroundStyle(MacTokens.textSecondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(MacTokens.font(MacTokens.textXs, .medium))
                    .foregroundStyle(MacTokens.text)
                Text(failure ?? detail)
                    .font(MacTokens.meta)
                    .foregroundStyle(failure == nil ? MacTokens.textSecondary : MacTokens.destructive)
                    .help(failure ?? "")
            }
            .lineLimit(1)
            Spacer(minLength: MacTokens.space2)
            Text(NoteVersions.date(note.replacedAt).map(NoteVersions.clock) ?? "")
                .font(MacTokens.meta)
                .monospacedDigit()
                .foregroundStyle(MacTokens.textSecondary)
            SettingsButton(title: "Restore", kind: .soft, working: busy) {
                busy = true
                Task { await restore(); busy = false }
            }
            .accessibilityLabel("Restore \(title)")
        }
        .padding(.leading, MacTokens.space3)
        .padding(.trailing, MacTokens.space2)
        .frame(height: MacTokens.rowDouble)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
            .fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
        .contentShape(Rectangle())
        .onPointer { hovering = $0 }
    }
}

// MARK: Demo (CI screenshots)

/// `-KoreDemoVersions`: Versions and Recently deleted with made-up Kore
/// Cloud answers, for the CI screenshots (the runner has no Kore Cloud).
enum VersionsDemo {
    static let on = ProcessInfo.processInfo.arguments.contains("-KoreDemoVersions")
    static let me = VersionsSelf(deviceID: "this-mac")
    static let devices = [
        CloudDevice(id: "this-mac", name: "Mario’s MacBook", kind: "mac", lastSeenAt: NoteVersions.iso(Date())),
        CloudDevice(id: "phone", name: "Mario’s iPhone", kind: "iphone", lastSeenAt: NoteVersions.iso(Date())),
    ]

    private static func ago(_ minutes: Double) -> String { NoteVersions.iso(Date().addingTimeInterval(-minutes * 60)) }

    private static func kept(_ id: Int, _ path: String, _ version: Int, author: String? = nil, device: String?, why: String? = nil, at: Double, source: String) -> CloudKeptVersion {
        CloudKeptVersion(id: id, path: path, version: version, author: author, device: device, why: why,
                         writtenAt: ago(at), replacedAt: ago(at - 5), deleted: false, source: source)
    }

    /// The note's text a few edits back: the iPhone's version lacks the
    /// note's last line and says one word differently than the Mac's before it.
    static func history(path: String, current: String) -> CloudNoteHistory {
        var lines = NoteVersions.lines(current)
        if let last = lines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { lines.remove(at: last) }
        let phone = lines.joined(separator: "\n") + "\n"
        if let i = lines.firstIndex(where: { $0.split(separator: " ").count > 4 && !$0.hasPrefix("#") && !$0.contains(":") }) {
            var words = lines[i].split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            words[min(2, words.count - 1)] = "simple"
            lines[i] = words.joined(separator: " ")
        }
        if let task = lines.lastIndex(where: { $0.contains("[ ]") }) { lines.remove(at: task) }
        let mac = lines.joined(separator: "\n") + "\n"
        let draft = lines.prefix(max(3, lines.count / 2)).joined(separator: "\n") + "\n"
        return CloudNoteHistory(
            live: CloudLiveVersion(version: 5, author: nil, device: "device:this-mac", why: nil, writtenAt: ago(4)),
            versions: [
                kept(41, path, 4, author: "Claude", device: nil, why: "Added the follow-up from today’s call", at: 38, source: phone + "\n"),
                kept(40, path, 3, device: "device:phone", at: 95, source: phone),
                kept(39, path, 2, device: "device:this-mac", at: 60 * 26, source: mac),
                // Over a year old: its date is as long as one gets.
                kept(38, path, 1, device: "device:phone", at: 60 * 24 * 400, source: draft),
            ])
    }

    static let trash = [
        CloudKeptVersion(id: 90, path: "Projects/Old roadmap.md", version: 7, author: nil, writtenAt: ago(60 * 30), replacedAt: ago(25), replacedByDevice: "device:phone", deleted: true),
        CloudKeptVersion(id: 91, path: "Inbox/Scratch.md", version: 2, author: nil, writtenAt: ago(60 * 40), replacedAt: ago(60 * 5), replacedBy: "Claude", deleted: true),
        CloudKeptVersion(id: 92, path: "Meeting notes.md", version: 3, author: nil, writtenAt: ago(60 * 80), replacedAt: ago(60 * 50), replacedByDevice: "device:this-mac", deleted: true),
    ]
}
