import SwiftUI

/// Edit type's "Found in Person notes": what the type's notes hold and the
/// type doesn't declare, most common first. A tap adds one to the properties
/// above; like every edit there it waits for Save, and the notes themselves
/// never change.
struct TypeFoundSection: View {
    let type: String
    let found: [FoundProperty]
    let add: (FoundProperty) -> Void

    var body: some View {
        Section {
            if found.isEmpty {
                KoreRow(title: "Nothing else found.", tint: Tokens.textMuted)
                    .modifier(FoundRow())
            }
            ForEach(found) { property in
                Button {
                    Haptics.selection()
                    add(property)
                } label: {
                    KoreRow(glyph: TypeKinds.icon(property.type), title: property.key, subtitle: property.summary, glyphTint: Tokens.textMuted,
                            trailingView: AnyView(HStack(spacing: Tokens.space3) {
                                Text(TypeKinds.label(property.type)).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textMuted))
                                KoreIcon(name: "Plus", size: 20).foregroundStyle(Color(token: Tokens.accent))
                            }))
                }
                .buttonStyle(.plain)
                .modifier(FoundRow())
                .accessibilityLabel("Add \(property.key) to \(type)")
                .accessibilityValue(property.summary)
            }
        } header: { SectionTitle(text: "Found in \(type) notes") }
    }
}

private struct FoundRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listRowBackground(Color(token: Tokens.surface))
            .listRowSeparator(.hidden)
            .listRowInsets(.koreRow)
    }
}
