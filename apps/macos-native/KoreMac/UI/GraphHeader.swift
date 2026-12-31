import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The top line of the Graph, the same over the vault's map and a note's
/// own: where the page is, a way to anywhere else, and `options` for what
/// the map shows.
struct GraphHeader<Options: View>: View {
    let steps: [GraphStep]
    let title: String
    var count: String? = nil
    let search: GraphSearch
    @ViewBuilder let options: () -> Options
    @Environment(\.pageVisibility) private var visibility
    @State private var isFinding = false

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            ForEach(steps) { step in
                if step.id != steps.first?.id { chevron }
                GraphCrumb(title: step.title, action: step.action)
                    .accessibilityIdentifier("graph." + step.id.rawValue)
                    // In a split pane the way back keeps its words before the count and the search do.
                    .layoutPriority(visibility.split ? 2 : 0)
            }
            // A split pane's bar has the name already.
            if !visibility.split {
                if !steps.isEmpty { chevron }
                Text(title).font(MacTokens.headline).foregroundStyle(MacTokens.text)
                    .lineLimit(1).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
            }
            if let count {
                // The whole count or none: cut short it would be another number.
                ViewThatFits(in: .horizontal) {
                    Text(count).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).monospacedDigit().lineLimit(1)
                    Color.clear.frame(width: 0, height: 0)
                }
                // The search field gives way first.
                .layoutPriority(1)
            }
            Spacer(minLength: MacTokens.space2)
            GraphSearchButton(title: visibility.split ? "Find" : search.prompt, least: visibility.split ? 76 : 120) { isFinding = true }
                .popover(isPresented: $isFinding, arrowEdge: .bottom) {
                    ChoicePicker(prompt: search.prompt, empty: search.empty, rows: search.rows, close: { isFinding = false })
                }
            GraphOptionsButton(options: options)
        }
        .clearsWindowControls()
        .padding(.leading, NotesTable.inset)
        .padding(.trailing, visibility.split ? MacTokens.space4 : PaneCorner.room)
        .frame(height: visibility.split ? MacTokens.titleBar : MacTokens.pageBar)
    }

    private var chevron: some View { KoreIcon(name: "ChevronRight", size: 12).foregroundStyle(MacTokens.textMuted) }
}

/// A place a page of the Graph is inside of, a click away.
struct GraphStep: Identifiable {
    enum ID: String { case whole, group }

    let id: ID
    let title: String
    let action: () -> Void
}

/// What the Graph's search field looks through.
struct GraphSearch {
    let prompt: String
    let empty: String
    let rows: (String) -> [PickerChoice]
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
    /// The narrowest it goes, its short words whole.
    let least: CGFloat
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
            .frame(minWidth: least, idealWidth: 196, maxWidth: 196)
            .frame(height: MacTokens.rowSingle)
            .background(Capsule().fill(isHovering ? MacTokens.surfaceActive : MacTokens.surfaceHover).toneFade(isHovering))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onPointer { isHovering = $0 }
        .accessibilityIdentifier("graph.goto")
    }
}

/// Shows that the keys reached a map of the Graph with Tab. After a click or
/// a search the person already knows, and what the arrows are on says so itself.
private struct GraphKeysRing: ViewModifier {
    let hasKeys: Bool
    let isOnSpot: Bool
    @State private var isTabbed = false

    func body(content: Content) -> some View {
        content
            .focusEffectDisabled()
            .overlay {
                if hasKeys, isTabbed, !isOnSpot {
                    RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).strokeBorder(MacTokens.accent, lineWidth: 2)
                        .padding(MacTokens.space1)
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: hasKeys) {
                let event = NSApp.currentEvent
                isTabbed = hasKeys && event?.type == .keyDown && event?.keyCode == UInt16(kVK_Tab)
            }
    }
}

extension View {
    /// The mark of the keys on a map of the Graph, `isOnSpot` when they are on a dot or a group.
    func graphKeysRing(_ hasKeys: Bool, isOnSpot: Bool) -> some View { modifier(GraphKeysRing(hasKeys: hasKeys, isOnSpot: isOnSpot)) }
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
private struct GraphOptionsButton<Options: View>: View {
    @ViewBuilder let options: () -> Options
    @State private var isOpen = false

    var body: some View {
        StripButton(icon: "Sliders", help: "View options") { isOpen.toggle() }
            .popover(isPresented: $isOpen, arrowEdge: .bottom, content: options)
            .accessibilityIdentifier("graph.options")
    }
}

struct NearGraphOptions: View {
    @AppStorage(GraphPrefs.depth) private var depth = 1
    @AppStorage(GraphPrefs.tags) private var tags = false
    @AppStorage(GraphPrefs.daily) private var daily = false

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            GraphOptionToggle(title: "Two steps", isOn: Binding { depth > 1 } set: { depth = $0 ? 2 : 1 })
            GraphOptionToggle(title: "Tags", isOn: $tags)
            GraphOptionToggle(title: "Daily notes", isOn: $daily)
        }
        .popoverCard(width: 200)
    }
}

struct VaultGraphOptions: View {
    @AppStorage(GraphPrefs.daily) private var daily = false
    @AppStorage(GraphPrefs.color) private var color = MapPalette.Kind.type.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            HStack {
                Text("Color notes by").font(MacTokens.control).foregroundStyle(MacTokens.text)
                Spacer(minLength: MacTokens.space2)
                SegmentedPicker(MapPalette.Kind.allCases, selected: $color, label: { $0.rawValue.capitalized })
            }
            GraphOptionToggle(title: "Daily notes", isOn: $daily)
        }
        .popoverCard(width: 264)
    }
}

private struct GraphOptionToggle: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title).font(MacTokens.control).foregroundStyle(MacTokens.text).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.kore)
        .controlSize(.mini)
    }
}
