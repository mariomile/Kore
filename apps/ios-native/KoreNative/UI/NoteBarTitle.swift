import SwiftUI

/// The middle of a note's bar: the note, or how many blocks are selected.
/// Both are always in the bar, and one fades into the other in place. Two
/// toolbar items trading places slid in from the bar's left corner: the bar
/// lays a new item out inside the animation that brings it.
struct NoteBarMiddle: View {
    let title: String
    let folder: String
    let chrome: NoteChromeModel
    /// The page's middle, across the window.
    let pageMiddle: CGFloat?
    @State private var blocks = BlockSelectionModel.shared

    var body: some View {
        let selecting = blocks.active
        ZStack {
            NoteBarTitle(title: title, folder: folder, chrome: chrome)
                .shown(!selecting)
            // Beside a long title the bar gives this item all the room there
            // is, more on the left than on the right, where Done is wider.
            BlockSelectionCount()
                .fixedSize()
                .visualEffect { [pageMiddle] count, proxy in
                    count.offset(x: pageMiddle.map { $0 - proxy.frame(in: .global).midX } ?? 0)
                }
                .shown(selecting)
        }
        // Nothing here moves with the selection's own animation.
        .transaction { $0.animation = nil }
    }
}

private extension View {
    /// Fades in and out where it stands; out, it is not there to touch or hear.
    func shown(_ shown: Bool) -> some View {
        allowsHitTesting(shown)
            .accessibilityHidden(!shown)
            .animation(.koreFade) { $0.opacity(shown ? 1 : 0) }
    }
}

/// The middle of a note's bar. As on Tauri (screens/note.tsx): the folder
/// until the note's own title scrolls away, then the title in its place. The
/// title rises into the bar with the scroll, as a large title collapsing into
/// it. Under it stands the section on screen, and a tap opens the outline.
struct NoteBarTitle: View {
    let title: String
    let folder: String
    let chrome: NoteChromeModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let collapse = chrome.titleCollapse
        ZStack {
            if !folder.isEmpty {
                NoteBreadcrumb(folder: folder)
                    .opacity(1 - collapse)
                    .accessibilityHidden(chrome.pastTitle)
                    .allowsHitTesting(!chrome.pastTitle)
            }
            NoteOutlineButton(title: title, section: chrome.section, open: chrome.openOutline)
                .opacity(collapse)
                .offset(y: reduceMotion ? 0 : (1 - collapse) * Tokens.space2)
                .accessibilityHidden(!chrome.pastTitle)
                .allowsHitTesting(chrome.pastTitle && chrome.section != nil)
        }
        .animation(.linear(duration: 0.08), value: collapse)
    }
}

/// The note's title over the section on screen; the title alone, and only
/// text, when there is no section to name.
private struct NoteOutlineButton: View {
    let title: String
    let section: String?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(spacing: 0) {
                Text(title)
                    .font(.koreBar(.headline, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                if let section {
                    HStack(spacing: Tokens.space1) {
                        Text(section)
                            .font(.koreBar(.secondary, .medium))
                            .lineLimit(1)
                            .contentTransition(.opacity)
                        KoreIcon(name: "ChevronDown", size: 12)
                    }
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .transition(.opacity)
                }
            }
            .frame(height: KoreLayout.target)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .animation(.koreFade, value: section)
        .accessibilityLabel(title)
        .accessibilityValue(section ?? "")
        .accessibilityHint(section == nil ? "" : "Shows the outline")
        .accessibilityAddTraits(section == nil ? .isStaticText : [])
        .accessibilityRemoveTraits(section == nil ? .isButton : [])
        .accessibilityIdentifier("note-bar-title")
    }
}

extension Font {
    /// A role's face in a bar of two lines: it follows the text size until
    /// they fill the bar, which is as tall at every text size.
    static func koreBar(_ role: KoreTokensGen.Role, _ weight: Tokens.Weight) -> Font {
        .inter(min(Tokens.role(role).pointSize, role.iPhone.size * 1.15), weight)
    }
}
