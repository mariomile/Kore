import SwiftUI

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
            // The largest text sizes leave no room for two lines in a bar.
            ViewThatFits(in: .vertical) {
                VStack(spacing: 0) {
                    name
                    if let section {
                        HStack(spacing: Tokens.space1) {
                            Text(section)
                                .font(.kore(.secondary, .medium))
                                .lineLimit(1)
                                .contentTransition(.opacity)
                            KoreIcon(name: "ChevronDown", size: 12)
                        }
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .transition(.opacity)
                    }
                }
                name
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

    private var name: some View {
        Text(title)
            .font(.kore(.headline))
            .foregroundStyle(Color(token: Tokens.text))
            .lineLimit(1)
    }
}
