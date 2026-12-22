import Foundation

/// The AI half of the Kore app's (Tauri's) settings.json, read the same way
/// by both Native apps (packages/core/src/settings/schema-ai.ts): providers,
/// saved prompts, the chat's model and instructions, transcription. Kore
/// Native wins: what was chosen here stays. Each part returns how much came
/// over.
@MainActor
enum TauriAISettings {
    /// The API providers. The agent CLIs are left out: the Mac finds Claude
    /// Code and Codex by itself, and the iPhone runs none.
    static func providers(_ doc: [String: Any]) -> Int {
        AIStore.shared.adopt(providerEntries(doc), defaultID: doc["defaultAiProviderId"] as? String)
    }

    static func providerEntries(_ doc: [String: Any]) -> [AIProviderConfig] {
        (doc["aiProviders"] as? [[String: Any]] ?? []).compactMap { entry -> AIProviderConfig? in
            guard let id = entry["id"] as? String, let kind = (entry["provider"] as? String).flatMap(AIProviderID.init(rawValue:)),
                  let model = entry["model"] as? String, !model.isEmpty else { return nil }
            return AIProviderConfig(id: id, provider: kind, model: model,
                                    baseURL: kind == .openAICompatible ? entry["baseUrl"] as? String : nil,
                                    keyHint: entry["keyHint"] as? String ?? "")
        }
    }

    static func prompts(_ doc: [String: Any]) -> Int {
        let entries = (doc["aiPrompts"] as? [[String: Any]] ?? []).compactMap { entry -> AIPrompt? in
            guard let id = entry["id"] as? String, let label = entry["label"] as? String, !label.isEmpty,
                  let body = entry["body"] as? String, !body.isEmpty else { return nil }
            return AIPrompt(id: id, label: label, body: body, mode: (entry["mode"] as? String).flatMap(AIPrompt.Mode.init(rawValue:)) ?? .replace)
        }
        return AIStore.shared.adoptPrompts(entries)
    }

    /// The chat's model, its extra instructions: only while Kore Native has none.
    /// Runs after `providers`. `agentCLIs`: the CLI engines this app can run,
    /// by the id both apps give them.
    static func chat(_ doc: [String: Any], _ defaults: UserDefaults, agentCLIs: Set<String> = []) {
        if defaults.object(forKey: "chat.model") == nil, let selection = doc["chatModelSelection"] as? [String: Any],
           let configID = selection["configId"] as? String, let model = selection["modelId"] as? String {
            let config = (doc["aiProviders"] as? [[String: Any]] ?? []).first { $0["id"] as? String == configID }
            if let cli = config?["provider"] as? String, agentCLIs.contains(cli) {
                ChatSettings.model = ChatModelChoice(providerID: cli, model: model)
            } else if AIStore.shared.provider(configID) != nil {
                ChatSettings.model = ChatModelChoice(providerID: configID, model: model)
            }
        }
        if ChatSettings.customInstructions.isEmpty, let prompt = doc["chatSystemPrompt"] as? String, !prompt.isEmpty {
            ChatSettings.customInstructions = prompt
        }
    }

    static func transcription(_ doc: [String: Any], _ defaults: UserDefaults) -> Int {
        var count = 0
        if let format = doc["transcriptionFormat"] as? Bool, defaults.object(forKey: "ai.transcription.format") == nil {
            AIStore.shared.transcriptionFormat = format
            count += 1
        }
        if let language = doc["transcriptionLanguage"] as? String, !language.isEmpty, AIStore.shared.transcriptionLanguage.isEmpty {
            AIStore.shared.transcriptionLanguage = language
            count += 1
        }
        if let models = doc["transcriptionModels"] as? [String: String] {
            for (provider, model) in models where !model.isEmpty {
                guard let id = AIProviderID(rawValue: provider), (AIStore.shared.transcriptionModels[provider] ?? "").isEmpty else { continue }
                AIStore.shared.setTranscriptionModel(id, model)
                count += 1
            }
        }
        return count
    }
}
