import Foundation

/// What one Graph page hands to the next in the same pane: where its dots
/// stood, so the notes both show glide to their new places, and the next
/// page's notes, read before it opens so it never shows empty.
@MainActor
final class GraphWalk {
    private var places: [MacPane.ID?: [String: CGPoint]] = [:]
    private var ready: (path: String, options: Nearby.Options, near: Nearby)?
    /// The step was taken with the keyboard: the next page has its keys.
    private var isKeyed = false
    private var reading: Task<Void, Never>?

    /// The dots of the page in front of `pane`, by note.
    func stand(_ dots: [String: CGPoint], in pane: MacPane.ID?) { places[pane] = dots }
    func dots(in pane: MacPane.ID?) -> [String: CGPoint] { places[pane] ?? [:] }

    /// Reads the notes around `path`, then runs `open`, unless another step
    /// was taken first. `open` checks that its page is still there.
    func prepare(_ path: String, options: Nearby.Options, style: NearMap.Style, in vault: Vault, keyed: Bool = false, open: @escaping () -> Void) {
        reading?.cancel()
        reading = Task {
            let near = await cancellableDetached { Nearby(of: path, in: vault, options: options, style: style) }
            guard !Task.isCancelled else { return }
            ready = near.map { (path, options, $0) }
            isKeyed = keyed
            open()
        }
    }

    /// What was read for the page of `path`, once.
    func take(_ path: String, options: Nearby.Options) -> Nearby? {
        guard let ready, ready.path == path, ready.options == options else { return nil }
        self.ready = nil
        return ready.near
    }

    func takeKeys() -> Bool {
        defer { isKeyed = false }
        return isKeyed
    }
}
