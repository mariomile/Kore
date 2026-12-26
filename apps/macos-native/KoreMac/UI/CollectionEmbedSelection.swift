import SwiftUI

/// The foot of a reusable collection's table (reusable-collection-actions.tsx):
/// how to select rows and add notes; with rows selected, what can be done
/// with them. It is part of the card, not the window's floating bar: the
/// card can be one of several in a note, in a page kept behind another tab.
struct CollectionEmbedFoot<Add: View>: View {
    let notes: [NoteSummary]
    let clear: () -> Void
    let setProperty: () -> Void
    let remove: () -> Void
    @ViewBuilder let add: () -> Add

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            if notes.isEmpty {
                add()
                Spacer(minLength: 0)
                Text("⌘-click rows to edit note properties").font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            } else {
                Text("\(notes.count) selected").font(MacTokens.control).monospacedDigit().foregroundStyle(MacTokens.textMuted)
                    .accessibilityIdentifier("embed.selected")
                button("Set property…", setProperty)
                button("Remove from collection", remove)
                Spacer(minLength: 0)
                Button(action: clear) {
                    KoreIcon(name: "Close", size: 14).foregroundStyle(MacTokens.textMuted)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                        .iconHelp("Clear selection")
                }
                .buttonStyle(.korePlain)
                .accessibilityLabel("Clear selection")
            }
        }
        .frame(height: MacEmbedBlock.footHeight)
        .padding(.horizontal, MacTokens.space3)
    }

    private func button(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(MacTokens.control).foregroundStyle(MacTokens.textSecondary).lineLimit(1).contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
    }
}

/// Set property… on a reusable collection's selected notes: any key, since
/// its notes can be of different types, and its value. A key the collection
/// knows is written as its kind.
struct LoosePropertySheet: View {
    let count: Int
    let properties: [SchemaProperty]
    let apply: (SchemaProperty, FrontmatterValue?) -> Void
    let cancel: () -> Void
    @State private var key = ""
    @State private var value = ""
    @State private var first = FirstPress()

    /// The field typed as `typed`: the collection's, else a text of that
    /// name; nil when a note can't keep it.
    static func property(_ typed: String, in properties: [SchemaProperty]) -> SchemaProperty? {
        let key = typed.trimmingCharacters(in: .whitespaces)
        guard NoteField.isKey(key) else { return nil }
        return properties.first { $0.key == key } ?? SchemaProperty(name: key, key: key, type: "text", options: [], target: nil)
    }

    private var property: SchemaProperty? { Self.property(key, in: properties) }

    var body: some View {
        DialogCard(title: "Set a property on \(count) \(count == 1 ? "note" : "notes")", width: 440) {
            VStack(alignment: .leading, spacing: MacTokens.space3) {
                DialogText("Writes the value into each note. An empty value clears the property.")
                DialogField(text: $key, name: "Property key", placeholder: "status", identifier: "loose.key", opens: true, submit: commit)
                DialogField(text: $value, name: "Property value", placeholder: "Next", identifier: "loose.value", submit: commit)
                if !key.isEmpty, property == nil {
                    Text("Use a non-reserved property key.").font(MacTokens.meta).foregroundStyle(MacTokens.destructive)
                }
            }
        } foot: {
            SettingsButton(title: "Cancel", kind: .soft, action: cancel).keyboardShortcut(.cancelAction)
            SettingsButton(title: "Set property", kind: .primary, disabled: property == nil, action: commit)
                .keyboardShortcut(.defaultAction)
        }
    }

    private func commit() {
        guard let property, first() else { return }
        apply(property, CollectionCSV.value(value, as: property))
    }
}
