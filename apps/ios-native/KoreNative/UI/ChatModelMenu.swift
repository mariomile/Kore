import SwiftUI

/// The composer's model menu, opened from the model chip: each engine's
/// current models with its logo and what the model is for, the on-device
/// model, then "Other models", which opens the full picker (every model the
/// key can call, and the effort). The Mac draws the same sections
/// (Chat/ModelSections.swift) in its own menu.
struct ModelQuickMenu: View {
    @Bindable var chat: ChatController
    let otherModels: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var store = AIStore.shared

    var body: some View {
        let sections = ModelSections.sections(hosts: HostEngines.all, providers: store.providers,
                                          models: { store.models(for: $0) }, current: chat.model,
                                          listed: store.menuChoices, standard: ChatSettings.model)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(sections) { section in
                    head(section)
                    ForEach(section.featured) { item in
                        row(item.choice, label: item.label, tier: item.tier, isNew: item.isNew) {
                            ProviderMark(logo: item.logo, size: 18, brand: true).foregroundStyle(Color(token: Tokens.text))
                        }
                    }
                }
                Spacer().frame(height: Tokens.space2)
                row(.apple, label: "On device", trailing: "Private") {
                    KoreIcon(name: "Lock", size: 18).foregroundStyle(Color(token: Tokens.textSecondary))
                }
                let others = ModelSections.otherCount(sections)
                Button(action: otherModels) {
                    line {
                        KoreIcon(name: "Layers", size: 18).foregroundStyle(Color(token: Tokens.textSecondary))
                        Text(store.providers.isEmpty ? "Add an AI provider" : "Other models").font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
                        Spacer(minLength: Tokens.space2)
                        if others > 0 {
                            Text("\(others)").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted)).monospacedDigit()
                        }
                        KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(Color(token: Tokens.textMuted))
                    }
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("model-others")
            }
            .padding(Tokens.space1)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 320)
        .frame(maxHeight: 520)
        .fixedSize(horizontal: false, vertical: true)
        .animation(.koreSnappy, value: chat.model)
    }

    private func head(_ section: ModelMenuSection) -> some View {
        HStack(spacing: Tokens.space2) {
            Text(section.title)
            Spacer(minLength: Tokens.space2)
            Text(section.via).lineLimit(1)
        }
        .font(.kore(.meta))
        .foregroundStyle(Color(token: Tokens.textMuted))
        .padding(.horizontal, Tokens.space3)
        .padding(.top, Tokens.space3)
        .padding(.bottom, Tokens.space1)
    }

    private func row<Mark: View>(_ choice: ChatModelChoice, label: String, tier: ModelTier? = nil, isNew: Bool = false,
                                 trailing: String? = nil, @ViewBuilder mark: () -> Mark) -> some View {
        let picked = chat.model == choice
        return Button {
            chat.model = choice
            dismiss()
        } label: {
            line {
                mark()
                Text(label).font(.kore(.row, picked ? .semibold : .regular)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                if isNew { NewBadge() }
                Spacer(minLength: Tokens.space2)
                if let tier {
                    HStack(spacing: Tokens.space1) {
                        KoreIcon(name: tier.icon, size: 14)
                        Text(tier.label)
                    }
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                } else if let trailing {
                    Text(trailing).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted))
                }
                KoreIcon(name: "Check", size: 16)
                    .foregroundStyle(Color(token: Tokens.accent))
                    .opacity(picked ? 1 : 0)
            }
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous)
                .fill(Color(token: picked ? Tokens.surfaceActive : Tokens.surface).opacity(picked ? 1 : 0)))
        }
        .buttonStyle(RowPressStyle())
        .accessibilityIdentifier("model-\(choice.id)")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func line<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: Tokens.space3) { content() }
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: KoreLayout.target)
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
    }
}

/// The small "NEW" pill on a model out for less than a month.
struct NewBadge: View {
    var body: some View {
        Text("NEW")
            .font(.kore(.meta, .semibold))
            .foregroundStyle(Color(token: Tokens.accentSoftText))
            .padding(.horizontal, Tokens.space1)
            .background(Capsule().fill(Color(token: Tokens.accentSoft)))
            .accessibilityLabel("New")
    }
}
