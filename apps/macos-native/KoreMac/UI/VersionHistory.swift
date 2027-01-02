import AppKit
import SwiftUI

// ••• > Version history (⌥⌘H) over the note in its own pane: the page as it
// was, with what the version changed on its washes; "Close" and "Restore this
// version" above it, and at its foot the ribbon of them all, the note as it is
// now last. A drag along it goes from one to the next word by word. The date
// above opens the list: Kore Cloud's versions and the vault's Git history, by
// day, each with who wrote it. Esc goes back.

/// The history over the note's page; the editor stays mounted under it, so
/// nothing typed is lost.
struct VersionHistoryView: View {
    let path: String
    /// Writes a version as the note's text, as a typed edit.
    let restore: (HistoryItem) -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @State private var history: NoteHistory?
    @State private var scrub = VersionScrub()
    @State private var filter = HistoryFilter.all.rawValue
    /// Private now, or in a version read here.
    @State private var isPrivate = false
    @State private var restoring = false
    @State private var retrying = false
    /// The list, under where the moment was as it opened.
    @State private var listOpen = false
    @State private var listAnchor = CGRect.zero
    @State private var pillFrame = CGRect.zero

    /// The version under the hand, else the one picked.
    private var item: HistoryItem? { item(at: scrub.nearest) }
    /// Still as it is now: nothing to restore.
    private var onNow: Bool { item?.isNow ?? true }

    private static let bar = "versions.bar"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            bar
            if let failure = history?.failure { failureLine(failure) }
            preview
            if scrub.versions.count > 1 { ribbon }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in listOpen = false }
        .background(MacTokens.surface)
        .background(HistoryKeys(press: press))
        .task(id: path) { await load() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Version history")
    }

    private func item(at index: Int) -> HistoryItem? {
        guard scrub.versions.indices.contains(index) else { return nil }
        return history?.items.first { $0.id == scrub.versions[index].id }
    }

    private func list(pick: @escaping (HistoryItem.ID) -> Void) -> VersionList {
        VersionList(history: history, picked: item?.id, filter: $filter, retrying: retrying, pick: pick, retry: retry)
    }

    // MARK: The picked version

    /// In line with the page's corner, the moment opens the list. Its writer
    /// goes first where room is short, then the actions take a row of their own.
    private var bar: some View {
        VersionsBar {
            moment
            HStack(spacing: MacTokens.space2) {
                closeButton
                if !onNow { restoreButton }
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
            VersionListPopover(list: list { scrub.pick($0); listOpen = false }, show: { scrub.pick($0) }, close: { listOpen = false })
        }
    }

    /// A lone page has its split and ••• buttons at the end of this line.
    private var cornerRoom: CGFloat {
        visibility.split ? MacTokens.space4 : PaneCorner.room(for: .note(path))
    }

    private var momentTitle: String { onNow ? noteTitle : item?.moment ?? noteTitle }

    @ViewBuilder private var moment: some View {
        if let history, !history.isEmpty {
            VersionsPill(title: momentTitle, phrase: item?.phrase, open: listOpen) {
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

    private var restoreButton: some View {
        SettingsButton(title: "Restore", kind: .primary, working: restoring) { restorePicked() }
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel("Restore this version")
    }

    @ViewBuilder private var preview: some View {
        if history?.isEmpty == true {
            EmptyState(icon: "History", title: "No versions yet",
                       detail: "They show up here once Kore Cloud or the vault’s backup keeps your edits.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let shown = scrub.shown {
            // The whole column: the text view keeps its own reading width
            // and margins, so a table gets the room it has in the note.
            VersionText(step: scrub.step(into: shown.into), id: scrub.versions[shown.into].id, edge: shown.edge, isPrivate: isPrivate)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            Color.clear
        }
    }

    /// As wide as the text above it.
    private var ribbon: some View {
        VersionRibbon(scrub: scrub, inks: .init(bar: MacTokens.surfaceActive, sitting: MacTokens.accentSoft, hand: MacTokens.accent),
                      words: [item?.moment, item?.phrase, item.flatMap { $0.isNow ? nil : $0.summary }].compactMap { $0 }.joined(separator: ", "),
                      settle: MacTokens.reduceMotion ? .koreFade : MacTokens.smooth) { index in
            if let item = item(at: index) { HistoryAvatar(who: item.who, agent: item.agent, icon: item.icon, size: 16) }
        }
        .frame(maxWidth: MacTokens.readingWidth)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, MacTokens.space8)
        .padding(.vertical, MacTokens.space3)
        .onChange(of: scrub.nearest) { if scrub.hand != nil { MacAppearance.knock(.alignment) } }
    }

    private var noteTitle: String {
        store.note(at: path)?.displayTitle ?? NoteNaming.stem(path)
    }

    // MARK: Work

    private func load() async {
        let found = await HistoryItem.load(path: path, store: store, cloud: session.cloud)
        guard !Task.isCancelled else { return }
        // With nothing kept to pick, the note as it is now was nobody's choice.
        let chosen = history?.kept.isEmpty == true ? nil : item?.id
        let asked = session.historyCommit.flatMap { commit in found.items.first { $0.commit == commit }?.id }
        session.historyCommit = nil
        history = found
        isPrivate = found.items.contains { NoteText.isPrivate($0.text) }
        // The newest one kept: what it changed says more than the note itself.
        let wanted = asked ?? found.items.first { $0.id == chosen }?.id ?? found.kept.first?.id
        scrub.show(found.items.map { VersionScrub.Version(id: $0.id, date: $0.date, writer: $0.writerKey, text: $0.text) }, picking: wanted)
    }

    /// Kore Cloud asked again; the picked version stays picked.
    private func retry() {
        retrying = true
        Task { await load(); retrying = false }
    }

    private func restorePicked() {
        scrub.letGo()
        guard let item, !item.isNow else { return }
        restoring = true
        Task {
            if let at = item.writtenAt { await session.cloud?.noteReason(path, why: "Restored the version of \(at)") }
            restore(item)
            restoring = false
            close()
        }
    }

    /// The arrows go from version to version, with Option from sitting to
    /// sitting, and Esc calls a drag off before it closes the page.
    private func press(_ event: NSEvent) -> Bool {
        guard !listOpen, scrub.versions.count > 1 else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53, flags.isEmpty, scrub.hand != nil { scrub.cancel(); return true }
        guard flags.isSubset(of: .option) else { return false }
        switch event.specialKey {
        case .leftArrow: flags.isEmpty ? scrub.move(by: -1) : scrub.moveSitting(by: -1)
        case .rightArrow: flags.isEmpty ? scrub.move(by: 1) : scrub.moveSitting(by: 1)
        case .home where flags.isEmpty: scrub.move(by: -scrub.versions.count)
        case .end where flags.isEmpty: scrub.move(by: scrub.versions.count)
        default: return false
        }
        return true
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

extension MacSession {
    /// Writes a version as the note's text, one edit of it: Undo in the notice
    /// brings today's back, unless the note was written in since.
    func restore(_ item: HistoryItem, in handle: EditorHandle) {
        guard let before = handle.text else { return }
        let text = NoteVersions.restored(item.text, over: before)
        handle.rewrite { _ in text }
        notify("Restored the version of \(item.moment)", undo: { handle.rewrite { $0 == text ? before : $0 } })
    }
}

/// The history's keys while its window has them and nobody is typing in it:
/// the page is read, so no view of it takes the arrows by itself. The note
/// under it is let go of as it opens, and has the caret again once it closes.
private struct HistoryKeys: NSViewRepresentable {
    let press: (NSEvent) -> Bool

    func makeNSView(context: Context) -> Watch { Watch() }
    func updateNSView(_ view: Watch, context: Context) { view.press = press }
    static func dismantleNSView(_ view: Watch, coordinator: ()) { view.stop() }

    final class Watch: NSView {
        var press: (NSEvent) -> Bool = { _ in false }
        private var keys: Any?
        private weak var note: NSTextView?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window, event.window === window, (window.firstResponder as? NSTextView)?.isEditable != true else { return event }
                return press(event) ? nil : event
            }
            // Laid out by then: a note written in another pane keeps its caret.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, let text = window.firstResponder as? NSTextView, text.isEditable, !text.isFieldEditor,
                      convert(bounds, to: nil).intersects(text.convert(text.visibleRect, to: nil)) else { return }
                note = text
                window.makeFirstResponder(nil)
            }
        }

        func stop() {
            if let note, let window = note.window, window.firstResponder === window { window.makeFirstResponder(note) }
            note = nil
            if let keys { NSEvent.removeMonitor(keys) }
            keys = nil
        }
    }
}
