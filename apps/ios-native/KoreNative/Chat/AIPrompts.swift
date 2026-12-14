import Foundation

// The editor's AI menu on a selection (Tauri's editor/ai-menu and
// ai/selection-prompts.ts), the part both apps share: the built-in prompts,
// rendering a prompt on the selection, and where an accepted answer goes.
// Saved prompts are AIStore.prompts. The iPhone's sheet is UI/AskAI.swift,
// the Mac's popover KoreMac/Editor/AISelection.swift.

/// The built-in prompt set (`BUILT_IN_AI_PROMPTS`), with the same bodies.
enum AIBuiltIns {
    private static let filler = "Do not wrap the response in quotes. Do not translate the text. Preserve the original Markdown formatting, including [[wikilinks]] and #tags."

    private static func prompt(_ slug: String, _ label: String, _ mode: AIPrompt.Mode, _ body: String) -> AIPrompt {
        AIPrompt(id: "built-in:\(slug)", label: label, body: body, mode: mode)
    }

    private static let quoted = "\"\"\"\n{{selectedText}}\n\"\"\""

    static let all: [AIPrompt] = [
        prompt("fix-grammar", "Fix spelling and grammar", .replace, "Correct the text in triple quotes below into standard English and fix the grammar. Make your best effort; change nothing that is already correct.\n\n\(quoted)\n\nDo not return anything other than the corrected text. \(filler)"),
        prompt("copy-editor", "Act as a copy editor", .replace, "Act as a copy editor. Go through the text in triple quotes below. Edit it for spelling mistakes, grammar issues, punctuation, and generally for readability and flow. Format the text into appropriately sized paragraphs. Make your best effort.\n\n\(quoted)\n\nReturn only the edited text. If in doubt, or you can't make edits, just return the original text. \(filler)"),
        prompt("rephrase", "Rephrase my writing", .replace, "Rewrite the text in triple quotes below in your own words. Rephrase the text, keeping the meaning.\n\n\(quoted)\n\nDo not return anything other than the rephrased text. \(filler)"),
        prompt("simplify", "Simplify and condense my writing", .replace, "The following text in triple quotes below has already been written:\n\n\(quoted)\n\nSimplify and condense the writing. Do not return anything other than the simplified writing. \(filler)"),
        prompt("format-paragraphs", "Format paragraphs", .replace, "Format the text in triple quotes below into paragraphs.\n\n\(quoted)\n\nDo not return anything other than the formatted text. \(filler)"),
        prompt("short-summary", "Write a short summary", .append, "Summarize the text in triple quotes below but keep it concise. Summarize using plain and simple language and keep the same tense.\n\n\(quoted)\n\nDo not return anything other than the summary. \(filler)"),
        prompt("takeaways", "List key takeaways", .append, "My notes are below in triple quotes:\n\n\(quoted)\n\nWrite a Markdown list (using dashes) of key takeaways from my notes. Write at least 3 items. Do not return anything other than the list. \(filler)"),
        prompt("action-items", "List action items", .append, "My note is below in triple quotes:\n\n\(quoted)\n\nWrite a todo list of action items from my note using the following format:\n\n- [ ] <first action item>\n- [ ] <second action item>\n\nOnly include actions actually implied by the note. Do not return anything other than the todo list. \(filler)"),
        prompt("points-to-document", "Points to document", .replace, "Turn the points in triple quotes below into a quick document on the subject. Try to be as pithy and straightforward as possible. Bold key arguments. Use Markdown to cleanly format the output.\n\n\(quoted)\n\nDo not return anything other than the document. \(filler)"),
        prompt("continuation", "Write the next paragraph", .append, "The following text in triple quotes below has already been written:\n\n\(quoted)\n\nWrite the next paragraph, keeping the same voice and style. Stay on the same topic. Write at least 3 sentences. Do not repeat the existing text. \(filler)"),
        prompt("backlinks", "Decorate my writing with backlinks", .replace, "Decorate the text in triple quotes below with backlinks. Keep the original text, but surround each person name, company name, place, and project with double square brackets, so a person named Jerry becomes [[Jerry]]. If it starts with a capital letter, backlink it. Do not include actions or verbs.\n\n\(quoted)\n\nDo not return anything other than the decorated text. \(filler)"),
    ]

    private static let placeholder = try! NSRegularExpression(pattern: #"\{\{\s*selectedText\s*\}\}"#)

    /// `renderSelectionPrompt`: every `{{selectedText}}` is replaced by the
    /// selection, verbatim; a body without one gets the selection appended
    /// as fenced context.
    static func render(_ body: String, selection: String) -> String {
        let whole = NSRange(body.startIndex..., in: body)
        let matches = placeholder.matches(in: body, range: whole)
        guard !matches.isEmpty else {
            return "\(body)\n\nUse the following text in triple quotes as context for your response:\n\"\"\"\n\(selection)\n\"\"\""
        }
        var out = body as NSString
        for match in matches.reversed() { out = out.replacingCharacters(in: match.range, with: selection) as NSString }
        return out as String
    }

    /// The menu's order: the user's saved prompts, then the built-ins, filtered on the label.
    static func filtered(saved: [AIPrompt], query: String) -> [AIPrompt] {
        let all = saved + Self.all
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return needle.isEmpty ? all : all.filter { $0.label.lowercased().contains(needle) }
    }
}

/// Where an accepted result goes in the note, as a pure edit.
enum SelectionEdit {
    /// The range to change and what to put there: the selection replaced
    /// (its outer spaces kept), or the result below the selection's last line.
    static func edit(in text: String, range: NSRange, result: String, mode: AIPrompt.Mode) -> (range: NSRange, replacement: String) {
        let ns = text as NSString
        let answer = result.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .replace:
            let selected = ns.substring(with: range)
            let lead = String(selected.prefix { $0 == " " || $0 == "\t" })
            let trail = String(selected.reversed().prefix { $0 == " " || $0 == "\t" || $0 == "\n" }.reversed())
            return (range, lead + answer + trail)
        case .append:
            let line = ns.lineRange(for: NSRange(location: NSMaxRange(range), length: 0))
            var end = NSMaxRange(line)
            if end > line.location, ns.substring(with: NSRange(location: end - 1, length: 1)) == "\n" { end -= 1 }
            return (NSRange(location: end, length: 0), "\n\n" + answer)
        }
    }

    /// The selection where it is now: its range if the text there still
    /// matches, else its first occurrence; nil when it is gone.
    static func locate(_ selected: String, near range: NSRange, in text: String) -> NSRange? {
        let ns = text as NSString
        if NSMaxRange(range) <= ns.length, ns.substring(with: range) == selected { return range }
        let found = ns.range(of: selected)
        return found.location == NSNotFound ? nil : found
    }
}
