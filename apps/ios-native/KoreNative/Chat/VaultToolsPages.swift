import Foundation

/// The chat's tools for live pages: a model reads how one is made, writes it,
/// and corrects it. A page is checked and tried on this vault before it is
/// kept, so the person never opens one that does not stand.
struct PageTools: Sendable {
    /// Runs a page out of sight, over the vault and as if it were empty.
    typealias Trial = @Sendable (_ html: String, _ manifest: LivePageManifest, _ index: VaultIndex) async -> LivePageFindings

    let vault: Vault
    let index: VaultIndex?
    /// How a page is written (`skills/kore-pages/SKILL.md`).
    let guide: String
    /// Whole pages that come with Kore, by the name a model asks for them.
    let ready: [String: String]
    /// What this device keeps of the page at a path.
    let memory: @Sendable (_ path: String) -> LivePageMemory
    let trial: Trial

    /// Where the pages made in the chat live.
    static let folder = "Pages"

    static let make = "make_page", change = "change_page"
    /// Those that leave a page behind: the chat shows it as a card.
    static let writes: Set<String> = [make, change]

    static let definitions: [[String: Any]] = [
        VaultTools.tool("page_guide", "How to write a page. Read it once before make_page or change_page.", [:], required: []),
        VaultTools.tool("read_page", "The whole HTML of one of the user's pages, as it is now, or of a ready one.",
                        ["path": VaultTools.str("The page's path, or its name.")], required: ["path"]),
        VaultTools.tool(make, "Make a page: a small live view of the user's notes (who to call, what is late, how a project goes) that they open in Kore and that follows their notes as they change. For when they ask for a page, a dashboard, a tracker or a view of their own. Kore checks it and tries it on their notes first: when something is wrong nothing is saved, and you get what to fix.",
                        ["html": VaultTools.str("The whole file, as page_guide says."),
                         "ready": VaultTools.str("Instead of html, a page that comes with Kore. \"people\": People to get back to, whom the user used to meet and has not lately. When it does not stand in this vault, read it with read_page and send your own html.")], required: []),
        VaultTools.tool(change, "Change a page that exists, when the user wants it different: never make another one for that. Call read_page first, then pass either the passages to replace or the whole file.",
                        ["path": VaultTools.str("The page's path."),
                         "edits": ["type": "array", "description": "Passages to replace, in order.",
                                   "items": ["type": "object", "properties": ["find": VaultTools.str("The exact text, which must be there once."), "replace": VaultTools.str("The new text.")],
                                             "required": ["find", "replace"]]],
                         "html": VaultTools.str("The whole file, when most of it changes.")], required: ["path"]),
    ]

    /// What the model is told in a conversation about the page at `path`.
    static func brief(on path: String) -> String {
        "This conversation is about the user's page at \(path). When they want it different, call read_page and then \(change) with that path; make another page only when they ask for another one."
    }

    /// What "Ask to fix it" leaves in the field for the person to send. The
    /// words of the error are the page's own; line 0 when it could not tell.
    static func fix(_ problem: String, line: Int = 0) -> String {
        "This page stops with an error\(line > 0 ? " (line \(line))" : ""). Find the cause and fix it. The page's own words: “\(problem)”"
    }

    static let names = Set(definitions.compactMap { $0["name"] as? String })

    /// Why a page was not kept: for the model to put right and send again.
    /// The person is not told of it: nothing of theirs is wrong.
    struct Unfit: LocalizedError {
        let problems: [String]
        var errorDescription: String? {
            "Not saved. Put this right and send it again:\n" + problems.map { "- " + $0 }.joined(separator: "\n")
        }
    }

    /// Runs a tool from a model's JSON input.
    func run(_ name: String, input: [String: Any]) async throws -> VaultTools.Output {
        switch name {
        case "page_guide":
            return .init(text: guide, activity: ToolActivity(tool: name, summary: "Read how pages are made"))
        case "read_page":
            if let name = input["path"] as? String, let html = ready[name] {
                return .init(text: html, activity: ToolActivity(tool: "page_guide", summary: "Read how pages are made"))
            }
            let page = try page(input["path"])
            return .init(text: "## \(page.path)\n\(page.html)", activity: ToolActivity(tool: name, summary: "Read the page \(page.name)", paths: [page.path]))
        case Self.make:
            switch (input["html"], (input["ready"] as? String).flatMap { ready[$0] }) {
            case (let html?, nil): return try await make(Self.text(html, "html"))
            case (nil, let html?): return try await make(html)
            default: throw VaultTools.ToolError.badInput("pass either html or the name of a ready page")
            }
        case Self.change: return try await change(page(input["path"]), edits: input["edits"], html: input["html"])
        default: throw VaultTools.ToolError.unknown(name)
        }
    }

    /// The whole page a guide ends with.
    static func example(in guide: String) -> String? {
        guard let start = guide.range(of: "```html\n<!doctype html>"), let end = guide.range(of: "\n```", range: start.upperBound..<guide.endIndex) else { return nil }
        return guide[start.lowerBound..<end.lowerBound].replacingOccurrences(of: "```html\n", with: "")
    }

    // MARK: Writing

    private func make(_ html: String) async throws -> VaultTools.Output {
        let (manifest, findings, look) = try await tried(html)
        // The person asked for it here: it may read what it says it reads.
        let path = try vault.writeNewNote(html, named: Vault.titleStem(manifest.name), in: Self.folder, ending: ".html")
        memory(path).allow(manifest.reads)
        return kept(html, before: nil, at: path, findings, look, ToolActivity(tool: Self.make, summary: "Made a live page and tried it on your notes"))
    }

    private func change(_ page: Page, edits: Any?, html: Any?) async throws -> VaultTools.Output {
        let next = switch (edits, html) {
        case (let edits?, nil): try Self.applying(edits, to: page.html)
        case (nil, let html?): try Self.text(html, "html")
        default: throw VaultTools.ToolError.badInput("pass either edits or html")
        }
        guard next != page.html else { throw VaultTools.ToolError.noMatch("That leaves the page as it is.") }
        let (manifest, findings, look) = try await tried(next)
        try vault.change(page.path) { onDisk in
            guard onDisk == page.html else { throw VaultTools.ToolError.noMatch("\(page.path) changed meanwhile. Call read_page again.") }
            return next
        }
        // One the person never let in still has to ask them.
        let memory = memory(page.path)
        if case .live(let old) = LivePageFile(html: page.html), memory.allows(old.reads) { memory.allow(manifest.reads) }
        return kept(next, before: page.html, at: page.path, findings, look, ToolActivity(tool: Self.change, summary: "Changed \(manifest.name)", changedPage: manifest.name))
    }

    /// A page that stands, or what is wrong with it.
    private func tried(_ html: String) async throws -> (LivePageManifest, LivePageFindings, LivePageMemory.Look) {
        let manifest: LivePageManifest
        switch LivePageFile(html: html) {
        case .live(let read): manifest = read
        case .broken(let why): throw Unfit(problems: [why])
        case .sealed: throw Unfit(problems: ["The file has no <meta name=\"\(LivePageFile.mark)\"> in its head: call page_guide and start from there."])
        }
        guard let index else { throw LivePageDoor.Refusal.unavailable }
        let problems = try LivePageCheck.problems(in: html, manifest, index: index)
        guard problems.isEmpty else { throw Unfit(problems: problems) }
        // Before it runs: what changes meanwhile makes its summary old, never new.
        let door = LivePageDoor(root: vault.root, index: index, reads: manifest.reads, changes: manifest.changes)
        let look = try door.look(day: NoteTemplates.isoDay(Date())), without = try door.withoutChoice()
        guard without.isEmpty else { throw Unfit(problems: without.map { "“\($0)” has no list of values to choose from in the notes the page reads: leave it out of “changes”." }) }
        let findings = await trial(html, manifest, index)
        try Task.checkCancellation()
        guard findings.problems.isEmpty else { throw Unfit(problems: findings.problems) }
        return (manifest, findings, look)
    }

    private func kept(_ html: String, before: String?, at path: String, _ findings: LivePageFindings, _ look: LivePageMemory.Look, _ activity: ToolActivity) -> VaultTools.Output {
        // It ran well in the trial: a later correction can come back to it,
        // also when it was never opened, and its card has something to say.
        let memory = memory(path)
        memory.opened(html)
        if let summary = findings.full.summary { memory.keep(summary, look) }
        var activity = activity
        activity.paths = [path]
        activity.changes = [NoteChange(path: path, before: before, after: html)]
        let words = ["Saved as \(path); Kore shows it to the user. Now it says:\n\(findings.shown)"] + findings.remarks
        return .init(text: words.joined(separator: "\n\n"), activity: activity, wrote: [path])
    }

    // MARK: Which page

    struct Page { let path: String, name: String, html: String }

    /// The live page at a path, or of that name among those made here.
    private func page(_ ref: Any?) throws -> Page {
        let ref = try Self.text(ref, "path")
        guard !ref.split(separator: "/").contains("..") else { throw VaultTools.ToolError.badInput("path") }
        for path in [ref, "\(ref).html", "\(Self.folder)/\(ref).html"] where LivePageDocument.isWeb(path) {
            guard let html = try? vault.read(path) else { continue }
            // Any other web file is the person's own: it may hold anything.
            switch LivePageFile(html: html) {
            case .live(let manifest): return Page(path: path, name: manifest.name, html: html)
            case .broken: return Page(path: path, name: LivePageEntry(unread: path).name, html: html)
            case .sealed: throw VaultTools.ToolError.noMatch("\(path) is a web file of the user's, not a page made for Kore.")
            }
        }
        throw VaultTools.ToolError.noMatch("There is no page “\(ref)”.")
    }

    // MARK: Input

    private static func text(_ value: Any?, _ key: String) throws -> String {
        guard let text = value as? String, !text.allSatisfy(\.isWhitespace) else { throw VaultTools.ToolError.badInput("missing \(key)") }
        return text
    }

    private static func applying(_ edits: Any, to html: String) throws -> String {
        guard let edits = edits as? [[String: Any]], !edits.isEmpty else { throw VaultTools.ToolError.badInput("edits must be a list of find and replace") }
        return try edits.reduce(html) { html, edit in
            guard let find = edit["find"] as? String, !find.isEmpty, let replace = edit["replace"] as? String else { throw VaultTools.ToolError.badInput("an edit has find and replace") }
            let pieces = html.components(separatedBy: find)
            guard pieces.count == 2 else {
                let why = pieces.count == 1 ? "is not in the page. Call read_page again" : "is there \(pieces.count - 1) times: include more of it"
                throw VaultTools.ToolError.noMatch("“\(find.prefix(80))” \(why). Nothing was changed.")
            }
            return pieces.joined(separator: replace)
        }
    }
}
