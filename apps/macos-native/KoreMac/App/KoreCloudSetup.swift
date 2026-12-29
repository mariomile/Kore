import AppKit
import CryptoKit
import Foundation
import Security

/// Kore Cloud set up from nothing, in the user's own Cloudflare account, as
/// Kore does it (packages/core/src/cloud/cloudflare.ts, provision.ts,
/// activate.ts): find or create the database, the two KV namespaces and the
/// attachments bucket, upload the Worker Kore ships with this vault's
/// layout and an owner key, turn its workers.dev address on and wait for it
/// to answer. The owner entry goes where Kore keeps it ("kore" /
/// "kore-cloud"), so Kore and this app see one Kore Cloud on this Mac; this
/// app then joins it as a device of its own and its sync uploads the notes
/// (private ones stay here), as for any device.
enum KoreCloudSetup {
    /// What a run is doing, for the person waiting.
    enum Step: Equatable {
        case connecting, account(String), database, storage, files(Bool), worker(created: Bool), starting

        var line: String {
            switch self {
            case .connecting: "Connecting to Cloudflare"
            case .account(let name): "Cloudflare account: \(name)"
            case .database: "Database ready"
            case .storage: "Storage ready"
            case .files(let on): on ? "Files storage ready" : "Files storage off (R2 not available yet)"
            case .worker(let created): created ? "Worker uploaded" : "Worker updated"
            case .starting: "Waiting for Kore Cloud to start"
            }
        }
    }

    struct Failure: LocalizedError {
        let message: String
        /// Trying again may be enough: a new token would not help.
        var transient = false
        var errorDescription: String? { message }
    }

    static let databaseName = "kore"
    static let oauthNamespace = "kore-oauth"
    static let pagesNamespace = "kore-pages"
    static let filesBucket = "kore-files"
    static let defaultWorkerName = "kore-cloud"
    static let compatibilityDate = "2026-10-01"
    static let liveMigrationTag = "live-v1"

    /// The Worker's cron (`WORKER_SCHEDULES`): every 15 minutes it runs the
    /// Kore Cloud connectors (X, Readwise, Granola). Set on every deploy, so
    /// an older Worker gains it.
    static let workerSchedules: [[String: String]] = [["cron": "*/15 * * * *"]]

    /// The Worker this build ships (built from master's apps/cloud by
    /// ci/bundle-worker.sh) and its version: the fallback when the published
    /// one cannot be read.
    static var bundledWorker: URL? { Bundle.main.url(forResource: "kore-cloud-worker", withExtension: "js") }
    static var bundledVersion: String? {
        Bundle.main.url(forResource: "kore-cloud-worker", withExtension: "version")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Where CI publishes the newest Worker built from master
    /// (.github/workflows/kore-cloud-worker.yml): `version`, `worker.js` and
    /// `worker.js.sha256` on the kore-cloud-worker branch. Kore Cloud follows
    /// master from there, without waiting for a new build of this app.
    static let publishedWorker = "https://raw.githubusercontent.com/mariomile/Kore/kore-cloud-worker/"

    /// A Worker module that can be uploaded, and the version it reports on `/info`.
    struct Worker {
        let version: String
        /// The module; nil when it cannot be read whole.
        let code: () async -> Data?
    }

    /// The newest Worker this app can install: the published one when it
    /// `replaces` the one this build ships, else the shipped one.
    static func latest() async -> Worker? {
        guard let shipped = bundledVersion else { return nil }
        guard let data = await published("version", timeout: 10) else { return Worker(version: shipped) { shippedCode() } }
        let version = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard replaces(version, shipped: shipped) else { return Worker(version: shipped) { shippedCode() } }
        return Worker(version: version) { await publishedCode() }
    }

    /// A published Worker is taken when it is newer and of the same major.
    /// This app writes the bindings, migration and cron a Worker runs with,
    /// so one that needs others is a new major and waits for the app that
    /// knows them.
    static func replaces(_ published: String, shipped: String) -> Bool {
        older(shipped, than: published) && published.split(separator: ".").first == shipped.split(separator: ".").first
    }

    private static func shippedCode() -> Data? {
        bundledWorker.flatMap { try? Data(contentsOf: $0) }
    }

    /// The published module, checked against its SHA-256: GitHub caches each
    /// file on its own, so just after a publish the two can be of different builds.
    static func publishedCode() async -> Data? {
        guard let code = await published("worker.js", timeout: 60), let sum = await published("worker.js.sha256", timeout: 10) else { return nil }
        let digest = SHA256.hash(data: code).map { String(format: "%02x", $0) }.joined()
        return String(decoding: sum, as: UTF8.self).hasPrefix(digest) ? code : nil
    }

    /// The Worker to upload, over the one `owner` runs when there is one:
    /// never an older one.
    private static func installable(over owner: KoreAppCloud.Owner?) async throws -> (version: String, code: Data) {
        guard let worker = await latest() else {
            throw Failure(message: "This build of Kore does not include Kore Cloud.")
        }
        if let owner, let current = await running(owner.url)?.version, older(worker.version, than: current) {
            throw Failure(message: "Kore Cloud already runs a newer version than this Mac can install now. Try again in a moment, or update Kore.", transient: true)
        }
        guard let code = await worker.code() else {
            throw Failure(message: "The newest Kore Cloud could not be downloaded. Try again in a few minutes.", transient: true)
        }
        return (worker.version, code)
    }

    private static func published(_ file: String, timeout: TimeInterval) async -> Data? {
        guard let url = URL(string: publishedWorker + file),
              let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Cloudflare's page that makes an account token with exactly the
    /// permissions Kore needs filled in (`tokenPageUrl`).
    static var tokenPage: URL {
        let permissions = #"[{"key":"workers_scripts","type":"edit"},{"key":"d1","type":"edit"},{"key":"workers_kv_storage","type":"edit"},{"key":"workers_r2","type":"edit"},{"key":"account_settings","type":"read"},{"key":"billing","type":"read"}]"#
        // encodeURIComponent's set: letters, digits and -_.!~*'().
        let kept = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.!~*'()"))
        let encoded = permissions.addingPercentEncoding(withAllowedCharacters: kept) ?? ""
        return URL(string: "https://dash.cloudflare.com/?to=/:account/api-tokens&permissionGroupKeys=\(encoded)&name=Kore%20Cloud")!
    }

    /// A new owner key: 32 random bytes, base64url.
    static func newOwnerKey() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: Turning it on

    /// A test build sees no Kore Cloud of this Mac's: setting one up would
    /// upload over the one the installed Kore made, and change its key.
    static func checkCanSetUp() throws {
        guard AppBuild.current.isReleased else {
            throw Failure(message: "A test build can’t make a Kore Cloud. Use a pairing link.")
        }
    }

    /// Set Kore Cloud up for `vault`, or update it in place when this Mac
    /// already set it up for the same vault (same Worker, same owner key).
    /// The owner entry is saved before the Worker is awaited, so the key is
    /// kept even if it is slow to start.
    static func activate(token raw: String, vault: Vault, step: @escaping @MainActor (Step) -> Void) async throws -> KoreAppCloud.Owner {
        try checkCanSetUp()
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw Failure(message: "Paste the token Cloudflare showed you.") }
        let saved = KoreAppCloud.owner().flatMap { KoreAppCloud.sameRoot($0.vaultRoot, vault.root) ? $0 : nil }
        let ownerKey = saved?.ownerKey ?? newOwnerKey()
        let worker = try await installable(over: saved)
        let done = try await provision(Cloudflare(token: token), bundle: worker.code, accountId: saved?.accountId, workerName: saved?.workerName ?? defaultWorkerName,
                                       layout: layoutJSON(vault), ownerKey: ownerKey, replaceKey: saved == nil, step: step)
        let made = KoreAppCloud.Owner(url: done.url, ownerKey: ownerKey, accountId: done.accountId, workerName: done.workerName,
                         vaultRoot: vault.root.path, token: token)
        KoreAppCloud.save(made)
        await step(.starting)
        try await waitForWorker(made.url, version: worker.version)
        await storePlan(made)
        return made
    }

    /// Upload the latest Worker over the running one with the kept token
    /// (`updateKoreCloudWorker`): same account, name, owner key and data.
    static func update(_ owner: KoreAppCloud.Owner, token: String? = nil, vault: Vault) async throws {
        guard let token = (token ?? owner.token)?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            throw Failure(message: "Paste your Cloudflare token once more to update Kore Cloud.")
        }
        let worker = try await installable(over: owner)
        _ = try await provision(Cloudflare(token: token), bundle: worker.code, accountId: owner.accountId, workerName: owner.workerName,
                                layout: layoutJSON(vault), ownerKey: owner.ownerKey, replaceKey: false) { _ in }
        // Read again: a new key may have been made during the upload.
        var kept = KoreAppCloud.owner().flatMap { $0.url == owner.url ? $0 : nil } ?? owner
        kept.token = token
        KoreAppCloud.save(kept)
        try await waitForWorker(owner.url, version: worker.version)
        await LayoutPublisher.shared.workerReplaced()
        await storePlan(kept)
    }

    /// Tauri's refreshKoreCloudWorker + refreshKoreCloudPlan at sync start:
    /// when this vault's Worker is older than the latest one and the
    /// Cloudflare token was kept at setup, upload it; either way store the
    /// account's plan (`storePlan`), so the space meter follows an upgrade.
    /// Asks the Worker once per latest version; an update that did not
    /// finish (offline, or stopped halfway) runs again the next time the app
    /// comes forward, `lookInterval` later at the earliest.
    @MainActor static func refreshWorkerIfOlder(vault: Vault, owner read: () -> KoreAppCloud.Owner? = KoreAppCloud.owner) async {
        if let lookedAt, ContinuousClock.now - lookedAt < lookInterval { return }
        guard !refreshing, let owner = read(), KoreAppCloud.sameRoot(owner.vaultRoot, vault.root),
              owner.token?.isEmpty == false else { return }
        lookedAt = .now
        refreshing = true
        defer { refreshing = false }
        guard let latest = await Self.latest()?.version, upToDate != "\(owner.url) \(latest)",
              let running = await Self.running(owner.url) else { return }
        print("[kore-mac] worker running \(running.version ?? "?") latest \(latest) shipped \(bundledVersion ?? "?")")
        if unfinished == owner.url || isOutdated(running.version, latest: latest) {
            unfinished = owner.url
            do { try await update(owner, vault: vault) } catch { return print("[kore-mac] worker update failed: \(error)") }
            unfinished = nil
        } else {
            await storePlan(owner)
        }
        upToDate = "\(owner.url) \(latest)"
    }

    /// Stores the account's plan on a current Worker, after every setup,
    /// update and first sync, with the kept token.
    private static func storePlan(_ owner: KoreAppCloud.Owner) async {
        guard let token = owner.token, let plan = await accountPlan(Cloudflare(token: token), accountId: owner.accountId) else { return }
        do { try await KoreAppCloud.setPlan(plan, owner) } catch { print("[kore-mac] Kore Cloud plan unavailable: \(error)") }
    }

    /// The account's Workers plan, which sets D1's cap per database
    /// (cloudflare.ts accountPlan): paid with an active Workers Paid
    /// subscription, free otherwise; nil when the token cannot read billing
    /// (tokens made before Kore asked for it) or Cloudflare does not answer.
    static func accountPlan(_ cf: Cloudflare, accountId: String) async -> CloudPlan? {
        guard let subscriptions: [CloudflareSubscription] = try? await cf.call("GET", "/accounts/\(accountId)/subscriptions") else { return nil }
        return CloudPlan(subscriptions: subscriptions)
    }

    /// Runs `refreshWorkerIfOlder` each time the app comes forward: Kore stays
    /// open for days, and Workers come out in between.
    @MainActor static func refreshOnActivation(vault: @escaping @MainActor () -> Vault?,
                                               owner: @escaping () -> KoreAppCloud.Owner? = KoreAppCloud.owner) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                guard let vault = vault() else { return }
                await refreshWorkerIfOlder(vault: vault, owner: owner)
            }
        }
    }

    @MainActor private static var refreshing = false
    /// When the latest version was last asked for.
    @MainActor private static var lookedAt: ContinuousClock.Instant?
    /// Going back and forth between apps asks GitHub once in this time.
    private static let lookInterval: Duration = .seconds(600)
    /// The Worker and latest version last found (or brought) up to date.
    @MainActor private static var upToDate: String?
    /// The Worker whose update started and did not finish: its version may
    /// already read as new while the cron after the upload was never set.
    @MainActor private static var unfinished: String?

    /// The running Worker is older than the latest one (`latest()`).
    static func isOutdated(_ running: String?, latest: String?) -> Bool {
        guard let latest else { return false }
        return running.map { older($0, than: latest) } ?? true
    }

    static func older(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r }
        }
        return false
    }

    /// What the running Worker says (`GET /info`); nil while it does not answer.
    struct Running { let version: String? }

    static func running(_ base: String) async -> Running? {
        guard let url = URL(string: base + "/info") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue(CloudClient.clientName, forHTTPHeaderField: "x-kore-client")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        struct Info: Decodable { let version: String? }
        return Running(version: (try? JSONDecoder().decode(Info.self, from: data))?.version)
    }

    /// Until the Worker just uploaded answers `/info` (about a minute at
    /// most): the one it replaces goes on answering for a few seconds.
    private static func waitForWorker(_ base: String, version: String) async throws {
        for _ in 0..<30 {
            if let answer = await running(base)?.version, !older(answer, than: version) { return }
            try await Task.sleep(for: .seconds(2))
        }
        throw Failure(message: "Kore Cloud did not answer within a minute. Try again in a moment.", transient: true)
    }

    // MARK: Provisioning

    struct Provisioned {
        let accountId: String
        let workerName: String
        let url: String
    }

    static func provision(_ cf: Cloudflare, bundle: Data, accountId: String?, workerName: String, layout: String, ownerKey: String,
                          replaceKey: Bool, step: @escaping @MainActor (Step) -> Void) async throws -> Provisioned {
        await step(.connecting)
        let account = try await pickAccount(cf, accountId)
        await step(.account(account.name))
        let database = try await ensureDatabase(cf, account.id)
        await step(.database)
        let oauth = try await ensureNamespace(cf, account.id, oauthNamespace)
        let pages = try await ensureNamespace(cf, account.id, pagesNamespace)
        await step(.storage)
        let bucket = await ensureBucket(cf, account.id)
        await step(.files(bucket != nil))
        struct Script: Decodable { let id: String; let migration_tag: String? }
        let scripts: [Script] = try await cf.call("GET", "/accounts/\(account.id)/workers/scripts")
        let deployed = scripts.first { $0.id == workerName }
        let created = deployed == nil
        let upload = workerUpload(bundle: bundle, database: database, oauth: oauth, pages: pages, layout: layout,
                                  ownerKey: created || replaceKey ? ownerKey : nil, bucket: bucket,
                                  createLive: deployed?.migration_tag != liveMigrationTag)
        let _: Cloudflare.Ignored = try await cf.call("PUT", "/accounts/\(account.id)/workers/scripts/\(workerName)", body: upload.body, type: upload.type)
        let _: Cloudflare.Ignored = try await cf.call("PUT", "/accounts/\(account.id)/workers/scripts/\(workerName)/schedules",
                                                      body: try JSONSerialization.data(withJSONObject: workerSchedules), type: "application/json")
        await step(.worker(created: created))
        let subdomain = try await ensureSubdomain(cf, account.id, fallback: "kore-\(account.id.prefix(8))")
        let _: Cloudflare.Ignored = try await cf.call("POST", "/accounts/\(account.id)/workers/scripts/\(workerName)/subdomain",
                                                      json: ["enabled": true, "previews_enabled": false])
        return Provisioned(accountId: account.id, workerName: workerName, url: "https://\(workerName).\(subdomain).workers.dev")
    }

    private struct Account: Decodable { let id: String; let name: String }

    private static func pickAccount(_ cf: Cloudflare, _ wanted: String?) async throws -> Account {
        let accounts: [Account] = try await cf.call("GET", "/accounts?per_page=50")
        if let wanted {
            guard let chosen = accounts.first(where: { $0.id == wanted }) else { throw Failure(message: "The token cannot reach account \(wanted).") }
            return chosen
        }
        guard let only = accounts.first else {
            throw Failure(message: "The token reaches no Cloudflare account. Create it from the account you want to use.")
        }
        guard accounts.count == 1 else {
            throw Failure(message: "The token reaches \(accounts.count) accounts (\(accounts.map { $0.name }.joined(separator: ", "))). Make a token for one account only.")
        }
        return only
    }

    private static func ensureDatabase(_ cf: Cloudflare, _ account: String) async throws -> String {
        struct Database: Decodable { let uuid: String; let name: String? }
        let found: [Database] = try await cf.call("GET", "/accounts/\(account)/d1/database?name=\(databaseName)")
        if let existing = found.first(where: { $0.name == databaseName }) { return existing.uuid }
        let made: Database = try await cf.call("POST", "/accounts/\(account)/d1/database", json: ["name": databaseName])
        return made.uuid
    }

    private static func ensureNamespace(_ cf: Cloudflare, _ account: String, _ title: String) async throws -> String {
        struct Namespace: Decodable { let id: String; let title: String? }
        let found: [Namespace] = try await cf.call("GET", "/accounts/\(account)/storage/kv/namespaces?per_page=100")
        if let existing = found.first(where: { $0.title == title }) { return existing.id }
        let made: Namespace = try await cf.call("POST", "/accounts/\(account)/storage/kv/namespaces", json: ["title": title])
        return made.id
    }

    /// The attachments bucket, or nil while R2 is not turned on in the account
    /// (or the token lacks it): notes sync without it.
    private static func ensureBucket(_ cf: Cloudflare, _ account: String) async -> String? {
        struct Buckets: Decodable { struct Bucket: Decodable { let name: String }; let buckets: [Bucket] }
        do {
            let found: Buckets = try await cf.call("GET", "/accounts/\(account)/r2/buckets?name_contains=\(filesBucket)")
            if found.buckets.contains(where: { $0.name == filesBucket }) { return filesBucket }
            let _: Cloudflare.Ignored = try await cf.call("POST", "/accounts/\(account)/r2/buckets", json: ["name": filesBucket])
            return filesBucket
        } catch {
            return nil
        }
    }

    private static func ensureSubdomain(_ cf: Cloudflare, _ account: String, fallback: String) async throws -> String {
        struct Subdomain: Decodable { let subdomain: String }
        if let found: Subdomain = try? await cf.call("GET", "/accounts/\(account)/workers/subdomain"), !found.subdomain.isEmpty {
            return found.subdomain
        }
        let made: Subdomain = try await cf.call("PUT", "/accounts/\(account)/workers/subdomain", json: ["subdomain": fallback])
        return made.subdomain
    }

    /// The multipart body of a module Worker upload (`workerUpload`).
    static func workerUpload(bundle: Data, database: String, oauth: String, pages: String, layout: String,
                             ownerKey: String?, bucket: String?, createLive: Bool) -> (body: Data, type: String) {
        var bindings: [[String: String]] = [
            ["type": "d1", "name": "DB", "id": database],
            ["type": "kv_namespace", "name": "OAUTH_KV", "namespace_id": oauth],
            ["type": "kv_namespace", "name": "PAGES", "namespace_id": pages],
            ["type": "plain_text", "name": "KORE_VAULT_LAYOUT", "text": layout],
            ["type": "durable_object_namespace", "name": "LIVE", "class_name": "VaultLive"],
        ]
        if let bucket { bindings.append(["type": "r2_bucket", "name": "FILES", "bucket_name": bucket]) }
        if let ownerKey { bindings.append(["type": "secret_text", "name": "KORE_OWNER_KEY", "text": ownerKey]) }
        var metadata: [String: Any] = [
            "main_module": "worker.js",
            "compatibility_date": compatibilityDate,
            "compatibility_flags": ["nodejs_compat", "global_fetch_strictly_public"],
            "bindings": bindings,
        ]
        if createLive { metadata["migrations"] = ["new_tag": liveMigrationTag, "new_sqlite_classes": ["VaultLive"]] }
        // Without a new key, the secret already on the Worker stays as it is.
        if ownerKey == nil { metadata["keep_bindings"] = ["secret_text"] }
        let boundary = "kore-\(UUID().uuidString)"
        var body = Data()
        func part(_ headers: String, _ content: Data) {
            body.append(Data("--\(boundary)\r\n\(headers)\r\n\r\n".utf8))
            body.append(content)
            body.append(Data("\r\n".utf8))
        }
        part("Content-Disposition: form-data; name=\"metadata\"; filename=\"blob\"\r\nContent-Type: application/json",
             (try? JSONSerialization.data(withJSONObject: metadata)) ?? Data())
        part("Content-Disposition: form-data; name=\"worker.js\"; filename=\"worker.js\"\r\nContent-Type: application/javascript+module", bundle)
        body.append(Data("--\(boundary)--\r\n".utf8))
        return (body, "multipart/form-data; boundary=\(boundary)")
    }

    /// This vault's `VaultLayout` as the Worker reads it (`KORE_VAULT_LAYOUT`),
    /// so a daily or a new note an agent makes lands where the apps put it.
    static func layoutJSON(_ vault: Vault) -> String {
        let daily = DailyLayout.load(root: vault.root)
        let templates = NoteTemplates.Layout.load(root: vault.root)
        let obsidian = ObsidianSettings(root: vault.root)
        let attachments = vault.attachmentFolder
        let configs = ["daily-notes.json", "app.json", "templates.json", "plugins/templater-obsidian/data.json", "plugins/periodic-notes/data.json"]
        let source: String = switch daily.source {
        case .kore: "kore"
        case .obsidian: "obsidian"
        case .files: "files"
        case .custom: "custom"
        }
        let layout: [String: Any] = [
            "dailyFolder": daily.folder,
            "dailyFormat": daily.format,
            "dailyTemplate": templates.dailyTemplate,
            "attachmentFolder": attachments == "assets" ? NSNull() : attachments,
            "newNoteFolder": vault.newNoteFolder,
            "noteFileNames": obsidian.namesFilesByTitle ? "title" : "slug",
            "templatesFolder": templates.folder,
            "templateDateFormat": templates.dateFormat ?? NSNull(),
            "templateTimeFormat": templates.timeFormat ?? NSNull(),
            "obsidian": configs.contains { FileManager.default.fileExists(atPath: vault.root.appendingPathComponent(".obsidian/" + $0).path) },
            "dailySource": source,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: layout, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

/// The few Cloudflare API calls setup makes, with the user's own token.
/// Every answer is Cloudflare's envelope (`{ success, errors, result }`); a
/// failure throws with Cloudflare's own message.
struct Cloudflare: Sendable {
    let token: String
    static let api = "https://api.cloudflare.com/client/v4"

    /// A result nobody reads.
    struct Ignored: Decodable { init(from decoder: Decoder) throws {} }

    private struct Envelope<T: Decodable>: Decodable {
        struct Problem: Decodable { let message: String? }
        let success: Bool?
        let errors: [Problem]?
        let result: T?
    }

    func call<T: Decodable>(_ method: String, _ path: String, json: [String: Any]? = nil) async throws -> T {
        let body = try json.map { try JSONSerialization.data(withJSONObject: $0) }
        return try await call(method, path, body: body, type: body == nil ? nil : "application/json")
    }

    func call<T: Decodable>(_ method: String, _ path: String, body: Data?, type: String?) async throws -> T {
        var request = URLRequest(url: URL(string: Self.api + path)!, timeoutInterval: 60)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        if let type { request.setValue(type, forHTTPHeaderField: "content-type") }
        let data: Data, status: Int
        do {
            let (got, response) = try await URLSession.shared.data(for: request)
            data = got
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            throw KoreCloudSetup.Failure(message: "Couldn’t reach Cloudflare (\(error.localizedDescription)).", transient: true)
        }
        let head = try? JSONDecoder().decode(Envelope<Ignored>.self, from: data)
        guard (200..<300).contains(status), head?.success != false else {
            let message = (head?.errors ?? []).compactMap(\.message).filter { !$0.isEmpty }.joined(separator: "; ")
            let path = path.split(separator: "?").first.map(String.init) ?? path
            throw KoreCloudSetup.Failure(message: "\(method) \(path): \(message.isEmpty ? "HTTP \(status)" : message)")
        }
        if T.self == Ignored.self { return try JSONDecoder().decode(T.self, from: Data("{}".utf8)) }
        guard let result = try JSONDecoder().decode(Envelope<T>.self, from: data).result else {
            throw KoreCloudSetup.Failure(message: "\(method) \(path): Cloudflare sent no result.")
        }
        return result
    }
}

/// A Cloudflare subscription as `/accounts/<id>/subscriptions` lists it.
struct CloudflareSubscription: Decodable {
    struct RatePlan: Decodable { let id: String? }
    let state: String?
    let rate_plan: RatePlan?
}

/// The Workers plan Kore Cloud's space meter caps by (core storage-plan.ts).
enum CloudPlan: String, Sendable {
    case free, paid

    /// Subscription states that mean the plan is on (or about to be).
    private static let active: Set<String> = ["Trial", "Provisioned", "Paid", "AwaitingPayment"]

    init(subscriptions: [CloudflareSubscription]) {
        self = subscriptions.contains { $0.rate_plan?.id == "workers_paid" && Self.active.contains($0.state ?? "") } ? .paid : .free
    }
}
