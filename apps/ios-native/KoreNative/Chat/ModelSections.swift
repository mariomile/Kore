import Foundation

// What the composer's model menu lists, on the iPhone and the Mac alike:
// one section per engine (the Mac's Claude Code and Codex, then each
// provider the user added) with the models it shows. Settings lists the same
// sections whole, each model with its switch. Every row carries the provider's
// logo and what the model is for, so the menu reads at a glance instead of as
// bare names. The on-device model is the host's own row.

/// What a model is for, as the menu shows it beside the name.
enum ModelTier: String, Codable, Hashable, Sendable {
    case smartest, balanced, fastest

    var label: String {
        switch self {
        case .smartest: "Smartest"
        case .balanced: "Balanced"
        case .fastest: "Fastest"
        }
    }
}

struct ModelMenuItem: Identifiable, Hashable, Sendable {
    let choice: ChatModelChoice
    let label: String
    let tier: ModelTier?
    /// Out for less than a month: the row says New.
    let isNew: Bool
    let logo: String?
    /// In the chat menu; off, only Settings lists it.
    let listed: Bool

    var id: String { choice.id }
}

struct ModelMenuSection: Identifiable, Hashable, Sendable {
    let id: String
    /// Whose models: "Claude", "ChatGPT", "Google".
    let title: String
    /// How they are reached: "Claude Code", "API key ·····9f2a".
    let via: String
    let logo: String?
    /// Every model, in the engine's own order.
    let models: [ModelMenuItem]

    /// The ones the chat menu shows.
    var listed: [ModelMenuItem] { models.filter(\.listed) }
}

enum ModelSections {
    /// How long a model keeps its New mark.
    static let newFor: TimeInterval = 30 * 24 * 3600

    /// The sections for `providers` after the host's own engines. `models`
    /// gives an entry's list (its key's live list, else the catalog);
    /// `listed` is the user's own say on a model (`AIStore.menuChoices`), which
    /// neither the `current` model nor the `standard` one (the default) follows.
    static func sections(hosts: [HostEngine], providers: [AIProviderConfig],
                         models: (AIProviderConfig) -> [AIModelOption],
                         current: ChatModelChoice, listed: [String: Bool] = [:],
                         standard: ChatModelChoice? = nil, now: Date = .now) -> [ModelMenuSection] {
        let always = [current, standard].compactMap(\.self)
        /// The list with the ids it must have (one in use, one typed by hand) first.
        func complete(_ list: [AIModelOption], id: String, _ ids: [String] = [], label: (String) -> String) -> [AIModelOption] {
            var seen = Set(list.map(\.id))
            let missing = (ids + always.filter { $0.providerID == id }.map(\.model)).filter { seen.insert($0).inserted }
            return missing.map { AIModelOption(id: $0, label: label($0), contextWindow: 0) } + list
        }
        var out: [ModelMenuSection] = []
        for host in hosts {
            out.append(section(id: host.id, title: host.maker ?? host.name, via: host.maker == nil ? host.via : host.name, logo: host.logo,
                               options: complete(host.models, id: host.id) { $0 },
                               usual: nil, listed: listed, always: always, catalog: nil, now: now))
        }
        for config in providers {
            let list = complete(models(config), id: config.id, [config.model]) { AICatalog.modelLabel(config.provider, $0) }
            out.append(section(id: config.id, title: config.provider == .anthropic ? "Claude" : config.label, via: via(config), logo: config.info.logo, options: list,
                               usual: config.model, listed: listed, always: always, catalog: config.provider, now: now))
        }
        return out
    }

    /// "Signed in", "API key ·····9f2a", the endpoint's host.
    static func via(_ config: AIProviderConfig) -> String {
        switch config.provider {
        case .chatgpt: return "Signed in"
        case .openAICompatible:
            if let host = config.baseURL.flatMap(URL.init(string:))?.host() { return host }
            return config.keyHint.isEmpty ? "No API key" : "API key \u{00B7}\u{00B7}\u{00B7}\u{00B7}\u{00B7}\(config.keyHint)"
        default:
            return config.keyHint.isEmpty ? "API key" : "API key \u{00B7}\u{00B7}\u{00B7}\u{00B7}\u{00B7}\(config.keyHint)"
        }
    }

    /// A day string the catalog keeps (yyyy-MM-dd) within `newFor` of `now`.
    static func isNew(_ released: String?, now: Date) -> Bool {
        guard let released, let day = dayFormat.date(from: released) else { return false }
        let age = now.timeIntervalSince(day)
        return age >= 0 && age < newFor
    }

    /// A provider mark's own colours, as asset colours (Brand.xcassets):
    /// Claude's clay, Gemini's blue-to-rose sweep; nil keeps the text ink
    /// (OpenAI and OpenRouter are monochrome marks). The brands', not Kore's.
    static func brandInks(_ logo: String?) -> [String]? {
        switch logo {
        case "Logo-claude": ["InkClaude"]
        case "Logo-gemini": ["InkGeminiBlue", "InkGeminiViolet", "InkGeminiRose"]
        default: nil
        }
    }

    /// A model's name in the menu: "Opus 5.6", not "Claude Opus 5.6" (the logo says Claude).
    static func shortLabel(_ label: String) -> String {
        label.hasPrefix("Claude ") ? String(label.dropFirst(7)) : label
    }

    private static func section(id: String, title: String, via: String, logo: String?, options: [AIModelOption],
                                usual: String?, listed: [String: Bool], always: [ChatModelChoice], catalog: AIProviderID?, now: Date) -> ModelMenuSection {
        // A live list carries no tiers: the catalog's entry for the same id does.
        let known = catalog.map { AICatalog.info($0).models } ?? []
        let resolved = options.map { option in known.first { $0.id == option.id } ?? option }
        let anyFeatured = resolved.contains(where: \.featured)
        let items = resolved.enumerated().map { i, option in
            let choice = ChatModelChoice(providerID: id, model: option.id)
            // A list with no featured models (a custom endpoint's) shows its first three.
            let usually = option.id == usual || (anyFeatured ? option.featured : i < 3)
            return ModelMenuItem(choice: choice, label: shortLabel(option.label), tier: option.tier,
                                 isNew: isNew(option.released, now: now), logo: logo,
                                 listed: always.contains(choice) || listed[choice.id] ?? usually)
        }
        return ModelMenuSection(id: id, title: title, via: via, logo: logo, models: items)
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// The empty chat's greeting by the hour: "Good evening, Mario".
enum ChatGreeting {
    static func line(name: String, now: Date = .now) -> String {
        let hello = switch Calendar.current.component(.hour, from: now) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
        return name.isEmpty ? hello : "\(hello), \(name)"
    }
}
