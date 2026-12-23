import SwiftUI

/// Settings > AI in Kore, its first two sections: the model
/// and effort new chats and automations start on, and which models the chat's
/// menu shows. The lists are the menu's own (Chat/ModelSections.swift).
struct ModelSettings: View {
    let store: AIStore

    var body: some View {
        let standard = ChatSettings.model
        let sections = store.modelSections()
        SettingsSection("New chats and automations") {
            LabeledRow("Default model", standard.host?.canEdit == false
                ? "\(standard.name) only reads notes: automations run on another model."
                : "A model you pick in a chat stays in that chat.") {
                DefaultModelMenu(sections: sections, standard: standard) { ChatSettings.model = $0 }
            }
            if let effort = ChatSettings.effort.fitted(to: standard.efforts) {
                LabeledRow("Effort", "Higher is more thorough and slower.") {
                    EffortPicker(levels: standard.efforts, effort: Binding(get: { effort }, set: { ChatSettings.effort = $0 }))
                        .panelWidth(300)
                }
            }
        }
        SettingsSection("Shown in the chat menu") {
            ForEach(sections) { section in
                ModelSectionHead(title: section.title, via: section.via, inset: MacTokens.space4)
                ForEach(section.models) { item in
                    row(item.label, detail: item.tier?.label, isDefault: item.choice == standard, id: item.choice.id,
                        isOn: Binding(get: { item.listed }, set: { store.setListed($0, item.choice) })) {
                        ProviderMark(logo: item.logo, size: 16, brand: true).foregroundStyle(MacTokens.text)
                    }
                }
            }
            ModelSectionHead(title: "On this Mac", inset: MacTokens.space4)
            row("Apple Intelligence", detail: "Private", isDefault: standard == .apple, id: ChatModelChoice.apple.id, isOn: nil) {
                KoreIcon(name: "Lock", size: 16).foregroundStyle(MacTokens.textSecondary)
            }
        }
    }

    /// A model and its switch. The default and the on-device model are always
    /// in the menu, so theirs stays on.
    private func row(_ name: String, detail: String?, isDefault: Bool, id: String, isOn: Binding<Bool>?,
                     @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: MacTokens.space3) {
            mark()
            Text(name).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text).lineLimit(1)
            Spacer(minLength: MacTokens.space2)
            if let note = isDefault ? "Default" : detail {
                Text(note).font(MacTokens.secondary).foregroundStyle(isDefault ? MacTokens.text : MacTokens.textMuted)
            }
            SettingsKnob("Show \(name)", isOn: isOn ?? .constant(true))
                .disabled(isDefault || isOn == nil)
                .accessibilityIdentifier("model-shown-\(id)")
        }
        .padding(.horizontal, MacTokens.space4)
        .frame(minHeight: 36)
    }
}

/// Every connected model, hidden ones too: picking one shows it again.
private struct DefaultModelMenu: View {
    let sections: [ModelMenuSection]
    let standard: ChatModelChoice
    let pick: (ChatModelChoice) -> Void

    var body: some View {
        Menu {
            ModelOptions(sections: sections, shown: \.models, picked: standard, pick: pick)
        } label: {
            SettingsMenuLabel(text: standard.macName, width: 220) {
                if standard.onDevice {
                    KoreIcon(name: "Lock", size: 14).foregroundStyle(MacTokens.textSecondary)
                } else {
                    ProviderMark(logo: standard.logo, size: 14, brand: true).foregroundStyle(MacTokens.text)
                }
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Default model: \(standard.macName)")
        .accessibilityIdentifier("model-default")
    }
}

/// A native menu's models: each engine's under its name, then the on-device
/// one, the picked one marked.
struct ModelOptions: View {
    let sections: [ModelMenuSection]
    /// Which of a section's models: every one, or only the chat menu's.
    let shown: KeyPath<ModelMenuSection, [ModelMenuItem]>
    let picked: ChatModelChoice
    let pick: (ChatModelChoice) -> Void

    var body: some View {
        ForEach(sections.filter { !$0[keyPath: shown].isEmpty }) { section in
            Section("\(section.title) · \(section.via)") {
                ForEach(section[keyPath: shown]) { item in option(item.label, item.choice) }
            }
        }
        Section("On this Mac") { option("Apple Intelligence", .apple) }
    }

    private func option(_ label: String, _ choice: ChatModelChoice) -> some View {
        Toggle(label, isOn: Binding(get: { choice == picked }, set: { _ in pick(choice) }))
    }
}
