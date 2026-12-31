import Foundation

/// The vault's own order and pins (`typeOrder`, `pinned` and `pinnedPages` of
/// `.kore.json`). Hidden files never sync, so Kore Cloud carries these three
/// by themselves, in the file's own shape.
struct VaultOrganization: Equatable, Sendable {
    var types: [String] = []
    var pins: [VaultPin] = []

    init() {}

    init(file: [String: Any]) {
        types = TypeOrder.keys(in: file)
        pins = VaultPin.pins(in: file)
    }

    func write(into file: inout [String: Any]) {
        file[TypeOrder.fileKey] = types.isEmpty ? nil : types
        VaultPin.write(pins, into: &file)
    }

    var json: [String: Any] {
        var file: [String: Any] = [:]
        write(into: &file)
        return file
    }

    /// This device's choices and Kore Cloud's, from the last ones both held.
    static func merged(_ here: Self, _ there: Self, from agreed: Self) -> Self {
        var next = there
        next.types = merged(here.types, there.types, from: agreed.types, id: \.self)
        next.pins = merged(here.pins, there.pins, from: agreed.pins, id: \.id)
        // As the file reads back: its pages follow the other pins.
        return VaultOrganization(file: next.json)
    }

    /// The one that changed; when both did, Kore Cloud's order, without what
    /// was taken out here and with what was added here after it.
    private static func merged<Item: Equatable>(_ here: [Item], _ there: [Item], from agreed: [Item], id: (Item) -> String) -> [Item] {
        if here == agreed { return there }
        if there == agreed { return here }
        let (mine, theirs, both) = (Set(here.map(id)), Set(there.map(id)), Set(agreed.map(id)))
        return there.filter { mine.contains(id($0)) || !both.contains(id($0)) } + here.filter { !theirs.contains(id($0)) && !both.contains(id($0)) }
    }
}

/// What Kore Cloud holds of them (`/sync/organization`, Worker 0.30.0). The
/// version goes up with every change; 0 is nothing yet.
struct CloudOrganization: Equatable, Sendable {
    let version: Int
    let organization: VaultOrganization

    init(version: Int, organization: VaultOrganization) {
        self.version = version
        self.organization = organization
    }

    init?(json data: Data) {
        guard let map = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let version = map["version"] as? Int else { return nil }
        self.init(version: version, organization: VaultOrganization(file: map["organization"] as? [String: Any] ?? [:]))
    }

    // MARK: The last one both held

    /// In the vault's `.kore/`, which no sync carries, with the Kore Cloud it is from.
    private static func file(_ root: URL) -> URL { root.appendingPathComponent(".kore/cloud-organization.json") }

    static func agreed(with url: String, root: URL) -> CloudOrganization? {
        guard let data = try? Data(contentsOf: file(root)), let map = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              map["url"] as? String == url else { return nil }
        return CloudOrganization(json: data)
    }

    func agree(with url: String, root: URL) throws {
        let file = Self.file(root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["url": url, "version": version, "organization": organization.json], options: .sortedKeys).write(to: file, options: .atomic)
    }

    /// Brings `.kore.json` up to this, with what changed here since the last
    /// one both held. Answers what the file says now, and whether that is new to it.
    func take(from url: String, root: URL) throws -> (organization: VaultOrganization, isNew: Bool) {
        // One that is there and can't be read throws: it would read as every pin taken out.
        let hasFile = try Vault.existingText(root.appendingPathComponent(ConnectorSettingsStore.vaultFile)) != nil
        // A version gone back is another Kore Cloud at the same address: nothing was agreed with it.
        let agreed = Self.agreed(with: url, root: root).flatMap { hasFile && $0.version <= version ? $0.organization : nil } ?? VaultOrganization()
        var next = organization, isNew = false
        try ConnectorSettingsStore.updateVaultFile(root: root) { file in
            let here = VaultOrganization(file: file)
            next = VaultOrganization.merged(here, organization, from: agreed)
            isNew = next != here
            if isNew { next.write(into: &file) }
        }
        try agree(with: url, root: root)
        return (next, isNew)
    }
}

extension CloudClient {
    /// Nil on a Worker older than 0.30.0 (404).
    func organization() async throws -> CloudOrganization? {
        let (data, response) = try await raw("/sync/organization")
        guard response.statusCode != 404 else { return nil }
        guard response.statusCode == 200, let there = CloudOrganization(json: data) else { throw CloudError.http(response.statusCode, "", path: "/sync/organization") }
        return there
    }

    /// Puts `organization` in the place of `version`; nil when another device was first.
    func publish(_ organization: VaultOrganization, over version: Int) async throws -> CloudOrganization? {
        let body = try JSONSerialization.data(withJSONObject: ["base": version, "organization": organization.json])
        let (data, response) = try await raw("/sync/organization", method: "PUT", body: body, type: "application/json")
        guard response.statusCode != 409 else { return nil }
        guard response.statusCode == 200, let there = CloudOrganization(json: data) else { throw CloudError.http(response.statusCode, "", path: "/sync/organization") }
        return CloudOrganization(version: there.version, organization: organization)
    }
}

extension KoreCloudSync {
    /// Brings the types' order and the pins together with Kore Cloud's, one
    /// time after the other. `edited`: `.kore.json` was written here, and
    /// Kore Cloud is asked only when that changed them.
    func syncOrganization(edited: Bool = false) {
        let before = organizing
        organizing = Task { [weak self] in
            await before?.value
            guard !Task.isCancelled else { return }
            await self?.organize(edited: edited)
        }
    }

    private func organize(edited: Bool) async {
        guard let access, status != .needsDeviceVault else { return }
        let root = store.vault.root, client = CloudClient(access: access)
        do {
            if edited, let agreed = CloudOrganization.agreed(with: access.url, root: root),
               VaultOrganization(file: try ConnectorSettingsStore.readVaultFile(root: root)) == agreed.organization { return }
            // Again each time another device wrote in between.
            for _ in 0..<5 {
                guard let there = try await client.organization(), self.access?.key == access.key else { return }
                let here = try await store.take(there, from: access.url)
                guard here != there.organization else { return }
                if let sent = try await client.publish(here, over: there.version) { return try sent.agree(with: access.url, root: root) }
            }
        } catch {
            print("[kore-native] types and pins: \(error.localizedDescription)")
        }
    }
}
