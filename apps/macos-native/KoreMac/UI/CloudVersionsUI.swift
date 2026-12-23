import AppKit
import SwiftUI

// Kore Cloud's pieces on the Mac: a version's text with what it changed, and Recently deleted (PR #1000, trash-list.tsx; spec
// /mnt/project-files/specs/kore-cloud-versions-trash.md, Mario 2026-12-13).
// Version history itself is VersionHistory.swift. The model is shared with
// the iPhone: Sync/CloudVersions.swift.

// MARK: Version text

/// The version's text, styled as the editor styles a note, read-only, with
/// the diff's washes drawn as rendering attributes (they outlive restyling).
struct VersionText: NSViewRepresentable {
    let diff: NoteVersions.Diff
    /// The note is private: nothing in its versions asks the web either.
    let isPrivate: Bool

    final class Coordinator {
        let styler = MacMarkdownStyler()
        let layout = MacEditorLayout()
        var shown: String?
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
        guard let text = scroll.documentView as? MacNoteTextView, context.coordinator.shown != diff.text else { return }
        context.coordinator.shown = diff.text
        context.coordinator.styler.isPrivateExcerpt = isPrivate
        let added = MacTokens.calloutNS("success").withAlphaComponent(0.16)
        let removed = MacTokens.calloutNS("failure").withAlphaComponent(0.14)
        context.coordinator.styler.overlays =
            diff.added.map { ($0, [.backgroundColor: added]) }
            + diff.removed.map { ($0, [.backgroundColor: removed, .foregroundColor: MacTokens.ns(.textSecondary),
                                       .strikethroughStyle: NSUnderlineStyle.single.rawValue]) }
        text.string = diff.text
        scroll.contentView.scroll(to: .zero)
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

/// Notes deleted on any device that Kore Cloud still keeps, newest first,
/// each brought back with one click.
struct TrashPage: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var notes: [CloudKeptVersion] = []
    @State private var devices: [CloudDevice] = []
    @State private var state = LoadState.loading
    @State private var failure: String?
    private enum LoadState { case loading, loaded, failed }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: MacTokens.space6) {
                VStack(alignment: .leading, spacing: MacTokens.space1) {
                    Text("Recently deleted")
                        .font(MacTokens.font(MacTokens.textSubject, .semibold))
                        .foregroundStyle(MacTokens.text)
                    Text("Notes deleted on any of your devices or by an agent. Kore Cloud keeps them for 12 months.")
                        .font(MacTokens.font(MacTokens.textSm))
                        .foregroundStyle(MacTokens.textMuted)
                }
                if let failure {
                    Text(failure).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.destructive)
                }
                if notes.isEmpty {
                    Text(state == .failed ? "Kore Cloud didn’t answer. Try again in a moment."
                         : state == .loading ? "Loading…" : "Nothing deleted. Notes deleted anywhere show up here.")
                        .font(MacTokens.font(MacTokens.textSm))
                        .foregroundStyle(MacTokens.textMuted)
                } else {
                    VStack(spacing: 2) {
                        ForEach(notes) { note in
                            TrashRow(note: note, detail: detail(note)) { await restore(note) }
                        }
                    }
                }
            }
            .frame(maxWidth: MacTokens.readingWidth, alignment: .leading)
            .padding(.horizontal, MacTokens.space8)
            .padding(.vertical, MacTokens.space10)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
        .navigationTitle("Recently deleted")
        .task { await load() }
    }

    /// "Projects · deleted on iPhone", "deleted on this Mac", "deleted by Claude".
    private func detail(_ note: CloudKeptVersion) -> String {
        let folder = (note.path as NSString).deletingLastPathComponent
        let me = VersionsDemo.on ? VersionsDemo.me : VersionsSelf(session.cloud?.access)
        let writer = NoteVersions.writer(author: note.replacedBy, device: note.replacedByDevice, devices: devices, me: me)
        let how: String = switch writer {
        case .agent(let name): "deleted by \(name)"
        case .device: "deleted on \(writer.label.replacingOccurrences(of: "This ", with: "this "))"
        case .unknown: "deleted"
        }
        return folder.isEmpty ? how.capitalizedFirst : "\(folder) · \(how)"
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
        failure = nil
        guard let client = session.cloud?.client else { return }
        do {
            let kept = note.source != nil ? note : try await client.keptVersion(id: note.id)
            guard let source = kept.source else { return }
            for attempt in 0..<NoteVersions.restoreAttempts {
                let path = NoteVersions.restoredPath(note.path, attempt: attempt)
                guard !FileManager.default.fileExists(atPath: store.vault.url(for: path).path) else { continue }
                _ = try store.vault.save(source, to: path, base: "")
                store.noteChangedOnDisk(path)
                notes.removeAll { $0.id == note.id }
                session.go(.note(path))
                return
            }
            failure = "Couldn’t restore \((note.path as NSString).lastPathComponent): every name beside it is taken."
        } catch {
            failure = "Couldn’t restore \((note.path as NSString).lastPathComponent): \(error.localizedDescription)"
        }
    }
}

private struct TrashRow: View {
    let note: CloudKeptVersion
    let detail: String
    let restore: () async -> Void
    @State private var hovering = false
    @State private var busy = false

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: "Note", size: 16)
                .foregroundStyle(MacTokens.textSecondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(MacTokens.surfaceHover))
            VStack(alignment: .leading, spacing: 1) {
                Text(((note.path as NSString).lastPathComponent as NSString).deletingPathExtension)
                    .font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(MacTokens.text)
                Text(detail)
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textMuted)
            }
            .lineLimit(1)
            Spacer(minLength: MacTokens.space2)
            if hovering || busy {
                Button {
                    busy = true
                    Task { await restore(); busy = false }
                } label: {
                    HStack(spacing: 6) {
                        KoreIcon(name: "Refresh", size: 16)
                        Text(busy ? "Restoring…" : "Restore").font(MacTokens.font(MacTokens.textSm, .medium))
                    }
                    .foregroundStyle(Color(nsColor: MacTokens.ns(.textOnAccent)))
                    .padding(.horizontal, 14).frame(height: 32)
                    .background(Capsule().fill(MacTokens.accentFill))
                }
                .buttonStyle(KorePress())
                .disabled(busy)
                .transition(.opacity)
            } else {
                Text(NoteVersions.date(note.replacedAt).map { RelativeDay.recency($0).capitalizedFirst } ?? "")
                    .font(MacTokens.font(MacTokens.textXs))
                    .monospacedDigit()
                    .foregroundStyle(MacTokens.textMuted)
            }
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(minHeight: 52)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
            .fill(hovering ? MacTokens.surfaceHover : .clear))
        .contentShape(Rectangle())
        .onPointer { hovering = $0 }
        .animation(MacTokens.fade, value: hovering)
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
                kept(38, path, 1, device: "device:phone", at: 60 * 27, source: draft),
            ])
    }

    static let trash = [
        CloudKeptVersion(id: 90, path: "Projects/Old roadmap.md", version: 7, author: nil, writtenAt: ago(60 * 30), replacedAt: ago(25), replacedByDevice: "device:phone", deleted: true),
        CloudKeptVersion(id: 91, path: "Inbox/Scratch.md", version: 2, author: nil, writtenAt: ago(60 * 40), replacedAt: ago(60 * 5), replacedBy: "Claude", deleted: true),
        CloudKeptVersion(id: 92, path: "Meeting notes.md", version: 3, author: nil, writtenAt: ago(60 * 80), replacedAt: ago(60 * 50), replacedByDevice: "device:this-mac", deleted: true),
    ]
}
