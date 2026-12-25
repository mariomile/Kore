import SwiftUI

/// Edit type's "Found in Person notes": what the type's notes hold and the
/// type doesn't declare, most common first, each one click from the
/// properties above. Like every edit there it waits for Save, and the notes
/// themselves never change: their values are already under the key.
struct TypeFoundSection: View {
    let type: String
    let found: [FoundProperty]
    let add: (FoundProperty) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            SectionHeading(title: "Found in \(type) notes", count: found.count)
            SettingGroup {
                if found.isEmpty {
                    Text("Nothing else found.")
                        .font(MacTokens.row).foregroundStyle(MacTokens.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(MacTokens.space3)
                }
                ForEach(found) { property in
                    HStack(spacing: MacTokens.space3) {
                        KoreIcon(name: TypeKinds.icon(property.type), size: 16).foregroundStyle(MacTokens.textMuted).frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(property.key).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                            Text(property.summary).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                        }
                        Spacer(minLength: MacTokens.space3)
                        Text(TypeKinds.label(property.type)).font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
                        Button { add(property) } label: { PillLabel(title: "Add", icon: "Plus", chevron: false) }
                            .buttonStyle(.korePlain).fixedSize()
                            .accessibilityLabel("Add \(property.key) to \(type)")
                    }
                    .padding(.horizontal, MacTokens.space3)
                    .frame(minHeight: 48)
                }
            }
        }
    }
}
