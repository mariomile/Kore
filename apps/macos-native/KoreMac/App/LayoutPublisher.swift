import Foundation

/// Publishes the vault's layout to Kore Cloud for the phones (Worker 0.9.6,
/// `PUT /sync/layout`), as Tauri's layout-publisher.ts: hidden files never
/// sync, so a phone learns the daily folder, file naming and folders only
/// from here. Rules:
/// - Only a layout from the vault's own settings (`.obsidian/`, or a daily
///   setup the person chose in `.kore.json`) starts publishing: a vault that
///   Kore Cloud filled has neither and must never replace the real layout
///   with defaults. Once this Mac has published, every later layout follows.
/// - Latest wins: a newer layout cancels the request in flight.
/// - A Worker before 0.9.6 answers 404, a phone key 403: nothing to do.
@MainActor final class LayoutPublisher {
    static let shared = LayoutPublisher()

    /// What each Kore Cloud holds from this Mac, by its address.
    private var sent: [String: String] = [:]
    private var published: Set<String> = []
    private var task: Task<Void, Never>?

    func publish(_ vault: Vault, to client: CloudClient?) {
        guard let client else { return }
        let json = KoreCloudSetup.layoutJSON(vault)
        let cloud = client.access.url
        guard sent[cloud] != json, published.contains(cloud) || Self.isVaultOwn(json) else { return }
        task?.cancel()
        task = Task { [weak self] in
            let body = Data("{\"layout\":\(json)}".utf8)
            guard let (_, response) = try? await client.raw("/sync/layout", method: "PUT", body: body, type: "application/json"),
                  !Task.isCancelled else { return }
            switch response.statusCode {
            case 200..<300:
                self?.sent[cloud] = json
                self?.published.insert(cloud)
            case 403, 404:
                self?.sent[cloud] = json
            default:
                break
            }
        }
    }

    /// A new Worker went up: what an older one refused (404) is sent again
    /// on the next publish, as Tauri never counts a failure as sent.
    func workerReplaced() {
        sent.removeAll()
    }

    /// isVaultOwnLayout: Obsidian settings, or a daily setup the person chose.
    nonisolated static func isVaultOwn(_ json: String) -> Bool {
        guard let layout = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return false }
        return layout["obsidian"] as? Bool == true || layout["dailySource"] as? String == "custom"
    }
}
