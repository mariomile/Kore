import Foundation

/// A new owner key for the Kore Cloud this Mac made. Cloudflare swaps the
/// Worker's secret in one call: the Worker, its notes, the paired devices and
/// the apps already let in stay as they are.
extension KoreCloudSetup {
    /// Puts a new key in place of `owner`'s, keeps it, and waits until Kore
    /// Cloud takes it. `keep` runs as soon as Cloudflare has the key.
    static func replaceKey(_ owner: KoreAppCloud.Owner, token: String, keep: (KoreAppCloud.Owner) -> Void = KoreAppCloud.save) async throws -> KoreAppCloud.Owner {
        var made = owner
        made.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        made.ownerKey = newOwnerKey()
        do {
            let _: Cloudflare.Ignored = try await Cloudflare(token: made.token ?? "")
                .call("PUT", "/accounts/\(owner.accountId)/workers/scripts/\(owner.workerName)/secrets",
                      json: ["name": "KORE_OWNER_KEY", "text": made.ownerKey, "type": "secret_text"])
        } catch {
            // Cloudflare may have taken the key and its answer got lost on the way.
            guard await KoreAppCloud.accepts(made) else { throw error }
        }
        keep(made)
        for _ in 0..<30 {
            if await KoreAppCloud.accepts(made) { return made }
            try await Task.sleep(for: .seconds(2))
        }
        throw Failure(message: "The new key is saved on this Mac, but Kore Cloud hasn’t taken it yet. Try it again in a minute.", transient: true)
    }
}
