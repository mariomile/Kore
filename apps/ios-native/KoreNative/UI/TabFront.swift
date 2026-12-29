import SwiftUI

/// What a tab has on screen, for those outside its pages: the note, folder or
/// type it shows, and whether its pages are the ones on screen, as a long note behind another
/// tab waits to fill in (`PageFill`). One object for the tab's whole life,
/// which tells the notes itself: a value in the environment that changed with
/// the tab sent every tab change through every text of every page. A view
/// that needs it reads `isFront` and is redrawn alone.
@MainActor @Observable final class TabFront {
    var isFront = true {
        didSet {
            guard isFront != oldValue else { return }
            for fill in fills.allObjects { fill.isActive = isFront }
        }
    }
    /// A page of the tab: a note, a folder ("" is the vault's top) or a type, by its key.
    enum Shown: Equatable {
        case note(String), folder(String), type(String)
    }

    /// The pages this tab shows, the one on top last. A page that comes back
    /// under a swipe joins before the one leaving has gone, and goes again if
    /// the swipe is let go: the order tells which is on screen.
    @ObservationIgnored private var pages: [(id: UUID, shown: Shown)] = []
    /// The page on screen in this tab, if it is one of those.
    var shown: Shown? { pages.last?.shown }
    /// The note on screen in this tab, if it is on one.
    var note: String? { if case .note(let path)? = shown { path } else { nil } }

    func show(_ shown: Shown, on page: UUID) {
        if let at = pages.firstIndex(where: { $0.id == page }) { pages[at].shown = shown } else { pages.append((page, shown)) }
    }

    func leave(_ page: UUID) { pages.removeAll { $0.id == page } }

    private let fills = NSHashTable<PageFill>.weakObjects()

    func add(_ fill: PageFill) {
        fills.add(fill)
        fill.isActive = isFront
    }
}

/// This page shows `shown`: Chat, opened over a note, is about it, and a new
/// note is born in the folder or of the type on screen.
private struct ShowsPage: ViewModifier {
    let shown: TabFront.Shown?
    @Environment(\.tabFront) private var tabFront
    @State private var page = UUID()
    @State private var onScreen = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                onScreen = true
                tell()
            }
            .onChange(of: shown) { if onScreen { tell() } }
            .onDisappear {
                onScreen = false
                tabFront?.leave(page)
            }
    }

    private func tell() {
        if let shown { tabFront?.show(shown, on: page) } else { tabFront?.leave(page) }
    }
}

extension View {
    func shows(_ page: TabFront.Shown?) -> some View { modifier(ShowsPage(shown: page)) }
}
