import AppKit
import SwiftUI

// ••• > Version history (⌥⌘H), Notion style, over the note in its own pane
// (Mario 2026-12-18, spec native-mac/sidebar-destra-2026-12-18): the picked
// version on the left with what it changed (inserted text on a success wash,
// removed text struck), "Close" and "Restore this version" above it; on the
// right one list of the note as it is now, Kore Cloud's versions and the
// vault's Git history, by day, each with who wrote it. Esc goes back. A page
// with no room for both gives the text its whole width: the list opens from
// the date above it.

/// Puts the history over a note's page. The editor stays mounted under it, so
/// nothing typed is lost, and out of VoiceOver's reach, as it is out of sight.
struct ShowsVersionHistory: ViewModifier {
    let path: String
    let handle: EditorHandle
    @Environment(MacSession.self) private var session

    func body(content: Content) -> some View {
        let isShown = session.historyPath == path
        content
            .accessibilityHidden(isShown)
            .overlay {
                if isShown {
                    VersionHistoryView(path: path) { text in handle.rewrite { _ in text } }
                        .transition(.opacity)
                }
            }
            .animation(MacTokens.smooth, value: isShown)
    }
}

/// The history itself.
private struct VersionHistoryView: View {
    let path: String
    /// Writes a version as the note's text, as a typed edit.
    let restore: (String) -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @State private var history: NoteHistory?
    @State private var picked: HistoryItem.ID?
    @State private var filter = HistoryFilter.all.rawValue
    /// Texts read so far (Git's are read when picked).
    @State private var texts: [HistoryItem.ID: String] = [:]
    @State private var restoring = false
    @State private var retrying = false
    /// The list over a narrow page, under where the moment was as it opened.
    @State private var listOpen = false
    @State private var listAnchor = CGRect.zero
    @State private var pillFrame = CGRect.zero

    private var pickedItem: HistoryItem? { history?.items.first { $0.id == picked } }
    /// Still as it is now: nothing to restore.
    private var onNow: Bool { pickedItem?.isNow ?? true }

    /// The narrowest page with room for the text beside the list, its bar whole.
    private static let twoColumns: CGFloat = 720
    private static let bar = "versions.bar"

    var body: some View {
        GeometryReader { page in
            let wide = page.size.width >= Self.twoColumns
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    if wide { wideBar } else { narrowBar }
                    if !wide, let failure = history?.failure { failureLine(failure) }
                    preview
                }
                .frame(maxWidth: .infinity)
                if wide {
                    list { picked = $0 }
                        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceApp))
                        .padding(MacTokens.space2)
                }
            }
            .onChange(of: page.size.width) { listOpen = false }
        }
        .background(MacTokens.surface)
        .task(id: path) { await load() }
        .task(id: picked) { await readPicked() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Version history")
    }

    private func list(pick: @escaping (HistoryItem.ID) -> Void) -> VersionList {
        VersionList(history: history, picked: picked, filter: $filter, retrying: retrying, pick: pick, retry: retry)
    }

    // MARK: The picked version

    /// The moment and its writer, then the two actions.
    private var wideBar: some View {
        ViewThatFits(in: .horizontal) {
            wideRow(short: false)
            wideRow(short: true)
        }
        .padding(.leading, MacTokens.pageGutter)
        .padding(.trailing, MacTokens.space4)
        .frame(height: MacTokens.pageBar)
    }

    private func wideRow(short: Bool) -> some View {
        HStack(spacing: MacTokens.space2) {
            if let history {
                if onNow {
                    PageTitle(noteTitle, count: history.isEmpty || short ? nil : pickedItem?.phrase, shortens: true)
                } else if let item = pickedItem {
                    PageTitle(item.moment, count: short ? nil : item.phrase).fixedSize()
                }
            }
            Spacer(minLength: MacTokens.space2)
            closeButton
            if !onNow { restoreButton(short ? "Restore" : "Restore this version") }
        }
    }

    /// In line with the page's corner, the moment opens the list. Its writer
    /// goes first where room is short, then the actions take a row of their own.
    private var narrowBar: some View {
        VersionsBar {
            moment
            HStack(spacing: MacTokens.space2) {
                closeButton
                if !onNow { restoreButton("Restore") }
            }
            if !onNow { VersionsPill(title: momentTitle).hidden() }
        }
        .padding(.leading, MacTokens.space5)
        .padding(.trailing, cornerRoom)
        .frame(maxWidth: .infinity, alignment: .leading)
        .coordinateSpace(.named(Self.bar))
        // Where the moment was as it opened: each step changes its width, and
        // the list would move with it.
        .popover(isPresented: $listOpen, attachmentAnchor: .rect(.rect(listAnchor)), arrowEdge: .bottom) {
            VersionListPopover(list: list { picked = $0; listOpen = false }, show: { picked = $0 }, close: { listOpen = false })
        }
    }

    /// A lone page has its split and ••• buttons at the end of this line.
    private var cornerRoom: CGFloat {
        visibility.split ? MacTokens.space4 : PaneCorner.room(for: .note(path))
    }

    private var momentTitle: String { onNow ? noteTitle : pickedItem?.moment ?? noteTitle }

    @ViewBuilder private var moment: some View {
        if let history, !history.isEmpty {
            VersionsPill(title: momentTitle, phrase: pickedItem?.phrase, open: listOpen) {
                listAnchor = pillFrame
                listOpen.toggle()
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.bar)) } action: { pillFrame = $0 }
        } else {
            Group {
                if history == nil {
                    Text("Loading versions…").font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                } else {
                    PageTitle(momentTitle, shortens: true)
                }
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(height: MacTokens.rowSingle)
        }
    }

    /// The list says it too, but here it is closed.
    private func failureLine(_ words: String) -> some View {
        HStack(spacing: MacTokens.space3) {
            Text(words)
                .font(MacTokens.meta)
                .foregroundStyle(MacTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            SettingsButton(title: "Try again", kind: .soft, working: retrying) { retry() }
        }
        .padding(.leading, MacTokens.pageGutter)
        .padding(.trailing, MacTokens.space4)
        .padding(.top, MacTokens.space1)
        .padding(.bottom, MacTokens.space2)
    }

    private var closeButton: some View {
        SettingsButton(title: "Close", kind: .soft) { close() }
            .keyboardShortcut(.cancelAction)
    }

    private func restoreButton(_ title: String) -> some View {
        SettingsButton(title: title, kind: .primary, working: restoring,
                       disabled: picked.flatMap { texts[$0] } == nil) { restorePicked() }
    }

    @ViewBuilder private var preview: some View {
        if history?.isEmpty == true {
            EmptyState(icon: "History", title: "No versions yet",
                       detail: "They show up here once Kore Cloud or the vault’s backup keeps your edits.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let diff {
            // The whole column: the text view keeps its own reading width
            // and margins, so a table gets the room it has in the note.
            VersionText(diff: diff, isPrivate: isPrivate)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            Color.clear
        }
    }

    private var noteTitle: String {
        store.note(at: path)?.displayTitle ?? NoteNaming.stem(path)
    }

    /// Private now, or in a version read here.
    private var isPrivate: Bool {
        texts.values.contains(where: NoteText.isPrivate) || (try? store.vault.read(path)).map(NoteText.isPrivate) ?? false
    }

    /// The picked version against the one before it, frontmatter left out.
    private var diff: NoteVersions.Diff? {
        guard let items = history?.items, let index = items.firstIndex(where: { $0.id == picked }), let text = texts[items[index].id] else { return nil }
        let before = index + 1 < items.count ? texts[items[index + 1].id] : nil
        return NoteVersions.diff(before: before.map { String(NoteText.splitFrontmatter($0).1) },
                                 after: String(NoteText.splitFrontmatter(text).1))
    }

    // MARK: Work

    private func load() async {
        let found = await HistoryItem.load(path: path, store: store, cloud: session.cloud)
        guard !Task.isCancelled else { return }
        for item in found.items { if let text = item.text { texts[item.id] = text } }
        // With nothing kept to pick, the note as it is now was nobody's choice.
        let chosen = history?.kept.isEmpty == true ? nil : picked
        let wanted = session.historyCommit.map { "git:" + $0 } ?? chosen
        session.historyCommit = nil
        history = found
        // The newest one kept: what it changed says more than the note itself.
        picked = found.items.first { $0.id == wanted }?.id ?? found.items.first { !$0.isNow }?.id ?? HistoryItem.nowID
    }

    /// Kore Cloud asked again; the picked version stays picked.
    private func retry() {
        retrying = true
        Task { await load(); retrying = false }
    }

    /// Reads the picked version's text and the one before it, for the diff.
    private func readPicked() async {
        guard let items = history?.items, let index = items.firstIndex(where: { $0.id == picked }) else { return }
        let root = store.vault.root, path = path
        for item in items[index...].prefix(2) where texts[item.id] == nil {
            guard let commit = item.commit else { continue }
            let text = await Task.detached(priority: .userInitiated) { NoteGit.text(of: path, at: commit, in: root) }.value
            guard !Task.isCancelled else { return }
            texts[item.id] = text ?? ""
        }
    }

    private func restorePicked() {
        guard let item = pickedItem, let text = texts[item.id] else { return }
        restoring = true
        Task {
            if let at = item.writtenAt { await session.cloud?.noteReason(path, why: "Restored the version of \(at)") }
            restore(text)
            restoring = false
            close()
        }
    }

    private func close() {
        withAnimation(MacTokens.smooth) { session.historyPath = nil }
    }
}

/// The moment and the actions on one line, or the actions under the moment
/// where its title has no room beside them; third, only of a moment that may
/// not shorten there, one with its title whole to measure by. One layout, not
/// one view for each fit: the open list belongs to the moment for VoiceOver,
/// which would lose it with every new one.
private struct VersionsBar: Layout {
    private let gap = MacTokens.space2

    /// What the moment is offered in `width`, and whether the actions go under it.
    private func fit(_ subviews: Subviews, in width: CGFloat) -> (moment: ProposedViewSize, isStacked: Bool) {
        let room = width - subviews[1].sizeThatFits(.unspecified).width - 3 * gap
        guard subviews.count > 2, case let whole = subviews[2].sizeThatFits(.unspecified).width, whole > room else {
            return (ProposedViewSize(width: max(0, room), height: nil), false)
        }
        // No more than its title: on a row of its own it has no writer.
        return (ProposedViewSize(width: min(width, whole.rounded(.up)), height: nil), true)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let actions = subviews[1].sizeThatFits(.unspecified)
        let width = proposal.width ?? subviews[0].sizeThatFits(.unspecified).width + 3 * gap + actions.width
        let (moment, isStacked) = fit(subviews, in: width)
        guard isStacked else { return CGSize(width: width, height: MacTokens.titleBar) }
        return CGSize(width: width, height: subviews[0].sizeThatFits(moment).height + actions.height + 3 * gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (moment, isStacked) = fit(subviews, in: bounds.width)
        if isStacked {
            let under = bounds.minY + gap + subviews[0].sizeThatFits(moment).height + gap
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY + gap), proposal: moment)
            subviews[1].place(at: CGPoint(x: bounds.minX + MacTokens.space3, y: under), proposal: .unspecified)
        } else {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: moment)
            subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
        }
        if subviews.count > 2 { subviews[2].place(at: bounds.origin, proposal: moment) }
    }
}

/// The picked version's moment, which opens the list of the others. Its writer
/// shows where both fit whole, then the title shortens.
private struct VersionsPill: View {
    let title: String
    var phrase: String? = nil
    var open = false
    var action: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    if let phrase { PageTitle(title, count: phrase, shortens: true) }
                    PageTitle(title, shortens: true)
                }
                KoreIcon(name: "ChevronDown", size: 12).foregroundStyle(MacTokens.textMuted)
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(height: MacTokens.rowSingle)
            .background(Capsule().fill(open ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .accessibilityLabel(["Versions", title, phrase].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("versions.pill")
    }
}
