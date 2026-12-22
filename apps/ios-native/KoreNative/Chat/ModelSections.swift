import Foundation

// What the composer's model menu lists, on the iPhone and the Mac alike:
// one section per engine (the Mac's Claude Code and Codex, then each
// provider the user added), its current models in the menu itself and the
// rest behind "Other models". Every row carries the provider's logo and what
// the model is for, so the menu reads at a glance instead of as bare names.
// The on-device model is the host's own row (its name differs per device).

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

    /// The Kore icon drawn before the label.
    var icon: String {
        switch self {
        case .smartest: "Sym-brain"
        case .balanced: "Sparkles"
        case .fastest: "Bolt"
        }
    }
}

struct ModelMenuItem: Identifiable, Hashable, Sendable {
    let choice: ChatModelChoice
    let label: String
    let tier: ModelTier?
    /// Out for less than a month: the row shows NEW.
    let isNew: Bool
    let logo: String?

    var id: String { choice.id }
}

struct ModelMenuSection: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    /// How it is paid for: "your subscription", "API key ·····9f2a".
    let via: String
    let logo: String?
    let featured: [ModelMenuItem]
    let others: [ModelMenuItem]
}

enum ModelSections {
    /// How long a model keeps its NEW mark.
    static let newFor: TimeInterval = 30 * 24 * 3600

    /// The sections for `providers` after the host's own engines. `models`
    /// gives an entry's list (its key's live list, else the catalog);
    /// `listed` is the user's own say on a model (`AIStore.menuChoices`), which
    /// neither the `current` model nor the `standard` one (the default) follows.
    static func sections(hosts: [HostEngine], providers: [AIProviderConfig],
                         models: (AIProviderConfig) -> [AIModelOption],
                         current: ChatModelChoice, listed: [String: Bool] = [:],
                         standard: ChatModelChoice? = nil, now: Date = .now) -> [ModelMenuSection] {
        var out: [ModelMenuSection] = []
        for host in hosts {
            out.append(section(id: host.id, title: host.name, via: host.via, logo: host.logo, options: host.models,
                               usual: nil, listed: listed, always: [current, standard], catalog: nil, now: now))
        }
        for config in providers {
            var list = models(config)
            if !list.contains(where: { $0.id == config.model }) {
                list.insert(AIModelOption(id: config.model, label: AICatalog.modelLabel(config.provider, config.model), contextWindow: 0), at: 0)
            }
            out.append(section(id: config.id, title: config.label, via: via(config), logo: config.info.logo, options: list,
                               usual: config.model, listed: listed, always: [current, standard], catalog: config.provider, now: now))
        }
        return out
    }

    /// How many models wait behind "Other models".
    static func otherCount(_ sections: [ModelMenuSection]) -> Int { sections.reduce(0) { $0 + $1.others.count } }

    /// "your subscription", "signed in", "API key ·····9f2a", the endpoint's host.
    static func via(_ config: AIProviderConfig) -> String {
        switch config.provider {
        case .chatgpt: return "signed in"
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

    /// A model's name in the menu: "Opus 5.5", not "Claude Opus 5.5" (the logo says Claude).
    static func shortLabel(_ label: String) -> String {
        label.hasPrefix("Claude ") ? String(label.dropFirst(7)) : label
    }

    private static func section(id: String, title: String, via: String, logo: String?, options: [AIModelOption],
                                usual: String?, listed: [String: Bool], always: [ChatModelChoice?], catalog: AIProviderID?, now: Date) -> ModelMenuSection {
        // A live list carries no tiers: the catalog's entry for the same id does.
        let known = catalog.map { AICatalog.info($0).models } ?? []
        let resolved = options.map { option in known.first { $0.id == option.id } ?? option }
        let anyFeatured = resolved.contains(where: \.featured)
        var featured: [ModelMenuItem] = [], others: [ModelMenuItem] = []
        for (i, option) in resolved.enumerated() {
            let choice = ChatModelChoice(providerID: id, model: option.id)
            let item = ModelMenuItem(choice: choice, label: shortLabel(option.label),
                                     tier: option.tier, isNew: isNew(option.released, now: now), logo: logo)
            // A list with no featured models (a custom endpoint's) shows its first three.
            let usually = option.id == usual || (anyFeatured ? option.featured : i < 3)
            let inMenu = always.contains(choice) || listed[choice.id] ?? usually
            if inMenu { featured.append(item) } else { others.append(item) }
        }
        return ModelMenuSection(id: id, title: title, via: via, logo: logo, featured: featured, others: others)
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
