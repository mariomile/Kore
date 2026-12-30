import SwiftUI

/// What stands at the pages' bottom edge: the tab bar, the selected blocks'
/// actions or the front page's own button in its place, nothing while writing. A view of its own, as each
/// thing here is: what the keyboard, the bar or a selection changes is read
/// by what changes with it, never around the pages (`TabPages`).
struct PagesBar<Tabs: View>: View {
    let keyboard: KeyboardWatch
    let tabs: Tabs
    private let bar = BarVisibility.shared

    init(keyboard: KeyboardWatch, @ViewBuilder tabs: () -> Tabs) {
        self.keyboard = keyboard
        self.tabs = tabs()
    }

    var body: some View {
        // Selected blocks: their action bar takes the tab bar's place.
        if BlockSelectionModel.shared.active {
            BlockActionBar().comesFromBelow()
        } else if !keyboard.visible, let button = bar.button {
            FrontPageButton(button: button)
        } else if !keyboard.visible, !FocusMode.shared.active {
            tabs
                // As wide as the page: the fade behind takes its width.
                .frame(maxWidth: .infinity)
                .offset(y: bar.hidden ? KoreTabBar.clearance + Tokens.space8 : 0)
                .opacity(bar.hidden ? 0 : 1)
                .allowsHitTesting(!bar.hidden)
                // The page fades into the app surface
                // under the bar (the editor is UIKit
                // and gets no scroll edge effect), so
                // a line never reads through the icons.
                .background(alignment: .bottom) { BarFade(shown: !bar.hidden) }
        }
    }
}

/// The iPad's side of `PagesBar`: its tabs are a rail that stays.
struct RailBar: View {
    let keyboard: KeyboardWatch

    var body: some View {
        if BlockSelectionModel.shared.active {
            // No wider than an iPhone's.
            BlockActionBar().panelWidth(upTo: 480).comesFromBelow()
        } else if !keyboard.visible, let button = BarVisibility.shared.button {
            FrontPageButton(button: button)
        }
    }
}

/// The front page's own button, in the tab bar's place.
private struct FrontPageButton: View {
    let button: PageButton

    var body: some View {
        PageButtonBar(button: button)
            .frame(maxWidth: .infinity)
            .background(alignment: .bottom) { BarFade(shown: button.fadesPage && !BarVisibility.shared.hidden) }
            .comesFromBelow()
    }
}

/// The page fades into the app surface under the bar.
private struct BarFade: View {
    /// Solid behind the icons, clear a line above them.
    private static let height: CGFloat = 84
    let shown: Bool

    var body: some View {
        LinearGradient(stops: [.init(color: Color(token: Tokens.surfaceApp).opacity(0), location: 0),
                               .init(color: Color(token: Tokens.surfaceApp), location: 0.46)],
                       startPoint: .top, endPoint: .bottom)
            // Down to the screen's edge too.
            .ignoresSafeArea(edges: .bottom)
            .frame(height: Self.height)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(false)
    }
}

private extension View {
    func comesFromBelow() -> some View {
        transition(ReduceMotion.isOn ? .opacity : .move(edge: .bottom).combined(with: .opacity))
    }
}

/// What goes on in the background, over the tab bar: work under way, the
/// vault's first read, a voice memo. Away while writing or selecting.
struct PagesPills: View {
    let keyboard: KeyboardWatch
    let firstRead: () -> FirstReadPill

    var body: some View {
        if !keyboard.visible, !BlockSelectionModel.shared.active {
            VStack(spacing: Tokens.space2) {
                OperationsPills()
                firstRead()
                AudioMemoPill()
            }
            .padding(.bottom, (BarVisibility.shared.hidden ? 0 : KoreTabBar.clearance) + Tokens.space2)
        }
    }
}

/// One view while blocks are selected, another while none is; a block being
/// carried to a day counts as none.
struct WhileSelecting<Selected: View, Idle: View>: View {
    let selected: Selected
    let idle: Idle

    init(@ViewBuilder _ selected: () -> Selected, @ViewBuilder otherwise idle: () -> Idle) {
        self.selected = selected()
        self.idle = idle()
    }

    var body: some View {
        if BlockSelectionModel.shared.active, !DayDrop.shared.active { selected } else { idle }
    }
}

private struct TabBarRoom: ViewModifier {
    let keyboard: KeyboardWatch

    func body(content: Content) -> some View {
        content.environment(\.tabBarClearance, keyboard.visible ? 0 : KoreTabBar.clearance)
    }
}

private struct MovesWithKeyboard: ViewModifier {
    let keyboard: KeyboardWatch

    func body(content: Content) -> some View {
        content.animation(.koreSnappy, value: keyboard.visible)
    }
}

extension View {
    /// The room the tab bar takes from the pages, none while the keyboard is up.
    func tabBarRoom(_ keyboard: KeyboardWatch) -> some View { modifier(TabBarRoom(keyboard: keyboard)) }

    /// What the keyboard moves here moves on a spring.
    func movesWithKeyboard(_ keyboard: KeyboardWatch) -> some View { modifier(MovesWithKeyboard(keyboard: keyboard)) }
}
