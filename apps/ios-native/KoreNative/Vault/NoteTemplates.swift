import Foundation

/// Note templates, as Kore's `lib/note-templates.ts`, `hooks/use-periodic-note-seed.ts`
/// and `markdown/template-placeholders.ts`: Markdown files under `templates/`,
/// inserted at the caret with `{{title}}`, `{{date}}`, `{{date:iso}}`, `{{time}}`
/// (and Obsidian's `{{date:YYYY-MM-DD}}`) expanded, their properties merged into
/// the note; and the daily and weekly templates a new period starts from.
enum NoteTemplates {
    /// What a template's placeholders expand against.
    struct Values {
        var title: String
        /// Today in the date format: `Tue, June 9th, 2026`.
        var date: String
        /// `YYYY-MM-DD`.
        var dateIso: String
        var time: String
        var now: Date
    }

    struct Entry: Identifiable, Equatable, Sendable {
        let path: String
        let title: String
        var id: String { path }
    }

    /// `templates/` and the formats a vault's Obsidian settings name.
    struct Layout: Sendable {
        var folder = "templates"
        var dailyTemplate = "templates/daily.md"
        var dateFormat: String?
        var timeFormat: String?

        static let weekly = "templates/weekly.md"

        static func load(root: URL) -> Layout {
            func clean(_ value: String?) -> String? {
                let text = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            }
            /// A note inside the vault, or nil.
            func note(_ value: String?) -> String? {
                guard let path = DailyLayout.normalize(value ?? ""), !path.isEmpty else { return nil }
                return path.hasSuffix(".md") ? path : path + ".md"
            }
            if let cloud = CloudLayout.load(root: root) {
                return Layout(folder: cloud.templates, dailyTemplate: note(cloud.dailyTemplate) ?? Layout().dailyTemplate,
                              dateFormat: clean(cloud.templateDateFormat), timeFormat: clean(cloud.templateTimeFormat))
            }
            let obsidian = ObsidianSettings(root: root)
            var layout = Layout()
            layout.folder = obsidian.templates ?? layout.folder
            layout.dateFormat = clean(obsidian.dateFormat)
            layout.timeFormat = clean(obsidian.timeFormat)
            layout.dailyTemplate = note(obsidian.daily?.template) ?? layout.dailyTemplate
            return layout
        }
    }

    // MARK: Listing and reading

    /// Every note in the templates folder, A to Z by title.
    /// The note is a template (under the templates folder): no About this note.
    static func isTemplate(_ path: String, in vault: Vault) -> Bool {
        path.hasPrefix(Layout.load(root: vault.root).folder + "/")
    }

    static func list(in vault: Vault) -> [Entry] {
        let layout = Layout.load(root: vault.root)
        let base = vault.url(for: layout.folder)
        guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        var found: [Entry] = []
        for case let url as URL in walker where url.pathExtension == "md" {
            let path = layout.folder + "/" + url.resolvingSymlinksInPath().path.dropFirst(base.resolvingSymlinksInPath().path.count + 1)
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            found.append(Entry(path: path, title: NoteText.summarize(text, path: path).title))
        }
        return found.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// The part of a template that is inserted: its Markdown without frontmatter.
    static func body(_ source: String) -> String { String(NoteText.splitFrontmatter(source).1) }

    /// The values for a note titled `title`, as `useTemplateValues` resolves them.
    static func values(title: String, root: URL, now: Date = .now) -> Values {
        let layout = Layout.load(root: root)
        return Values(
            title: title,
            date: layout.dateFormat.map { moment(now, $0) } ?? dayLabel(now),
            dateIso: isoDay(now),
            time: layout.timeFormat.map { moment(now, $0) } ?? DatePrefs.time(now),
            now: now
        )
    }

    /// `text` with the template at `path` inserted at `caret` (a UTF-16
    /// offset): its body expanded there, its properties merged into the note.
    /// Returns the new text and where the caret goes (after the insertion).
    static func inserting(_ source: String, into text: String, at caret: Int, values: Values) -> (text: String, caret: Int) {
        let insertion = expand(body(source), values)
        let ns = text as NSString
        let at = min(max(0, caret), ns.length)
        // The frontmatter merge changes the block above the caret.
        let merged = merging(ns.replacingCharacters(in: NSRange(location: at, length: 0), with: insertion), template: source, values: values)
        let shift = (merged as NSString).length - (ns.length + (insertion as NSString).length)
        return (merged, at + (insertion as NSString).length + shift)
    }

    // MARK: Placeholders

    private static let placeholder = try! NSRegularExpression(pattern: #"\{\{\s*(title|date|time)(?::([^{}]*?))?\s*\}\}"#, options: .caseInsensitive)

    /// Expands the known placeholders; anything else passes through.
    static func expand(_ body: String, _ values: Values) -> String {
        let ns = body as NSString
        var result = ""
        var last = 0
        for match in placeholder.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            last = NSMaxRange(match.range)
            let whole = ns.substring(with: match.range)
            let token = ns.substring(with: match.range(at: 1)).lowercased()
            let argument = match.range(at: 2).location == NSNotFound ? nil : ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
            switch token {
            case "title": result += argument == nil ? values.title : whole
            case "date":
                if argument == nil || argument == "" { result += values.date }
                else if argument?.lowercased() == "iso" { result += values.dateIso }
                else if let day = Self.day(values.dateIso), let argument { result += moment(day, argument) }
                else { result += whole }
            default:
                result += argument == nil || argument == "" ? values.time : moment(values.now, argument!)
            }
        }
        return result + ns.substring(from: last)
    }

    private static let momentToken = try! NSRegularExpression(pattern: #"\[([^\]]*)\]|YYYY|YY|MMMM|MMM|MM|M|DD|D|dddd|ddd|HH|H|hh|[hAa]|mm|ss"#)

    /// A local date-time in the moment tokens Obsidian templates use.
    static func moment(_ date: Date, _ format: String) -> String {
        let calendar = Calendar.current
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func pad(_ n: Int?) -> String { String(format: "%02d", n ?? 0) }
        func name(_ pattern: String) -> String {
            let f = DateFormatter()
            f.setLocalizedDateFormatFromTemplate(pattern)
            return f.string(from: date)
        }
        let hours12 = (c.hour ?? 0) % 12 == 0 ? 12 : (c.hour ?? 0) % 12
        let ns = format as NSString
        var result = ""
        var last = 0
        for match in momentToken.matches(in: format, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            last = NSMaxRange(match.range)
            let token = ns.substring(with: match.range)
            if match.range(at: 1).location != NSNotFound { result += ns.substring(with: match.range(at: 1)); continue }
            switch token {
            case "YYYY": result += String(format: "%04d", c.year ?? 0)
            case "YY": result += pad((c.year ?? 0) % 100)
            case "MMMM": result += name("MMMM")
            case "MMM": result += name("MMM")
            case "MM": result += pad(c.month)
            case "M": result += String(c.month ?? 0)
            case "DD": result += pad(c.day)
            case "D": result += String(c.day ?? 0)
            case "dddd": result += name("EEEE")
            case "ddd": result += name("EEE")
            case "HH": result += pad(c.hour)
            case "H": result += String(c.hour ?? 0)
            case "hh": result += pad(hours12)
            case "h": result += String(hours12)
            case "mm": result += pad(c.minute)
            case "ss": result += pad(c.second)
            case "A": result += (c.hour ?? 0) < 12 ? "AM" : "PM"
            case "a": result += (c.hour ?? 0) < 12 ? "am" : "pm"
            default: result += token
            }
        }
        return result + ns.substring(from: last)
    }

    static func isoDay(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static func day(_ iso: String) -> Date? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// `Tue, June 9th, 2026` in the date format setting, the daily subject.
    static func dayLabel(_ date: Date) -> String { DatePrefs.dayLabel(date) }

    // MARK: Frontmatter

    private static let neverCarried: Set<String> = ["title", "id", "tags"]

    /// Carries the template's properties into the note, as Obsidian's Templates
    /// plugin does and core's `mergeTemplateFrontmatter`: a key the note lacks
    /// or leaves empty takes the template's value, two lists merge (the note's
    /// items first), any other filled key keeps the note's value, `tags` go
    /// through the tag rules, `title` and `id` never travel.
    static func merging(_ note: String, template: String, values: Values) -> String {
        let incoming = NoteText.frontmatterValues(template)
        guard !incoming.isEmpty else { return note }
        var result = note
        for (key, value) in incoming where !neverCarried.contains(key) {
            let expanded = expanding(value, values)
            let existing = NoteText.frontmatterValues(result).first { $0.key == key }?.value
            switch (existing, expanded) {
            case (nil, _), (.string(""), _), (.list([]), _):
                result = NoteText.settingProperty(result, key: key, value: expanded)
            case let (.list(old), .list(new)):
                let extra = new.filter { !old.contains($0) }
                if !extra.isEmpty { result = NoteText.settingProperty(result, key: key, value: .list(old + extra)) }
            default: break
            }
        }
        for tag in incoming.first(where: { $0.key == "tags" })?.value.items ?? [] {
            result = NoteText.addingTag(result, tag: expand(tag, values)) ?? result
        }
        return result
    }

    private static func expanding(_ value: FrontmatterValue, _ values: Values) -> FrontmatterValue {
        switch value {
        case let .string(s): .string(expand(s, values))
        case let .list(items): .list(items.map { expand($0, values) })
        default: value
        }
    }
}
