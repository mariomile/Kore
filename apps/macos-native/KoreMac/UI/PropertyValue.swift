import SwiftUI

/// One field's value, edited in place by its kind (Tauri's PropertyValueEditor).
struct PropertyValue: View {
    let line: PropertyLine
    let keyboard: PropertyKeyboard
    let set: (FrontmatterValue?) -> Void
    @State private var card = PropertyCard()
    @Environment(\.quietPropertyValue) private var quiet

    var body: some View {
        switch line.type {
        case "checkbox":
            PropertyValueBox(name: line.name, keyboard: keyboard) { if $0 == .open { toggle() } } content: {
                // An empty circle is only its line: without a shape a click in its middle finds nothing.
                Button(action: toggle) { PropertyDisplay(value: .bool(checked), field: nil, key: line.key).propertyTextFace().contentShape(Rectangle()) }
                    .buttonStyle(.korePlain)
                    .accessibilityLabel(line.name)
                    .accessibilityValue(checked ? "On" : "Off")
            }
        case "select", "status", "multiselect":
            let multi = line.type == "multiselect"
            // No fixed size: a long list wraps inside the value column. A
            // fixed-size row grew past the page and pushed every other row
            // off its leading edge (an episode's `runs:`).
            picker(value: line.items.joined(separator: ", ")) { pills } card: {
                ChoicePicker(prompt: multi ? "Pick options…" : "Pick an option…", empty: "No options yet. Type one.",
                             rows: { PickerChoice.options($0, all: choices, picked: line.items, colors: line.colors, multi: multi) { next in
                                 set(next.isEmpty ? line.emptied : multi ? .list(next) : .string(next[0]))
                             } },
                             close: { card.isOpen = false }, width: ChoicePicker.width(showing: choices))
                    .cardKeys { card.isOpen = false }
            }
        case "date":
            picker(value: day.map(Self.words) ?? line.value?.text ?? "") { dateFace } card: {
                DateField(day: day, pick: { set(.string(NoteProperties.isoDay.string(from: $0))) },
                          clear: { set(line.emptied) }, close: { card.isOpen = false })
            }
        case "rating":
            PropertyValueBox(name: line.name, keyboard: keyboard, clickable: false) { key in
                switch key {
                case .left: rate(rating - 1)
                case .right: rate(rating + 1)
                case .digit(let stars): rate(stars)
                case .clear: rate(0)
                case .open: break
                }
            } content: { RatingField(value: rating) { rate($0) } }
        case "relation", "relations", "person":
            RelationField(line: line, keyboard: keyboard, set: set)
        case _ where PropertyLine.readOnly.contains(line.type):
            Group {
                if let value = line.value, !line.isBlank { PropertyDisplay(value: value, field: nil, key: line.key) } else { PropertyEmpty() }
            }
            .propertyTextFace()
        default:
            InlineField(text: line.value?.text ?? "", numeric: line.type == "number", label: line.name, keyboard: keyboard) { value in
                set(value ?? line.emptied)
            }
        }
    }

    /// A value picked from a card under it: a click or Return opens the card.
    private func picker(value: String, @ViewBuilder face: () -> some View, @ViewBuilder card picker: @escaping () -> some View) -> some View {
        let face = face()
        return PropertyValueBox(name: line.name, keyboard: keyboard, card: card) { key in
            switch key {
            case .open: card.isOpen = true
            case .clear: if !line.isBlank { set(line.emptied) }
            default: break
            }
        } content: {
            Button { card.isOpen = true } label: { face.contentShape(Rectangle()) }
                .buttonStyle(.korePlain)
                .accessibilityLabel(line.name)
                .accessibilityValue(value)
        }
        .propertyCard(isPresented: $card.isOpen, content: picker)
    }

    private var checked: Bool {
        switch line.value {
        case .bool(let on): on
        case .none: false
        case .some(let other): ["true", "yes", "1"].contains(other.text.lowercased())
        }
    }

    private func toggle() {
        keyboard.take()
        set(.bool(!checked))
    }

    private var rating: Int {
        if case .number(let n) = line.value { return Int(max(0, min(5, n))) }
        return Int(line.value?.text ?? "") ?? 0
    }

    private func rate(_ stars: Int) {
        keyboard.take()
        let stars = max(0, min(5, stars))
        guard stars != rating else { return }
        set(stars == 0 ? line.emptied : .number(Double(stars)))
    }

    /// The type's options; a loose field offers the values it holds.
    private var choices: [String] {
        var all = line.options
        for item in line.items where !all.contains(item) { all.append(item) }
        return all
    }

    @ViewBuilder private var pills: some View {
        let picked = line.items
        if picked.isEmpty { PropertyEmpty().propertyTextFace() } else {
            ChipFlow(spacing: MacTokens.space1, line: PropertyRowMetrics.chipLine) {
                ForEach(picked, id: \.self) { OptionBadge(option: $0, colors: line.colors, fits: true) }
            }
            .propertyChipRow()
        }
    }

    private var day: Date? { (line.value?.text).flatMap { NoteProperties.isoDay.date(from: String($0.prefix(10))) } }

    private static func words(_ day: Date) -> String { day.formatted(.dateTime.day().month(.abbreviated).year()) }

    private var dateFace: some View {
        Group {
            if let day {
                Text(Self.words(day))
            } else if let written = line.value?.text, !line.isBlank {
                // Not a day Kore can read: as it is written, never "Empty".
                Text(written)
            } else {
                PropertyEmpty()
            }
        }
        .foregroundStyle(quiet ? MacTokens.textSecondary : MacTokens.text)
        .propertyTextFace()
    }
}

extension EnvironmentValues {
    /// The values of a field outside the note's types, a step quieter than the types' own.
    @Entry var quietPropertyValue = false
}

/// The one word, in the one grey, of every value that holds nothing.
struct PropertyEmpty: View {
    var body: some View { Text("Empty").foregroundStyle(MacTokens.textMuted) }
}

private extension View {
    /// The card a value opens, under its last line and where the value
    /// starts: the column it fills can be much wider than the value.
    func propertyCard(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> some View) -> some View {
        background(alignment: .bottomLeading) {
            Color.clear.frame(width: MacTokens.space10, height: 1)
                .popover(isPresented: isPresented, arrowEdge: .bottom, content: content)
        }
    }
}

/// A relation: its notes as chips (a click opens one, × drops it); a click
/// beside them, or "+", picks another note, of the field's type when it has
/// one.
private struct RelationField: View {
    let line: PropertyLine
    let keyboard: PropertyKeyboard
    let set: (FrontmatterValue?) -> Void
    @State private var card = PropertyCard()
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    private var links: [String] { line.items }
    private var many: Bool { line.type == "relations" || links.count > 1 }

    var body: some View {
        let links = self.links
        PropertyValueBox(name: line.name, keyboard: keyboard, card: card) { key in
            switch key {
            case .open: card.isOpen = true
            case .clear: write(Array(links.dropLast()))
            default: break
            }
        } content: {
            if links.isEmpty {
                adder { PropertyEmpty().propertyTextFace().contentShape(Rectangle()) }
            } else {
                ChipFlow(spacing: MacTokens.space1, line: PropertyRowMetrics.chipLine) {
                    ForEach(links, id: \.self) { link in
                        NoteChip(label: NoteField.linkLabel(link), open: { session.openLink(NoteLink.target(link)) },
                                 remove: { write(links.filter { $0 != link }) })
                    }
                    if many {
                        KoreIcon(name: "Plus", size: 12).foregroundStyle(MacTokens.textMuted)
                            .frame(width: MacTokens.space6)
                            .allowsHitTesting(false)
                    }
                }
                .propertyChipRow()
                .background { adder { Color.clear.contentShape(Rectangle()) } }
            }
        }
        .propertyCard(isPresented: $card.isOpen) {
            ChoicePicker(prompt: "Link a note", empty: "No notes found",
                         rows: { PickerChoice.notes($0, type: line.target, links: links, many: many, store: store, set: write) },
                         close: { card.isOpen = false })
                .cardKeys { card.isOpen = false }
        }
    }

    private func adder(@ViewBuilder face: () -> some View) -> some View {
        Button(action: { card.isOpen = true }, label: face)
            .buttonStyle(.korePlain)
            .accessibilityLabel(links.isEmpty || many ? "Add a note to \(line.name)" : "Change \(line.name)")
    }

    private func write(_ links: [String]) {
        guard links != self.links else { return }
        set(links.isEmpty ? line.emptied : many ? .list(links) : .string(links[0]))
    }
}

/// The two ends of a `[[link]]` a relation holds.
enum NoteLink {
    /// `[[Target|Alias]]` → `Target`.
    static func target(_ link: String) -> String {
        let inner = link.hasPrefix("[[") && link.hasSuffix("]]") ? String(link.dropFirst(2).dropLast(2)) : link
        return inner.components(separatedBy: "|").first ?? inner
    }

    /// A note's link name is its file name (#872).
    static func name(of note: NoteSummary) -> String {
        ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    /// Whether `link` names `note`, by its file name or its path.
    static func names(_ link: String, _ note: NoteSummary) -> Bool {
        (target(link) as NSString).lastPathComponent.compare(name(of: note), options: .caseInsensitive) == .orderedSame
    }
}

/// The × over a chip's end while the pointer is on the chip.
private struct ChipRemove: ViewModifier {
    let label: String
    let shown: Bool
    let remove: () -> Void

    func body(content: Content) -> some View {
        content.overlay(alignment: .trailing) {
            Button(action: remove) {
                KoreIcon(name: "Close", size: 10).foregroundStyle(MacTokens.textMuted)
                    .frame(width: MacTokens.space4)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .accessibilityLabel(label)
        }
    }
}

/// A note in a relation: its icon and title on a soft chip.
private struct NoteChip: View {
    let label: String
    let open: () -> Void
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: MacTokens.space1) {
                KoreIcon(name: "Note", size: 12).foregroundStyle(MacTokens.textMuted)
                Text(label).lineLimit(1).foregroundStyle(MacTokens.text).chipEnd(fading: hovering)
            }
            .font(MacTokens.secondary)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .modifier(ChipRemove(label: "Remove \(label)", shown: hovering, remove: remove))
        .onPointer { hovering = $0 }
    }
}

/// Five stars; the one already picked clears it.
private struct RatingField: View {
    let value: Int
    let pick: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { n in
                Button { pick(n == value ? 0 : n) } label: {
                    Text(n <= value ? "★" : "☆").foregroundStyle(n <= value ? MacTokens.accent : MacTokens.textMuted)
                        .frame(width: 18, height: PropertyRowMetrics.height, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.korePlain)
                .accessibilityLabel("\(n) stars")
            }
        }
    }
}

/// The note's tags as chips (× drops one), then the round "+".
struct TagsValue: View {
    let tags: [String]
    let keyboard: PropertyKeyboard
    let add: (String) -> Void
    let remove: (String) -> Void
    @State private var card = PropertyCard()

    var body: some View {
        PropertyValueBox(name: "Tags", keyboard: keyboard, card: card, clickable: false) { key in
            switch key {
            case .open: card.isOpen = true
            case .clear: if let last = tags.last { remove(last) }
            default: break
            }
        } content: {
            ChipFlow(spacing: MacTokens.space1, line: PropertyRowMetrics.chipLine) {
                ForEach(tags, id: \.self) { tag in TagChip(tag: tag) { remove(tag) } }
                TagAdder(carried: tags, label: tags.isEmpty ? "Add tag" : nil, picking: $card.isOpen, add: add)
                    // Its "+" stands where a value starts, its tone reaches before it.
                    .padding(.leading, tags.isEmpty ? -PropertyRowMetrics.toneReach : 0)
            }
            .propertyChipRow()
        }
    }
}

private struct TagChip: View {
    let tag: String
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        TagChips(tags: [tag], max: 1, removing: hovering)
            .modifier(ChipRemove(label: "Remove #\(tag)", shown: hovering, remove: remove))
            .onPointer { hovering = $0 }
            .contextMenu { MenuItems(items: [.button("Remove #\(tag)", icon: "Close", remove)]) }
    }
}

/// Adds a tag to a note: the vault's types first, then any name typed.
struct TagAdder: View {
    let carried: [String]
    /// The pill's words; nil draws only the round "+".
    let label: String?
    @Binding var picking: Bool
    let add: (String) -> Void
    @Environment(VaultStore.self) private var store
    @State private var hovering = false

    var body: some View {
        Button { picking = true } label: {
            HStack(spacing: MacTokens.space1) {
                KoreIcon(name: "Plus", size: 12)
                if let label { Text(label).font(MacTokens.row) }
            }
            .foregroundStyle(hovering || picking ? MacTokens.text : MacTokens.textMuted)
            .padding(.horizontal, label == nil ? 0 : PropertyRowMetrics.toneReach)
            .frame(minWidth: MacTokens.space6, minHeight: MacTokens.space6)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(hovering || picking ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
            // Its hit area is taller than the chips' line, its room is not.
            .padding(.vertical, -(MacTokens.space6 - PropertyRowMetrics.chipLine) / 2)
        }
        .buttonStyle(.korePlain)
        .fixedSize()
        .onPointer { hovering = $0 }
        .popover(isPresented: $picking, arrowEdge: .bottom) {
            ChoicePicker(prompt: "Add a tag…", empty: "No matching tag.",
                         rows: { PickerChoice.tags($0, carried: carried, store: store, add: add) },
                         close: { picking = false })
                .cardKeys { picking = false }
        }
        .accessibilityLabel("Add tag")
    }
}
