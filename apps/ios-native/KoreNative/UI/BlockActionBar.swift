import SwiftUI
import UIKit

// MARK: - The action bar

/// Takes the tab bar's place while blocks are selected: one row of icons
/// (Mario 2026-12-22), the verbs in a capsule and Delete in a circle. How many
/// and Done stand in the page's top bar (`BlockSelectionCount`,
/// `BlockSelectionDone`), so the note keeps its room. A swipe down on it ends
/// the selection, as Done does.
struct BlockActionBar: View {
    @State private var model = BlockSelectionModel.shared

    enum Sheet: Identifiable {
        case turn, move, date, more
        var id: Self { self }
    }

    /// The row's height, and so Delete's width: a true circle.
    private static let height: CGFloat = 56

    var body: some View {
        let state = model.state
        // Close enough to read as one bar, apart enough never to melt into one.
        GlassEffectContainer(spacing: Tokens.space1) {
            HStack(spacing: Tokens.space2) {
                HStack(spacing: 0) {
                    // BlockVerb.bar, then More with the rest of them (Mario 2026-12-21).
                    ForEach(BlockVerb.bar(state), id: \.self) { verb in
                        button(verb.title(state), icon: verb.icon(state), disabled: !verb.enabled(state), id: verb.testID) { perform(verb) }
                    }
                    button("More", icon: "MoreHorizontal", id: "block-more") { model.sheet = .more }
                }
                // The first and last icons clear the capsule's round ends.
                .padding(.horizontal, Tokens.space2)
                .glassEffect(.regular.interactive(), in: .capsule)
                // Delete on its own, one tap away, as Craft's.
                button(BlockVerb.delete.title(state), icon: BlockVerb.delete.icon(state), danger: true, id: BlockVerb.delete.testID) { perform(.delete) }
                    .frame(width: Self.height)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
        }
        .padding(.horizontal, Tokens.space4)
        .padding(.bottom, Tokens.space1)
        .background { keys }
        .gesture(DragGesture(minimumDistance: Tokens.space3).onEnded { drag in
            if drag.translation.height > Tokens.space6, abs(drag.translation.height) > abs(drag.translation.width) { model.owner?.clear() }
        })
    }

    /// What a hardware keyboard does to selected words, it does to selected
    /// blocks: nobody is typing, so the bar listens. A sheet over the
    /// selection has the keys for its own fields.
    private var keys: some View {
        Group {
            key(.escape) { $0.clear() }
            key(.delete) { $0.remove() }
            key("c", .command) { $0.copyBlocks() }
            key("x", .command) { $0.copyBlocks(); $0.remove() }
            key("]", .command) { step(1, $0) }
            key("[", .command) { step(-1, $0) }
            key(.tab) { step(1, $0) }
            key(.tab, .shift) { step(-1, $0) }
        }
        .disabled(model.sheet != nil)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func key(_ key: KeyEquivalent, _ modifiers: EventModifiers = [], _ act: @escaping (BlockSelector) -> Void) -> some View {
        Button("") { if let owner = model.owner { act(owner) } }
            .keyboardShortcut(key, modifiers: modifiers)
    }

    /// Indent or Outdent, when the More sheet would offer it.
    private func step(_ step: Int, _ owner: BlockSelector) {
        if step > 0 ? model.state.canIndent : model.state.canOutdent { owner.indent(step) }
    }

    private func perform(_ verb: BlockVerb) {
        switch verb.effect {
        case .sheet(let asked): model.sheet = asked
        case .act(_, _, let action): if let owner = model.owner { action(owner) }
        }
    }

    private func button(_ title: String, icon: String, disabled: Bool = false, danger: Bool = false, id: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            KoreIcon(name: icon, size: 24)
                .foregroundStyle(Color(token: danger ? Tokens.destructive : Tokens.text))
                .frame(maxWidth: .infinity, minHeight: Self.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.3 : 1)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id ?? "")
    }
}

/// How many blocks are selected, in the middle of the page's top bar.
struct BlockSelectionCount: View {
    @State private var model = BlockSelectionModel.shared
    /// What the selection held, while its count fades out.
    @State private var lastCount = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text("\(model.active ? model.state.count : lastCount) selected")
            .font(.kore(.headline))
            .monospacedDigit()
            .foregroundStyle(Color(token: Tokens.text))
            .lineLimit(1)
            .contentTransition(.numericText())
            // A selection starts at its number, never counting from the last one's.
            .transaction(value: model.active) { $0.animation = nil }
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: model.state.count)
            .onChange(of: model.state.count, initial: true) { _, count in
                if count > 0 { lastCount = count }
            }
            .accessibilityIdentifier("block-selection-count")
    }
}

/// Ends the selection. It stands where the page's own actions were, on the
/// surface the caller gives it (the note's bar draws its glass).
struct BlockSelectionDone: View {
    @State private var model = BlockSelectionModel.shared

    var body: some View {
        let count = model.state.count
        Button { model.owner?.clear() } label: {
            Text("Done")
                .font(.kore(.control, .semibold))
                .foregroundStyle(Color(token: Tokens.accentSoftText))
                .fixedSize()
        }
        .accessibilityLabel(count == 1 ? "Done, 1 block selected" : "Done, \(count) blocks selected")
    }
}

/// The sheets' shared header: title and a one-line caption.
private struct BlockSheetHeader: View {
    let title: String
    let caption: String

    var body: some View {
        VStack(spacing: Tokens.space1) {
            Text(title).font(.inter(17, .semibold)).foregroundStyle(Color(token: Tokens.text))
            Text(caption).font(.inter(14)).foregroundStyle(Color(token: Tokens.textSecondary)).multilineTextAlignment(.center)
        }
        .padding(.top, Tokens.space5)
        .padding(.bottom, Tokens.space3)
        .padding(.horizontal, Tokens.space6)
    }
}

/// A sheet of `rows`: as tall as they are, clear of the home indicator.
private func blockSheetHeight(rows: Int) -> CGFloat { 84 + CGFloat(rows) * (48 + Tokens.space2) }

/// Turn into: the text styles in one row, the other kinds in tiles, named as
/// in the slash menu. What the blocks are now is lit.
private struct TurnIntoSheet: View {
    let model: BlockSelectionModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let state = model.state
        VStack(spacing: Tokens.space2) {
            BlockSheetHeader(title: "Turn into", caption: state.count == 1 ? "1 block" : "\(state.count) blocks")
            HStack(spacing: Tokens.space1) {
                style("Text", .text, font: .inter(15))
                style("H1", .heading(1), font: .inter(17, .bold), spoken: "Heading 1")
                style("H2", .heading(2), font: .inter(16, .bold), spoken: "Heading 2")
                style("H3", .heading(3), font: .inter(15, .bold), spoken: "Heading 3")
                style("Quote", .quote, font: .system(size: 15, design: .serif).italic())
            }
            .padding(Tokens.space1)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
            HStack(spacing: Tokens.space2) {
                tile("Bullet list", .bullet, icon: "List")
                tile("Numbered list", .numbered, icon: "NumberedList")
            }
            HStack(spacing: Tokens.space2) {
                tile("To-do", .task, icon: "Circle")
                tile("Code block", .code, icon: "Code", disabled: state.hasPage)
            }
            // What holds other blocks: a callout around them, a page of this
            // note (one block at a time; a page's lines are the page).
            HStack(spacing: Tokens.space2) {
                tile("Callout", .callout, icon: SlashCommand.callout("note").icon, disabled: state.hasPage)
                BlockSheetWide(title: "Page", icon: "Note", pressed: state.isPage, disabled: state.count != 1 || state.kind == .callout || state.kind == .code) {
                    Haptics.selection()
                    model.owner?.makePage()
                    dismiss()
                }
            }
        }
        .padding(.horizontal, Tokens.space4)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(blockSheetHeight(rows: 4))])
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
        .onChange(of: model.active) { _, active in if !active { dismiss() } }
    }

    private func set(_ kind: BlockKind) {
        Haptics.selection()
        model.owner?.setKind(kind)
        dismiss()
    }

    private func isOn(_ kind: BlockKind) -> Bool { !model.state.isPage && model.state.kind == kind }

    /// Code opens back only as text (`BlockSelector.setKind`).
    private func isOff(_ kind: BlockKind) -> Bool { model.state.kind == .code && kind != .text && kind != .code }

    private func tile(_ title: String, _ kind: BlockKind, icon: String, disabled: Bool = false) -> some View {
        BlockSheetWide(title: title, icon: icon, pressed: isOn(kind), disabled: disabled || isOff(kind)) { set(kind) }
    }

    private func style(_ title: String, _ kind: BlockKind, font: Font, spoken: String? = nil) -> some View {
        Button { set(kind) } label: {
            Text(title)
                .font(font)
                .foregroundStyle(Color(token: isOn(kind) ? Tokens.accentSoftText : Tokens.text))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isOn(kind) ? Color(token: Tokens.accentSoft) : .clear))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(isOff(kind))
        .opacity(isOff(kind) ? 0.3 : 1)
        .accessibilityLabel(spoken ?? title)
        .accessibilityAddTraits(isOn(kind) ? .isSelected : [])
    }
}

/// More: the position steps, then the verbs past the bar's own
/// (`BlockVerb.more`). Delete stays on the bar.
private struct BlockMoreSheet: View {
    let model: BlockSelectionModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let state = model.state
        let verbs = BlockVerb.more(state)
        VStack(spacing: Tokens.space2) {
            BlockSheetHeader(title: "More", caption: state.count == 1 ? "1 block" : "\(state.count) blocks")
            // Position steps keep the sheet open: a block often moves more than one place.
            HStack(spacing: Tokens.space2) {
                BlockSheetTile(title: "Move up", icon: "ArrowUp", disabled: !state.canMoveUp) { model.owner?.move(up: true) }
                BlockSheetTile(title: "Move down", icon: "ArrowDown", disabled: !state.canMoveDown) { model.owner?.move(up: false) }
                BlockSheetTile(title: "Outdent", icon: "IndentDecrease", disabled: !state.canOutdent) { model.owner?.indent(-1) }
                BlockSheetTile(title: "Indent", icon: "IndentIncrease", disabled: !state.canIndent) { model.owner?.indent(1) }
            }
            // BlockVerb.more, two to a row, in the hold menu's order.
            ForEach(Array(stride(from: 0, to: verbs.count, by: 2)), id: \.self) { row in
                HStack(spacing: Tokens.space2) {
                    ForEach(verbs[row..<min(row + 2, verbs.count)], id: \.self) { verb in
                        BlockSheetWide(title: verb.title(state), icon: verb.icon(state), disabled: !verb.enabled(state)) { perform(verb) }
                            .accessibilityIdentifier(verb.testID ?? "")
                    }
                }
            }
        }
        .padding(.horizontal, Tokens.space4)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(blockSheetHeight(rows: 1 + (verbs.count + 1) / 2))])
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
        .onChange(of: model.active) { _, active in if !active { dismiss() } }
    }

    private func perform(_ verb: BlockVerb) {
        guard case .act(let closesFirst, _, let action) = verb.effect, let owner = model.owner else { return }
        if closesFirst { dismiss() }
        action(owner)
        if !closesFirst { dismiss() }
    }
}

/// A wide sheet button: icon and title on the surface tone.
private struct BlockSheetWide: View {
    let title: String
    let icon: String
    var pressed = false
    var disabled = false
    var danger = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: icon, size: 20)
                Text(title).font(.inter(15, .medium))
            }
            .foregroundStyle(Color(token: danger ? Tokens.destructive : pressed ? Tokens.accentSoftText : Tokens.text))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(token: pressed ? Tokens.accentSoft : Tokens.surfaceHover)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.3 : 1)
        .accessibilityAddTraits(pressed ? .isSelected : [])
    }
}

/// A square sheet step (move, indent): icon only, labelled for VoiceOver.
private struct BlockSheetTile: View {
    let title: String
    let icon: String
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            KoreIcon(name: icon, size: 22)
                .foregroundStyle(Color(token: Tokens.text))
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.3 : 1)
        .accessibilityLabel(title)
    }
}

/// Date: the block becomes a to-do with this date, listed in Tasks.
private struct BlockDateSheet: View {
    let model: BlockSelectionModel
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var picked = Date()
    private let today = Date()

    var body: some View {
        VStack(spacing: Tokens.space1) {
            BlockSheetHeader(title: "Date", caption: "Becomes a to-do with this date, listed in Tasks")
            if picking {
                DatePicker("Date", selection: $picked, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(Color(token: Tokens.controlTint))
                    .labelsHidden()
                Button {
                    model.owner?.remind(picked)
                    dismiss()
                } label: {
                    Text("Set date")
                        .font(.inter(16, .semibold))
                        .foregroundStyle(Color(token: Tokens.textOnAccent))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Capsule().fill(Color(token: Tokens.accentFill)))
                }
                .buttonStyle(PressScaleStyle())
            } else {
                row("Today", days: 0)
                row("Tomorrow", days: 1)
                row("In a week", days: 7)
                Button { withAnimation(.smooth) { picking = true } } label: {
                    HStack(spacing: Tokens.space3) {
                        KoreIcon(name: "Calendar", size: 18)
                            .foregroundStyle(Color(token: Tokens.text))
                            .frame(width: 32, height: 32)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                        Text("Pick a date").font(.inter(17)).foregroundStyle(Color(token: Tokens.text))
                        Spacer()
                        KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                    }
                    .padding(.horizontal, Tokens.space3)
                    .frame(minHeight: 52)
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(RowPressStyle())
            }
        }
        .padding(.horizontal, Tokens.space2)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(picking ? 560 : 330)])
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
        .onAppear {
            if let date = model.state.date, let day = try? Date(date, strategy: .iso8601.year().month().day()) { picked = day }
        }
    }

    private func row(_ title: String, days: Int) -> some View {
        let day = Calendar.current.date(byAdding: .day, value: days, to: today) ?? today
        return Button {
            model.owner?.remind(day)
            dismiss()
        } label: {
            HStack(spacing: Tokens.space3) {
                Text(day.formatted(.dateTime.day()))
                    .font(.inter(13, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color(token: Tokens.text))
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                Text(title).font(.inter(17)).foregroundStyle(Color(token: Tokens.text))
                Spacer()
                Text(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(.inter(15))
                    .foregroundStyle(Color(token: Tokens.textMuted))
            }
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: 52)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(RowPressStyle())
        .accessibilityLabel(title)
        .accessibilityValue(day.formatted(date: .complete, time: .omitted))
    }
}

/// Move to…: the block (with its children) leaves this note for the end of the picked one.
struct MoveBlockSheet: View {
    let notes: (String) -> [NoteSummary]
    let pick: (NoteSummary) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List(notes(query)) { note in
                Button {
                    pick(note)
                    dismiss()
                } label: {
                    HStack(spacing: Tokens.space3) {
                        KoreIcon(name: "Note", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(note.title).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                            if !note.folder.isEmpty {
                                Text(note.folder).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                            }
                        }
                    }
                    .frame(minHeight: 48)
                }
                .listRowSeparator(.hidden)
            }
            .koreList()
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Move to note…")
            .navigationTitle("Move to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Label("Cancel", image: "Close") }
                }
            }
        }
        .presentationDetents([.large])
    }
}

/// The selection's sheets, at the app's root so they open on every layout
/// (the bar stands only on iPhone; the hold menu asks for them too). They
/// close with the selection, as they did when the bar held them.
struct BlockActionSheets: ViewModifier {
    @State private var model = BlockSelectionModel.shared

    func body(content: Content) -> some View {
        content.sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .turn: TurnIntoSheet(model: model)
            case .date: BlockDateSheet(model: model)
            case .move: MoveBlockSheet(notes: { model.owner?.notes(matching: $0) ?? [] }, pick: { model.owner?.moveToNote($0) })
            case .more: BlockMoreSheet(model: model)
            }
        }
    }
}
