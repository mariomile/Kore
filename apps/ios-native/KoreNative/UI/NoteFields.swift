import Foundation
import Observation

/// One property of a note as the page edits it: what it is called, the kind
/// of value it holds, and the value now. Typed fields come from the note's
/// tags (`tag_types` in the index); any other frontmatter key is a loose
/// field whose kind is read from its value, as Kore's `deriveCollectionPropertySchema`.
struct NoteField: Identifiable, Equatable {
    enum Kind: Equatable { case text, number, checkbox, date, select, multiselect, rating, relation, relations }

    let key: String
    let name: String
    let kind: Kind
    let options: [String]
    /// The tag a relation's picker is limited to.
    let target: String?
    var value: FrontmatterValue?
    var id: String { key }

    /// Keys the page keeps for itself (core's `RESERVED_FRONTMATTER_KEYS`).
    static let reserved: Set<String> = ["id", "title", "aliases", "private", "pinned", "gist", "ignoredContacts", "lore", "properties", "template", "cover", "cover_y", "icon", "kore", "koreCollection", "tags", "up"]

    private static let isoDate = try! NSRegularExpression(pattern: #"^\d{4}-\d{2}-\d{2}$"#)

    /// The fields of a note: what its typed tags declare, then the loose keys.
    static func fields(values: [(key: String, value: FrontmatterValue)], schemas: [TagSchema]) -> [NoteField] {
        let stored = Dictionary(values.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        var fields: [NoteField] = []
        for property in schemas.flatMap(\.properties) where !fields.contains(where: { $0.key == property.key }) {
            guard let kind = kind(of: property.type) else { continue }
            fields.append(NoteField(key: property.key, name: property.name, kind: kind, options: property.options, target: property.target, value: stored[property.key]))
        }
        for (key, value) in values where !reserved.contains(key) && !fields.contains(where: { $0.key == key }) {
            fields.append(NoteField(key: key, name: key, kind: inferred(value), options: [], target: nil, value: value))
        }
        return fields
    }

    private static func kind(of type: String) -> Kind? {
        switch type {
        case "text", "url", "email", "phone", "files": .text
        case "number": .number
        case "checkbox": .checkbox
        case "date": .date
        case "select", "status": .select
        case "multiselect": .multiselect
        case "rating": .rating
        case "relation", "person": .relation
        case "relations": .relations
        // Created, updated, formula, rollup and reverse are computed, never typed in.
        default: nil
        }
    }

    private static func inferred(_ value: FrontmatterValue) -> Kind {
        switch value {
        case .bool: return .checkbox
        case .number: return .number
        case let .list(items): return items.allSatisfy { $0.hasPrefix("[[") } && !items.isEmpty ? .relations : .multiselect
        case let .string(s):
            let range = NSRange(location: 0, length: (s as NSString).length)
            if isoDate.firstMatch(in: s, range: range) != nil { return .date }
            return s.hasPrefix("[[") && s.hasSuffix("]]") ? .relation : .text
        }
    }

    var isEmpty: Bool {
        guard let value else { return true }
        switch value {
        case let .string(s): return s.isEmpty
        case let .list(items): return items.isEmpty
        default: return false
        }
    }

    /// The value as a pill or a row shows it.
    var display: String {
        guard let value else { return "" }
        switch kind {
        case .rating:
            guard case let .number(n) = value, n >= 1, n <= 5 else { return value.text }
            return String(repeating: "★", count: Int(n)) + String(repeating: "☆", count: 5 - Int(n))
        case .relation, .relations: return value.items.map(Self.linkLabel).joined(separator: ", ")
        default: return value.text
        }
    }

    /// `[[Target|Alias]]` as the words it shows.
    static func linkLabel(_ raw: String) -> String {
        guard raw.hasPrefix("[["), raw.hasSuffix("]]") else { return raw }
        let inner = String(raw.dropFirst(2).dropLast(2))
        let parts = inner.split(separator: "|", maxSplits: 1)
        return String(parts.last ?? Substring(inner))
    }
}

/// Icon, cover and cover position from the frontmatter (`icon:`, `cover:`,
/// `cover_y:`), as core's `parseNoteAppearance`.
struct NoteAppearance: Equatable {
    var icon: String?
    var cover: String?
    var coverY: Double = 50

    init(values: [(key: String, value: FrontmatterValue)]) {
        func string(_ key: String) -> String? {
            guard let value = values.first(where: { $0.key == key })?.value else { return nil }
            let s = value.text.trimmingCharacters(in: .whitespaces)
            return s.isEmpty ? nil : s
        }
        icon = string("icon")
        cover = string("cover").map { raw in
            // `![[photo.png]]` and `[[photo.png]]` name the file.
            let unwrapped = raw.hasPrefix("!") ? String(raw.dropFirst()) : raw
            return unwrapped.hasPrefix("[[") && unwrapped.hasSuffix("]]") ? String(unwrapped.dropFirst(2).dropLast(2)) : unwrapped
        }
        if let y = string("cover_y").flatMap(Double.init), y.isFinite { coverY = min(100, max(0, y.rounded())) }
    }

    /// A glyph to draw as the icon: an emoji or a short word. The app's own
    /// `icon:name` symbols are not drawn on the phone.
    var glyph: String? {
        guard let icon, !icon.hasPrefix("icon:"), !icon.contains("/"), !icon.hasPrefix("http") else { return nil }
        return icon
    }
}

/// What the note menu and the header open over the page.
enum ChromeSheet: Identifiable, Equatable {
    /// The property list; a key pushes that field's editor at once.
    case properties(String?)
    case icon, cover

    var id: String {
        switch self {
        case let .properties(key): "properties-\(key ?? "")"
        case .icon: "icon"
        case .cover: "cover"
        }
    }
}

/// What the page's header and footer show, kept current by the editor as the
/// text changes, and the way back to the editor for every change they make.
@Observable
final class NoteChromeModel {
    var path = ""
    /// The note's title, to find the lines that link to it.
    var title = ""
    /// The frontmatter block as the text starts with it (`---`, keys, `---`).
    var head = "" {
        didSet {
            guard head != oldValue else { return }
            values = NoteText.frontmatterValues(head)
            reloadSchemas()
        }
    }
    private(set) var values: [(key: String, value: FrontmatterValue)] = []
    private(set) var schemas: [TagSchema] = []
    var backlinks: [Backlink]?

    @ObservationIgnored var vault: Vault?
    /// Opens a note on the stack the page is on.
    @ObservationIgnored var openNote: (NoteSummary) -> Void = { _ in }
    /// Opens the note a backlink comes from: a daily note shows in Daily at its date.
    @ObservationIgnored var openSource: (NoteSummary) -> Void = { _ in }
    /// Applies a change to the editor's text (nil leaves it as it is); the
    /// editor saves it like any typing.
    @ObservationIgnored var edit: (@escaping (String) -> String?) -> Void = { _ in }
    /// Opens a sheet over the page.
    @ObservationIgnored var present: (ChromeSheet) -> Void = { _ in }
    @ObservationIgnored private var loadedTags: [String]?

    var tags: [String] {
        (values.first { $0.key == "tags" }?.value.items ?? [])
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# \"'")) }
            .filter { !$0.isEmpty }
    }

    var fields: [NoteField] { NoteField.fields(values: values, schemas: schemas) }
    var appearance: NoteAppearance { NoteAppearance(values: values) }
    var isPrivate: Bool { NoteText.isPrivate(head) }
    /// The ISO week this note is the weekly note of.
    var week: IsoWeek? { IsoWeek(path: path) }

    /// The icon of a tag's type, when its definition has one.
    func icon(of tag: String) -> String? {
        schemas.first { $0.tag == tag }?.icon.flatMap { $0.hasPrefix("icon:") ? nil : $0 }
    }

    func set(_ key: String, _ value: FrontmatterValue?) {
        edit { NoteText.settingProperty($0, key: key, value: value) }
    }

    func togglePrivate() {
        let next: FrontmatterValue? = isPrivate ? nil : .bool(true)
        edit { NoteText.settingProperty($0, key: "private", value: next) }
    }

    /// Reads the schemas of the note's tags when the tags change.
    func reloadSchemas(force: Bool = false) {
        let tags = tags
        guard let vault, force || tags != loadedTags else { return }
        loadedTags = tags
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { vault.tagSchemas(for: tags) }.value
            guard let self, self.loadedTags == tags else { return }
            self.schemas = found
        }
    }
}
