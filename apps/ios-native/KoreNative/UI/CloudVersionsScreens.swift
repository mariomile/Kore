import SwiftUI
import UIKit

// Kore Cloud's Versions and Recently deleted on the iPhone, as Tauri's
// iPhone draws them (Kore PR 1000, spec bench/spec/kore-cloud-versions-trash.md).
// The model is shared with the Mac in Sync/CloudVersions.swift.

/// An earlier version shown in the note's page.
struct VersionPreview: Equatable {
    let entry: NoteVersionEntry
    /// The version before it, to mark what it changed; nil for the oldest.
    let previous: String?

    static func == (a: Self, b: Self) -> Bool { a.entry.id == b.entry.id }
}

// MARK: Versions sheet

/// The note's ••• › Versions: every kept text by day, the current one on top
/// as "Now". Picking an older one closes the sheet and shows it in the page.
struct NoteVersionsSheet: View {
    let path: String
    let pick: (VersionPreview) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [NoteVersionEntry] = []
    @State private var state = LoadState.loading
    private enum LoadState { case loading, loaded, failed }

    var body: some View {
        KoreSheet(title: "Version history") {
            VStack(alignment: .leading, spacing: Tokens.space6) {
                ForEach(NoteVersions.byDay(entries)) { day in
                    KoreSection(label: day.label) {
                        ForEach(day.entries) { entry in
                            Button { choose(entry) } label: { VersionRow(entry: entry) }
                                .buttonStyle(KorePressStyle())
                        }
                    }
                }
                if !entries.isEmpty {
                    Text(NoteVersions.promise)
                        .font(.kore(.secondary))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .padding(.horizontal, KoreLayout.cardContent)
                } else {
                    switch state {
                    case .loading: ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                    case .failed: EmptyState(title: "Kore Cloud didn’t answer", icon: "CloudOff", message: "The version history is back once it does.")
                    case .loaded: EmptyState(title: "No versions yet", icon: "History", message: "Each change you make is kept here as Kore Cloud syncs it.")
                    }
                }
            }
        }
        .task { await load() }
    }

    private func choose(_ entry: NoteVersionEntry) {
        Haptics.selection()
        dismiss()
        guard !entry.isCurrent, let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let previous = index + 1 < entries.count ? entries[index + 1].source : nil
        pick(VersionPreview(entry: entry, previous: previous))
    }

    private func load() async {
        let current = (try? store.vault.read(path)) ?? ""
        if VersionsDemo.on {
            entries = NoteVersions.timeline(history: VersionsDemo.history(current: current), current: current,
                                            devices: VersionsDemo.devices, me: VersionsDemo.me)
            state = .loaded
            return
        }
        guard let client = cloud.client else { state = .failed; return }
        do {
            async let history = client.history(path: path)
            async let devices = client.devices()
            let (found, known) = try await (history, (try? devices)?.devices ?? [])
            let me = VersionsSelf(cloud.access)
            entries = await Task.detached(priority: .userInitiated) {
                NoteVersions.timeline(history: found, current: current, devices: known, me: me)
            }.value
            state = .loaded
        } catch {
            if !Task.isCancelled { state = .failed }
        }
    }
}

private struct VersionRow: View {
    let entry: NoteVersionEntry

    var body: some View {
        HStack(spacing: Tokens.space3) {
            VersionWriterTile(writer: entry.writer)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.writer.label)
                    .font(.kore(.row, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                Text(entry.summary)
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
            }
            .lineLimit(1)
            Spacer(minLength: Tokens.space2)
            Text(entry.isCurrent ? "Now" : NoteVersions.clock(entry.date))
                .font(.kore(.secondary))
                .monospacedDigit()
                .foregroundStyle(Color(token: Tokens.textMuted))
        }
        .frame(maxWidth: .infinity, minHeight: KoreLayout.rowDouble, alignment: .leading)
        .padding(.horizontal, Tokens.rowPadding)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Who wrote a version: an agent's real logo, or the device's kind.
struct VersionWriterTile: View {
    let writer: VersionWriter
    var size: CGFloat = 36

    var body: some View {
        switch writer {
        case .agent(let name):
            AgentTile(agent: name.lowercased(), size: size).clipShape(Circle())
        case .device(_, let kind, _):
            tile(kind == "mac" ? "Sym-laptop" : kind == "ipad" ? "Sym-tablet" : "Sym-smartphone")
        case .unknown:
            tile("Cloud")
        }
    }

    private func tile(_ icon: String) -> some View {
        KoreIcon(name: icon, size: 18)
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .frame(width: size, height: size)
            .background(Circle().fill(Color(token: Tokens.surfaceActive)))
            .accessibilityHidden(true)
    }
}

// MARK: Preview in the note's page

/// An earlier version over the note's page: its text as the page styles it,
/// added words on a soft green wash, removed ones struck on soft red, and a
/// bottom glass card with Back to current and Restore. Read-only: restoring
/// writes it as a new version, so the text it replaces is kept too.
struct NoteVersionOverlay: View {
    let path: String
    let preview: VersionPreview
    /// The note is private now.
    let isPrivate: Bool
    let back: () -> Void
    /// Writes the version as the note's text, as a typed edit.
    let restore: (String) -> Void
    @Environment(KoreCloudSync.self) private var cloud
    @State private var restoring = false

    var body: some View {
        VersionText(diff: diff, isPrivate: isPrivate || [preview.entry.source, preview.previous ?? ""].contains(where: NoteText.isPrivate))
            .background(Color(token: Tokens.surfaceApp))
            .safeAreaInset(edge: .bottom, spacing: 0) { card }
            .accessibilityLabel("Version of \(NoteVersions.moment(preview.entry)) by \(preview.entry.writer.label)")
    }

    private var diff: NoteVersions.Diff {
        NoteVersions.diff(before: preview.previous.map { String(NoteText.splitFrontmatter($0).1) },
                          after: String(NoteText.splitFrontmatter(preview.entry.source).1))
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            (Text("Version of ").foregroundStyle(Color(token: Tokens.textMuted))
             + Text(NoteVersions.moment(preview.entry)).font(.kore(.control, .semibold)).foregroundStyle(Color(token: Tokens.text))
             + Text(" · \(preview.entry.writer.label)").foregroundStyle(Color(token: Tokens.textMuted)))
                .font(.kore(.control))
                .lineLimit(1)
                .padding(.horizontal, Tokens.space1)
            HStack(spacing: Tokens.space2) {
                KorePill(title: "Back to current", kind: .soft, fullWidth: true) {
                    Haptics.selection()
                    back()
                }
                Button {
                    restoring = true
                    Task {
                        if !VersionsDemo.on {
                            await cloud.noteReason(path, why: NoteVersions.restoreReason(preview.entry))
                        }
                        restore(preview.entry.source)
                        Haptics.notify(.success)
                        back()
                    }
                } label: {
                    HStack(spacing: 6) {
                        KoreIcon(name: "Refresh", size: 18)
                        Text(restoring ? "Restoring…" : "Restore").font(.kore(.control, .semibold))
                    }
                    .foregroundStyle(Color(token: Tokens.textOnAccent))
                    .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                    .background(Capsule().fill(Color(token: Tokens.accentFill)))
                }
                .buttonStyle(PressScaleStyle())
                .disabled(restoring)
            }
        }
        .padding(Tokens.space3)
        .glassEffect(.regular, in: .rect(cornerRadius: Tokens.radius2xl + Tokens.space3))
        .padding(.horizontal, Tokens.screenMargin)
        .padding(.bottom, KoreTabBar.clearance - Tokens.space4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Earlier version")
    }
}

/// The version's text, styled as the editor styles a note, read-only, with
/// the diff's washes on top of the styling.
private struct VersionText: UIViewRepresentable {
    let diff: NoteVersions.Diff
    /// Nothing in a private note's versions asks the web either.
    let isPrivate: Bool

    final class Coordinator {
        let styler = MarkdownStyler()
        /// Draws the page's own markers (task boxes, bullets, cards).
        let layout = EditorLayout()
        var shown: String?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: true)
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        // The editor's own gutter, so the version sits where the note did.
        view.textContainerInset = UIEdgeInsets(top: Tokens.space2, left: Tokens.space4 - 5, bottom: 200, right: Tokens.space4 - 5)
        context.coordinator.layout.host = view
        view.textLayoutManager?.delegate = context.coordinator.layout
        context.coordinator.styler.contentWidth = UIScreen.main.bounds.width - 2 * (Tokens.space4 - 5) - 2 * view.textContainer.lineFragmentPadding
        view.alwaysBounceVertical = true
        view.accessibilityLabel = "Earlier version"
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        guard context.coordinator.shown != diff.text else { return }
        context.coordinator.shown = diff.text
        let styler = context.coordinator.styler
        styler.previewsAllowed = !isPrivate
        styler.overlays = diff.added.map { ($0, [.backgroundColor: Tokens.success.withAlphaComponent(0.16)]) }
            + diff.removed.map { ($0, [
                .backgroundColor: Tokens.destructive.withAlphaComponent(0.14),
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                .foregroundColor: Tokens.textSecondary,
            ]) }
        let storage = view.textStorage
        storage.beginEditing()
        storage.setAttributedString(NSAttributedString(string: diff.text, attributes: styler.baseAttributes))
        styler.restyleAll(storage)
        storage.endEditing()
        view.setContentOffset(.zero, animated: false)
    }
}

// MARK: Recently deleted

/// Notes deleted on any device or by an agent that Kore Cloud still keeps,
/// newest first. Restore brings one back at its own path, or beside it as
/// `X (restored).md` when the name is taken, then opens it.
struct RecentlyDeletedScreen: View {
    @Environment(VaultStore.self) private var store
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(\.openNote) private var openNote
    @State private var notes: [CloudKeptVersion] = []
    @State private var devices: [CloudDevice] = []
    @State private var state = LoadState.loading
    /// Why a note couldn’t come back, on its own row.
    @State private var failures: [CloudKeptVersion.ID: String] = [:]
    private enum LoadState { case loading, loaded, failed }

    var body: some View {
        KorePage(intro: notes.isEmpty ? nil : "Kore Cloud keeps deleted notes for 12 months. Restore puts a note back and opens it.") {
            ForEach(NoteVersions.byDay(notes)) { day in
                KoreSection(label: day.label) {
                    ForEach(day.notes) { note in
                        DeletedRow(note: note, detail: detail(note), failure: failures[note.id]) { await restore(note) }
                    }
                }
            }
        }
        .overlay {
            if notes.isEmpty {
                switch state {
                case .loading: ProgressView()
                case .failed: EmptyState(title: "Kore Cloud didn’t answer", icon: "CloudOff", message: "So Kore can’t show your deleted notes right now.",
                                                 action: ("Try again", { state = .loading; Task { await load() } }))
                case .loaded: EmptyState(title: "Nothing deleted", icon: "Trash", message: "Notes you delete on any device stay here for 12 months.")
                }
            }
        }
        .koreCollectionTitle("Recently deleted", count: notes.count, withBack: true)
        .task { await load() }
    }

    /// "Projects, 5:10pm, this iPhone", "Inbox, 12:35pm, by Claude".
    private func detail(_ note: CloudKeptVersion) -> String {
        let folder = (note.path as NSString).deletingLastPathComponent
        let time = NoteVersions.date(note.replacedAt).map(NoteVersions.clock)
        let deleter = NoteVersions.deleter(of: note, devices: devices, me: VersionsDemo.on ? VersionsDemo.me : VersionsSelf(cloud.access))
        let who: String? = switch deleter {
        case .agent(let name): "by \(name)"
        case .device: deleter.label.replacingOccurrences(of: "This ", with: "this ")
        case .unknown: nil
        }
        let words = [folder.isEmpty ? nil : folder, time, who].compactMap { $0 }.joined(separator: ", ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    private func load() async {
        if VersionsDemo.on { notes = VersionsDemo.trash; devices = VersionsDemo.devices; state = .loaded; return }
        guard let client = cloud.client else { state = .failed; return }
        do {
            async let found = client.trash()
            async let known = client.devices()
            notes = try await found
            devices = (try? await known)?.devices ?? []
            state = .loaded
        } catch {
            if !Task.isCancelled { state = .failed }
        }
    }

    private func restore(_ note: CloudKeptVersion) async {
        failures[note.id] = nil
        let name = (note.path as NSString).lastPathComponent
        do {
            let kept: CloudKeptVersion
            if note.source != nil { kept = note }
            else if VersionsDemo.on { kept = CloudKeptVersion(id: note.id, path: note.path, version: note.version, author: nil, writtenAt: note.writtenAt, replacedAt: note.replacedAt, deleted: true, source: "# \((name as NSString).deletingPathExtension)\n\nRestored from Kore Cloud.\n") }
            else if let client = cloud.client { kept = try await client.keptVersion(id: note.id) }
            else {
                failures[note.id] = "Couldn’t restore it: Kore Cloud isn’t connected."
                return
            }
            guard let source = kept.source else {
                failures[note.id] = "Couldn’t restore it: Kore Cloud no longer has its text."
                return
            }
            for attempt in 0..<NoteVersions.restoreAttempts {
                let path = NoteVersions.restoredPath(note.path, attempt: attempt)
                guard !store.exists(path) else { continue }
                let restored = try await store.restoreNote(source, to: path)
                Haptics.notify(.success)
                withAnimation(.koreSnappy) { notes.removeAll { $0.id == note.id } }
                openNote(restored)
                return
            }
            failures[note.id] = "Couldn’t restore it: every name beside it is taken."
        } catch {
            failures[note.id] = "Couldn’t restore it: \(error.localizedDescription)"
        }
    }
}

private struct DeletedRow: View {
    let note: CloudKeptVersion
    let detail: String
    let failure: String?
    let restore: () async -> Void
    @State private var busy = false

    private var title: String { NoteNaming.stem(note.path) }

    var body: some View {
        HStack(spacing: KoreLayout.glyphGap) {
            KoreGlyph(name: "Note")
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.kore(.row, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                // A reason is read whole; where and when fits its line.
                Text(failure ?? detail)
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: failure == nil ? Tokens.textSecondary : Tokens.destructive))
                    .lineLimit(failure == nil ? 1 : 3)
            }
            Spacer(minLength: Tokens.space2)
            KorePill(title: "Restore", kind: .soft, compact: true, busy: busy) {
                busy = true
                Task { await restore(); busy = false }
            }
            .accessibilityLabel("Restore \(title)")
        }
        .padding(.vertical, failure == nil ? 0 : Tokens.space2)
        .frame(minHeight: KoreLayout.rowDouble)
        .padding(.horizontal, Tokens.rowPadding)
    }
}

// MARK: Demo (screenshots)

/// `-KoreDemoVersions`: Versions and Recently deleted with made-up Kore Cloud
/// answers, for screenshots on a simulator with no Kore Cloud.
enum VersionsDemo {
    static let on = ProcessInfo.processInfo.arguments.contains("-KoreDemoVersions")
    static let me = VersionsSelf(deviceID: "this-phone")
    static let devices = [
        CloudDevice(id: "this-phone", name: "Mario’s iPhone", kind: "iphone", lastSeenAt: NoteVersions.iso(Date())),
        CloudDevice(id: "ipad", name: "Mario’s iPad", kind: "ipad", lastSeenAt: NoteVersions.iso(Date())),
    ]

    private static func ago(_ minutes: Double) -> String { NoteVersions.iso(Date().addingTimeInterval(-minutes * 60)) }

    private static func kept(_ id: Int, _ version: Int, author: String? = nil, device: String?, why: String? = nil, at: Double, source: String) -> CloudKeptVersion {
        CloudKeptVersion(id: id, path: "demo.md", version: version, author: author, device: device, why: why,
                         writtenAt: ago(at), replacedAt: ago(at - 5), deleted: false, source: source)
    }

    /// The note a few edits back: an agent's line, a word changed on the iPad, the first draft.
    static func history(current: String) -> CloudNoteHistory {
        var lines = NoteVersions.lines(current)
        let agentLine = lines.lastIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let beforeAgent = agentLine.map { i -> String in var l = lines; l.remove(at: i); return l.joined(separator: "\n") + "\n" } ?? current
        if let i = lines.firstIndex(where: { $0.split(separator: " ").count > 6 && !$0.hasPrefix("#") && !$0.hasPrefix("---") }) {
            var words = lines[i].split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            words[min(3, words.count - 1)] = "quickly"
            lines[i] = words.joined(separator: " ")
        }
        if let agentLine, agentLine < lines.count { lines.remove(at: agentLine) }
        let ipad = lines.joined(separator: "\n") + "\n"
        let draft = lines.prefix(max(3, lines.count / 2)).joined(separator: "\n") + "\n"
        return CloudNoteHistory(
            live: CloudLiveVersion(version: 5, author: nil, device: "device:this-phone", why: nil, writtenAt: ago(4)),
            versions: [
                kept(41, 4, author: "Claude", device: nil, why: "Added the follow-up from today’s call", at: 38, source: beforeAgent),
                kept(40, 3, device: "device:ipad", at: 95, source: ipad),
                kept(39, 2, device: "device:this-phone", at: 60 * 26, source: draft),
                kept(38, 1, device: "owner", at: 60 * 27, source: String(draft.prefix(80))),
            ])
    }

    static let trash = [
        CloudKeptVersion(id: 90, path: "Projects/Old roadmap.md", version: 7, author: nil, writtenAt: ago(60 * 30), replacedAt: ago(25), replacedByDevice: "device:ipad", deleted: true),
        CloudKeptVersion(id: 91, path: "Inbox/Scratch.md", version: 2, author: nil, writtenAt: ago(60 * 40), replacedAt: ago(60 * 5), replacedBy: "Claude", deleted: true),
        CloudKeptVersion(id: 92, path: "Meeting notes.md", version: 3, author: nil, writtenAt: ago(60 * 80), replacedAt: ago(60 * 50), replacedByDevice: "device:this-phone", deleted: true),
    ]
}
