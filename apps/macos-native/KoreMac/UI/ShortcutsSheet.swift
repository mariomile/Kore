import SwiftUI

/// Keyboard shortcuts (Tauri's shortcuts dialog): every key Kore binds on
/// this Mac, grouped as the menus group them, in pill keycaps.
struct ShortcutsSheet: View {
    @Environment(\.koreDismiss) private var dismiss

    private static var groups: [(String, [(String, String)])] { [
        ("Notes", [("New note", "⌘N"), ("New chat", "⇧⌘N"), ("Record audio memo", "⇧⌘R"), ("Search or quick open", "⌘K"), ("Pages and commands", "⌘P"),
                   ("Quick Entry, from anywhere", QuickEntry.shortcut.label)]),
        ("Go to", [("Today", "⌘D"), ("All notes", "⇧⌘A"), ("Tasks", "⌘T"), ("Chat", "⌘J"),
                   ("Back", "⌘["), ("Forward", "⌘]"), ("Previous day", "⌥⌘←"), ("Next day", "⌥⌘→")]),
        ("Tabs and panels", [("New tab", "⌥⌘T"), ("Close tab", "⌘W"), ("Reopen closed tab", "⇧⌘T"), ("Go to tab", "⌥⌘1–⌥⌘9"), ("Next tab", "⌃⇥"), ("Previous tab", "⌃⇧⇥"),
                             ("Toggle sidebar", "⌘\\"), ("Version history", "⌥⌘H"), ("Next view of a tag", "⇧⌘]"), ("Previous view", "⇧⌘["), ("Similar notes", "⌥⌘S"), ("Settings", "⌘,")]),
        ("Split panes", [("Split right", "⌥⌘\\"), ("Split down", "⌥⌘⇧\\"), ("Zoom the pane", "⌥⌘↩"), ("Go to the pane beside", "⌥⌘←→↑↓"), ("Close the pane", "⌘W"),
                         ("Open to the right", "⌘-click")]),
        ("Tasks", [("New task", "Q"), ("Next task, beside this one", "↩"), ("Select the task above or below", "↑ ↓"), ("Extend the selection", "⇧↑ ⇧↓ or ⇧-click"),
                    ("Select one more", "⌘-click"), ("Select all", "⌘A"), ("Details and hand over", "Space or ⇧⌘D"), ("Complete or reopen", "⌘↩"), ("Move to…", "M or ⇧⌘M"), ("Schedule", "⇧⌘S"),
                    ("Cycle priority", "⇧⌘P"), ("Convert to bullet", "⇧⌘K"), ("Delete", "⌘⌫"), ("Filters", "⇧⌘E"), ("Go to Inbox, Today, Upcoming, Projects, All", "G then I T U P A")]),
        ("Writing", [("Bold", "⌘B"), ("Italic", "⌘I"), ("Link the selection", "⌘K"), ("Toggle a task", "⌘↩"),
                     ("Heading 1 to 6", "⌘1…⌘6"), ("Body text", "⌘0"), ("Numbered list", "⇧⌘7"), ("Bulleted list", "⇧⌘8"), ("Checklist", "⇧⌘9"), ("Indent, outdent", "⌘] ⌘["),
                     ("Slash menu", "/"), ("Link a note", "[[ or ⇧⌘K"), ("Fold section", "⌥⌘["), ("Unfold section", "⌥⌘]"), ("Select the block, then the note", "⌘A"), ("Paragraph above or below", "⌥↑ ⌥↓"), ("Move block up", "⌥⇧↑"), ("Move block down", "⌥⇧↓"), ("Move a table's column", "⌥⇧⌘← ⌥⇧⌘→"), ("Turn into a page, or back", "⌥⌘P"), ("Picture wider, narrower", "⌥⌘+ ⌥⌘-"), ("Move to a note", "⇧⌘M"), ("Zoom into block", "⌘⇧."), ("Zoom out", "⌘⇧,"),
                     ("Find in the note", "⌘F"), ("Next match, previous match", "⌘G ⇧⌘G"), ("Focus mode", "⌃⇧⌘F"), ("Undo", "⌘Z"), ("Redo", "⇧⌘Z")]),
    ] }

    @State private var words = ""

    private var searching: Bool { !words.trimmingCharacters(in: .whitespaces).isEmpty }
    private var found: [Section] { Self.found(words, in: Self.sections) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Keyboard shortcuts").font(MacTokens.headline).foregroundStyle(MacTokens.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                RoundIconButton(icon: "Close", help: "Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .frame(height: DialogLook.titleHeight)
            .padding(.trailing, -MacTokens.space3)
            DialogField(text: $words, name: "Find a shortcut", placeholder: "Find a shortcut", icon: "Search", opens: true)
                .padding(.bottom, MacTokens.space3)
            ScrollView {
                if found.isEmpty {
                    DialogText("No shortcut with these words.").frame(maxWidth: .infinity, alignment: .leading)
                } else if searching {
                    column(found)
                } else {
                    let (left, right) = Self.columns(found)
                    HStack(alignment: .top, spacing: MacTokens.space10) {
                        column(left)
                        column(right)
                    }
                }
                Color.clear.frame(height: MacTokens.space8)
            }
            .frame(maxHeight: 480)
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: MacTokens.space8)
                }
            }
        }
        .padding(.horizontal, MacTokens.space6)
        .panelWidth(720)
    }

    private func column(_ sections: [Section]) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space6) {
            ForEach(sections, id: \.title) { section in
                VStack(alignment: .leading, spacing: 0) {
                    Text(section.title).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                        .padding(.bottom, MacTokens.space2)
                    ForEach(section.rows, id: \.0) { label, keys in
                        HStack {
                            Text(label).font(MacTokens.row).foregroundStyle(MacTokens.text)
                            Spacer(minLength: MacTokens.space3)
                            Text(keys).font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.textSecondary)
                                .lineLimit(1).fixedSize()
                                .padding(.horizontal, MacTokens.space2).frame(height: 22)
                                .background(Capsule().fill(MacTokens.surfaceHover))
                        }
                        .frame(minHeight: MacTokens.rowSingle)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: What it holds

    struct Section {
        let title: String
        let rows: [(String, String)]
        /// Its height in rows, its title and the space under it included.
        fileprivate var length: Int { rows.count + 2 }
    }

    static var sections: [Section] { groups.map { Section(title: $0.0, rows: $0.1) } }

    /// The shortcuts whose name, keys or section hold `words`.
    static func found(_ words: String, in sections: [Section]) -> [Section] {
        let words = words.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return sections }
        return sections.compactMap { section in
            let rows = section.rows.filter { "\($0.0) \($0.1) \(section.title)".localizedStandardContains(words) }
            return rows.isEmpty ? nil : Section(title: section.title, rows: rows)
        }
    }

    /// The sections in reading order, cut where the two columns come out closest.
    static func columns(_ sections: [Section]) -> (left: [Section], right: [Section]) {
        let total = sections.map(\.length).reduce(0, +)
        var left = 0, best = (cut: sections.count, gap: total)
        for (index, section) in sections.enumerated() {
            left += section.length
            let gap = abs(total - 2 * left)
            if gap < best.gap { best = (index + 1, gap) }
        }
        return (Array(sections[..<best.cut]), Array(sections[best.cut...]))
    }
}
