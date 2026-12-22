import Foundation

/// A new owner key for the Kore Cloud this Mac made. Cloudflare swaps the
/// Worker's secret in one call: the Worker, its notes, the paired devices and
/// the apps already let in stay as they are.
extension KoreCloudSetup {
    /// Puts a new key in place of `owner`'s, keeps it, and waits up to a
    /// minute for Kore Cloud to take it (`live`). `keep` runs as soon as
    /// Cloudflare has the key.
    static func replaceKey(_ owner: KoreAppCloud.Owner, token: String, keep: (KoreAppCloud.Owner) -> Void = KoreAppCloud.save) async throws -> (owner: KoreAppCloud.Owner, live: Bool) {
        var made = owner
        made.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        made.ownerKey = newOwnerKey()
        do {
            let _: Cloudflare.Ignored = try await Cloudflare(token: made.token ?? "")
                .call("PUT", "/accounts/\(owner.accountId)/workers/scripts/\(owner.workerName)/secrets",
                      json: ["name": "KORE_OWNER_KEY", "text": made.ownerKey, "type": "secret_text"])
        } catch {
            // Cloudflare may have taken the key and its answer got lost on the way.
            let unanswered = (error as? Failure)?.transient == true
            guard await takes(made, tries: unanswered ? 30 : 1) else { throw error }
            keep(made)
            return (made, true)
        }
        keep(made)
        return (made, await takes(made, tries: 30))
    }

    private static func takes(_ owner: KoreAppCloud.Owner, tries: Int) async -> Bool {
        for left in (0..<tries).reversed() {
            if await KoreAppCloud.accepts(owner) { return true }
            if left > 0 { try? await Task.sleep(for: .seconds(2)) }
        }
        return false
    }
}
