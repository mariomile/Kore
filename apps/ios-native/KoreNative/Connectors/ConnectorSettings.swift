import Foundation

// A connector's settings, split the way the Mac splits them
// (packages/core/src/connectors/vault-settings.ts, settings/schema-connectors.ts):
// where notes land, how they are named and tagged, what they hold, how often
// they sync and the daily-note link live in the vault, in `.kore.json` at its
// root, which travels with sync; whether this device syncs a source and its
// sync window live on the device.

/// When a connector syncs on its own.
enum SyncEvery: Hashable, Sendable, CaseIterable {
    case minutes(Int), launch, manual

    static let allCases: [SyncEvery] = [.minutes(5), .minutes(15), .minutes(30), .minutes(60), .launch, .manual]

    /// The value as the vault file stores it: a number of minutes, or a word.
    var json: Any {
        switch self {
        case let .minutes(n): n
        case .launch: "launch"
        case .manual: "manual"
        }
    }

    init?(json: Any) {
        if let n = json as? Int, [5, 15, 30, 60].contains(n) { self = .minutes(n) }
        else if let s = json as? String, s == "launch" { self = .launch }
        else if let s = json as? String, s == "manual" { self = .manual }
        else { return nil }
    }

    var label: String {
        switch self {
        case let .minutes(n): n == 60 ? "Every hour" : "Every \(n) minutes"
        case .launch: "When Kore opens"
        case .manual: "Only when I ask"
        }
    }
}

struct ConnectorSettings: Equatable, Sendable {
    // On the device.
    var enabled = false
    var lastSyncedAt: Date?
    var importFrom: Date?
    // In the vault.
    var folder: String?
    var pattern: String?
    var tags: [String]?
    var syncEvery = SyncEvery.minutes(15)
    var dailyLink = false
    var dailyHeading: String?
    var options: [String: Bool] = [:]
}

enum ConnectorSettingsStore {
    static let vaultFile = ".kore.json"

    // MARK: Device

    private static func key(_ id: ConnectorID, _ name: String) -> String { "kore.connector.\(id.rawValue).\(name)" }

    private static func deviceLoad(_ id: ConnectorID, into settings: inout ConnectorSettings) {
        let d = UserDefaults.standard
        settings.enabled = d.bool(forKey: key(id, "enabled"))
        settings.lastSyncedAt = (d.object(forKey: key(id, "lastSyncedAt")) as? Double).map { Date(timeIntervalSince1970: $0) }
        settings.importFrom = (d.object(forKey: key(id, "importFrom")) as? Double).map { Date(timeIntervalSince1970: $0) }
    }

    private static func deviceSave(_ id: ConnectorID, _ settings: ConnectorSettings) {
        let d = UserDefaults.standard
        d.set(settings.enabled, forKey: key(id, "enabled"))
        d.set(settings.lastSyncedAt?.timeIntervalSince1970, forKey: key(id, "lastSyncedAt"))
        d.set(settings.importFrom?.timeIntervalSince1970, forKey: key(id, "importFrom"))
    }

    /// Turns on a source another Kore app on this iPhone synced, from where
    /// that app stopped. One already used here keeps its own.
    static func adoptDevice(_ id: ConnectorID, lastSyncedAt: Date?, importFrom: Date?) {
        var settings = ConnectorSettings()
        deviceLoad(id, into: &settings)
        guard !settings.enabled, settings.lastSyncedAt == nil else { return }
        (settings.enabled, settings.lastSyncedAt, settings.importFrom) = (true, lastSyncedAt, importFrom)
        deviceSave(id, settings)
    }

    // MARK: Vault

    /// The vault settings file as a dictionary; a missing file is an empty one.
    /// A file that is there but is not a JSON object throws, so nothing writes
    /// over what it could not read.
    static func readVaultFile(root: URL) throws -> [String: Any] {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(vaultFile)) else { return [:] }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ConnectorError(kind: .parse, message: "\(vaultFile) is not valid JSON; fix or delete it")
        }
        return object
    }

    private static func stored(_ id: ConnectorID, in file: [String: Any]) -> [String: Any] {
        ((file["integrations"] as? [String: Any])?[id.rawValue] as? [String: Any]) ?? [:]
    }

    /// The effective settings: the vault's fields over the device's, field by
    /// field, so a field the file lacks (or holds malformed) keeps its default.
    static func load(_ id: ConnectorID, root: URL) -> ConnectorSettings {
        var settings = ConnectorSettings()
        deviceLoad(id, into: &settings)
        let entry = stored(id, in: (try? readVaultFile(root: root)) ?? [:])
        if entry.keys.contains("folder") { settings.folder = entry["folder"] as? String }
        if entry.keys.contains("pattern") { settings.pattern = entry["pattern"] as? String }
        if entry.keys.contains("tags") { settings.tags = entry["tags"] as? [String] }
        if let every = entry["syncEvery"].flatMap(SyncEvery.init(json:)) { settings.syncEvery = every }
        if let link = entry["dailyLink"] as? Bool { settings.dailyLink = link }
        if entry.keys.contains("dailyHeading") { settings.dailyHeading = entry["dailyHeading"] as? String }
        if let options = entry["options"] as? [String: Bool] { settings.options = options }
        return settings
    }

    /// Writes `settings`: the device fields to the device, the vault fields to
    /// `.kore.json` (every other key in the file kept).
    static func save(_ id: ConnectorID, _ settings: ConnectorSettings, root: URL) throws {
        deviceSave(id, settings)
        try updateVaultFile(root: root) { file in
            var integrations = (file["integrations"] as? [String: Any]) ?? [:]
            var entry = stored(id, in: file)
            entry["folder"] = settings.folder
            entry["pattern"] = settings.pattern
            entry["tags"] = settings.tags
            entry["syncEvery"] = settings.syncEvery.json
            entry["dailyLink"] = settings.dailyLink
            entry["dailyHeading"] = settings.dailyHeading
            entry["options"] = settings.options
            integrations[id.rawValue] = entry
            file["integrations"] = integrations
        }
    }

    /// Changes `.kore.json` from what it holds now, so a key another writer
    /// set meanwhile stays. The same content writes nothing.
    static func updateVaultFile(root: URL, _ change: (inout [String: Any]) -> Void) throws {
        let url = root.appendingPathComponent(vaultFile)
        try Vault.writing(url) {
            var file = try readVaultFile(root: root)
            change(&file)
            let text = JSONText.stringify(file) + "\n"
            guard (try? String(contentsOf: url, encoding: .utf8)) != text else { return }
            try text.write(to: url, atomically: true, encoding: .utf8)
            Vault.wrote(url)
        }
    }

    // MARK: Credential

    private static func secret(_ id: ConnectorID) -> String { "connector:\(id.rawValue)" }

    static func token(_ id: ConnectorID) -> String? {
        #if DEBUG
        if usesFixtures { return UserDefaults.standard.string(forKey: key(id, "fixtureToken")).flatMap { $0.isEmpty ? nil : $0 } }
        #endif
        return Keychain.string(secret(id)).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }

    /// Keeps the credential in the Keychain; false when the Keychain refused it.
    @discardableResult
    static func setToken(_ token: String?, _ id: ConnectorID) -> Bool {
        #if DEBUG
        // A build driven by recorded replies has no real keys and, unsigned, no Keychain.
        if usesFixtures { UserDefaults.standard.set(token, forKey: key(id, "fixtureToken")); return true }
        #endif
        Keychain.setString(token, secret(id))
        return token == nil || self.token(id) == token
    }

    /// Readwise ran on this device before Kore Cloud took it over: its token
    /// has no page left to remove it from, so it goes.
    static func forgetDeviceReadwise() { Keychain.setString(nil, "connector:readwise") }

    #if DEBUG
    private static var usesFixtures: Bool { !(UserDefaults.standard.string(forKey: "KoreConnectorFixtures") ?? "").isEmpty }
    #endif

    // MARK: Schedule (schedule.ts)

    /// Whether an automatic pass should sync this source: every N minutes,
    /// once per launch, or never on its own. `sessionStart` is when this app session began.
    static func isDue(_ s: ConnectorSettings, now: Date, sessionStart: Date) -> Bool {
        if s.syncEvery == .manual { return false }
        guard let last = s.lastSyncedAt else { return true }
        switch s.syncEvery {
        case .launch: return last < sessionStart
        case let .minutes(n): return now.timeIntervalSince(last) >= Double(n) * 60
        case .manual: return false
        }
    }
}

/// `JSON.stringify(value, null, 2)`: keys sorted, `": "` after a key, empty
/// containers on one line, so the file reads the same as the Mac's.
enum JSONText {
    static func stringify(_ value: Any, indent: String = "") -> String {
        let inner = indent + "  "
        switch value {
        case is NSNull: return "null"
        case let b as Bool where type(of: value) == type(of: NSNumber(value: true)) && CFGetTypeID(b as CFTypeRef) == CFBooleanGetTypeID(): return b ? "true" : "false"
        case let n as NSNumber: return CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "true" : "false") : "\(n)"
        case let s as String: return quote(s)
        case let a as [Any]:
            if a.isEmpty { return "[]" }
            return "[\n" + a.map { inner + stringify($0, indent: inner) }.joined(separator: ",\n") + "\n\(indent)]"
        case let d as [String: Any]:
            if d.isEmpty { return "{}" }
            return "{\n" + d.keys.sorted().map { "\(inner)\(quote($0)): \(stringify(d[$0]!, indent: inner))" }.joined(separator: ",\n") + "\n\(indent)}"
        default: return "null"
        }
    }

    private static func quote(_ s: String) -> String {
        var out = "\""
        for ch in s.unicodeScalars {
            switch ch {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if ch.value < 0x20 { out += String(format: "\\u%04x", ch.value) } else { out.unicodeScalars.append(ch) }
            }
        }
        return out + "\""
    }
}
