import AppKit
import SwiftUI

/// Split controls live outside the scrolling page. The window owns the
/// single-pane split menu, so no page has to guess a trailing inset.
struct PaneRoot: View {
    let page: KeptPage
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility
    /// The page's own words for its title, when it is about one note.
    @State private var about: AboutNote?

    var body: some View {
        VStack(spacing: 0) {
            // A file outside the vault has a line of its own, with the corner in it.
            if visibility.split, !page.route.isOutside {
                HStack(spacing: MacTokens.space2) {
                    PaneTitle(route: page.place(in: session), about: about)
                    SplitPaneCorner(pane: page.pane, route: page.route)
                }
                .padding(.horizontal, MacTokens.space3)
                .frame(height: MacTokens.titleBar)
                // No line under it: space and tone part it from the page.
            }
            PageView(route: page.route)
                .environment(\.paneID, page.pane)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .overlay(alignment: .topTrailing) { PageCorner(page: page) }
                .onPreferenceChange(AboutNote.Key.self) { about = $0 }
        }
    }
}

/// A split pane's corner, shorter where the pane is narrow.
struct SplitPaneCorner: View {
    let pane: MacPane.ID
    let route: MacRoute

    var body: some View {
        ViewThatFits(in: .horizontal) {
            PaneCorner(pane: pane, route: route, split: true)
            PaneCorner(pane: pane, route: route, split: true, compact: true)
        }
        .layoutPriority(1)
    }
}

/// A split pane's title, in the page's own words when it is about one note.
/// On Flat, with no card to stand out, only the pane with the focus wears its
/// title in full ink.
private struct PaneTitle: View {
    let route: MacRoute
    let about: AboutNote?
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility
    @AppStorage(MacLook.key) private var look = MacLook.standard

    var body: some View {
        let flat = look == .flat
        if let about {
            AboutNoteTitle(about: about, ink: flat && !visibility.focused ? MacTokens.textSecondary : MacTokens.text)
        } else {
            Text(session.title(of: route))
                .font(MacTokens.row)
                .foregroundStyle(flat && visibility.focused ? MacTokens.text : MacTokens.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The page's top right corner: Find's bar while it is open on this page's
/// note, else a lone pane's split and •••, which sit in the card and not in
/// the window's band above it (Mario 2026-12-19: "devono stare dentro...
/// sfruttiamo meglio lo spazio sopra").
private struct PageCorner: View {
    let page: KeptPage
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility

    var body: some View {
        if session.noteFind?.session?.page === visibility {
            NoteFindCorner()
        } else if !visibility.split {
            PaneCorner(pane: page.pane, route: page.route, split: false)
                .frame(height: PaneCorner.bar(of: page.route))
                .padding(.trailing, PaneCorner.inset)
        }
    }
}

/// Keep the same filters and actions accessible in a narrow pane.
struct AdaptiveToolbar<Content: View>: View {
    let title: String
    var dismissOnSearch = false
    /// The page's top line, beside a lone pane's split and ••• buttons
    /// (they sit in the card's corner): it ends where they begin.
    var besideCorner = true
    @ViewBuilder let content: () -> Content
    @State private var expanded = false
    @Environment(\.pageVisibility) private var visibility

    var body: some View {
        ViewThatFits(in: .horizontal) {
            content()
            HStack(spacing: MacTokens.space2) {
                Text(title).font(MacTokens.headline).lineLimit(1)
                Spacer(minLength: 0)
                StripButton(icon: "MoreHorizontal", help: "\(title) options") { expanded.toggle() }
                    .popover(isPresented: $expanded) {
                        content().fixedSize().padding(MacTokens.space3)
                    }
            }
        }
        .padding(.trailing, besideCorner && !visibility.split ? PaneCorner.room - MacTokens.space5 : 0)
        .onChange(of: dismissOnSearch) { expanded = false }
    }
}

/// The split button and its menu, and the close button of a split's pane.
struct PaneCorner: View {
    /// From the card's right edge, and the room a page leaves beside it on
    /// its top line (the daily's date pill stands to its left).
    static let inset = MacTokens.space3
    static let room = room(for: .today)
    /// The room beside the corner on a page of `route`: its split button,
    /// its ••• when it has one, and the gap a page's own controls keep.
    static func room(for route: MacRoute) -> CGFloat {
        let buttons: CGFloat = PageMenuButton.shows(route) ? 2 : 1
        return buttons * 28 + (buttons - 1) * 2 + inset + MacTokens.space2
    }
    /// The height of the top line these buttons share with the page's own:
    /// a page with a title and tools there is taller than a note's.
    static func bar(of route: MacRoute) -> CGFloat {
        switch route {
        case .allNotes, .folder, .tag, .tasks, .activity, .insights, .browser, .file, .outside, .graph, .graphPart, .localGraph, .memory, .canvases, .canvas, .livePages, .trash, .base("", _): MacTokens.pageBar
        default: MacTokens.titleBar
        }
    }
    let pane: MacPane.ID
    let route: MacRoute
    let split: Bool
    var compact = false
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 2) {
            if split && !compact {
                PaneGrip(pane: pane)
                    .frame(width: 28, height: 28)
                    .help("Drag to move this pane")
            }
            Menu {
                Button("Split Right") { session.split(.right, from: pane) }
                Button("Split Down") { session.split(.bottom, from: pane) }
                if split {
                    let zoomed = session.tabs.front.zoomed
                    Divider()
                    Button(zoomed == pane ? "Show All Panes" : "Zoom This Pane") { session.tabs.front.toggleZoom(pane) }
                    Button("Swap with the Pane Beside") { session.tabs.front.swap(pane) }
                        .disabled(zoomed != nil)
                    Button("Move to Its Own Tab") { session.tabs.moveToTab(pane) }
                    Divider()
                    Button("Close Pane") { session.tabs.front.remove(pane) }
                }
            } label: {
                KoreIcon(name: "SplitRight", size: 14, spoken: compact ? "Pane options" : "Split")
                    .foregroundStyle(hovering ? MacTokens.text : MacTokens.textMuted)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .onPointer { hovering = $0 }
            .iconHelp(compact ? "Pane options" : "Split")
            if PageMenuButton.shows(route) {
                PageMenuButton(route: route, pane: pane)
            }
            if split && !compact {
                StripButton(icon: "Close", size: 14, muted: true, help: "Close pane  ⌘W") { session.tabs.front.remove(pane) }
            }
        }
        .restsWhileWriting(ChromeRest.fades(pane, in: session.tabs.front))
    }
}

/// The six-dot grip in a split pane's corner: drag it onto another pane to
/// move this one there (Mario 2026-12-18, "Maniglia nell'angolo").
private struct PaneGrip: NSViewRepresentable {
    let pane: MacPane.ID

    func makeNSView(context: Context) -> GripView { GripView(pane: pane) }
    func updateNSView(_ view: GripView, context: Context) {}

    final class GripView: NSView {
        let pane: MacPane.ID
        private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
        private var carrying = false { didSet { if carrying != oldValue { needsDisplay = true } } }
        private var pressed: NSPoint?

        init(pane: MacPane.ID) {
            self.pane = pane
            super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityLabel("Move this pane")
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override var intrinsicContentSize: NSSize { NSSize(width: 28, height: 28) }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseEntered(with event: NSEvent) { hovering = pointerLandsHere(event) }
        override func mouseExited(with event: NSEvent) { hovering = false }
        override func cursorUpdate(with event: NSEvent) {
            guard carrying || pointerLandsHere(event) else { return }
            (carrying ? NSCursor.closedHand : NSCursor.openHand).set()
        }

        private var area: PaneArea? {
            sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? PaneArea }.first
        }

        override func draw(_ dirtyRect: NSRect) {
            if hovering || carrying {
                MacTokens.ns(.surfaceHover).setFill()
                NSBezierPath(ovalIn: bounds).fill()
            }
            MacTokens.ns(hovering || carrying ? .text : .textMuted).setFill()
            let dot: CGFloat = 2.5, gap: CGFloat = 5
            for column in 0..<2 {
                for row in 0..<3 {
                    let x = bounds.midX + (CGFloat(column) - 0.5) * gap - dot / 2
                    let y = bounds.midY + CGFloat(row - 1) * gap - dot / 2
                    NSBezierPath(ovalIn: NSRect(x: x, y: y, width: dot, height: dot)).fill()
                }
            }
        }

        override func mouseDown(with event: NSEvent) { pressed = event.locationInWindow }

        override func mouseDragged(with event: NSEvent) {
            guard let pressed else { return }
            let point = event.locationInWindow
            // Past 5 pt a press is a carry (as the block grip).
            if !carrying, hypot(point.x - pressed.x, point.y - pressed.y) < 5 { return }
            if !carrying { carrying = true; NSCursor.closedHand.set() }
            area?.carry(pane, to: point)
        }

        override func mouseUp(with event: NSEvent) {
            pressed = nil
            guard carrying else { return }
            carrying = false
            area?.drop(pane)
            NSCursor.openHand.set()
        }
    }
}
