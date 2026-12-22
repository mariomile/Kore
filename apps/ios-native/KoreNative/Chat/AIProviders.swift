import Foundation
import Observation

// The AI providers Kore's iPhone app supports, as Kore's own settings keep
// them (packages/core/src/ai/provider-catalog.ts, provider-config.ts and
// settings/schema-ai.ts): the static catalog, the entries the user added,
// which one is the default, their saved prompts and the audio-memo options.
// Keys live in the Keychain, never in the settings (`keyHint` keeps only the
// last characters so a row can tell two keys apart).

enum AIProviderID: String, Codable, CaseIterable, Sendable {
    case openai, anthropic, google, openrouter
    case openAICompatible = "openai-compatible"
    case chatgpt
}

struct AIModelOption: Hashable, Sendable {
    let id: String
    let label: String
    let contextWindow: Int
    /// What the model is for, as the composer's model menu shows it.
    var tier: ModelTier? = nil
    /// Release day (yyyy-MM-dd): the menu marks a model NEW for a month after it.
    var released: String? = nil
    /// One of the provider's current models: in the chat menu until the user
    /// hides it. The rest are shown from Settings.
    var featured = false
    /// The effort levels it takes, lowest first; empty when it has no such choice.
    var efforts: [ChatEffort] = []
}

struct AIProviderInfo: Sendable {
    let id: AIProviderID
    let label: String
    let apiKeyRequired: Bool
    let keyPlaceholder: String
    /// Curated models, most capable first; the first is the picker default.
    let models: [AIModelOption]
    /// The provider's own mark (`Logos.xcassets`, simple-icons and LobeHub's
    /// OpenAI mark, as the Mac's provider rows draw them); nil for a custom
    /// endpoint, which shows Kore's plug icon.
    var logo: String? {
        switch id {
        case .anthropic: "Logo-claude"
        case .openai, .chatgpt: "Logo-openai"
        case .google: "Logo-gemini"
        case .openrouter: "Logo-openrouter"
        case .openAICompatible: nil
        }
    }
}

/// The catalog (`AI_PROVIDERS`), without the desktop-only CLI providers: a
/// local binary cannot run on the iPhone, so the add sheet never lists them.
enum AICatalog {
    static let defaultCompatibleBaseURL = "http://localhost:1234/v1"
    static let defaultCompatibleModel = "local-model"
    static let openRouterBaseURL = "https://openrouter.ai/api/v1"
    /// The App Review demo key: no network call, a canned reply (`app-review-demo.ts`).
    static let demoKey = "sk-demo"

    private static func m(_ id: String, _ label: String, _ window: Int = 1_000_000,
                          _ tier: ModelTier? = nil, released: String? = nil, featured: Bool = false,
                          efforts: [ChatEffort] = []) -> AIModelOption {
        AIModelOption(id: id, label: label, contextWindow: window, tier: tier, released: released, featured: featured, efforts: efforts)
    }

    // Current models and their effort levels checked 2026-12-22: Opus 5.6 and
    // Sonnet 5.6 shipped 2026-12-21, GPT-6.3 Astra 2026-12-11, Gemini 4 Argon
    // retired 2026-12-15 (Google reroutes it to Carbon).
    // The featured ones per provider: smartest, balanced, fastest.
    static let openAIModels = [
        m("gpt-6.3-astra", "GPT-6.3 Astra", 1_050_000, .smartest, released: "2026-12-11", featured: true, efforts: ChatEffort.allCases),
        m("gpt-6.2-sol", "GPT-6.2 Sol", 1_000_000, .balanced, featured: true, efforts: ChatEffort.allCases),
        m("gpt-6-luna", "GPT-6 Luna", 1_000_000, .fastest, featured: true, efforts: ChatEffort.allCases),
        m("gpt-6.2-astra", "GPT-6.2 Astra", 1_000_000, .smartest, efforts: ChatEffort.upToHigh), m("gpt-6.1-terra", "GPT-6.1 Terra", 1_000_000, .balanced, efforts: ChatEffort.allCases),
        m("gpt-5.6-sol", "GPT-5.6 Sol", efforts: ChatEffort.upToHigh), m("gpt-5.6-terra", "GPT-5.6 Terra", efforts: ChatEffort.upToHigh), m("gpt-5.6-luna", "GPT-5.6 Luna", efforts: ChatEffort.upToHigh),
    ]

    static let providers: [AIProviderInfo] = [
        AIProviderInfo(id: .openai, label: "OpenAI", apiKeyRequired: true, keyPlaceholder: "sk-…", models: openAIModels),
        AIProviderInfo(id: .anthropic, label: "Anthropic", apiKeyRequired: true, keyPlaceholder: "sk-ant-…", models: [
            m("claude-opus-5-6", "Claude Opus 5.6", 1_000_000, .smartest, released: "2026-12-21", featured: true, efforts: ChatEffort.allCases),
            m("claude-sonnet-5-6", "Claude Sonnet 5.6", 1_000_000, .balanced, released: "2026-12-21", featured: true, efforts: ChatEffort.allCases),
            m("claude-haiku-5-5", "Claude Haiku 5.5", 1_000_000, .fastest, featured: true, efforts: ChatEffort.allCases),
            m("claude-fable-5-2", "Claude Fable 5.2", 1_000_000, .smartest, efforts: ChatEffort.allCases),
            m("claude-opus-5-5", "Claude Opus 5.5", 1_000_000, .smartest, efforts: ChatEffort.allCases),
            m("claude-sonnet-5-5", "Claude Sonnet 5.5", 1_000_000, .balanced, efforts: ChatEffort.allCases),
            m("claude-fable-5", "Claude Fable 5", efforts: ChatEffort.allCases), m("claude-opus-5", "Claude Opus 5", efforts: ChatEffort.allCases), m("claude-sonnet-5", "Claude Sonnet 5", efforts: ChatEffort.allCases),
        ]),
        AIProviderInfo(id: .google, label: "Google Gemini", apiKeyRequired: true, keyPlaceholder: "AIza…", models: [
            m("gemini-4-carbon", "Gemini 4 Carbon", 1_000_000, .smartest, featured: true, efforts: ChatEffort.upToHigh),
            m("gemini-4-hydrogen", "Gemini 4 Hydrogen", 1_000_000, .balanced, featured: true, efforts: ChatEffort.upToHigh),
            m("gemini-3.5-flash-lite", "Gemini 3.5 Flash Lite", 1_000_000, .fastest, featured: true, efforts: ChatEffort.upToHigh),
            m("gemini-4-neon", "Gemini 4 Neon", 1_000_000, .balanced, efforts: ChatEffort.upToHigh), m("gemini-3.8-flash", "Gemini 3.8 Flash", 1_000_000, .fastest, efforts: ChatEffort.upToHigh),
        ]),
        AIProviderInfo(id: .openrouter, label: "OpenRouter", apiKeyRequired: true, keyPlaceholder: "sk-or-v1-…", models: [
            m("openrouter/auto", "Auto Router", 2_000_000, featured: true),
            m("~anthropic/claude-sonnet-latest", "Claude Sonnet Latest", 1_000_000, .balanced, featured: true, efforts: ChatEffort.upToHigh),
            m("~openai/gpt-latest", "OpenAI GPT Latest", 1_000_000, featured: true, efforts: ChatEffort.upToHigh),
            m("openai/gpt-5.6-sol", "GPT-5.6 Sol", efforts: ChatEffort.upToHigh),
        ]),
        AIProviderInfo(id: .openAICompatible, label: "OpenAI-compatible", apiKeyRequired: false, keyPlaceholder: "Optional API key", models: [
            m(defaultCompatibleModel, "Local model", 128_000, featured: true),
        ]),
        AIProviderInfo(id: .chatgpt, label: "ChatGPT", apiKeyRequired: false, keyPlaceholder: "No API key — uses Sign in with ChatGPT", models: openAIModels),
    ]

    static func info(_ id: AIProviderID) -> AIProviderInfo { providers.first { $0.id == id }! }
    static func requiresKey(_ id: AIProviderID) -> Bool { info(id).apiKeyRequired }

    /// A model's name, or its raw id when it is outside the curated list.
    static func modelLabel(_ id: AIProviderID, _ model: String) -> String {
        option(id, model)?.label ?? model
    }

    /// The curated entry for a model id, when it has one.
    static func option(_ id: AIProviderID, _ model: String) -> AIModelOption? {
        info(id).models.first { $0.id == model }
    }

    /// Providers with a speech-to-text path, in preference order.
    static let transcriptionProviders: [AIProviderID] = [.openai, .google]

    static let openAITranscriptionModel = "gpt-4o-mini-transcribe"
    static let openAITranscriptionFallback = "whisper-1"
    static let googleTranscriptionModel = "gemini-3.5-flash"
    static let googleTranscriptionFallback = "gemini-2.5-flash"

    /// Speech-to-text models offered in Settings (`TRANSCRIPTION_MODEL_OPTIONS`).
    static func transcriptionModels(_ id: AIProviderID) -> [AIModelOption] {
        switch id {
        case .openai: [m(openAITranscriptionModel, "GPT-4o mini Transcribe", 0), m("gpt-4o-transcribe", "GPT-4o Transcribe", 0), m(openAITranscriptionFallback, "Whisper", 0)]
        case .google: [m(googleTranscriptionModel, "Gemini 3.5 Flash", 0), m(googleTranscriptionFallback, "Gemini 2.5 Flash", 0)]
        default: []
        }
    }

    static func defaultTranscriptionModel(_ id: AIProviderID) -> String {
        id == .google ? googleTranscriptionModel : openAITranscriptionModel
    }

    /// `TRANSCRIPTION_LANGUAGE_OPTIONS`; `""` is automatic.
    static let transcriptionLanguages: [(value: String, label: String)] = [
        ("", "Automatic"), ("it-IT", "Italiano"), ("en-US", "English (US)"), ("en-GB", "English (UK)"),
        ("es-ES", "Español"), ("fr-FR", "Français"), ("de-DE", "Deutsch"), ("pt-BR", "Português"),
    ]
}

/// One provider the user added: its default model and a key hint. An
/// OpenAI-compatible entry also carries the endpoint it talks to.
struct AIProviderConfig: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var provider: AIProviderID
    var model: String
    var baseURL: String?
    var keyHint: String

    var info: AIProviderInfo { AICatalog.info(provider) }
    var label: String { info.label }

    /// The row's trailing value: `·····abcde`, or "No API key" for an entry without one.
    var credential: String {
        AICatalog.requiresKey(provider) || !keyHint.isEmpty ? "·····\(keyHint)" : "No API key"
    }
}

/// A saved selection prompt (`AiPrompt`). The body may hold `{{selectedText}}`.
struct AIPrompt: Codable, Hashable, Identifiable, Sendable {
    enum Mode: String, Codable, Sendable { case replace, append }
    var id: String
    var label: String
    var body: String
    var mode: Mode
}

/// What `useAiProviders` and `useAiPrompts` own, on the iPhone: UserDefaults
/// for the settings document, the Keychain for the keys.
@Observable
final class AIStore: @unchecked Sendable {
    static let shared = AIStore()

    private(set) var providers: [AIProviderConfig]
    private(set) var defaultProviderID: String?
    private(set) var prompts: [AIPrompt]
    var transcriptionFormat: Bool { didSet { Self.defaults.set(transcriptionFormat, forKey: Key.format) } }
    var transcriptionLanguage: String { didSet { Self.defaults.set(transcriptionLanguage, forKey: Key.language) } }
    private(set) var transcriptionModels: [String: String]
    /// What a new chat and every automation start with (Settings); nil until chosen.
    private(set) var chatModel: ChatModelChoice?
    private(set) var chatEffort: ChatEffort
    /// The user's own say on which models the chat menu lists, by
    /// `ChatModelChoice.id`; a model without one follows `featured`.
    private(set) var menuChoices: [String: Bool]

    /// The provider entries whose key and live model lists this process knows.
    @ObservationIgnored private var live: [String: [AIModelOption]] = [:]
    var liveRevision = 0

    private static let defaults = UserDefaults.standard
    private enum Key {
        static let providers = "ai.providers", defaultID = "ai.defaultProvider", prompts = "ai.prompts"
        static let format = "ai.transcription.format", language = "ai.transcription.language", models = "ai.transcription.models"
        static let chatModel = "chat.model", chatEffort = "chat.effort", menu = "chat.menuModels"
    }

    init() {
        let decoder = JSONDecoder()
        providers = Self.defaults.data(forKey: Key.providers).flatMap { try? decoder.decode([AIProviderConfig].self, from: $0) } ?? []
        defaultProviderID = Self.defaults.string(forKey: Key.defaultID)
        prompts = Self.defaults.data(forKey: Key.prompts).flatMap { try? decoder.decode([AIPrompt].self, from: $0) } ?? []
        transcriptionFormat = Self.defaults.object(forKey: Key.format) as? Bool ?? true
        transcriptionLanguage = Self.defaults.string(forKey: Key.language) ?? ""
        transcriptionModels = (Self.defaults.dictionary(forKey: Key.models) as? [String: String]) ?? [:]
        chatModel = Self.defaults.data(forKey: Key.chatModel).flatMap { try? decoder.decode(ChatModelChoice.self, from: $0) }
        chatEffort = Self.defaults.string(forKey: Key.chatEffort).flatMap(ChatEffort.init) ?? .medium
        menuChoices = (Self.defaults.dictionary(forKey: Key.menu) as? [String: Bool]) ?? [:]
    }

    // MARK: The chat's models

    /// The host engines this device lacks, by id: their models stay out of
    /// the menu and Settings.
    private(set) var absentHosts: Set<String> = []
    var hosts: [HostEngine] { HostEngines.all.filter { !absentHosts.contains($0.id) } }

    /// Looks again for the host's engines. The demo engine answers for all of them.
    @MainActor func findHosts() async {
        guard !DemoEngine.on else { return }
        let absent = await Task.detached(priority: .utility) {
            Set(HostEngines.all.filter { !$0.installed() }.map(\.id))
        }.value
        if absent != absentHosts { absentHosts = absent }
    }

    /// The chat menu's sections; Settings, with no chat open, asks for the default's.
    func modelSections(current: ChatModelChoice = ChatSettings.model) -> [ModelMenuSection] {
        ModelSections.sections(hosts: hosts, providers: providers, models: { models(for: $0) },
                               current: current, listed: menuChoices, standard: ChatSettings.model)
    }

    /// Makes `choice` the one default: new chats, automations and the other
    /// AI actions (through its provider entry). A default is always listed.
    func setChatModel(_ choice: ChatModelChoice) {
        chatModel = choice
        Self.defaults.set(try? JSONEncoder().encode(choice), forKey: Key.chatModel)
        if menuChoices[choice.id] == false { setListed(true, choice) }
        if let config = choice.config {
            defaultProviderID = config.id
            setDefaultModel(config.id, choice.model)
        }
    }

    func setChatEffort(_ effort: ChatEffort) {
        chatEffort = effort
        Self.defaults.set(effort.rawValue, forKey: Key.chatEffort)
    }

    /// Lists a model in the chat menu or takes it off; the default stays listed.
    func setListed(_ listed: Bool, _ choice: ChatModelChoice) {
        guard listed || choice != ChatSettings.model else { return }
        menuChoices[choice.id] = listed
        Self.defaults.set(menuChoices, forKey: Key.menu)
    }

    // MARK: Providers

    /// The provider for what needs one (voice memos, captures): the default
    /// model's, else the entry the default id points at, else the first.
    var defaultProvider: AIProviderConfig? {
        if let chatModel, var entry = providers.first(where: { $0.id == chatModel.providerID }) {
            entry.model = chatModel.model
            return entry
        }
        return providers.first { $0.id == defaultProviderID } ?? providers.first
    }

    func provider(_ id: String) -> AIProviderConfig? { providers.first { $0.id == id } }

    static func keyAccount(_ id: String) -> String { "ai-api-key:\(id)" }

    /// The key for `config`: empty for a provider that may run without one,
    /// nil when it must have one and none is stored (`aiApiKeyForConfig`).
    func apiKey(for config: AIProviderConfig) -> String? {
        if let key = Keychain.string(Self.keyAccount(config.id)) { return key }
        if !AICatalog.requiresKey(config.provider), config.keyHint.isEmpty { return "" }
        return nil
    }

    /// `apiKeyHint`: the last five characters, only of a key long enough
    /// that they reveal little of it.
    static func keyHint(_ key: String) -> String { key.count >= 10 ? String(key.suffix(5)) : "" }

    /// Stores the key in the Keychain, then adds the entry; the first entry
    /// (or one asked to be) becomes the default (`withAiProviderAdded`).
    @discardableResult
    func add(provider: AIProviderID, model: String, baseURL: String?, apiKey: String, makeDefault: Bool) -> AIProviderConfig {
        let id = UUID().uuidString.lowercased()
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty || AICatalog.requiresKey(provider) { Keychain.setString(key, Self.keyAccount(id)) }
        let entry = AIProviderConfig(id: id, provider: provider, model: model, baseURL: provider == .openAICompatible ? Self.normalizeBaseURL(baseURL ?? "") : nil, keyHint: Self.keyHint(key))
        let wasEmpty = providers.isEmpty
        providers.append(entry)
        if wasEmpty { defaultProviderID = entry.id }
        save()
        if makeDefault { setChatModel(ChatModelChoice(providerID: entry.id, model: entry.model)) }
        return entry
    }

    /// Deletes the key first, then the entry (so a stranded entry is visible
    /// and removable); a removed default hands over to the first remaining one.
    func remove(_ id: String) {
        Keychain.setString(nil, Self.keyAccount(id))
        providers.removeAll { $0.id == id }
        if defaultProviderID == id { defaultProviderID = providers.first?.id }
        live[id] = nil
        save()
    }

    /// Entries set up in another Kore app (the Mac's one-time import), ids
    /// kept so their Keychain keys still match. One whose id, or whose
    /// provider and endpoint, is already here is left out; `defaultID`
    /// becomes the default only when none was chosen here. Returns how many
    /// came in.
    @discardableResult
    func adopt(_ entries: [AIProviderConfig], defaultID: String?) -> Int {
        let new = entries.filter { entry in
            !providers.contains { $0.id == entry.id || ($0.provider == entry.provider && $0.baseURL == entry.baseURL) }
        }
        guard !new.isEmpty else { return 0 }
        providers += new
        if defaultProviderID == nil { defaultProviderID = new.first { $0.id == defaultID }?.id ?? providers.first?.id }
        save()
        return new.count
    }

    /// Saved prompts from another Kore app; one with a known id or label is left out.
    @discardableResult
    func adoptPrompts(_ entries: [AIPrompt]) -> Int {
        let new = entries.filter { entry in !prompts.contains { $0.id == entry.id || $0.label == entry.label } }
        guard !new.isEmpty else { return 0 }
        prompts += new
        save()
        return new.count
    }

    func setDefaultModel(_ id: String, _ model: String) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = providers.firstIndex(where: { $0.id == id }) else { return }
        providers[i].model = trimmed
        save()
    }

    static func normalizeBaseURL(_ value: String) -> String {
        var v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while v.hasSuffix("/") { v.removeLast() }
        return v
    }

    /// `isHttpBaseUrl`: an http(s) URL with no query or fragment.
    static func isHTTPBaseURL(_ value: String) -> Bool {
        guard let url = URLComponents(string: normalizeBaseURL(value)), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return false }
        return url.query == nil && url.fragment == nil
    }

    /// Plain http beyond the local network (`isPlainHttpPublicUrl`).
    static func isPlainHTTPPublic(_ value: String) -> Bool {
        guard let url = URLComponents(string: normalizeBaseURL(value)), url.scheme?.lowercased() == "http", let host = url.host else { return false }
        return !isLocalHost(host)
    }

    /// `isPlainHttpRemoteBaseUrl`: the add sheet's warning (only this machine is exempt).
    static func isPlainHTTPRemote(_ value: String) -> Bool {
        guard let url = URLComponents(string: normalizeBaseURL(value)), url.scheme?.lowercased() == "http", let host = url.host else { return false }
        return !["localhost", "127.0.0.1", "[::1]", "::1"].contains(host.lowercased())
    }

    /// `isLocalNetworkHost`: loopback, private ranges, `.local` names.
    static func isLocalHost(_ hostname: String) -> Bool {
        let host = hostname.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") { return true }
        let octets = host.split(separator: ".").compactMap { Int($0) }
        if octets.count == 4, host.split(separator: ".").count == 4 {
            let (a, b) = (octets[0], octets[1])
            return a == 127 || a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) || (a == 169 && b == 254)
        }
        if host.contains(":") {
            return host == "::1" || host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("fe8") || host.hasPrefix("fe9") || host.hasPrefix("fea") || host.hasPrefix("feb")
        }
        return false
    }

    static let plainHTTPKeyRefusal = "Kore never sends an API key over plain http outside your local network. Use an https endpoint."

    // MARK: Prompts

    func addPrompt(label: String, body: String, mode: AIPrompt.Mode) {
        prompts.append(AIPrompt(id: UUID().uuidString.lowercased(), label: label, body: body, mode: mode))
        save()
    }

    func updatePrompt(_ id: String, label: String, body: String, mode: AIPrompt.Mode) {
        guard let i = prompts.firstIndex(where: { $0.id == id }) else { return }
        prompts[i] = AIPrompt(id: id, label: label, body: body, mode: mode)
        save()
    }

    func removePrompt(_ id: String) {
        prompts.removeAll { $0.id == id }
        save()
    }

    // MARK: Audio memos

    /// The configured transcription-capable providers, in preference order.
    var configuredTranscriptionProviders: [AIProviderID] {
        AICatalog.transcriptionProviders.filter { kind in providers.contains { $0.provider == kind } }
    }

    /// `transcriptionModelFor`: the user's choice, else the built-in default.
    func transcriptionModel(_ provider: AIProviderID) -> String {
        let chosen = (transcriptionModels[provider.rawValue] ?? "").trimmingCharacters(in: .whitespaces)
        return chosen.isEmpty ? AICatalog.defaultTranscriptionModel(provider) : chosen
    }

    func setTranscriptionModel(_ provider: AIProviderID, _ model: String) {
        transcriptionModels[provider.rawValue] = model
        Self.defaults.set(transcriptionModels, forKey: Key.models)
    }

    // MARK: Models the keys can call now

    /// The curated list merged with what the provider's `/models` says this
    /// key can call (`listHostedModels`); the catalog until a list arrives.
    func models(for config: AIProviderConfig) -> [AIModelOption] {
        _ = liveRevision
        return live[config.id] ?? config.info.models
    }

    func setLive(_ models: [AIModelOption], for id: String) {
        live[id] = models
        liveRevision += 1
    }

    func hasLive(_ id: String) -> Bool { live[id] != nil }

    // MARK: Persistence

    private func save() {
        let encoder = JSONEncoder()
        Self.defaults.set(try? encoder.encode(providers), forKey: Key.providers)
        Self.defaults.set(defaultProviderID, forKey: Key.defaultID)
        Self.defaults.set(try? encoder.encode(prompts), forKey: Key.prompts)
    }
}
