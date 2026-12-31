import SwiftUI
import UIKit

// Kore Cloud's Versions and Recently deleted on the iPhone, as Tauri's
// iPhone draws them (Kore PR 1000, spec bench/spec/kore-cloud-versions-trash.md).
// The model is shared with the Mac in Sync/CloudVersions.swift.

/// The note's versions over its page, opened on one of them.
struct VersionPreview: Equatable {
    let entries: [NoteVersionEntry]
    let opened: NoteVersionEntry.ID

    static func == (a: Self, b: Self) -> Bool { a.opened == b.opened }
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
        if !entry.isCurrent { pick(VersionPreview(entries: entries, opened: entry.id)) }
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
        KoreIcon(name: icon, size: size / 2)
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .frame(width: size, height: size)
            .background(Circle().fill(Color(token: Tokens.surfaceActive)))
            .accessibilityHidden(true)
    }
}

// MARK: Preview in the note's page

/// An earlier version over the note's page: its text as the page styles it,
/// added words on a soft green wash, removed ones struck on soft red, and a
/// bottom glass card with the ribbon of them all, Back to current and Restore.
/// A finger along the ribbon goes from one to the next word by word.
/// Read-only: restoring writes the version as a new one, so the text it
/// replaces is kept too.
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
    @State private var scrub: VersionScrub
    @State private var hasPrivate: Bool

    init(path: String, preview: VersionPreview, isPrivate: Bool, back: @escaping () -> Void, restore: @escaping (String) -> Void) {
        (self.path, self.preview, self.isPrivate, self.back, self.restore) = (path, preview, isPrivate, back, restore)
        let scrub = VersionScrub()
        scrub.show(preview.entries.map { VersionScrub.Version(id: $0.id, date: $0.date, writer: $0.writer.label, text: $0.source) }, picking: preview.opened)
        _scrub = State(initialValue: scrub)
        _hasPrivate = State(initialValue: preview.entries.contains { NoteText.isPrivate($0.source) })
    }

    /// The version under the finger, else the one picked.
    private var entry: NoteVersionEntry? { entry(at: scrub.nearest) }
    private func entry(at index: Int) -> NoteVersionEntry? {
        guard scrub.versions.indices.contains(index) else { return nil }
        return preview.entries.first { $0.id == scrub.versions[index].id }
    }

    var body: some View {
        if let shown = scrub.shown, let entry {
            VersionText(step: scrub.step(into: shown.into), id: scrub.versions[shown.into].id, edge: shown.edge, isPrivate: isPrivate || hasPrivate)
                .background(Color(token: Tokens.surfaceApp))
                .safeAreaInset(edge: .bottom, spacing: 0) { card(entry) }
                .accessibilityLabel(entry.isCurrent ? "The note as it is now" : "Version of \(NoteVersions.moment(entry)) by \(entry.writer.label)")
        }
    }

    private func ribbon(_ entry: NoteVersionEntry) -> some View {
        VersionRibbon(scrub: scrub, inks: .init(bar: Color(token: Tokens.surfaceActive), sitting: Color(token: Tokens.accentSoft), hand: Color(token: Tokens.accent)),
                      words: entry.isCurrent ? "Now" : [NoteVersions.moment(entry), entry.writer.label, entry.summary].joined(separator: ", "),
                      settle: .koreSmooth.reduced(ReduceMotion.isOn)) { index in
            if let entry = self.entry(at: index) { VersionWriterTile(writer: entry.writer, size: 16) }
        }
        .padding(.horizontal, Tokens.space1)
        .onChange(of: scrub.nearest) { if scrub.hand != nil { Haptics.selection() } }
    }

    private func card(_ entry: NoteVersionEntry) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            (Text(entry.isCurrent ? "" : "Version of ").foregroundStyle(Color(token: Tokens.textMuted))
             + Text(entry.isCurrent ? "Now" : NoteVersions.moment(entry)).font(.kore(.control, .semibold)).foregroundStyle(Color(token: Tokens.text))
             + Text(" · \(entry.writer.label)").foregroundStyle(Color(token: Tokens.textMuted)))
                .font(.kore(.control))
                .lineLimit(1)
                .monospacedDigit()
                .padding(.horizontal, Tokens.space1)
            if scrub.versions.count > 1 { ribbon(entry) }
            HStack(spacing: Tokens.space2) {
                KorePill(title: "Back to current", kind: .soft, fullWidth: true) {
                    Haptics.selection()
                    back()
                }
                Button {
                    restoring = true
                    Task {
                        if !VersionsDemo.on {
                            await cloud.noteReason(path, why: NoteVersions.restoreReason(entry))
                        }
                        restore(entry.source)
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
                .disabled(restoring || entry.isCurrent)
                .opacity(entry.isCurrent ? 0.4 : 1)
            }
        }
        .padding(Tokens.space3)
        .glassEffect(.regular, in: .rect(cornerRadius: Tokens.radius2xl + Tokens.space3))
        .padding(.horizontal, Tokens.screenMargin)
        .padding(.bottom, KoreTabBar.clearance)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Earlier version")
    }
}

/// A version's text, styled as the editor styles a note, read-only. At rest
/// what it changed is on its washes; under the finger its words are written,
/// or taken out, down to where it has come.
private struct VersionText: UIViewRepresentable {
    let step: VersionStep
    /// Which step it is: another one is another text.
    let id: String
    let edge: Int?
    /// Nothing in a private note's versions asks the web either.
    let isPrivate: Bool

    final class Coordinator {
        let styler = MarkdownStyler()
        /// Draws the page's own markers (task boxes, bullets, cards).
        let layout = EditorLayout()
        var shown: (id: String, edge: Int?)?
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
        let old = context.coordinator.shown, styler = context.coordinator.styler, storage = view.textStorage
        guard old?.id != id || old?.edge != edge else { return }
        context.coordinator.shown = (id, edge)
        styler.previewsAllowed = !isPrivate
        styler.overlays = overlays
        if old?.id != id {
            storage.beginEditing()
            storage.setAttributedString(NSAttributedString(string: step.diff.text, attributes: styler.baseAttributes))
            styler.restyleAll(storage)
            storage.endEditing()
            view.layoutIfNeeded()
            if old == nil { view.setContentOffset(.zero, animated: false) }
        } else if let changed = old?.edge.flatMap({ from in edge.map { step.changed(from: from, to: $0) } }) ?? step.changed(from: 0, to: storage.length) {
            let text = storage.string as NSString
            var lines: [Int] = []
            text.enumerateSubstrings(in: text.paragraphRange(for: changed), options: [.byParagraphs, .substringNotRequired]) { _, line, _, _ in lines.append(line.location) }
            styler.restyleLines(storage, at: lines)
        }
        // What changes is in sight: on a long page it can be far below.
        if let start = step.start { bring(edge ?? start, in: view) }
    }

    private var overlays: [(range: NSRange, attributes: [NSAttributedString.Key: Any])] {
        guard let edge else {
            return step.diff.added.map { ($0, [.backgroundColor: Tokens.success.withAlphaComponent(0.16)]) }
                + step.diff.removed.map { ($0, [
                    .backgroundColor: Tokens.destructive.withAlphaComponent(0.14),
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .foregroundColor: Tokens.textSecondary,
                ]) }
        }
        // Their room stays while the finger moves, or every line would jump.
        let words = step.words(at: edge), unseen: [NSAttributedString.Key: Any] = [.foregroundColor: UIColor.clear, .backgroundColor: UIColor.clear, .underlineColor: UIColor.clear, .strikethroughColor: UIColor.clear]
        return words.written.map { ($0, [.backgroundColor: Tokens.accentSoft]) } + (words.unwritten + words.gone).map { ($0, unseen) }
    }

    /// The line at `place` comes into sight, a third down the page, unless it is there.
    private func bring(_ place: Int, in view: UITextView) {
        guard let at = view.position(from: view.beginningOfDocument, offset: min(place, view.textStorage.length)) else { return }
        let line = view.caretRect(for: at), top = view.contentOffset.y + view.adjustedContentInset.top
        let page = view.bounds.height - view.adjustedContentInset.top - view.adjustedContentInset.bottom
        guard page > 0, line.minY < top || line.maxY > top + page - Tokens.space6 else { return }
        let farthest = max(0, view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height)
        view.setContentOffset(CGPoint(x: 0, y: min(farthest, max(0, line.minY - page / 3)) - view.adjustedContentInset.top), animated: false)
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
