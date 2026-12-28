import SwiftUI

/// What a tab has on screen, for those outside its pages: the note it shows,
/// and whether its pages are the ones on screen, as a long note behind another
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
    /// The notes this tab shows, the one on top last. A page that comes back
    /// under a swipe joins before the one leaving has gone, and goes again if
    /// the swipe is let go: the order tells which is on screen.
    @ObservationIgnored private var notes: [(page: UUID, path: String)] = []
    /// The note on screen in this tab, if it is on one.
    var note: String? { notes.last?.path }

    func show(_ path: String, on page: UUID) {
        if let at = notes.firstIndex(where: { $0.page == page }) { notes[at].path = path } else { notes.append((page, path)) }
    }

    func leave(_ page: UUID) { notes.removeAll { $0.page == page } }

    private let fills = NSHashTable<PageFill>.weakObjects()

    func add(_ fill: PageFill) {
        fills.add(fill)
        fill.isActive = isFront
    }
}

/// This page shows the note at `path`: Chat, opened over it, is about it.
private struct ShowsNote: ViewModifier {
    let path: String
    @Environment(\.tabFront) private var tabFront
    @State private var page = UUID()
    @State private var onScreen = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                onScreen = true
                tabFront?.show(path, on: page)
            }
            .onChange(of: path) { if onScreen { tabFront?.show(path, on: page) } }
            .onDisappear {
                onScreen = false
                tabFront?.leave(page)
            }
    }
}

extension View {
    func showsNote(_ path: String) -> some View { modifier(ShowsNote(path: path)) }
}
