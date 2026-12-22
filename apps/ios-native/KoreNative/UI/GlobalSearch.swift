import SwiftUI

/// Opens the global search sheet: pulling down from the top of a root screen
/// (Spotlight's gesture, Kore's mobile/pull-to-search.tsx) does. Absent while
/// the keyboard is up, as Kore's is off while typing.
struct OpenSearchAction: Equatable {
    let run: () -> Void
    func callAsFunction() { run() }
    /// The app installs one, and every one opens the same sheet: equal, so
    /// a redraw of the app's root does not redraw every screen that reads it
    /// (see `OpenNoteAction.stack`).
    static func == (_: Self, _: Self) -> Bool { true }
}

extension EnvironmentValues {
    @Entry var openSearch: OpenSearchAction? = nil
}

extension View {
    /// Pull down from the top of this screen to open global search.
    func pullToSearch() -> some View { modifier(PullToSearch()) }
}

/// A vertical pull that starts with the screen's scroller at its top, drawn
/// as a "Search" capsule that drops in and fills with the accent once
/// letting go would open search, with a snap as it arms. It watches the
/// touch beside the scroll views, never taking it from them, so scrolling
/// and the Daily day pager (a mostly sideways drag) are untouched.
private struct PullToSearch: ViewModifier {
    /// How far (pt) a pull must travel before letting go opens search.
    private static let threshold: CGFloat = 72

    @Environment(\.openSearch) private var openSearch
    @State private var progress: CGFloat = 0
    @State private var armed = false

    func body(content: Content) -> some View {
        content
            .gesture(PullPan(isEnabled: openSearch != nil, changed: { distance in
                progress = min(1, max(0, distance / Self.threshold))
                armed = progress >= 1
            }, ended: {
                let open = armed
                progress = 0
                armed = false
                if open, !PinchIn.recent { openSearch?() }
            }))
            .overlay(alignment: .top) {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "Search", size: 18)
                    Text("Search").font(.kore(.control, .medium))
                }
                .foregroundStyle(Color(token: armed ? Tokens.textOnAccent : Tokens.textSecondary))
                .padding(.horizontal, Tokens.space5)
                .frame(height: 44)
                .glassEffect(armed ? .regular.tint(Color(token: Tokens.accentFill)) : .regular, in: .capsule)
                .padding(.top, Tokens.space2)
                .offset(y: (progress - 1) * 60)
                .opacity(min(1, progress * 4))
                .animation(.koreFade, value: armed)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .koreFeedback(.impact(weight: .medium), trigger: armed) { _, now in now }
    }
}

/// The downward pan behind pull to search. It begins only for a mostly
/// vertical, downward drag whose nearest vertical scroller is at its top,
/// runs alongside the scroll views and cancels nothing. The page under it
/// holds still: the pull moves search, so that scroller gives up its
/// overscroll until the finger lifts.
private struct PullPan: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    let changed: (CGFloat) -> Void
    let ended: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// The vertical scroller under the finger, none over a header.
        private weak var scroller: UIScrollView?

        /// Keeps the page at its top while a pull runs, and lets it bounce again after.
        func holdPage(_ hold: Bool) { scroller?.bouncesVertically = !hold }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            scroller = nil
            guard let pan = recognizer as? UIPanGestureRecognizer, let root = pan.view else { return false }
            // A held block moves with the finger, downward too: never a pull.
            guard !BlockDrag.holding else { return false }
            // Two fingers are a pinch (Daily's zoom to the month), not a pull.
            guard pan.numberOfTouches < 2 else { return false }
            let v = pan.velocity(in: root)
            guard v.y > 0, v.y > abs(v.x) else { return false }
            // The scroller under the finger, or none (a header): at its top.
            var view = root.hitTest(pan.location(in: root), with: nil)
            while let node = view, node !== root {
                if let scroll = node as? UIScrollView, scroll.contentSize.height > scroll.bounds.height || scroll.alwaysBounceVertical {
                    scroller = scroll
                    return scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 16
                }
                view = node.superview
            }
            return true
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = false
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began: context.coordinator.holdPage(true)
        case .changed:
            // A block lifted, or a second finger down (a pinch), after the
            // pull began: the pull lets go.
            if BlockDrag.holding || recognizer.numberOfTouches > 1 || PinchIn.recent {
                changed(0)
                recognizer.isEnabled = false
                recognizer.isEnabled = isEnabled
            } else {
                changed(recognizer.translation(in: recognizer.view).y)
            }
        case .ended, .cancelled, .failed:
            context.coordinator.holdPage(false)
            ended()
        default: break
        }
    }
}

/// The rows of global search, drawn again only when the notes or the words
/// that found them change, not on every letter typed in the field above.
private struct GlobalSearchRows: View, Equatable {
    let notes: [NoteSummary]
    let words: String
    let zoom: Namespace.ID
    /// The note's type, named on its place line.
    let typeOf: (String) -> NoteType?
    let open: (NoteSummary) -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool { a.words == b.words && a.notes == b.notes }

    var body: some View {
        // Every row says where its note lives and what it is, so two notes
        // with one name read apart without a folder hint (Rex's session rows).
        LazyVStack(spacing: 0) {
            ForEach(notes) { note in
                NoteRowButton(note: note, zoom: zoom, open: { note in
                    // The note opens on the words that found it.
                    IntentInbox.shared.anchor = words.isEmpty ? nil : NoteAnchor(path: note.path, target: words, find: true)
                    open(note)
                }, swipe: true) { NoteRow(note: note, highlight: words, place: NotePlace.line(path: note.path, typeName: typeOf(note.path)?.name) ?? "") }
            }
        }
        .padding(.horizontal, Tokens.screenMargin)
        .padding(.bottom, Tokens.space4)
    }
}

/// Global search, a full-screen sheet over whatever is showing: the field
/// focused, the same ranked results and operators as All notes' search, and
/// the notes changed last (pinned on top) while the field is empty. Opening
/// a result closes the sheet and the note opens; Cancel leaves the screen
/// underneath as it was (mobile/global-search-sheet.tsx).
struct GlobalSearchSheet: View {
    /// A query to start from (a `kore://search?q=` link), taken once. A
    /// binding: the cover is built before the App's state settles.
    @Binding var seed: String
    let open: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: Found?
    /// The progress line shows under a miss only while the keyboard hides the pill.
    @State private var keyboard = KeyboardWatch()
    @FocusState private var focused: Bool
    @Namespace private var zoom

    /// The notes found and the words that found them, set together: the rows
    /// mark the words their results came from, so a keystroke redraws the
    /// list once, when its results arrive.
    private struct Found {
        var words: String
        var notes: [NoteSummary]
    }

    private struct Asked: Equatable {
        let words: String
        let isReading: Bool
    }

    var body: some View {
        let typed = searchText.trimmingCharacters(in: .whitespaces)
        let notes = typed.isEmpty ? store.notes.filter(\.pinned) + store.notes.filter { !$0.pinned } : (results?.notes ?? [])
        VStack(spacing: 0) {
            HStack(spacing: Tokens.space2) {
                SearchPill(placeholder: "Search anything…", text: $query, focused: $focused)
                Button("Cancel") { dismiss() }
                    .font(.kore(.row, .medium))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, Tokens.space4)
            .padding(.top, Tokens.space2)
            .padding(.bottom, Tokens.space3)

            ScrollView {
                GlobalSearchRows(notes: notes, words: typed.isEmpty ? "" : results?.words ?? "", zoom: zoom, typeOf: { [store] in store.types(of: $0).first }, open: open)
                    .equatable()
            }
            .scrollDismissesKeyboard(.immediately)
            .overlay {
                if store.loaded || store.firstReadShown != nil, notes.isEmpty, !typed.isEmpty, results != nil {
                    // While a first read runs a miss only means "not read yet" (Tauri #975).
                    let reading = store.firstReadShown
                    EmptyState(title: reading == nil ? "No matches" : "No matches yet", icon: "SearchOff",
                               message: "Nothing in your vault matches “\(typed)”" + (reading == nil ? "." : " yet.")
                                   + (reading.map { keyboard.visible ? "\n" + $0.label : "" } ?? ""))
                } else if store.loaded, notes.isEmpty, typed.isEmpty {
                    EmptyState(title: "No notes yet", icon: "Notes", message: "Tap + to write your first one.")
                }
            }
        }
        .background(Color(token: Tokens.surfaceApp))
        .onAppear {
            if !seed.isEmpty { query = seed; seed = "" }
            focused = true
            let index = store.vault.index
            Task.detached(priority: .userInitiated) { index?.warm() }
        }
        // Another `korenative://search?q=` while the sheet is open.
        .onChange(of: seed) { _, next in
            if !next.isEmpty { query = next; seed = "" }
        }
        // Asked again once the first read ends: until then it finds what is read.
        .task(id: Asked(words: typed, isReading: !store.loaded)) {
            store.cancelSearch()
            guard !typed.isEmpty else { results = nil; return }
            // From the words changing to the first frame showing their results.
            Perf.shared.begin("search_results")
            // Straight away, as All notes' search: a newer keystroke cancels
            // this task and interrupts its query inside SQLite.
            let found = await store.lookup(typed)
            guard !Task.isCancelled else { return }
            PerfBench.lap("looked_up", of: "search_results")
            results = Found(words: typed, notes: found)
            PerfBench.afterNextFrame { Perf.shared.end("search_results") }
        }
    }

    /// The words searched, operators included: this sheet has no tag
    /// suggestions row, so a typed `#tag` filters as it is.
    private var searchText: String { query }
}
