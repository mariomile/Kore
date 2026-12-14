import Foundation

/// The editor's AI menu (packages/core/src/ai/selection-prompts.ts): the
/// user's saved prompts, then the built-in set, each run on the selection.
/// A body names the selection with `{{selectedText}}`; one without it gets
/// the selection appended as context. Saved prompts are kept per device.
struct AIPrompt: Codable, Identifiable, Hashable, Sendable {
    enum Mode: String, Codable, Sendable { case replace, append }
    var id: String
    var label: String
    var body: String
    var mode: Mode
}

enum AIPrompts {
    static let key = "chat.prompts"

    static var saved: [AIPrompt] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([AIPrompt].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// Saved first, then the built-ins, filtered on the label.
    static func all(matching query: String = "") -> [AIPrompt] {
        let list = saved + builtIn
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return needle.isEmpty ? list : list.filter { $0.label.lowercased().contains(needle) }
    }

    /// Saved prompts that stand on their own, offered as chat starters.
    static var chatStarters: [AIPrompt] { saved.filter { $0.body.range(of: placeholder, options: .regularExpression) == nil } }

    static let placeholder = #"\{\{\s*selectedText\s*\}\}"#

    static func render(_ body: String, selection: String) -> String {
        guard body.range(of: placeholder, options: .regularExpression) != nil else {
            return body + "\n\nUse the following text in triple quotes as context for your response:\n\"\"\"\n" + selection + "\n\"\"\""
        }
        let regex = try? NSRegularExpression(pattern: placeholder)
        return regex?.stringByReplacingMatches(in: body, range: NSRange(body.startIndex..., in: body),
                                               withTemplate: NSRegularExpression.escapedTemplate(for: selection)) ?? body
    }

    /// The brief a selection run gets: the text it returns goes into the note as is.
    static let system = "You transform text in the user's notes. Return only the requested text, in Markdown, with no preamble and no quotes around it. Do not use any tools."

    static let builtIn: [AIPrompt] = [
        AIPrompt(id: "built-in:fix-grammar", label: "Fix spelling and grammar", body: #"""
Correct the text in triple quotes below into standard English and fix the grammar. Make your best effort; change nothing that is already correct.

"""
{{selectedText}}
"""

Do not return anything other than the corrected text. Do not wrap the response in quotes. Do not translate the text. Preserve the original Markdown formatting, including [[wikilinks]] and #tags.
"""#, mode: .replace),
        AIPrompt(id: "built-in:copy-editor", label: "Act as a copy editor", body: #"""
Act as a copy editor. Go through the text in triple quotes below. Edit it for spelling mistakes, grammar issues, punctuation, and generally for readability and flow. Format the text into appropriately sized paragraphs. Make your best effort.

"""
{{selectedText}}
"""

Return only the edited text. If in doubt, or you can't make edits, just return the original text. Do not wrap the response in quotes. Do not translate the text. Preserve the original Markdown formatting, including [[wikilinks]] and #tags.
"""#, mode: .replace),
        AIPrompt(id: "built-in:rephrase", label: "Rephrase my writing", body: #"""
Rewrite the text in triple quotes below in your own words. Rephrase the text, keeping the meaning.

"""
{{selectedText}}
"""

Do not return anything other than the rephrased text. Do not wrap the response in quotes. Do not translate the text. Preserve the original Markdown formatting, including [[wikilinks]] and #tags.
"""#, mode: .replace),
        AIPrompt(id: "built-in:simplify", label: "Simplify and condense my writing", body: #"""
The following text in triple quotes below has already been written:

"""
{{selectedText}}
"""

Simplify and condense the writing. Do not return anything other than the simplified writing. Do not wrap the response in quotes. Do not translate the text. Preserve the original Markdown formatting, including [[wikilinks]] and #tags.
"""#, mode: .replace),
        AIPrompt(id: "built-in:format-paragraphs", label: "Format paragraphs", body: #"""
Format the text in triple quotes below into paragraphs.

"""
{{selectedText}}
"""

Do not return anything other than the formatted text. Do not wrap the response in quotes. Do not translate the text. Preserve the original Markdown formatting, including [[wikilinks]] and #tags.
"""#, mode: .replace),
        AIPrompt(id: "built-in:short-summary", label: "Write a short summary", body: #"""
Summarize the text in triple quotes below but keep it concise. Summarize using plain and simple language and keep the same tense.

"""
{{selectedText}}
"""

Do not return anything other than the summary. Do not wrap the response in quotes. Do not translate the text. Preserve the original Markdown formatting, including [[wikilinks]] and #tags.
"""#, mode: .append),
        AIPrompt(id: "built-in:takeaways", label: "List key takeaways", body: #"""
My notes are below in triple quotes:

"""
{{selectedText}}
"""

Write a Markdown list (using dashes) of key takeaways from my notes. Write at least 3 items. Do not return anything other than the list. Do not wrap the response in quotes. Do not translate the text. Preserve the original Markdown formatting, including [[wikilinks]] and #tags.
"""#, mode: .append),
        AIPrompt(id: "built-in:action-items", label: "List action items", body: #"""
My note is below in triple quotes:

"""
{{selectedText}}
"""

Write a todo list of action items from my note using the following format:

- [ ] <first action item>
- [ ] <second action item>

Only include actions actually implied by the note. Do not return anything other than the todo list. Do not wrap the response in quotes. Do not translate the text. Preserve the original Markdown formatting, including [[wikilinks]] and #tags.
"""#, mode: .append),
        AIPrompt(id: "built-in:points-to-document", label: "Points to document", body: #"""
Turn the points in triple quotes below into a quick document on the subject. Try to be as pithy and straightforward as possible. Bold key arguments. Use Markdown to cleanly format the output.

"""
{{selectedText}}
"""

Do not return anything other than the document. Do not wrap the response in quotes. Do not translate the text. Preserve the original Markdown formatting, including [[wikilinks]] and #tags.
"""#, mode: .replace),
        AIPrompt(id: "built-in:continuation", label: "Write the next paragraph", body: #"""
The following text in triple quotes below has already been written:

"""
{{selectedText}}
"""

Write the next paragraph, keeping the same voice and style. Stay on the same topic. Write at least 3 sentences. Do not repeat the existing text. Do not wrap the response in quotes. Do not translate the text. Preserve the original Markdown formatting, including [[wikilinks]] and #tags.
"""#, mode: .append),
        AIPrompt(id: "built-in:backlinks", label: "Decorate my writing with backlinks", body: #"""
Decorate the text in triple quotes below with backlinks. Keep the original text, but surround each person name, company name, place, and project with double square brackets — so a person named Jerry becomes [[Jerry]]. If it starts with a capital letter, backlink it. Do not include actions or verbs.

"""
{{selectedText}}
"""

Do not return anything other than the decorated text. Do not wrap the response in quotes. Do not translate the text. Preserve the original Markdown formatting, including [[wikilinks]] and #tags.
"""#, mode: .replace),
    ]
}
