import AppKit
import SwiftUI

/// Right-click on the back (or forward) arrow: the pages that way, nearest
/// first, as Safari's arrows list them (history-menu.tsx). Picking one jumps
/// straight there. With nothing that way there is no menu.
struct HistoryMenu: ViewModifier {
    /// The pages that way, the nearest last.
    let pages: [MacRoute]
    /// Goes that many pages that way.
    let go: (Int) -> Void
    @Environment(MacSession.self) private var session

    /// The most pages one menu lists.
    static let most = 12

    func body(content: Content) -> some View {
        content.contextMenu {
            ForEach(Array(pages.reversed().prefix(Self.most).enumerated()), id: \.offset) { index, page in
                Button { go(index + 1) } label: {
                    Label { Text(name(of: page)) } icon: {
                        if let icon = NSImage.kore(page.tabIcon, size: MacTokens.sidebarIcon, color: .labelColor) { Image(nsImage: icon) }
                    }.menuIcon()
                }
            }
        }
    }

    /// A day by its date, a page by its tab's title.
    private func name(of page: MacRoute) -> String {
        switch page {
        case .today: "Today"
        case .day(let day): DateDisplay.weekdayShort(day)
        default: session.title(of: page)
        }
    }
}
