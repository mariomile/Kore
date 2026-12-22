import SwiftUI

/// Keyboard shortcuts (Tauri's shortcuts dialog): every key Kore binds on
/// this Mac, grouped as the menus group them, in pill keycaps.
struct ShortcutsSheet: View {
    @Environment(\.koreDismiss) private var dismiss

    private static var groups: [(String, [(String, String)])] { [
        ("Notes", [("New note", "⌘N"), ("New chat", "⇧⌘N"), ("Record audio memo", "⇧⌘R"), ("Search or quick open", "⌘K"), ("Commands", "⌘K then >"),
                   ("Quick Entry, from anywhere", QuickEntry.shortcut.label)]),
        ("Go to", [("Today", "⌘D"), ("All notes", "⇧⌘A"), ("Tasks", "⌘T"), ("Chat", "⌘J"),
                   ("Back", "⌘["), ("Forward", "⌘]"), ("Previous day", "⌥⌘←"), ("Next day", "⌥⌘→")]),
        ("Tabs and panels", [("New tab", "⌥⌘T"), ("Close tab", "⌘W"), ("Reopen closed tab", "⇧⌘T"), ("Go to tab", "⌥⌘1–⌥⌘9"), ("Next tab", "⌃⇥"), ("Previous tab", "⌃⇧⇥"),
                             ("Toggle sidebar", "⌘\\"), ("Version history", "⌥⌘H"), ("Similar notes", "⌥⌘S"), ("Settings", "⌘,")]),
        ("Split panes", [("Split right", "⌥⌘\\"), ("Split down", "⌥⌘⇧\\"), ("Zoom the pane", "⌥⌘↩"), ("Go to the pane beside", "⌥⌘←→↑↓"), ("Close the pane", "⌘W"),
                         ("Open to the right", "⌘-click")]),
        ("Tasks", [("New task", "Q"), ("Next task, beside this one", "↩"), ("Select the task above or below", "↑ ↓"), ("Extend the selection", "⇧↑ ⇧↓ or ⇧-click"),
                   ("Select one more", "⌘-click"), ("Select all", "⌘A"), ("Complete or reopen", "⌘↩"), ("Move to…", "M or ⇧⌘M"), ("Schedule", "⇧⌘S"),
                   ("Cycle priority", "⇧⌘P"), ("Convert to bullet", "⇧⌘K"), ("Delete", "⌘⌫"), ("Filters", "⇧⌘E"), ("Go to Inbox, Today, Upcoming, Projects, All", "G then I T U P A")]),
        ("Writing", [("Bold", "⌘B"), ("Italic", "⌘I"), ("Link the selection", "⌘K"), ("Toggle a task", "⌘↩"),
                     ("Heading 1 to 6", "⌘1…⌘6"), ("Body text", "⌘0"), ("Numbered list", "⇧⌘7"), ("Bulleted list", "⇧⌘8"), ("Checklist", "⇧⌘9"), ("Indent, outdent", "⌘] ⌘["),
                     ("Slash menu", "/"), ("Link a note", "[[ or ⇧⌘K"), ("Fold section", "⌥⌘["), ("Unfold section", "⌥⌘]"), ("Move block up", "⌥↑"), ("Move block down", "⌥↓"), ("Turn into a page, or back", "⌥⌘P"), ("Move to a note", "⇧⌘M"), ("Zoom into block", "⌘⇧."), ("Zoom out", "⌘⇧,"),
                     ("Find in the note", "⌘F"), ("Next match, previous match", "⌘G ⇧⌘G"), ("Focus mode", "⌃⇧⌘F"), ("Undo", "⌘Z"), ("Redo", "⇧⌘Z")]),
    ] }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            HStack {
                Text("Keyboard shortcuts").font(MacTokens.headline).foregroundStyle(MacTokens.text)
                Spacer()
                Button { dismiss() } label: {
                    KoreIcon(name: "Close", size: 14).foregroundStyle(MacTokens.textMuted).frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.korePlain)
                .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: MacTokens.space6, alignment: .top), GridItem(.flexible(), alignment: .top)],
                          alignment: .leading, spacing: MacTokens.space6) {
                    ForEach(Self.groups, id: \.0) { title, rows in
                        VStack(alignment: .leading, spacing: MacTokens.space1) {
                            Text(title).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                                .padding(.bottom, MacTokens.space1)
                            ForEach(rows, id: \.0) { label, keys in
                                HStack {
                                    Text(label).font(MacTokens.row).foregroundStyle(MacTokens.text)
                                    Spacer(minLength: MacTokens.space3)
                                    Text(keys).font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.textSecondary)
                                        .padding(.horizontal, MacTokens.space2).frame(height: 22)
                                        .background(Capsule().fill(MacTokens.surfaceHover))
                                }
                                .frame(minHeight: MacTokens.rowSingle)
                            }
                        }
                    }
                }
            }
        }
        .padding(MacTokens.space6)
        .frame(width: 680, height: 520)
    }
}
