import SwiftUI

// Settings, AI: the same groups as the Tauri iPhone app's page
// (mobile/screens/settings.tsx): Models, AI prompts, Audio memos. Provider
// rows, the add sheet with its consent, the per-provider actions, the system
// prompt, saved prompts, and the audio-memo options.

extension AIProviderInfo: Identifiable {}
extension AIModelOption: Identifiable {}

/// A provider's own mark, tinted by the foreground style; Kore's plug for a
/// custom endpoint.
struct ProviderMark: View {
    let logo: String?
    var size: CGFloat = 22
    /// Draw the mark in its brand's own colours (Claude's clay, Gemini's
    /// sweep) instead of the surrounding ink: the chat's model menu.
    var brand = false

    var body: some View {
        if let logo {
            let image = Image(logo)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
            if brand, let inks = ModelMenu.brandInks(logo) {
                image.foregroundStyle(LinearGradient(colors: inks.map { Color(rgb: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing))
            } else {
                image
            }
        } else {
            KoreIcon(name: "Plug", size: size)
        }
    }
}

struct AIPage: View {
    @State private var name = ChatSettings.name

    var body: some View {
        List {
            PageIntro(page: .ai)
            Group {
                AIGroup(part: .answers)
                AIGroup(part: .prompts)
                AIGroup(part: .automations)
                AIGroup(part: .audio)
            }
            .listRowSeparator(.hidden)
            Section {
                TextField("Your first name", text: $name)
                    .textContentType(.givenName)
                    .onChange(of: name) { _, value in ChatSettings.name = value }
                    .frame(minHeight: KoreLayout.rowSingle)
            } header: { SectionTitle(text: "What should Kore call you?") }
            .listRowSeparator(.hidden)
        }
        .font(.kore(.row))
        .koreList()
        .koreCollectionTitle("AI in Kore")
    }
}

/// One of the three AI groups of the page, so Settings search can show it in
/// place: who answers with the personalities and how it works (`ai`), the
/// prompts, and the voice memos.
struct AIGroup: View {
    enum Part { case answers, prompts, automations, audio }
    let part: Part

    @State private var store = AIStore.shared
    @Environment(VaultStore.self) private var vaultStore
    @Environment(\.closeSettings) private var closeSettings
    @State private var profiles: [AgentProfile] = []
    @State private var activeSlug = AgentProfiles.activeSlug
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        Group {
            switch part {
            case .answers:
                models
                personalities
                howItWorks
            case .prompts: prompts
            case .automations: automations
            case .audio: audioMemos
            }
        }
    }

    // MARK: Models

    @ViewBuilder private var models: some View {
        Section {
            ForEach(store.providers) { config in
                SheetRow {
                    row(logo: config.info.logo, label: config.label, value: config.credential(isDefault: config.id == store.defaultProvider?.id), chevron: true)
                } sheet: { ProviderActionsSheet(config: config) }
                .accessibilityIdentifier("ai-provider-\(config.provider.rawValue)")
            }
            SheetRow {
                row(icon: "Plus", label: "Add AI provider", tint: Tokens.accent)
            } sheet: { AddProviderSheet() }
            .accessibilityIdentifier("ai-add-provider")
            .onAppear(perform: loadPersonalities)
            .task {
                for config in store.providers where !store.hasLive(config.id) { await LLM.refreshModels(config) }
            }
        } header: { SectionTitle(text: "Who answers") } footer: {
            Text("Keys stay in this device’s keychain and are never synced.").font(.kore(.secondary))
        }
    }

    // MARK: Personalities

    /// Tauri's Settings, AI in Kore, Personalities (ai-personalities-section):
    /// who the AI is in a chat. One is active; its soul and memory ride into
    /// every chat with a cloud model.
    @ViewBuilder private var personalities: some View {
        Section {
            Button { activate(nil) } label: {
                personalityRow(name: "Plain assistant", detail: "No soul, the default memory.", active: resolvedActive == nil)
            }
            .accessibilityIdentifier("personality-plain")
            ForEach(profiles, id: \.slug) { profile in
                Button { activate(profile) } label: {
                    personalityRow(name: profile.name, detail: "agents/\(profile.slug)", active: resolvedActive?.slug == profile.slug)
                }
                .contextMenu {
                    Button { open(profile.soulPath) } label: { Label("Edit soul", image: "Pencil") }
                    Button { open(profile.memoryPath) } label: { Label("Open memory", image: "Book") }
                    Button(role: .destructive) { remove(profile) } label: { Label("Delete", image: "Trash") }
                }
                .swipeActions {
                    Button(role: .destructive) { remove(profile) } label: { Label("Delete", image: "Trash") }
                    Button { open(profile.soulPath) } label: { Label("Soul", image: "Pencil") }
                }
                .accessibilityIdentifier("personality-\(profile.slug)")
            }
            Button { naming = true } label: {
                row(icon: "Plus", label: "New personality", tint: Tokens.accent)
            }
            .accessibilityIdentifier("personality-new")
            .alert("New personality", isPresented: $naming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) { newName = "" }
                Button("Create") { createPersonality() }
            } message: { Text("A soul (who it is) and a memory (what it learns), as notes in agents/.") }
        } header: { SectionTitle(text: "Personalities") } footer: {
            Text("A soul (who it is, your note) and a memory (what it learns). The active one rides into every chat. Hold one to edit its soul or memory.").font(.kore(.secondary))
        }
    }

    private var resolvedActive: AgentProfile? { AgentProfiles.resolve(activeSlug, in: profiles) }

    private func personalityRow(name: String, detail: String, active: Bool) -> some View {
        HStack(spacing: KoreLayout.glyphGap) {
            KoreGlyph(name: "Bot")
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                Text(detail).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(1)
            }
            Spacer(minLength: Tokens.space2)
            if active { KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent)) }
        }
        .frame(minHeight: KoreLayout.rowDouble)
        .contentShape(Rectangle())
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func loadPersonalities() {
        profiles = AgentProfiles.list(in: vaultStore.vault)
        activeSlug = AgentProfiles.activeSlug
    }

    private func activate(_ profile: AgentProfile?) {
        AgentProfiles.activeSlug = profile?.slug
        activeSlug = profile?.slug
        Haptics.selection()
    }

    private func createPersonality() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        newName = ""
        guard !name.isEmpty, let profile = try? AgentProfiles.create(named: name, in: vaultStore.vault) else { return }
        loadPersonalities()
        activate(profile)
        open(profile.soulPath)
    }

    private func remove(_ profile: AgentProfile) {
        AgentProfiles.remove(profile, in: vaultStore.vault)
        loadPersonalities()
    }

    /// Soul and memory are plain notes: they open in the editor.
    private func open(_ path: String) {
        IntentInbox.shared.openPath = path
        closeSettings()
    }

    // MARK: How it works

    @ViewBuilder private var howItWorks: some View {
        Section {
            LabeledContent("Changes notes for you", value: "Always on").frame(minHeight: KoreLayout.rowSingle)
            SheetRow {
                row(bare: true, label: "Instructions", value: ChatSettings.customInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Default" : "Custom", chevron: true)
            } sheet: { SystemPromptSheet() }
            .accessibilityIdentifier("ai-system-prompt")
        } header: { SectionTitle(text: "How it works") } footer: {
            Text("The AI changes your notes directly, with an Undo in the chat. Private notes stay off limits.").font(.kore(.secondary))
        }
    }

    // MARK: Prompts

    @ViewBuilder private var prompts: some View {
        Section {
            ForEach(store.prompts) { prompt in
                SheetRow {
                    row(icon: "Sparkles", label: prompt.label, chevron: true)
                } sheet: { PromptSheet(prompt: prompt) }
            }
            SheetRow {
                row(icon: "Plus", label: "Add prompt", tint: Tokens.accent)
            } sheet: { PromptSheet(prompt: nil) }
            .accessibilityIdentifier("ai-add-prompt")
        } header: { SectionTitle(text: "Prompts") } footer: {
            Text("Prompts run on text you select in a note, after the built-in set. They stay on this device and aren’t synced.").font(.kore(.secondary))
        }
    }

    // MARK: Automations

    /// The Automations card of cards, in a clear list row on the card margin.
    @ViewBuilder private var automations: some View {
        Section {
            AutomationsControls()
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        }
    }

    // MARK: Audio memos

    @ViewBuilder private var audioMemos: some View {
        let transcribers = store.configuredTranscriptionProviders
        Section {
            Toggle("Transcription auto-format", isOn: $store.transcriptionFormat)
                .frame(minHeight: KoreLayout.rowSingle)
                .accessibilityIdentifier("ai-auto-format")
            ChipsRow(label: "Spoken language", value: store.transcriptionLanguage,
                     options: AICatalog.transcriptionLanguages.map { ($0.value, $0.label) }) { store.transcriptionLanguage = $0 }
            ForEach(transcribers, id: \.self) { provider in
                ChipsRow(label: "\(AICatalog.info(provider).label) model", value: store.transcriptionModel(provider), options: modelOptions(provider)) { store.setTranscriptionModel(provider, $0) }
            }
        } header: { SectionTitle(text: "Voice memos") } footer: {
            Text(transcribers.isEmpty
                 ? "Uses AI to add punctuation, paragraphs, and light Markdown once an AI provider is set. Without one, memos are transcribed on this iPhone and the audio never leaves it."
                 : "Uses AI to add punctuation, paragraphs, and light Markdown.")
                .font(.kore(.secondary))
        }
    }

    /// The speech-to-text models of a provider; a custom saved one stays selectable.
    private func modelOptions(_ provider: AIProviderID) -> [(String, String)] {
        let current = store.transcriptionModel(provider)
        var options = AICatalog.transcriptionModels(provider).map { ($0.id, $0.label) }
        if !options.contains(where: { $0.0 == current }) { options.insert((current, current), at: 0) }
        return options
    }

    // MARK: Row

    private func row(bare: Bool = false, logo: String? = nil, icon: String? = nil, label: String, value: String? = nil, chevron: Bool = false, tint: UIColor? = nil) -> some View {
        HStack(spacing: KoreLayout.glyphGap) {
            if bare {
                EmptyView()
            } else if let icon {
                KoreGlyph(name: icon, tint: tint ?? Tokens.textSecondary)
            } else {
                ProviderMark(logo: logo, size: KoreLayout.glyphSize).foregroundStyle(Color(token: Tokens.text))
                    .frame(width: KoreLayout.glyphSlot)
            }
            Text(label)
                .font(.kore(.row))
                .foregroundStyle(Color(token: tint ?? Tokens.text))
                .lineLimit(1)
            Spacer(minLength: Tokens.space2)
            if let value {
                Text(value).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(1)
            }
            if chevron {
                KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
            }
        }
        .frame(minHeight: KoreLayout.rowSingle)
        .contentShape(Rectangle())
    }
}

/// A labelled row of chips, one of them selected (`SettingsChipsRow`).
private struct ChipsRow: View {
    let label: String
    let value: String
    let options: [(String, String)]
    let onChange: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Text(label).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.space2) {
                    ForEach(options, id: \.0) { option in
                        let selected = option.0 == value
                        Button { onChange(option.0) } label: {
                            Text(option.1)
                                .font(.kore(.control, .medium))
                                .foregroundStyle(Color(token: selected ? Tokens.accentSoftText : Tokens.textSecondary))
                                .padding(.horizontal, Tokens.space3)
                                .padding(.vertical, Tokens.space2)
                                .background(Capsule().fill(Color(token: selected ? Tokens.accentSoft : Tokens.surfaceHover)))
                                .frame(minHeight: KoreLayout.rowSingle)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(PressScaleStyle())
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
        .padding(.vertical, Tokens.space1)
    }
}

// MARK: - Shared sheet pieces

/// An inline alert: a rounded block tinted by tone (`InlineAlert`).
private struct InlineNotice: View {
    enum Tone { case error, warning }
    let tone: Tone
    let text: String

    var body: some View {
        let ink = Color(token: tone == .error ? Tokens.destructive : Tokens.warning)
        HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
            KoreIcon(name: "AlertTriangle", size: 18).foregroundStyle(ink)
                .onFirstTextLine(capHeight: Tokens.role(.control).capHeight)
            Text(text).font(.kore(.control)).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
        }
        .padding(Tokens.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(ink.opacity(0.1)))
    }
}

/// The sheet's full-width call to action.
private struct SheetButton: View {
    let title: String
    var destructive = false
    var busy = false
    let action: () -> Void

    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            ZStack {
                if busy { ProgressView().tint(Color(token: Tokens.textOnAccent)) } else {
                    Text(title).font(.kore(.row, .medium))
                }
            }
            .foregroundStyle(Color(token: Tokens.textOnAccent))
            .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
            .background(Capsule().fill(Color(token: destructive ? Tokens.destructive : Tokens.accentFill)).opacity(enabled ? 1 : 0.4))
        }
        .buttonStyle(PressScaleStyle())
    }
}

private extension View {
    /// A text field in Kore's shape: a rounded surface, 44pt tall.
    func koreField() -> some View {
        font(.kore(.row))
            .padding(.horizontal, Tokens.space4)
            .frame(minHeight: KoreLayout.target)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
    }
}

private struct FieldLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.kore(.secondary, .medium)).foregroundStyle(Color(token: Tokens.textSecondary))
    }
}

// MARK: - Add provider

private struct AddProviderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var store = AIStore.shared
    @State private var providerID: AIProviderID = .openai
    @State private var model = AICatalog.info(.openai).models[0].id
    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var isDefault = false
    @State private var consented = false
    @State private var submitting = false
    @State private var error: String?
    @State private var unverified = false

    private var info: AIProviderInfo { AICatalog.info(providerID) }
    private var compatible: Bool { providerID == .openAICompatible }
    private var chatgpt: Bool { providerID == .chatgpt }
    private var requiresKey: Bool { AICatalog.requiresKey(providerID) }
    private static let privacyPolicy = URL(string: "https://github.com/mariomile/Kore/blob/master/docs/privacy.md")!

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.space4) {
                    Text(chatgpt
                         ? "Your ChatGPT sign-in is stored in this device’s keychain, never in your vault, and never leaves this iPhone."
                         : "The API key is stored in this device’s keychain, never in your vault. Add it on each device you chat from.")
                        .font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))

                    VStack(alignment: .leading, spacing: Tokens.space1) {
                        FieldLabel(text: "Provider")
                        Menu {
                            Picker("Provider", selection: $providerID) {
                                ForEach(AICatalog.providers) { Text($0.label).tag($0.id) }
                            }
                        } label: {
                            menuLabel(info.label, logo: info.logo)
                        }
                        .accessibilityIdentifier("ai-provider-picker")
                    }

                    VStack(alignment: .leading, spacing: Tokens.space1) {
                        FieldLabel(text: "Default model")
                        if compatible {
                            TextField("", text: $model)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .koreField()
                                .onChange(of: model) { unverified = false }
                        } else {
                            Menu {
                                Picker("Default model", selection: $model) {
                                    ForEach(info.models) { Text($0.label).tag($0.id) }
                                }
                            } label: {
                                menuLabel(AICatalog.modelLabel(providerID, model), logo: nil)
                            }
                        }
                    }

                    if compatible {
                        VStack(alignment: .leading, spacing: Tokens.space1) {
                            FieldLabel(text: "Endpoint base URL")
                            TextField(AICatalog.defaultCompatibleBaseURL, text: $baseURL)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .koreField()
                                .onChange(of: baseURL) { unverified = false }
                            if AIStore.isPlainHTTPRemote(baseURL) {
                                InlineNotice(tone: .warning, text: "This endpoint uses plain http, so the API key and note content are visible to the network in transit.")
                            }
                        }
                    }

                    if chatgpt {
                        Text("Opens OpenAI’s sign-in page in Kore. Chat then bills your ChatGPT Plus or Pro plan.")
                            .font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                    } else {
                        VStack(alignment: .leading, spacing: Tokens.space1) {
                            FieldLabel(text: requiresKey ? "API key" : "API key (optional)")
                            SecureField(info.keyPlaceholder, text: $apiKey)
                                .textContentType(.password)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .koreField()
                                .onChange(of: apiKey) { unverified = false }
                                .accessibilityIdentifier("ai-api-key")
                        }
                    }

                    consent

                    Toggle("Use as the default provider", isOn: $isDefault)
                        .font(.kore(.control))
                        .frame(minHeight: KoreLayout.rowSingle)

                    if let error { InlineNotice(tone: .error, text: error) }
                    if unverified {
                        InlineNotice(tone: .warning, text: "Couldn’t reach \(info.label) to verify the key. Submit again to save it unverified.")
                    }
                    SheetButton(title: chatgpt ? "Sign in with ChatGPT" : unverified ? "Save anyway" : "Add provider", busy: submitting) {
                        Task { await submit() }
                    }
                    .disabled(submitDisabled)
                    .accessibilityIdentifier("ai-submit-provider")
                }
                .padding(.horizontal, Tokens.space4)
                .padding(.bottom, Tokens.space6)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(token: Tokens.surfaceApp))
            .navigationTitle("Add AI provider")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                }
            }
        }
        .presentationDetents([.large])
        .onChange(of: providerID) { _, next in
            let provider = AICatalog.info(next)
            model = provider.models[0].id
            baseURL = next == .openAICompatible ? AICatalog.defaultCompatibleBaseURL : ""
            consented = false
            error = nil
            unverified = false
        }
    }

    private var submitDisabled: Bool {
        submitting || !consented || model.trimmingCharacters(in: .whitespaces).isEmpty
            || (requiresKey && apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
            || (compatible && baseURL.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func menuLabel(_ text: String, logo: String?) -> some View {
        HStack(spacing: Tokens.space3) {
            if let logo { ProviderMark(logo: logo, size: 18).foregroundStyle(Color(token: Tokens.text)) }
            Text(text).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
            Spacer(minLength: 0)
            KoreIcon(name: "ChevronDown", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
        }
        .koreField()
    }

    /// The disclosure and the agreement that gates the button (App Review
    /// 5.1.1(i) and 5.1.2(i)): what leaves the device, and to whom.
    private var consent: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            (Text("When you use AI features, Kore sends data directly to \(info.label) using \(chatgpt ? "your ChatGPT sign-in" : "this key"): AI chat sends your messages and the notes the assistant reads\(AICatalog.transcriptionProviders.contains(providerID) ? ", and audio memos send the recording audio for transcription" : ""). Nothing passes through a Kore server, and notes you mark as private are never sent. ")
                + Text("Privacy policy").underline())
                .font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                .onTapGesture { openURL(Self.privacyPolicy) }
                .accessibilityAddTraits(.isLink)
            Toggle("I understand this data will be sent to \(info.label)", isOn: $consented)
                .font(.kore(.control))
                .frame(minHeight: KoreLayout.rowSingle)
                .accessibilityIdentifier("ai-consent")
        }
    }

    private func submit() async {
        error = nil
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = compatible ? AIStore.normalizeBaseURL(baseURL) : nil
        if requiresKey && key.isEmpty { error = "Enter an API key."; return }
        if compatible, !AIStore.isHTTPBaseURL(endpoint ?? "") { error = "Enter an http(s) endpoint URL."; return }
        if let endpoint, !key.isEmpty, AIStore.isPlainHTTPPublic(endpoint) { error = AIStore.plainHTTPKeyRefusal; return }
        submitting = true
        defer { submitting = false }
        if chatgpt {
            do {
                let chosen = try await ChatGPTAuth.connect(wantedModel: model)
                finish(store.add(provider: .chatgpt, model: chosen, baseURL: nil, apiKey: "", makeDefault: isDefault))
            } catch { self.error = error.localizedDescription }
            return
        }
        if !unverified {
            switch await LLM.validate(provider: providerID, key: key, baseURL: endpoint) {
            case .invalid:
                error = compatible && key.isEmpty ? "\(info.label) endpoint requires an API key." : "\(info.label) rejected this API key."
                return
            case .unreachable:
                unverified = true
                return
            case .valid: break
            }
        }
        finish(store.add(provider: providerID, model: model.trimmingCharacters(in: .whitespaces), baseURL: endpoint, apiKey: key, makeDefault: isDefault))
    }

    private func finish(_ entry: AIProviderConfig) {
        Task { await LLM.refreshModels(entry) }
        dismiss()
    }
}

// MARK: - Provider actions

private struct ProviderActionsSheet: View {
    let config: AIProviderConfig
    @Environment(\.dismiss) private var dismiss
    @State private var store = AIStore.shared
    @State private var removing = false

    /// The entry as it is now (the model may have changed since the sheet opened).
    private var current: AIProviderConfig { store.provider(config.id) ?? config }
    private var isDefault: Bool { store.defaultProvider?.id == config.id }

    private var models: [AIModelOption] {
        var list = store.models(for: current)
        if !list.contains(where: { $0.id == current.model }) {
            list.insert(AIModelOption(id: current.model, label: AICatalog.modelLabel(current.provider, current.model), contextWindow: 0), at: 0)
        }
        return list
    }

    private var title: String {
        AICatalog.requiresKey(config.provider) || !config.keyHint.isEmpty ? "\(config.label) ·····\(config.keyHint)" : "\(config.label) · No API key"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(models) { option in
                        Button {
                            store.setDefaultModel(config.id, option.id)
                            dismiss()
                        } label: {
                            HStack {
                                Text(option.label).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
                                Spacer()
                                if option.id == current.model { KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent)) }
                            }
                            .frame(minHeight: KoreLayout.rowSingle)
                            .contentShape(Rectangle())
                        }
                    }
                } header: { SectionTitle(text: "Default model") }
                .listRowSeparator(.hidden)
                Section {
                    Button {
                        store.makeDefault(config.id)
                        dismiss()
                    } label: {
                        Text(isDefault ? "Default provider" : "Use as default")
                            .font(.kore(.row))
                            .foregroundStyle(Color(token: isDefault ? Tokens.textMuted : Tokens.text))
                            .frame(minHeight: KoreLayout.rowSingle)
                    }
                    .disabled(isDefault)
                    Button(role: .destructive) {
                        removing = true
                        Task {
                            if config.provider == .chatgpt, store.providers.filter({ $0.provider == .chatgpt }).count == 1 { await ChatGPTAuth.signOut() }
                            store.remove(config.id)
                            dismiss()
                        }
                    } label: {
                        Text("Remove provider").font(.kore(.row)).foregroundStyle(Color(token: Tokens.destructive)).frame(minHeight: KoreLayout.rowSingle)
                    }
                    .disabled(removing)
                    .accessibilityIdentifier("ai-remove-provider")
                }
                .listRowSeparator(.hidden)
            }
            .koreList()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - System prompt

/// The extra instructions sent with every chat (`ChatSystemPromptDrawer`).
private struct SystemPromptSheet: View {
    static let maxLength = 20_000
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ChatSettings.customInstructions

    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.space4) {
                    Text("Additional instructions sent with every AI chat (up to \(Self.maxLength.formatted()) characters). Kore’s note-search, citation, and privacy rules still apply.")
                        .font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                    TextField("Be concise. Challenge my assumptions and ask clarifying questions.", text: $draft, axis: .vertical)
                        .lineLimit(6...16)
                        .padding(Tokens.space4)
                        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
                        .onChange(of: draft) { _, value in if value.count > Self.maxLength { draft = String(value.prefix(Self.maxLength)) } }
                        .accessibilityIdentifier("ai-system-prompt-field")
                    HStack(spacing: Tokens.space3) {
                        Button {
                            ChatSettings.customInstructions = ""
                            dismiss()
                        } label: {
                            Text("Use default").font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text))
                                .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                                .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                        }
                        .buttonStyle(PressScaleStyle())
                        .disabled(trimmed.isEmpty)
                        .opacity(trimmed.isEmpty ? 0.4 : 1)
                        SheetButton(title: "Save") {
                            ChatSettings.customInstructions = trimmed
                            dismiss()
                        }
                    }
                }
                .padding(.horizontal, Tokens.space4)
            }
            .background(Color(token: Tokens.surfaceApp))
            .navigationTitle("System prompt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                }
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - Saved prompts

/// Add or edit a saved prompt (`AiPromptDrawer`).
private struct PromptSheet: View {
    let prompt: AIPrompt?
    @Environment(\.dismiss) private var dismiss
    @State private var store = AIStore.shared
    @State private var label: String
    @State private var text: String
    @State private var mode: AIPrompt.Mode

    init(prompt: AIPrompt?) {
        self.prompt = prompt
        _label = State(initialValue: prompt?.label ?? "")
        _text = State(initialValue: prompt?.body ?? "")
        _mode = State(initialValue: prompt?.mode ?? .replace)
    }

    private var saveDisabled: Bool {
        label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.space4) {
                    Text("The prompt runs on the text you select in a note. Use {{selectedText}} where the selection should appear.")
                        .font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                    VStack(alignment: .leading, spacing: Tokens.space1) {
                        FieldLabel(text: "Label")
                        TextField("Translate to French", text: $label)
                            .koreField()
                            .accessibilityIdentifier("ai-prompt-label")
                    }
                    VStack(alignment: .leading, spacing: Tokens.space1) {
                        FieldLabel(text: "Prompt")
                        TextField("Translate the following text to French.\n\n{{selectedText}}", text: $text, axis: .vertical)
                            .lineLimit(5...12)
                            .padding(Tokens.space4)
                            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
                            .accessibilityIdentifier("ai-prompt-body")
                    }
                    VStack(alignment: .leading, spacing: Tokens.space1) {
                        FieldLabel(text: "Result")
                        Menu {
                            Picker("Result", selection: $mode) {
                                Text("Replaces the selection").tag(AIPrompt.Mode.replace)
                                Text("Inserted below the selection").tag(AIPrompt.Mode.append)
                            }
                        } label: {
                            HStack {
                                Text(mode == .replace ? "Replaces the selection" : "Inserted below the selection").foregroundStyle(Color(token: Tokens.text))
                                Spacer(minLength: 0)
                                KoreIcon(name: "ChevronDown", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                            }
                            .koreField()
                        }
                    }
                    HStack(spacing: Tokens.space3) {
                        if let prompt {
                            Button {
                                store.removePrompt(prompt.id)
                                dismiss()
                            } label: {
                                Text("Remove").font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.destructive))
                                    .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                                    .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                        SheetButton(title: prompt == nil ? "Add prompt" : "Save") {
                            let label = label.trimmingCharacters(in: .whitespacesAndNewlines), body = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let prompt { store.updatePrompt(prompt.id, label: label, body: body, mode: mode) } else { store.addPrompt(label: label, body: body, mode: mode) }
                            dismiss()
                        }
                        .disabled(saveDisabled)
                        .accessibilityIdentifier("ai-prompt-save")
                    }
                }
                .padding(.horizontal, Tokens.space4)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(token: Tokens.surfaceApp))
            .navigationTitle(prompt == nil ? "Add prompt" : "Edit prompt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                }
            }
        }
        .presentationDetents([.large])
    }
}
