import SwiftUI

/// Settings > AI in Kore, its first two sections: the model
/// and effort new chats and automations start on, and which models the chat's
/// sheet shows. The lists are the sheet's own (Chat/ModelSections.swift).
struct ModelSettings: View {
    let store: AIStore

    var body: some View {
        let standard = ChatSettings.model
        let sections = store.modelSections()
        Section {
            DefaultModelMenu(sections: sections, standard: standard) { ChatSettings.model = $0 }
            if let effort = ChatSettings.effort.fitted(to: standard.efforts) {
                VStack(alignment: .leading, spacing: Tokens.space2) {
                    Text("Effort").font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
                    EffortPicker(levels: standard.efforts, effort: Binding(get: { effort }, set: { ChatSettings.effort = $0 }))
                }
                .padding(.vertical, Tokens.space2)
            }
        } header: { SectionTitle(text: "New chats and automations") } footer: {
            Text("A model you pick in a chat stays in that chat. Higher effort is more thorough and slower.").font(.kore(.secondary))
        }
        Section {
            ForEach(sections) { section in
                ModelSectionHead(title: section.title, via: section.via).padding(.horizontal, -Tokens.space3)
                ForEach(section.models) { item in
                    row(item.label, detail: item.tier?.label, isDefault: item.choice == standard, id: item.choice.id,
                        isOn: Binding(get: { item.listed }, set: { store.setListed($0, item.choice) })) {
                        ProviderMark(logo: item.logo, size: KoreLayout.glyphSize, brand: true).foregroundStyle(Color(token: Tokens.text))
                    }
                }
            }
            row("Apple Intelligence", detail: "Private", isDefault: standard == .apple, id: ChatModelChoice.apple.id, isOn: nil) {
                KoreIcon(name: "Lock", size: KoreLayout.glyphSize).foregroundStyle(Color(token: Tokens.textSecondary))
            }
        } header: { SectionTitle(text: "Shown in the chat menu") }
    }

    /// A model and its switch. The default and the on-device model are always
    /// in the menu, so theirs stays on.
    private func row(_ name: String, detail: String?, isDefault: Bool, id: String, isOn: Binding<Bool>?,
                     @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: KoreLayout.glyphGap) {
            mark().frame(width: KoreLayout.glyphSlot)
            Text(name).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
            Spacer(minLength: Tokens.space2)
            if let note = isDefault ? "Default" : detail {
                Text(note).font(.kore(.secondary)).foregroundStyle(Color(token: isDefault ? Tokens.text : Tokens.textMuted))
            }
            Toggle("Show \(name)", isOn: isOn ?? .constant(true))
                .labelsHidden()
                .tint(Color(token: Tokens.accentFill))
                .disabled(isDefault || isOn == nil)
                .accessibilityIdentifier("model-shown-\(id)")
        }
        .frame(minHeight: KoreLayout.rowSingle)
    }
}

/// Every connected model, hidden ones too: picking one shows it again.
private struct DefaultModelMenu: View {
    let sections: [ModelMenuSection]
    let standard: ChatModelChoice
    let pick: (ChatModelChoice) -> Void

    var body: some View {
        Menu {
            ForEach(sections) { section in
                Section("\(section.title) \u{00B7} \(section.via)") {
                    ForEach(section.models) { item in option(item.label, item.choice) }
                }
            }
            Section("On this iPhone") { option("Apple Intelligence", .apple) }
        } label: {
            HStack(spacing: Tokens.space2) {
                Text("Default model").foregroundStyle(Color(token: Tokens.text))
                Spacer(minLength: Tokens.space2)
                if standard.onDevice {
                    KoreIcon(name: "Lock", size: 16).foregroundStyle(Color(token: Tokens.textSecondary))
                } else {
                    ProviderMark(logo: standard.logo, size: 16, brand: true).foregroundStyle(Color(token: Tokens.text))
                }
                Text(standard.short).foregroundStyle(Color(token: Tokens.textSecondary))
                KoreIcon(name: "ChevronDown", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
            }
            .font(.kore(.row))
            .lineLimit(1)
            .frame(minHeight: KoreLayout.rowSingle)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Default model: \(standard.name)")
        .accessibilityIdentifier("model-default")
    }

    private func option(_ label: String, _ choice: ChatModelChoice) -> some View {
        Toggle(label, isOn: Binding(get: { choice == standard }, set: { _ in pick(choice) }))
    }
}
