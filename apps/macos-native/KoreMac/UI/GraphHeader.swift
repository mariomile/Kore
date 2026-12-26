import SwiftUI

/// The top line of the Graph, the same over the vault's map and a note's
/// own: where the page is, a way to anywhere else, and what the map shows.
struct GraphHeader: View {
    /// A place the page is inside of, a click away.
    struct Step {
        let title: String
        let action: () -> Void
    }

    let steps: [Step]
    let title: String
    var count: String? = nil
    let search: Search
    /// The map around a note has options of its own.
    let isNear: Bool
    @Environment(\.pageVisibility) private var visibility
    @State private var isFinding = false

    struct Search {
        let prompt: String
        let empty: String
        let rows: (String) -> [PickerChoice]
    }

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            ForEach(Array(steps.enumerated()), id: \.offset) { place, step in
                if place > 0 { chevron }
                GraphCrumb(title: step.title, action: step.action)
                    .accessibilityIdentifier(place == 0 ? "graph.whole" : "graph.group")
            }
            // A split pane's bar has the name already.
            if !visibility.split {
                if !steps.isEmpty { chevron }
                Text(title).font(MacTokens.headline).foregroundStyle(MacTokens.text)
                    .lineLimit(1).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
            }
            if let count {
                Text(count).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).monospacedDigit().lineLimit(1).layoutPriority(-1)
            }
            Spacer(minLength: MacTokens.space2)
            GraphSearchButton(title: search.prompt) { isFinding = true }
                .popover(isPresented: $isFinding, arrowEdge: .bottom) {
                    ChoicePicker(prompt: search.prompt, empty: search.empty, rows: search.rows, close: { isFinding = false })
                }
            GraphOptionsButton(isNear: isNear)
        }
        .padding(.leading, NotesTable.inset)
        .padding(.trailing, visibility.split ? MacTokens.space4 : PaneCorner.room)
        .frame(height: visibility.split ? MacTokens.titleBar : MacTokens.pageBar)
    }

    private var chevron: some View { KoreIcon(name: "ChevronRight", size: 12).foregroundStyle(MacTokens.textMuted) }
}

private struct GraphCrumb: View {
    let title: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title).font(MacTokens.row)
                .foregroundStyle(isHovering ? MacTokens.text : MacTokens.textSecondary)
                .lineLimit(1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { isHovering = $0 }
    }
}

/// Looks like the search field other pages have in the same place.
private struct GraphSearchButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space1) {
                KoreIcon(name: "Search", size: 14)
                Text(title).font(MacTokens.control).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(MacTokens.textMuted)
            .padding(.horizontal, MacTokens.space3)
            .frame(minWidth: 120, idealWidth: 196, maxWidth: 196)
            .frame(height: MacTokens.rowSingle)
            .background(Capsule().fill(isHovering ? MacTokens.surfaceActive : MacTokens.surfaceHover).toneFade(isHovering))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onPointer { isHovering = $0 }
        .accessibilityIdentifier("graph.goto")
    }
}

/// What the Graph remembers of how it is looked at, on both its maps.
enum GraphPrefs {
    /// 2 for the notes linked with those around a note.
    static let depth = "kore.mac.localGraph.depth"
    static let tags = "kore.mac.localGraph.tags"
    static let daily = "kore.mac.graphDaily"
    /// What the colours of the vault's map stand for (`MapPalette.Kind`).
    static let color = "kore.mac.graphColor"
}

/// What a map of the Graph shows, behind one button on both.
private struct GraphOptionsButton: View {
    let isNear: Bool
    @AppStorage(GraphPrefs.depth) private var depth = 1
    @AppStorage(GraphPrefs.tags) private var tags = false
    @AppStorage(GraphPrefs.daily) private var daily = false
    @AppStorage(GraphPrefs.color) private var color = MapPalette.Kind.type.rawValue
    @State private var isOpen = false

    var body: some View {
        StripButton(icon: "Sliders", help: "View options") { isOpen.toggle() }
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: MacTokens.space3) {
                    if isNear {
                        row("Two steps", Binding { depth > 1 } set: { depth = $0 ? 2 : 1 })
                        row("Tags", $tags)
                    } else {
                        HStack {
                            Text("Color notes by").font(MacTokens.control).foregroundStyle(MacTokens.text)
                            Spacer(minLength: MacTokens.space2)
                            SegmentedPicker(MapPalette.Kind.allCases, selected: $color, label: { $0.rawValue.capitalized })
                        }
                    }
                    row("Daily notes", $daily)
                }
                .popoverCard(width: isNear ? 200 : 264)
            }
            .accessibilityIdentifier("graph.options")
    }

    private func row(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).font(MacTokens.control).foregroundStyle(MacTokens.text).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.kore)
        .controlSize(.mini)
    }
}
