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
        NavigationStack {
            List {
                ForEach(NoteVersions.byDay(entries)) { day in
                    Section {
                        ForEach(day.entries) { entry in
                            Button { choose(entry) } label: { VersionRow(entry: entry) }
                                .buttonStyle(RowPressStyle())
                                .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardInset, bottom: 0, trailing: Tokens.cardInset))
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color(token: Tokens.surface))
                        }
                    } header: {
                        SectionTitle(text: day.label)
                    }
                }
                if !entries.isEmpty {
                    Section {
                        EmptyView()
                    } footer: {
                        Text(NoteVersions.promise)
                            .font(.inter(13))
                            .foregroundStyle(Color(token: Tokens.textMuted))
                            .padding(.horizontal, Tokens.rowPadding)
                            .padding(.top, Tokens.space2)
                    }
                }
            }
            .koreList()
            .overlay {
                if entries.isEmpty {
                    switch state {
                    case .loading: ProgressView()
                    case .failed: EmptyState(title: "Kore Cloud didn’t answer", icon: "CloudOff", message: "Versions show up again once it does.")
                    case .loaded: EmptyState(title: "No versions yet", icon: "History", message: "Each change you make is kept here as Kore Cloud syncs it.")
                    }
                }
            }
            .navigationTitle("Versions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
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
                    .font(.inter(16, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                Text(entry.summary)
                    .font(.inter(13))
                    .foregroundStyle(Color(token: Tokens.textMuted))
            }
            .lineLimit(1)
            Spacer(minLength: Tokens.space2)
            Text(entry.isCurrent ? "Now" : entry.date.formatted(date: .omitted, time: .shortened))
                .font(.inter(13))
                .monospacedDigit()
                .foregroundStyle(Color(token: Tokens.textMuted))
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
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
    let back: () -> Void
    /// Writes the version as the note's text, as a typed edit.
    let restore: (String) -> Void
    @Environment(KoreCloudSync.self) private var cloud
    @State private var restoring = false

    var body: some View {
        VersionText(diff: diff)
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
             + Text(NoteVersions.moment(preview.entry)).font(.inter(15, .semibold)).foregroundStyle(Color(token: Tokens.text))
             + Text(" · \(preview.entry.writer.label)").foregroundStyle(Color(token: Tokens.textMuted)))
                .font(.inter(15))
                .lineLimit(1)
                .padding(.horizontal, Tokens.space1)
            HStack(spacing: Tokens.space2) {
                Button {
                    Haptics.selection()
                    back()
                } label: {
                    Text("Back to current")
                        .font(.inter(15, .medium))
                        .foregroundStyle(Color(token: Tokens.text))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                }
                .buttonStyle(PressScaleStyle())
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
                        Text(restoring ? "Restoring…" : "Restore").font(.inter(15, .semibold))
                    }
                    .foregroundStyle(Color(token: Tokens.textOnAccent))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Capsule().fill(Color(token: Tokens.accentFill)))
                }
                .buttonStyle(PressScaleStyle())
                .disabled(restoring)
            }
        }
        .padding(Tokens.space3)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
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
        let storage = view.textStorage
        storage.beginEditing()
        storage.setAttributedString(NSAttributedString(string: diff.text, attributes: styler.baseAttributes))
        styler.restyleAll(storage)
        let added = Tokens.success.withAlphaComponent(0.16)
        let removed = Tokens.destructive.withAlphaComponent(0.14)
        let length = storage.length
        for r in diff.added where NSMaxRange(r) <= length { storage.addAttribute(.backgroundColor, value: added, range: r) }
        for r in diff.removed where NSMaxRange(r) <= length {
            storage.addAttributes([
                .backgroundColor: removed,
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                .foregroundColor: Tokens.textSecondary,
            ], range: r)
        }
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
    @State private var failure: String?
    private enum LoadState { case loading, loaded, failed }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Notes deleted on any of your devices or by an agent. Kore Cloud keeps them for 12 months.")
                    .font(.inter(14))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .padding(.horizontal, Tokens.sectionInset)
                    .padding(.top, Tokens.space2)
                    .padding(.bottom, Tokens.space4)
                if let failure {
                    Text(failure)
                        .font(.inter(14))
                        .foregroundStyle(Color(token: Tokens.destructive))
                        .padding(.horizontal, Tokens.sectionInset)
                        .padding(.bottom, Tokens.space3)
                }
                if !notes.isEmpty {
                    Card {
                        ForEach(notes) { note in
                            DeletedRow(note: note, detail: detail(note)) { await restore(note) }
                        }
                    }
                }
            }
            .padding(.bottom, Tokens.space6)
        }
        .contentMargins(.bottom, KoreTabBar.clearance, for: .scrollContent)
        .background(Color(token: Tokens.surfaceApp))
        .overlay {
            if notes.isEmpty {
                switch state {
                case .loading: ProgressView()
                case .failed: EmptyState(title: "Kore Cloud didn’t answer", icon: "CloudOff", message: "Deleted notes show up again once it does.")
                case .loaded: EmptyState(title: "Nothing deleted", icon: "Trash", message: "Notes you delete on any device stay here for 12 months.")
                }
            }
        }
        .navigationTitle("Recently deleted")
        .navigationBarBackButtonHidden(true)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { BackHistoryButton() }
            ToolbarItem(placement: .principal) {
                Text("Recently deleted")
                    .font(.inter(16, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
            }
        }
        .task { await load() }
    }

    /// "Projects · deleted on iPhone", "Deleted on this iPhone", "Deleted by Claude".
    private func detail(_ note: CloudKeptVersion) -> String {
        let folder = (note.path as NSString).deletingLastPathComponent
        let me = VersionsDemo.on ? VersionsDemo.me : VersionsSelf(cloud.access)
        let writer = NoteVersions.writer(author: note.replacedBy, device: note.replacedByDevice, devices: devices, me: me)
        let how: String = switch writer {
        case .agent(let name): "deleted by \(name)"
        case .device: "deleted on \(writer.label.replacingOccurrences(of: "This ", with: "this "))"
        case .unknown: "deleted"
        }
        return folder.isEmpty ? how.prefix(1).uppercased() + how.dropFirst() : "\(folder) · \(how)"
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
        failure = nil
        let name = (note.path as NSString).lastPathComponent
        do {
            let kept: CloudKeptVersion
            if note.source != nil { kept = note }
            else if VersionsDemo.on { kept = CloudKeptVersion(id: note.id, path: note.path, version: note.version, author: nil, writtenAt: note.writtenAt, replacedAt: note.replacedAt, deleted: true, source: "# \((name as NSString).deletingPathExtension)\n\nRestored from Kore Cloud.\n") }
            else if let client = cloud.client { kept = try await client.keptVersion(id: note.id) }
            else { return }
            guard let source = kept.source else { return }
            for attempt in 0..<NoteVersions.restoreAttempts {
                let path = NoteVersions.restoredPath(note.path, attempt: attempt)
                guard !store.exists(path) else { continue }
                let restored = try await store.restoreNote(source, to: path)
                Haptics.notify(.success)
                withAnimation(.snappy) { notes.removeAll { $0.id == note.id } }
                openNote(restored)
                return
            }
            failure = "Couldn’t restore \(name): every name beside it is taken."
        } catch {
            failure = "Couldn’t restore \(name): \(error.localizedDescription)"
        }
    }
}

private struct DeletedRow: View {
    let note: CloudKeptVersion
    let detail: String
    let restore: () async -> Void
    @State private var busy = false

    var body: some View {
        HStack(spacing: Tokens.space3) {
            KoreIcon(name: "Note", size: 18)
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusMd, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                    Text(((note.path as NSString).lastPathComponent as NSString).deletingPathExtension)
                        .font(.inter(16, .medium))
                        .foregroundStyle(Color(token: Tokens.text))
                    Spacer(minLength: 0)
                    if let at = NoteVersions.date(note.replacedAt) {
                        Text(at.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))
                            .font(.inter(13))
                            .monospacedDigit()
                            .foregroundStyle(Color(token: Tokens.textMuted))
                            .fixedSize()
                    }
                }
                Text(detail)
                    .font(.inter(13))
                    .foregroundStyle(Color(token: Tokens.textMuted))
            }
            .lineLimit(1)
            Spacer(minLength: Tokens.space2)
            Button {
                busy = true
                Task { await restore(); busy = false }
            } label: {
                Group {
                    if busy { ProgressView().tint(Color(token: Tokens.accentSoftText)) }
                    else { KoreIcon(name: "Refresh", size: 18) }
                }
                .foregroundStyle(Color(token: Tokens.accentSoftText))
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color(token: Tokens.accentSoft)))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(busy)
            .accessibilityLabel("Restore \(((note.path as NSString).lastPathComponent as NSString).deletingPathExtension)")
        }
        .frame(minHeight: 56)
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
