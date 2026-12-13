import AppKit
import SwiftUI

// Kore Cloud's Versions and Recently deleted on the Mac, as Tauri draws them
// (PR #1000, versions-list.tsx, note-version-view.tsx, trash-list.tsx; spec
// /mnt/project-files/specs/kore-cloud-versions-trash.md, Mario 2026-12-13).
// The model is shared with the iPhone: Sync/CloudVersions.swift.

/// An earlier version picked in Versions, shown in the note's page.
struct VersionPreview: Equatable {
    let path: String
    let entry: NoteVersionEntry
    /// The text of the version before it, to show what it changed.
    let previous: String?

    static func == (a: Self, b: Self) -> Bool { a.path == b.path && a.entry.id == b.entry.id }
}

// MARK: Writer tile

/// The round tile naming who wrote a version: the device's glyph, or the agent's logo.
struct VersionWriterTile: View {
    let writer: VersionWriter
    var selected = false

    var body: some View {
        ZStack {
            Circle().fill(selected ? MacTokens.surface : MacTokens.surfaceHover)
            switch writer {
            case .agent(let name):
                if let mark = Self.mark(name) {
                    Image(mark).resizable().scaledToFit().frame(width: 16, height: 16)
                } else {
                    KoreIcon(name: "Bot", size: 16).foregroundStyle(MacTokens.textSecondary)
                }
            case .device(_, let kind, _):
                KoreIcon(name: kind == "mac" ? "Sym-laptop" : kind == "ipad" ? "Sym-tablet" : "Sym-smartphone", size: 16)
                    .foregroundStyle(MacTokens.textSecondary)
            case .unknown:
                KoreIcon(name: "Cloud", size: 16).foregroundStyle(MacTokens.textSecondary)
            }
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }

    /// The agent's real logo, by its name (Claude, ChatGPT, Codex, Cursor, Grok, Gemini).
    static func mark(_ name: String) -> String? {
        let n = name.lowercased()
        if n.contains("claude") { return "MarkClaude" }
        if n.contains("chatgpt") || n.contains("openai") || n.contains("codex") { return "MarkOpenAI" }
        if n.contains("cursor") { return "MarkCursor" }
        if n.contains("grok") { return "MarkGrok" }
        if n.contains("gemini") { return "MarkGemini" }
        return nil
    }
}

// MARK: Rail section

/// The rail's Versions (Kore Cloud on): every kept text of the open note by
/// day, the current one on top. Picking one shows it in the note's page with
/// what it changed and Restore; picking the current one goes back.
struct CloudVersionsSection: View {
    let path: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var entries: [NoteVersionEntry] = []
    @State private var state = LoadState.loading
    private enum LoadState { case loading, loaded, failed }

    var body: some View {
        RailSection(title: "Versions") {
            if entries.isEmpty {
                Text(state == .failed ? "Kore Cloud didn’t answer. Versions show up again once it does."
                     : state == .loading ? "Loading versions…" : "No versions yet.")
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textMuted)
                    .padding(.vertical, 3)
            } else {
                VStack(alignment: .leading, spacing: MacTokens.space3) {
                    ForEach(NoteVersions.byDay(entries)) { group in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.label)
                                .font(MacTokens.font(MacTokens.textXs))
                                .foregroundStyle(MacTokens.textMuted)
                                .padding(.bottom, 2)
                            ForEach(group.entries) { entry in
                                VersionRow(entry: entry, selected: entry.id == selectedID) { pick(entry) }
                            }
                        }
                    }
                    Text(NoteVersions.promise)
                        .font(MacTokens.font(MacTokens.text2xs))
                        .foregroundStyle(MacTokens.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, MacTokens.space1)
            }
        }
        // A save, a sync or another note: read the versions again, a beat later.
        .task(id: "\(path)#\(store.revision)") { await load() }
        .onDisappear { if session.versionPreview?.path == path { session.versionPreview = nil } }
    }

    private var selectedID: String {
        session.versionPreview?.path == path ? session.versionPreview!.entry.id : "current"
    }

    private func pick(_ entry: NoteVersionEntry) {
        guard !entry.isCurrent, let index = entries.firstIndex(where: { $0.id == entry.id }) else {
            session.versionPreview = nil
            return
        }
        let previous = index + 1 < entries.count ? entries[index + 1].source : nil
        session.versionPreview = VersionPreview(path: path, entry: entry, previous: previous)
    }

    private func load() async {
        try? await Task.sleep(for: .milliseconds(entries.isEmpty ? 0 : 800))
        let current = (try? store.vault.read(path)) ?? ""
        if VersionsDemo.on {
            entries = NoteVersions.timeline(history: VersionsDemo.history(path: path, current: current), current: current,
                                            devices: VersionsDemo.devices, me: VersionsDemo.me)
            state = .loaded
            return
        }
        guard !Task.isCancelled, let cloud = session.cloud, let client = cloud.client else { return }
        do {
            async let history = client.history(path: path)
            async let devices = client.devices()
            let (found, known) = try await (history, (try? devices)?.devices ?? [])
            guard !Task.isCancelled else { return }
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
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space3) {
                VersionWriterTile(writer: entry.writer, selected: selected)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.writer.label)
                        .font(MacTokens.font(MacTokens.textSm, .medium))
                        .foregroundStyle(MacTokens.text)
                    Text(entry.summary)
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textMuted)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Text(entry.isCurrent ? "Now" : entry.date.formatted(date: .omitted, time: .shortened))
                    .font(MacTokens.font(MacTokens.textXs))
                    .monospacedDigit()
                    .foregroundStyle(MacTokens.textMuted)
            }
            .padding(.horizontal, MacTokens.space2)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                    .fill(selected ? MacTokens.surfaceHover : hovering ? MacTokens.surfaceHover.opacity(0.6) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(KorePress(scale: 0.98))
        .padding(.horizontal, -MacTokens.space2)
        .onHover { hovering = $0 }
        .toneFade(hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: Preview in the note's page

/// An earlier version in the note's own page: its text as the page shows it,
/// with what it changed against the version before it (added words on a soft
/// green wash, removed ones struck on soft red), under a floating pill with
/// Back to current and Restore. Read-only: restoring writes it back as a new
/// version, so the text it replaces stays in the history too.
struct NoteVersionView: View {
    let preview: VersionPreview
    /// Writes the version as the note's text, as a typed edit.
    let restore: (String) -> Void
    @Environment(MacSession.self) private var session
    @State private var restoring = false

    var body: some View {
        ZStack(alignment: .top) {
            MacTokens.surface
            VersionText(diff: diff)
            pill.padding(.top, MacTokens.space3)
        }
        .onExitCommand { session.versionPreview = nil }
        .onKeyPress(.escape) { session.versionPreview = nil; return .handled }
        .accessibilityLabel("Version of \(NoteVersions.moment(preview.entry)) by \(preview.entry.writer.label)")
    }

    private var diff: NoteVersions.Diff {
        NoteVersions.diff(before: preview.previous.map { String(NoteText.splitFrontmatter($0).1) },
                          after: String(NoteText.splitFrontmatter(preview.entry.source).1))
    }

    private var pill: some View {
        HStack(spacing: MacTokens.space1) {
            (Text("Version of ").foregroundStyle(MacTokens.textMuted)
             + Text(NoteVersions.moment(preview.entry)).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
             + Text(" · \(preview.entry.writer.label)").foregroundStyle(MacTokens.textMuted))
                .font(MacTokens.font(MacTokens.textSm))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, MacTokens.space3)
            Button { session.versionPreview = nil } label: {
                Text("Back to current")
                    .font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(MacTokens.text)
                    .padding(.horizontal, 14).frame(height: 32)
                    .background(Capsule().fill(MacTokens.surfaceHover))
            }
            .buttonStyle(KorePress())
            Button {
                restoring = true
                Task {
                    await session.cloud?.noteReason(preview.path, why: NoteVersions.restoreReason(preview.entry))
                    restore(preview.entry.source)
                    session.versionPreview = nil
                }
            } label: {
                HStack(spacing: 6) {
                    KoreIcon(name: "Refresh", size: 16)
                    Text(restoring ? "Restoring…" : "Restore").font(MacTokens.font(MacTokens.textSm, .medium))
                }
                .foregroundStyle(Color(nsColor: MacTokens.ns(.textOnAccent)))
                .padding(.horizontal, 14).frame(height: 32)
                .background(Capsule().fill(MacTokens.accentFill))
            }
            .buttonStyle(KorePress())
            .disabled(restoring)
        }
        .padding(4)
        .background(Capsule().fill(MacTokens.surface.opacity(0.92)))
        .overlay(Capsule().strokeBorder(MacTokens.border))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Earlier version")
    }
}

/// The version's text, styled as the editor styles a note, read-only, with
/// the diff's washes drawn as rendering attributes (they outlive restyling).
private struct VersionText: NSViewRepresentable {
    let diff: NoteVersions.Diff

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
        text.textStorage?.delegate = context.coordinator.styler
        text.textLayoutManager?.delegate = context.coordinator.layout
        context.coordinator.layout.host = text
        text.setAccessibilityLabel("Earlier version")
        // Room for the floating pill above the first line.
        let room = NSView()
        room.heightAnchor.constraint(equalToConstant: MacTokens.space12).isActive = true
        text.header = room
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
        text.string = diff.text
        guard let layout = text.textLayoutManager, let content = layout.textContentManager else { return }
        func range(_ r: NSRange) -> NSTextRange? {
            guard let start = content.location(content.documentRange.location, offsetBy: r.location),
                  let end = content.location(start, offsetBy: r.length) else { return nil }
            return NSTextRange(location: start, end: end)
        }
        let added = MacTokens.calloutNS("success").withAlphaComponent(0.16)
        let removed = MacTokens.calloutNS("failure").withAlphaComponent(0.14)
        for r in diff.added { if let t = range(r) { layout.addRenderingAttribute(.backgroundColor, value: added, for: t) } }
        for r in diff.removed {
            guard let t = range(r) else { continue }
            layout.addRenderingAttribute(.backgroundColor, value: removed, for: t)
            layout.addRenderingAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, for: t)
            layout.addRenderingAttribute(.foregroundColor, value: MacTokens.ns(.textSecondary), for: t)
        }
        scroll.contentView.scroll(to: .zero)
    }
}

// MARK: Recently deleted

/// "Recently deleted" above the vault footer, only with Kore Cloud on.
struct SidebarTrashRow: View {
    @Environment(MacSession.self) private var session

    var body: some View {
        if session.cloud?.connected == true || VersionsDemo.on {
            SidebarRow(icon: "Trash", label: "Recently deleted", active: session.route == .trash) { session.go(.trash) }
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
        ScrollView {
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
        .onHover { hovering = $0 }
        .animation(MacTokens.fast, value: hovering)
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
