import SwiftUI

/// The model sheet, opened from the composer's chip: the models Settings
/// shows here, each engine's under its name, the on-device model, how hard
/// the picked one thinks, and the way to Settings. The Mac draws the same
/// sections (Chat/ModelSections.swift) in a menu.
struct ModelQuickMenu: View {
    @Bindable var chat: ChatController
    @Environment(\.dismiss) private var dismiss
    @State private var store = AIStore.shared
    @State private var managing = false
    @State private var height: CGFloat = 480

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(store.modelSections(current: chat.model).filter { !$0.listed.isEmpty }) { section in
                    ModelSectionHead(title: section.title, via: section.via)
                    ForEach(section.listed) { item in modelRow(item) }
                }
                Spacer().frame(height: Tokens.space2)
                row(picked: chat.model == .apple, id: "model-apple/apple", action: { pick(.apple) }) {
                    KoreIcon(name: "Lock", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                    name("Apple Intelligence", picked: chat.model == .apple)
                    Spacer(minLength: Tokens.space2)
                    note("Private")
                    check(chat.model == .apple)
                }
                if let effort = chat.effort {
                    ModelSectionHead(title: "Effort")
                    EffortPicker(levels: chat.model.efforts, effort: Binding(get: { effort }, set: { chat.effort = $0 }))
                }
                Spacer().frame(height: Tokens.space2)
                row(picked: false, id: "model-manage", action: { managing = true }) {
                    KoreIcon(name: store.providers.isEmpty ? "Plus" : "Sliders", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                    name(store.providers.isEmpty ? "Add an AI provider" : "Manage models\u{2026}", picked: false)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, KoreLayout.margin)
            .padding(.top, Tokens.space5)
            .padding(.bottom, Tokens.space3)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .koreFittedDetent(height)
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
        .sheet(isPresented: $managing) { AISettingsSheet() }
    }

    private func pick(_ choice: ChatModelChoice) {
        chat.model = choice
        Haptics.selection()
        dismiss()
    }

    private func modelRow(_ item: ModelMenuItem) -> some View {
        let picked = chat.model == item.choice
        return row(picked: picked, id: "model-\(item.choice.id)", action: { pick(item.choice) }) {
            ProviderMark(logo: item.logo, size: 20, brand: true).foregroundStyle(Color(token: Tokens.text))
            name(item.label, picked: picked)
            if item.isNew { note("New") }
            Spacer(minLength: Tokens.space2)
            if let tier = item.tier { note(tier.label) }
            check(picked)
        }
    }

    private func name(_ text: String, picked: Bool) -> some View {
        Text(text).font(.kore(.row, picked ? .semibold : .regular)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted))
    }

    private func check(_ picked: Bool) -> some View {
        KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent)).opacity(picked ? 1 : 0)
    }

    private func row<Content: View>(picked: Bool, id: String, action: @escaping () -> Void,
                                    @ViewBuilder _ content: () -> Content) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.space3) { content() }
                .padding(.horizontal, Tokens.space3)
                .frame(minHeight: KoreLayout.target)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous)
                    .fill(picked ? Color(token: Tokens.surfaceActive) : .clear))
                .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
        }
        .buttonStyle(RowPressStyle())
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// Whose models follow, and how they are reached.
struct ModelSectionHead: View {
    let title: String
    var via = ""

    var body: some View {
        HStack(spacing: Tokens.space2) {
            Text(title)
            Spacer(minLength: Tokens.space2)
            Text(via).lineLimit(1)
        }
        .font(.kore(.meta))
        .foregroundStyle(Color(token: Tokens.textMuted))
        .padding(.horizontal, Tokens.space3)
        .padding(.top, Tokens.space3)
        .padding(.bottom, Tokens.space1)
    }
}

/// How hard the model thinks, one level per segment: the sheet and Settings.
struct EffortPicker: View {
    let levels: [ChatEffort]
    @Binding var effort: ChatEffort

    var body: some View {
        KoreSegmented(options: levels.map { .init(value: $0, title: $0.shortName, label: "\($0.name) effort") },
                      selection: $effort, fullWidth: true)
            .koreFeedback(.selection, trigger: effort)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("chat-effort")
    }
}
