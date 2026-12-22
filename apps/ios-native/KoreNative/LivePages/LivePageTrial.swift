import WebKit

/// Runs a page an agent wrote before the person sees it, out of sight and at
/// a phone's size, once over the vault and once as if it held nothing, and
/// tells what came of it.
@MainActor enum LivePageTrial {
    /// A page that is not done by now does not stand.
    private static let limit: TimeInterval = 10
    private static let screen = CGRect(x: 0, y: 0, width: 390, height: 844)
    /// Colours play no part in it; the text is an iPhone's.
    private static let theme = LivePageFrame.Theme(isDark: false, size: 17) { $0 == .surface ? (1, 1, 1, 1) : (0, 0, 0, 1) }

    static func run(_ html: String, _ manifest: LivePageManifest, root: URL, index: VaultIndex) async -> LivePageFindings {
        func once(isEmpty: Bool) async -> LivePageFindings.Run {
            let rehearsal = LivePageRehearsal(isEmpty: isEmpty)
            let nothing = LivePageMemory(page: "", in: FileManager.default.temporaryDirectory)
            return await watch(LivePageHost(html: html, manifest: manifest, root: root, index: index, memory: nothing, theme: theme, rehearsal: rehearsal), rehearsal)
        }
        async let full = once(isEmpty: false)
        async let empty = once(isEmpty: true)
        return await LivePageFindings(full: full, empty: empty)
    }

    private static func watch(_ host: LivePageHost, _ rehearsal: LivePageRehearsal) async -> LivePageFindings.Run {
        host.view.frame = screen
        let end = Date(timeIntervalSinceNow: limit)
        // At rest for a moment: an answer it draws may lead to a question.
        var restful = 0
        while restful < 3, host.phase != .stopped, Date() < end, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(80))
            restful = host.isAtRest ? restful + 1 : 0
        }
        var run = LivePageFindings.Run(isStuck: true)
        // A page in a loop never answers this.
        var seen: [Any]?
        if restful == 3 { host.measure("[document.body.innerText, Math.ceil(document.documentElement.scrollWidth - innerWidth)]") { seen = $0 as? [Any] ?? [] } }
        while restful == 3, seen == nil, Date() < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
        if let seen {
            run.isStuck = false
            run.lines = (seen.first as? String ?? "").components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            run.overflow = max(0, seen.last as? Int ?? 0)
        }
        host.view.stopLoading()
        run.failure = host.failure.map { $0.line > 0 ? "\($0.message) (line \($0.line))" : $0.message }
        run.summary = host.summary
        let heard = rehearsal.heard
        (run.items, run.refused, run.missing, run.absent) = (heard.items, heard.refused, heard.missing, heard.absent)
        return run
    }
}

extension VaultStore {
    /// The chat's tools for the pages of this vault.
    var pageTools: PageTools {
        let root = vault.root, vaultID = vaultID
        return PageTools(vault: vault, index: vault.index, guide: PageTools.shipped("SKILL.md"), ready: ["people": PageTools.shipped("people.html")], memory: { LivePageMemory(page: $0, vault: vaultID) }) { html, manifest, index in
            await LivePageTrial.run(html, manifest, root: root, index: index)
        }
    }
}

extension PageTools {
    /// A file of `skills/kore-pages`, which comes with the app.
    static func shipped(_ file: String) -> String {
        Bundle.main.resourceURL.flatMap { try? String(contentsOf: $0.appendingPathComponent("skills/kore-pages/\(file)"), encoding: .utf8) } ?? ""
    }
}
