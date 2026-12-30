import SwiftUI

/// The head of a block that shows one of a type's views: the type, the view's
/// name (which opens the others), how many notes it holds, and the ways to
/// change it, open it, or take it out of the note.
struct ViewBlockHeader<Options: View>: View {
    let type: NoteType
    let fence: CollectionFence
    let title: String
    /// The saved view on show; nil for settings kept in the note.
    let saved: SavedView?
    let count: Int
    let menu: [MenuAction]
    @Binding var showsOptions: Bool
    let show: (SavedView?) -> Void
    let open: () -> Void
    @ViewBuilder let options: () -> Options

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            BlockTypeName(type: type)
            Menu {
                Section("Views of \(type.name)") {
                    ViewChoices(type: type, current: saved?.id, isAll: saved == nil && !fence.isOnlyHere, show: show)
                }
            } label: {
                HStack(spacing: 2) {
                    Text(title).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
                    KoreIcon(name: "ChevronDown", size: 12).foregroundStyle(MacTokens.textMuted)
                }
                .contentShape(Rectangle())
            }
            .blockMenu()
            .layoutPriority(1)
            .accessibilityLabel("\(title), choose another view")
            .accessibilityIdentifier("block.view")
            BlockCount(count: count)
            if fence.isOnlyHere {
                Text("Only here").font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            }
            Spacer(minLength: 0)
            StripButton(icon: "Sliders", size: 14, muted: true, help: "View options", active: showsOptions) { showsOptions.toggle() }
                .popover(isPresented: $showsOptions, arrowEdge: .bottom, content: options)
            StripButton(icon: "ExternalLink", size: 14, muted: true, help: "Open in \(type.name)", action: open)
            Menu { MenuItems(items: menu) } label: {
                KoreIcon(name: "MoreHorizontal", size: 14, spoken: "More").foregroundStyle(MacTokens.textMuted)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .blockMenu()
            .iconHelp("More")
        }
        .blockHeader()
    }
}

/// The head of a block whose view was deleted, or whose type was removed:
/// what happened, and what can be done about it.
struct LostBlockHeader<Lead: View, Choice: View>: View {
    let words: String
    let remove: () -> Void
    @ViewBuilder let lead: () -> Lead
    @ViewBuilder let choice: () -> Choice

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            lead()
            Text(words).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
            Spacer(minLength: 0)
            choice()
            StripButton(icon: "Trash", size: 14, muted: true, help: "Remove from note", action: remove)
        }
        .blockHeader()
    }
}

/// "Choose a view": what a block whose view was deleted can show instead.
struct ChooseViewMenu: View {
    let type: NoteType
    let show: (SavedView?) -> Void

    var body: some View {
        Menu {
            ViewChoices(type: type, current: nil, isAll: false, show: show)
        } label: {
            HStack(spacing: 4) {
                Text("Choose a view").font(MacTokens.control)
                KoreIcon(name: "ChevronDown", size: 12)
            }
            .foregroundStyle(MacTokens.text)
            .padding(.horizontal, MacTokens.space3).frame(height: 28)
            .background(Capsule().fill(MacTokens.surfaceHover))
        }
        .blockMenu()
    }
}

/// All the type's notes, then its saved views in their order.
struct ViewChoices: View {
    let type: NoteType
    let current: String?
    let isAll: Bool
    let show: (SavedView?) -> Void

    var body: some View {
        Toggle(CollectionFence.allNotes, isOn: Binding(get: { isAll }, set: { _ in if !isAll { show(nil) } }))
        ForEach(type.views) { view in
            Toggle(view.name, isOn: Binding(get: { view.id == current }, set: { _ in if view.id != current { show(view) } }))
        }
    }
}

struct BlockTypeName: View {
    let type: NoteType

    var body: some View {
        TypeGlyph(type: type, size: 16)
        Text(type.name).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
    }
}

struct BlockCount: View {
    let count: Int

    var body: some View {
        Text("\(count)").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted).monospacedDigit()
            .accessibilityIdentifier("block.count")
    }
}

extension View {
    /// The line a block's header stands on.
    func blockHeader() -> some View {
        frame(height: MacEmbedBlock.headerHeight).padding(.horizontal, MacTokens.space3)
    }

    func blockMenu() -> some View {
        menuStyle(.button).buttonStyle(.korePlain).menuIndicator(.hidden).fixedSize()
    }
}
