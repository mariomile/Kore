import Foundation

/// The old app's keys and sign-ins, filed as this app's own. One set up here
/// already stays; both apps name their entries alike.
enum TauriSecrets {
    private static let cloudDevice = "kore-cloud-device"
    private static let chatGPT = "chatgpt-plan-"

    /// The entries to copy, given what is `here`. Kore Cloud is left out: it
    /// is bound to a vault, so `TauriMove` takes it with the vault. The
    /// ChatGPT sign-in is one set of entries, never mixed from two apps.
    static func missing(from old: [String: String], here: (String) -> String?) -> [String: String] {
        let signedIn = here(chatGPT + "session") != nil
        return old.filter { account, value in
            if value.isEmpty || account.hasPrefix("kore-cloud") { return false }
            if account.hasPrefix(chatGPT) { return !signedIn }
            return here(account) == nil
        }
    }

    /// The ChatGPT session goes last: once it is here, so is all it needs,
    /// and a move cut short before it takes the sign-in again.
    static func bring(_ old: [String: String]) throws {
        let session = chatGPT + "session"
        var new = missing(from: old, here: Keychain.string)
        let last = new.removeValue(forKey: session)
        for (account, value) in new { try file(value, as: account) }
        if let last { try file(last, as: session) }
    }

    static func file(_ value: String, as account: String) throws {
        Keychain.setString(value, account)
        guard Keychain.string(account) == value else { throw TauriMoveError.keyRefused }
    }

    /// A provider that was here already kept its own entry, so the old app's
    /// key for the same one is filed under it, where it has none.
    @MainActor
    static func shareProviderKeys(_ old: [String: String], document: [String: Any]) throws {
        for entry in TauriAISettings.providerEntries(document) where AIStore.shared.provider(entry.id) == nil {
            guard let key = old[AIStore.keyAccount(entry.id)], !key.isEmpty,
                  let mine = AIStore.shared.providers.first(where: { $0.provider == entry.provider && $0.baseURL == entry.baseURL }),
                  Keychain.string(AIStore.keyAccount(mine.id)) == nil else { continue }
            try file(key, as: AIStore.keyAccount(mine.id))
        }
    }

    /// What the old app was set up with but left no key for: told once the
    /// move is done, since only its user can enter it again.
    @MainActor
    static func absent(_ old: [String: String], document: [String: Any]) -> [String] {
        let providers = TauriAISettings.providerEntries(document).filter { entry in
            guard (old[AIStore.keyAccount(entry.id)] ?? "").isEmpty else { return false }
            return AICatalog.requiresKey(entry.provider) || !entry.keyHint.isEmpty
        }
        let connectors = document["connectors"] as? [String: [String: Any]] ?? [:]
        let sources = ConnectorID.allCases.filter { connectors[$0.rawValue]?["enabled"] as? Bool == true && old["connector:\($0.rawValue)"] == nil }
        return providers.map(\.label) + sources.map(\.rawValue.capitalized)
    }

    /// The Kore Cloud the old app synced this iPhone's own vault with. A
    /// pairing left on an iCloud vault never synced there, so it is none.
    static func cloud(in old: [String: String]) -> CloudAccess? {
        struct Bound: Decodable { let vaultRoot: String }
        guard let entry = old[cloudDevice].map({ Data($0.utf8) }),
              let bound = try? JSONDecoder().decode(Bound.self, from: entry), !bound.vaultRoot.contains("/Mobile Documents/") else { return nil }
        return try? JSONDecoder().decode(CloudAccess.self, from: entry)
    }

    /// What the sheet counts: a sign-in made of several entries is one.
    static func count(_ old: [String: String]) -> Int {
        let keys = old.keys.filter { !$0.hasPrefix("kore-cloud") }
        return keys.filter { !$0.hasPrefix(chatGPT) }.count + (keys.contains(chatGPT + "session") ? 1 : 0)
    }
}
