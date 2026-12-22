import Foundation

/// What an agent has to put right in a page it wrote, before the page stands
/// in the vault: one line for each problem, for the agent to act on. Here is
/// what the file alone tells; how it behaves is for a trial run to say
/// (LivePageTrial).
enum LivePageCheck {
    static let sizeLimit = 512 * 1024

    /// Ask off the main thread. Empty when the page may be tried.
    static func problems(in html: String, _ manifest: LivePageManifest, index: VaultIndex) throws -> [String] {
        guard html.utf8.count <= sizeLimit else { return ["The file is over 512 KB. A page holds instructions, never data: ask `kore` for what it shows."] }
        let file = Parts(html)
        return shape(file) + acts(file, manifest.changes) + (try notes(in: file, manifest, index: index))
    }

    // MARK: How it is made

    private static func shape(_ file: Parts) -> [String] {
        var found: [String] = []
        if let link = file.first(#"(?:https?:)?//(?!www\.w3\.org/)[\w-]+\.[\w.-]+"#, in: file.html) {
            found.append("“\(link)”: a page has no network. Put what it needs in the file, or leave it out.")
        }
        if let write = file.first(#"\b(?:innerHTML|outerHTML|insertAdjacentHTML|createContextualFragment|document\.write)\b"#, in: file.script) {
            found.append("“\(write)”: what a note says goes in the page as text, never as HTML. Build with createElement or a <template>, and set textContent.")
        }
        if let color = file.first(#"(?<=[:\s,(])(?:#[0-9a-fA-F]{3,8}\b|(?:rgb|hsl)a?\([^)]*\))(?=[^{}]*[;}])"#, in: file.style) {
            found.append("“\(color)”: use Kore's colours (var(--kore-text), var(--kore-accent)…), so that the page follows light, dark and the person's accent.")
        }
        if file.first(#"\bkore\s*\.\s*(?:notes|mentions|tasks)\b"#, in: file.script) == nil {
            found.append("The page never asks `kore` for anything, so it would never change with the notes.")
        }
        if file.first(#"\bkore\s*\.\s*onchange\b"#, in: file.script) == nil {
            found.append("Set `kore.onchange` to draw again: notes change while the page is open.")
        }
        if file.first(#"\bkore\s*\.\s*summary\b"#, in: file.script) == nil {
            found.append("Call `kore.summary` each time it draws: the chat shows it on the page's card.")
        }
        if !file.words.contains(where: { $0.contains("Kore") }) {
            found.append("The body needs a line, replaced once the page runs, that says to open the file in Kore: elsewhere it stays empty.")
        }
        return found
    }

    // MARK: What it changes

    /// The person says yes to the mark: it names what the page does, and no more.
    private static func acts(_ file: Parts, _ changes: LivePageManifest.Changes) -> [String] {
        func calls(_ name: String) -> Bool { file.first(#"\bkore\s*\.\s*"# + name + #"\b"#, in: file.script) != nil }
        var found: [String] = []
        for (name, isSaid, words) in [("tick", changes.tasks, #""tasks":true"#), ("choose", !changes.properties.isEmpty, #""properties":[…]"#)] where calls(name) != isSaid {
            found.append(isSaid ? "The mark's “changes” has \(words), but the page never calls `kore.\(name)`: leave it out." : "The page calls `kore.\(name)`: say so in its mark, “changes” with \(words).")
        }
        if !changes.isEmpty, !calls("acts") {
            found.append("Draw what changes a note as a button only while `kore.acts` is true, and as plain text otherwise: the person may keep the page read-only.")
        }
        return found
    }

    // MARK: Nothing of the vault in it

    /// The file may be shared one day, and grows old while the notes do not:
    /// no name, words or path of a note belongs in it.
    private static func notes(in file: Parts, _ manifest: LivePageManifest, index: VaultIndex) throws -> [String] {
        var found: [String] = []
        if let path = file.first(#"[^\s"'`<>=]+\.md\b"#, in: file.html) {
            found.append("“\(path)” is a file of the vault. A page asks for a type or a folder, never for one file.")
        }
        let text = file.words.joined(separator: "\n")
        // A private note's name is not told, not even by refusing it.
        let titles = try index.standing("SELECT DISTINCT n.title FROM notes n WHERE \(LivePageDoor.visible) AND n.daily_date IS NULL AND n.title LIKE '% %'") { $0.text(0) }
        if let title = titles.first(where: { $0.count > 4 && !manifest.name.contains($0) && text.holds($0) }) {
            found.append("“\(title)” is the name of a note. Tell notes apart by a type, a folder or a property, or word this line another way.")
        }
        for words in file.words where !words.contains("Kore") {
            let sentence = NameFinder.words(words).map(\.key)
            guard sentence.count >= 6 else { continue }
            let phrase = "\"" + sentence.joined(separator: " ") + "\""
            let isNote = try !index.standing("SELECT 1 FROM search_fts f JOIN notes n ON n.id = f.rowid WHERE f.search_fts MATCH ? AND \(LivePageDoor.visible) LIMIT 1", [.text(phrase)]) { _ in }.isEmpty
            if isNote { found.append("“\(words.prefix(80))” is written in a note. Ask `kore` for it, or word this line another way."); break }
        }
        return found
    }

    /// An HTML file taken apart, as far as these questions need.
    private struct Parts {
        let html: String
        let script: String
        /// Style sheets, and nothing of `style="…"`.
        let style: String
        /// What it says to the reader: its text, and the script's strings
        /// that hold a space, cut where a value goes in.
        let words: [String]

        init(_ html: String) {
            let html = html.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
            self.html = html
            script = Self.all(#"<script\b[^>]*>([\s\S]*?)</script"#, in: html).joined(separator: "\n")
            style = Self.all(#"<style\b[^>]*>([\s\S]*?)</style"#, in: html).joined(separator: "\n")
            let markup = html.replacingOccurrences(of: #"<(script|style)\b[\s\S]*?</\1[^>]*>"#, with: "\n", options: .regularExpression)
            let strings = Self.all(#"("(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`(?:[^`\\]|\\.)*`)"#, in: script)
                .map { String($0.dropFirst().dropLast()).replacingOccurrences(of: #"\$\{[^}]*\}"#, with: "\n", options: .regularExpression) }
            words = (markup.replacingOccurrences(of: "<[^>]*>", with: "\n", options: .regularExpression).components(separatedBy: "\n")
                + strings.flatMap { $0.components(separatedBy: "\n") })
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.contains(" ") }
        }

        func first(_ pattern: String, in text: String) -> String? {
            text.range(of: pattern, options: .regularExpression).map { String(text[$0]) }
        }

        private static func all(_ pattern: String, in text: String) -> [String] {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
            let ns = text as NSString
            return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
        }
    }
}

private extension String {
    /// Holds `name` as whole words, written the same way.
    func holds(_ name: String) -> Bool {
        guard let range = range(of: name, options: .literal) else { return false }
        let before = range.lowerBound == startIndex ? nil : self[index(before: range.lowerBound)]
        let after = range.upperBound == endIndex ? nil : self[range.upperBound]
        return ![before, after].contains { $0?.isLetter == true || $0?.isNumber == true }
    }
}
