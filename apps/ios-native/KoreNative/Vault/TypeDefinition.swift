import Foundation

// A type's definition note (`tags/<key>.md`), as Tauri's type editor reads and
// writes it (components/tags/tag-config-*, lib/tags/tag-type-write.ts):
//
// - The marker is `kore: tag` (an old `lore:` is dropped on save).
// - `properties:` is a list of maps, keys written in core's order: name, key,
//   type, options, target, rollup, reverse, formula, default. Each extra only
//   for its kind and only when set.
// - Only the managed keys change: the rest of the frontmatter and the body
//   stay as they were. A missing note is created; a note without the marker
//   gets it (the editor says so first); a note whose frontmatter never closes
//   is refused, never rewritten.

/// One property of a type, as the editor holds it.
struct TypeProperty: Equatable, Identifiable {
    var id = UUID()
    var name: String
    var key: String
    var type: String
    var options: [String] = []
    /// `colors:`, a palette name per option (`{ Active: green }`), kept as
    /// Tauri wrote it so a save from Native never drops it.
    var colors: [String: String] = [:]
    /// relation, relations, person: the folded tag key, empty for any note.
    var target = ""
    /// reverse: the type and the property on it that points here.
    var reverseTag = ""
    var reverseProperty = ""
    /// rollup: a relation here, a property there, and how to fold it.
    var rollupRelation = ""
    var rollupProperty = ""
    var rollupAggregation = "count"
    /// formula: the expression.
    var formula = ""
    /// `default:` as written, kept as is.
    var defaultValue: String?
    /// The key as the definition had it: renaming it is noted on save.
    var storedKey: String?
    /// Each option's text as the definition had it (nil: added here), in
    /// step with `options`: a changed text is a rename the save carries to
    /// the notes (Tauri's OptionDraft.original).
    var storedOptions: [String?] = []
    /// Stored options deleted while notes still use them (Tauri's
    /// OptionDraft.removal): each waits, struck through, for where its
    /// notes' values go on save, and can be put back.
    var removedOptions: [RemovedOption] = []

    static func == (a: Self, b: Self) -> Bool {
        a.name == b.name && a.key == b.key && a.type == b.type && a.options == b.options && a.colors == b.colors && a.target == b.target
            && a.reverseTag == b.reverseTag && a.reverseProperty == b.reverseProperty && a.rollupRelation == b.rollupRelation
            && a.rollupProperty == b.rollupProperty && a.rollupAggregation == b.rollupAggregation && a.formula == b.formula
            && a.defaultValue == b.defaultValue && a.removedOptions == b.removedOptions
    }

    var hasOptions: Bool { ["select", "multiselect", "status"].contains(type) }
    var hasTarget: Bool { ["relation", "relations", "person"].contains(type) }

    /// The stored text of option `i`, nil for one added in the editor.
    func storedOption(_ i: Int) -> String? { storedOptions.indices.contains(i) ? storedOptions[i] : nil }

    private mutating func alignStoredOptions() {
        if storedOptions.count < options.count { storedOptions += Array(repeating: nil, count: options.count - storedOptions.count) }
        if storedOptions.count > options.count { storedOptions.removeLast(storedOptions.count - options.count) }
    }

    /// Option edits that keep each option's stored text beside it.
    mutating func renameOption(at i: Int, to text: String) {
        guard options.indices.contains(i) else { return }
        alignStoredOptions()
        // An option added here carries its colour under its text: it follows.
        let before = options[i].trimmingCharacters(in: .whitespaces), after = text.trimmingCharacters(in: .whitespaces)
        if storedOptions[i] == nil, before != after, let color = colors[before], !options.indices.contains(where: { $0 != i && options[$0].trimmingCharacters(in: .whitespaces) == before }) {
            colors[before] = nil
            if !after.isEmpty { colors[after] = color }
        }
        options[i] = text
    }

    mutating func removeOption(at i: Int) {
        guard options.indices.contains(i) else { return }
        alignStoredOptions()
        options.remove(at: i)
        storedOptions.remove(at: i)
    }

    mutating func moveOptions(fromOffsets source: IndexSet, toOffset destination: Int) {
        alignStoredOptions()
        var pairs = Array(zip(options, storedOptions))
        pairs.relocate(fromOffsets: source, toOffset: destination)
        options = pairs.map(\.0)
        storedOptions = pairs.map(\.1)
    }

    mutating func addOption(_ text: String) {
        alignStoredOptions()
        options.append(text)
        storedOptions.append(nil)
    }

    // MARK: Colours (select-colors.ts, OptionDraft.color)

    /// The colour key of option `i`: its stored text, else its text now.
    private func colorKey(_ i: Int) -> String { storedOption(i) ?? options[i].trimmingCharacters(in: .whitespaces) }

    /// The palette colour picked for option `i`, nil for the hashed one.
    func color(at i: Int) -> OptionColor? {
        guard options.indices.contains(i) else { return nil }
        return colors[colorKey(i)].flatMap(OptionColor.init(rawValue:))
    }

    /// Paints option `i` (nil: back to Automatic, the hashed colour).
    mutating func setColor(_ color: OptionColor?, at i: Int) {
        guard options.indices.contains(i) else { return }
        alignStoredOptions()
        colors[colorKey(i)] = color?.rawValue
    }

    // MARK: Deleting an option (removeOption, RemovedOptionRow)

    /// How a moving option names its target: the target's stored text, or
    /// for one added here its text when picked. Survives a reorder and a
    /// rename of a stored target (Tauri keys it by row id).
    func optionRef(_ i: Int) -> String { colorKey(i) }

    /// The kept option a reference names now, trimmed; nil when it is gone
    /// or nameless (Tauri's removalTarget).
    func optionNamed(by ref: String) -> String? {
        guard let i = options.indices.first(where: { storedOption($0) == ref })
                ?? options.indices.first(where: { storedOption($0) == nil && options[$0].trimmingCharacters(in: .whitespaces) == ref }) else { return nil }
        let name = options[i].trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// Deletes option `i`. A stored option some note uses (`inUse`) waits,
    /// struck through, for its notes' fate; any other just leaves. Whatever
    /// was moving into it falls back to "remove".
    mutating func deleteOption(at i: Int, inUse: Bool) {
        guard options.indices.contains(i) else { return }
        alignStoredOptions()
        let ref = optionRef(i)
        for r in removedOptions.indices where removedOptions[r].moveTo == ref { removedOptions[r].moveTo = nil }
        if inUse, let original = storedOptions[i] {
            removedOptions.append(RemovedOption(original: original, index: i))
        }
        removeOption(at: i)
    }

    /// Where a deleted option's notes go: `ref` names a kept option, nil
    /// takes the value off them.
    mutating func moveRemoved(_ original: String, to ref: String?) {
        guard let r = removedOptions.firstIndex(where: { $0.original == original }) else { return }
        removedOptions[r].moveTo = ref
    }

    /// Undo: the deleted option back where it was, with its stored text.
    mutating func restoreOption(_ original: String) {
        guard let r = removedOptions.firstIndex(where: { $0.original == original }) else { return }
        alignStoredOptions()
        let at = min(removedOptions[r].index, options.count)
        options.insert(original, at: at)
        storedOptions.insert(original, at: at)
        removedOptions.remove(at: r)
    }

    /// What a save does to the notes' option values (draftOptionChanges):
    /// renamed and merged options, then deleted ones, which move to the
    /// picked option or come off the notes (`to: nil`) unless the list still
    /// offers their text.
    var optionChanges: [OptionRename] {
        let kept = keptOptions
        var changes = optionRenames.map { OptionRename(from: $0.from, to: $0.to) }
        for removed in removedOptions {
            let to = removed.moveTo.flatMap(optionNamed(by:))
            if to != nil || !kept.contains(removed.original) { changes.append(OptionRename(from: removed.original, to: to)) }
        }
        return changes
    }

    /// Stored options whose text changed, old to new (Tauri's
    /// draftOptionChanges for renames and merges). Deleted options are in
    /// `optionChanges`.
    var optionRenames: [(from: String, to: String)] {
        options.indices.compactMap { i in
            guard let from = storedOption(i) else { return nil }
            let to = options[i].trimmingCharacters(in: .whitespaces)
            return to.isEmpty || to == from ? nil : (from, to)
        }
    }

    /// The option texts the definition stores: trimmed, blanks and repeats
    /// dropped (Tauri's draftOptionNames).
    var keptOptions: [String] {
        var names: [String] = []
        for option in options {
            let name = option.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !names.contains(name) { names.append(name) }
        }
        return names
    }

    /// Each kept option's colour: the one its stored text had, so a rename
    /// keeps it.
    var keptColors: [(option: String, color: String)] {
        var out: [(option: String, color: String)] = []
        for (i, option) in options.enumerated() {
            let name = option.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !out.contains(where: { $0.option == name }) else { continue }
            // A colour name outside the palette reads as none (optionDraftsFrom).
            if let color = storedOption(i).flatMap({ colors[$0] }) ?? colors[name], OptionColor(rawValue: color) != nil { out.append((name, color)) }
        }
        return out
    }

    /// `default:` after the option renames: a fixed starting value follows
    /// its option (Tauri's optionsPatch).
    /// Followed past a delete too: the option its notes move to. Then only a
    /// value the type can hold is kept (draftStartingValue, startingValueOf).
    var keptDefault: String? {
        guard var d = defaultValue?.trimmingCharacters(in: .whitespaces), !d.isEmpty else { return nil }
        if hasOptions {
            if let i = options.indices.first(where: { storedOption($0) == d }) {
                let renamed = options[i].trimmingCharacters(in: .whitespaces)
                if !renamed.isEmpty { d = renamed }
            } else if let removed = removedOptions.first(where: { $0.original == d }), let to = removed.moveTo.flatMap(optionNamed(by:)) {
                d = to
            }
        }
        return StartingValue.stored(d, type: type, options: keptOptions)
    }
}

/// A stored option deleted while notes use it, until Save or Undo.
struct RemovedOption: Equatable {
    /// Its stored text: the value its notes hold.
    var original: String
    /// Where it sat, for Undo.
    var index: Int
    /// The kept option its notes move to (an `optionRef`), nil to take the
    /// value off them.
    var moveTo: String? = nil
}

/// A field's starting value (core starting-values.ts, Plan 33 B4): what a
/// note gets in it when it joins the type through Kore.
enum StartingValue {
    enum Kind: String, CaseIterable { case none, today, now, nextNumber = "next-number", fixed }

    /// startingValueKinds: the kinds a field of `type` can take.
    static func kinds(_ type: String) -> [Kind] {
        switch type {
        case "date": [.today, .fixed]
        case "text": [.today, .now, .fixed]
        case "number": [.nextNumber, .fixed]
        case "rating", "checkbox", "select", "multiselect", "status", "url", "email", "phone": [.fixed]
        default: []
        }
    }

    /// The kind a stored `default` names (startingValueKind).
    static func kind(_ value: String?) -> Kind {
        guard let value else { return .none }
        return Kind(rawValue: value).flatMap { [.today, .now, .nextNumber].contains($0) ? $0 : nil } ?? .fixed
    }

    /// The editor's labels (starting-value-field.tsx KIND_LABELS).
    static func label(_ kind: Kind) -> String {
        switch kind {
        case .none: "None"
        case .today: "Today"
        case .now: "Now (day and time)"
        case .nextNumber: "Next number"
        case .fixed: "Fixed value"
        }
    }

    /// `declared` as the definition stores it, or nil when the type can't
    /// hold it (startingValueOf): an option field takes one of its options,
    /// a number a finite number, a checkbox true or false, a date a
    /// YYYY-MM-DD day; a keyword only where its kind is offered.
    static func stored(_ declared: String, type: String, options: [String]) -> String? {
        // A created field always starts as today: what it declares is kept as written.
        if type == "created" { return declared }
        if ["select", "multiselect", "status"].contains(type) { return options.contains(declared) ? declared : nil }
        let kind = kind(declared)
        guard kinds(type).contains(kind) else { return nil }
        guard kind == .fixed else { return declared }
        switch type {
        case "number", "rating":
            guard let n = Double(declared), n.isFinite else { return nil }
            // As JavaScript prints the number it holds (`3.50` is 3.5).
            return n.rounded() == n && abs(n) < 1e15 ? String(Int(n)) : String(n)
        case "checkbox": return ["true", "false"].contains(declared) ? declared : nil
        case "date": return declared.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil ? declared : nil
        default: return declared
        }
    }
}

enum TypeKinds {
    /// Core's labels (tag-config-drafts.ts PROPERTY_TYPE_LABELS).
    static let labels: [String: String] = [
        "text": "Text", "number": "Number", "checkbox": "Checkbox", "date": "Date", "created": "Created", "updated": "Updated",
        "select": "Select", "multiselect": "Multi-select", "url": "URL", "relation": "Relation", "relations": "Multi-relation",
        "person": "Person", "status": "Status", "files": "Files", "email": "Email", "phone": "Phone", "rating": "Rating",
        "formula": "Formula", "rollup": "Rollup", "reverse": "Reverse relation",
    ]
    /// The grid's first page (QUICK_PROPERTY_TYPES), then "More types".
    static let quick = ["text", "number", "checkbox", "date", "select", "multiselect", "status", "url", "email", "phone", "rating", "files", "relation", "relations", "person"]
    static let more = ["created", "updated", "formula", "rollup", "reverse"]
    /// What "Add a property" offers on a note of a type.
    static let onTypedNote = ["text", "number", "checkbox", "date", "select", "multiselect", "status", "relation", "relations", "url", "email", "rating"]
    static let aggregations = ["count", "empty", "original", "unique", "sum", "average", "min", "max"]

    static func label(_ type: String) -> String { labels[type] ?? type.capitalized }

    static func icon(_ type: String) -> String {
        switch type {
        case "number", "rating": "Hash"
        case "checkbox": "CheckCircle"
        case "date", "created", "updated": "Calendar"
        case "select", "multiselect", "status": "List"
        case "url": "Link"
        case "relation", "relations", "reverse", "person": "WikiLink"
        case "files": "Paperclip"
        default: "Note"
        }
    }
}

/// What the editor opens: the definition's own properties (not those
/// carried over from `extends:`), and whether saving converts a plain note.
struct TypeDefinition: Equatable {
    var tag: String
    var properties: [TypeProperty]
    /// A note at the path without the marker: saving makes it the definition.
    var needsConversion = false
    /// No note at the path yet: saving creates it.
    var isNew = false
    /// `icon:` as stored: an emoji, or `icon:<name>`; nil for none.
    var icon: String?
    /// `extends:`, the tags this one builds on (folded keys, in order).
    var parents: [String] = []
    /// `template:`, the template path a new note of the type starts from.
    var template: String?
    /// `folder:` as stored (may end in `/{title}`): where its new notes are born.
    var folder: String?
    /// `views:`, the type's saved views in tab order; none while its page shows the live one.
    var views: [SavedView] = []
    /// `views` as read: a save writes them only when they changed here, so
    /// a view made meanwhile on the other device stays.
    var storedViews: [SavedView] = []

    var path: String { "tags/" + NoteType.fold(tag) + ".md" }
}

enum TypeDefinitionError: Error, Equatable {
    /// The frontmatter opens and never closes: nothing is written.
    case brokenFrontmatter
}

extension TypeDefinition {
    static let keyPattern = try! NSRegularExpression(pattern: #"^[\p{L}\p{N}][\p{L}\p{N}_-]*$"#)

    /// Why a property cannot be saved, or nil.
    static func problem(_ property: TypeProperty, among all: [TypeProperty]) -> String? {
        if property.name.trimmingCharacters(in: .whitespaces).isEmpty { return "Needs a name" }
        let key = property.key
        if key.isEmpty || keyPattern.firstMatch(in: key, range: NSRange(key.startIndex..., in: key)) == nil { return "Key not valid" }
        if NoteField.reserved.contains(key) { return "Key is reserved" }
        if all.filter({ $0.key == key }).count > 1 { return "Key used twice" }
        return nil
    }

    var isValid: Bool { properties.allSatisfy { Self.problem($0, among: properties) == nil } }

    /// Reads the definition of `tag` from `text`, the note at its path (nil:
    /// no note yet).
    static func read(tag: String, text: String?) -> TypeDefinition {
        guard let text else { return TypeDefinition(tag: tag, properties: [], isNew: true) }
        let yaml = NoteText.splitFrontmatter(text.replacingOccurrences(of: "\r\n", with: "\n")).0
        let map = yaml.map(TypeYAML.parse) ?? [:]
        let marker = (map["kore"] as? String) ?? (map["lore"] as? String)
        let views = TypeViews.parse(map["views"])
        return TypeDefinition(tag: tag, properties: properties(map["properties"]), needsConversion: marker != "tag", icon: storedIcon(map), parents: storedParents(map),
                              template: storedString(map, "template"), folder: storedFolder(map),
                              views: views, storedViews: views)
    }

    /// A string key as core's tag-type schema reads it: a non-empty string, else none.
    static func storedString(_ map: [String: Any], _ key: String) -> String? {
        (map[key] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }

    /// `folder:` as core's parseTypeFolder reads it (a bad path reads as none).
    static func storedFolder(_ map: [String: Any]) -> String? {
        (map["folder"] as? String).flatMap(Vault.typeFolder)
    }

    static func storedIcon(_ map: [String: Any]) -> String? {
        (map["icon"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// An `extends:` value as core's parseTagExtends reads it: one tag or a
    /// list, `#` dropped, folded, no repeats.
    static func storedParents(_ map: [String: Any]) -> [String] {
        let raw: [Any] = (map["extends"] as? [Any]) ?? (map["extends"] as? String).map { [$0] } ?? []
        var parents: [String] = []
        for entry in raw.compactMap({ $0 as? String }) {
            let name = NoteType.fold(entry.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "^#", with: "", options: .regularExpression))
            if !name.isEmpty, !parents.contains(name) { parents.append(name) }
        }
        return parents
    }

    /// The tags `own` may build on: typed tags that are not itself and do
    /// not build on it, directly or further up (that would close a loop).
    /// `builds` maps a tag to the tags it builds on.
    static func parentCandidates(own: String, types: [String], builds: [String: [String]]) -> [String] {
        func buildsOnOwn(_ key: String, seen: Set<String>) -> Bool {
            guard !seen.contains(key) else { return false }
            return (builds[key] ?? []).contains { $0 == own || buildsOnOwn($0, seen: seen.union([key])) }
        }
        return types.filter { $0 != own && !buildsOnOwn($0, seen: []) }
    }

    static func properties(_ value: Any?) -> [TypeProperty] {
        ((value as? [Any]) ?? []).compactMap { item in
            guard let map = item as? [String: Any], let key = string(map["key"]), let type = string(map["type"]) else { return nil }
            var p = TypeProperty(name: string(map["name"]) ?? key, key: key, type: type, storedKey: key)
            p.options = (map["options"] as? [Any])?.compactMap(string) ?? []
            p.storedOptions = p.options
            p.colors = ((map["colors"] as? [String: Any]) ?? [:]).compactMapValues(string)
            p.target = NoteType.fold(string(map["target"]) ?? "")
            if let r = map["reverse"] as? [String: Any] {
                p.reverseTag = NoteType.fold(string(r["tag"]) ?? "")
                p.reverseProperty = string(r["property"]) ?? ""
            }
            if let r = map["rollup"] as? [String: Any] {
                p.rollupRelation = string(r["relation"]) ?? ""
                p.rollupProperty = string(r["property"]) ?? ""
                p.rollupAggregation = string(r["aggregation"]) ?? "count"
            }
            if let f = map["formula"] as? [String: Any] { p.formula = string(f["expression"]) ?? "" }
            p.defaultValue = string(map["default"])
            return p
        }
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let s as String: s
        case let n as Double: n.rounded() == n && abs(n) < 1e15 ? String(Int(n)) : String(n)
        case let b as Bool: b ? "true" : "false"
        default: nil
        }
    }

    /// A scalar as core's YAML writer spells it: plain unless it would read
    /// as something else. `yes`, `no`, `on` and `off` stay plain (YAML 1.2).
    static func scalar(_ s: String) -> String {
        ["yes", "no", "on", "off"].contains(s.lowercased()) ? s : NoteText.quoted(s)
    }

    /// One property's lines, as core's writer lays them out (yaml's block
    /// style, item at indent 2): name, key, type, then each extra only for its
    /// kind and only when set (schemaFromDrafts, frontmatterPatchToYaml).
    static func lines(for p: TypeProperty) -> [String] {
        let q = scalar
        // Inside `{...}` a comma or bracket ends the value.
        func f(_ s: String) -> String {
            let plain = NoteText.quoted(s)
            guard plain == s, s.rangeOfCharacter(from: CharacterSet(charactersIn: ",[]{}\"'")) == nil else {
                return "'" + s.replacingOccurrences(of: "'", with: "''") + "'"
            }
            return s
        }
        var lines = ["  - name: " + q(p.name.trimmingCharacters(in: .whitespaces)), "    key: " + q(p.key), "    type: " + p.type]
        let options = p.hasOptions ? p.keptOptions : []
        if !options.isEmpty { lines += ["    options:"] + options.map { "      - " + q($0) } }
        // Colors follow the options, in their order; one for an option that is gone is dropped.
        let colored = p.hasOptions ? p.keptColors : []
        if !colored.isEmpty {
            lines.append("    colors: { " + colored.map { f($0.option) + ": " + f($0.color) }.joined(separator: ", ") + " }")
        }
        let target = p.target.trimmingCharacters(in: .whitespaces)
        if p.hasTarget, !target.isEmpty { lines.append("    target: " + q(target)) }
        let relation = p.rollupRelation.trimmingCharacters(in: .whitespaces), via = p.rollupProperty.trimmingCharacters(in: .whitespaces)
        if p.type == "rollup", !relation.isEmpty, !via.isEmpty {
            lines += ["    rollup:", "      relation: " + q(relation), "      property: " + q(via), "      aggregation: " + q(p.rollupAggregation)]
        }
        let of = p.reverseTag.trimmingCharacters(in: .whitespaces), back = p.reverseProperty.trimmingCharacters(in: .whitespaces)
        if p.type == "reverse", !of.isEmpty, !back.isEmpty {
            lines += ["    reverse:", "      tag: " + q(of), "      property: " + q(back)]
        }
        let expression = p.formula.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.type == "formula", !expression.isEmpty { lines += ["    formula:", "      expression: " + q(expression)] }
        if let d = p.keptDefault, !d.isEmpty {
            // A fixed starting value is stored as its type holds it (`3`, `true`).
            let typed = (["number", "rating"].contains(p.type) && Double(d) != nil) || (p.type == "checkbox" && ["true", "false"].contains(d))
            lines.append("    default: " + (typed ? d : q(d)))
        }
        return lines
    }

    /// The `properties:` block, as core writes it.
    func propertiesBlock() -> [String] {
        properties.isEmpty ? ["properties: []"] : ["properties:"] + properties.flatMap(Self.lines(for:))
    }

    /// The keys of a property item core's writer owns; any other key on an
    /// item is the user's and rides along when the item is rewritten.
    static let managedItemKeys: Set<String> = ["name", "key", "type", "options", "colors", "target", "rollup", "reverse", "formula", "default"]

    /// The `properties:` block over `old` (its lines, `properties:` first):
    /// an item that did not change keeps its lines byte for byte, a changed
    /// one is written as core writes it and keeps its unknown keys, new ones
    /// are added, removed ones go. An item that can't be read as a property
    /// stays as written, after the one it followed.
    func propertiesBlock(over old: [String]) -> [String] {
        let header = old.first ?? "properties:"
        let rest = Array(old.dropFirst())
        guard header.trimmingCharacters(in: .whitespaces) == "properties:",
              let indent = rest.first(where: { Self.isItemStart($0) }).map({ $0.prefix { $0 == " " }.count }) else { return propertiesBlock() }
        // Split into items: each from its `- ` line to the next one.
        var lead: [String] = []
        var items: [[String]] = []
        for line in rest {
            if Self.isItemStart(line), line.prefix(while: { $0 == " " }).count == indent { items.append([line]) }
            else if items.isEmpty { lead.append(line) }
            else { items[items.count - 1].append(line) }
        }
        let parsed = items.map { Self.properties(TypeYAML.parse("properties:\n" + $0.joined(separator: "\n"))["properties"]).first }
        let unread = parsed.indices.filter { parsed[$0] == nil }
        var used = Set<Int>()
        var out = properties.isEmpty && unread.isEmpty ? ["properties: []"] : [header] + lead
        /// The unread items right after `index`, until the next readable one.
        func keepUnread(after index: Int) {
            for next in (index + 1)..<max(index + 1, items.count) {
                guard parsed[next] == nil else { return }
                used.insert(next)
                out += items[next]
            }
        }
        keepUnread(after: -1)
        for p in properties {
            let match = p.storedKey.flatMap { key in parsed.indices.first { !used.contains($0) && parsed[$0]?.key == key } }
            if let match { used.insert(match) }
            if let match, parsed[match] == p {
                out += items[match]
                keepUnread(after: match)
                continue
            }
            let shift = indent - 2
            out += Self.lines(for: p).map { shift >= 0 ? String(repeating: " ", count: shift) + $0 : String($0.dropFirst(-shift)) }
            if let match {
                out += Self.unknownKeys(items[match], indent: indent)
                keepUnread(after: match)
            }
        }
        return out + unread.filter { !used.contains($0) }.flatMap { items[$0] }
    }

    private static func isItemStart(_ line: String) -> Bool {
        let trimmed = line.drop { $0 == " " }
        return trimmed.hasPrefix("- ") || trimmed == "-"
    }

    /// The lines of an item's keys core's writer does not own, at the
    /// item's inner indent.
    private static func unknownKeys(_ item: [String], indent: Int) -> [String] {
        let inner = indent + 2
        var entries: [(key: String, lines: [String])] = []
        for (i, raw) in item.enumerated() {
            var line = raw
            // The first key sits after the dash.
            if i == 0 { line = String(repeating: " ", count: inner) + line.dropFirst(indent + 2) }
            let depth = line.prefix { $0 == " " }.count
            let content = String(line.dropFirst(depth))
            if depth == inner, !content.hasPrefix("#"), let colon = TypeYAML.keyColon(content) {
                entries.append((TypeYAML.unquote(content[..<colon].trimmingCharacters(in: .whitespaces)), [line]))
            } else if !entries.isEmpty {
                entries[entries.count - 1].lines.append(line)
            }
        }
        return entries.filter { !managedItemKeys.contains($0.key) }.flatMap(\.lines)
    }

    /// `text` with this definition written in: the marker set, `lore:` gone,
    /// `properties:` updated item by item; every other byte kept. Saving an
    /// unchanged definition gives back `text` as it was. Nil text: a new note,
    /// as core seeds one.
    func written(over text: String?) throws -> String {
        let original = text ?? ""
        let crlf = original.contains("\r\n")
        let text = crlf ? original.replacingOccurrences(of: "\r\n", with: "\n") : original
        if text.hasPrefix("---\n"), NoteText.splitFrontmatter(text).0 == nil {
            throw TypeDefinitionError.brokenFrontmatter
        }
        let (yaml, body) = NoteText.splitFrontmatter(text)
        let before = yaml.map { $0.components(separatedBy: "\n") } ?? []
        var lines = before
        let stored = yaml.map(TypeYAML.parse) ?? [:]
        if (stored["kore"] as? String) != "tag" || stored["lore"] != nil {
            Self.replace(&lines, key: "lore", with: nil)
            Self.replace(&lines, key: "kore", with: ["kore: tag"], first: true)
        }
        if let range = NoteText.frontmatterBlock(lines, key: "properties") {
            if Self.properties(stored["properties"]) != properties {
                lines.replaceSubrange(range, with: propertiesBlock(over: Array(lines[range])))
            }
        } else {
            lines += propertiesBlock()
        }
        // Template, folder, icon and parents are touched only when they
        // changed, so a type's own spelling of them (quoted or not, a block
        // list) is left alone. A new key lands in core's patch order.
        if Self.storedString(stored, "template") != template {
            Self.replace(&lines, key: "template", with: template.map { ["template: " + Self.scalar($0)] })
        }
        if Self.storedFolder(stored) != folder {
            Self.replace(&lines, key: "folder", with: folder.map { ["folder: " + Self.scalar($0)] })
        }
        if Self.storedIcon(stored) != icon {
            Self.replace(&lines, key: "icon", with: icon.map { ["icon: " + NoteText.quoted($0)] })
        }
        if Self.storedParents(stored) != parents {
            Self.replace(&lines, key: "extends", with: parents.isEmpty ? nil : ["extends:"] + parents.map { "  - " + Self.scalar($0) })
        }
        if views != storedViews {
            Self.replace(&lines, key: "views", with: views.isEmpty ? nil : TypeViews.yaml(views))
        }
        guard lines != before || yaml == nil else { return original }
        let out: String
        if let yaml {
            // The fences and the body stay exactly as they were.
            let close = text.utf8.index(text.utf8.startIndex, offsetBy: 4 + yaml.utf8.count)
            out = "---\n" + lines.joined(separator: "\n") + text[close...]
        } else {
            out = "---\n" + lines.joined(separator: "\n") + "\n---\n" + body
        }
        return crlf ? out.replacingOccurrences(of: "\n", with: "\r\n") : out
    }

    /// Replaces the top-level `key:` and the lines under it (nil removes it),
    /// in place; a new key goes first or last.
    private static func replace(_ lines: inout [String], key: String, with block: [String]?, first: Bool = false) {
        if let range = NoteText.frontmatterBlock(lines, key: key) {
            lines.replaceSubrange(range, with: block ?? [])
        } else if let block {
            if first { lines.insert(contentsOf: block, at: 0) } else { lines += block }
        }
    }
}

extension Vault {
    /// The definition of `type`, read from its note (or empty, to create).
    func typeDefinition(_ tag: String) -> TypeDefinition {
        let definition = TypeDefinition(tag: tag, properties: [])
        return TypeDefinition.read(tag: tag, text: try? String(contentsOf: url(for: definition.path), encoding: .utf8))
    }

    /// Writes `definition` to its note through the vault's compare-before-write
    /// save, creating `tags/` and the note if needed. Throws without writing
    /// when the note's frontmatter is broken; writes nothing when nothing changed.
    func save(_ definition: TypeDefinition) throws {
        let existing = try? read(definition.path)
        let text = try definition.written(over: existing)
        guard text != existing else { return }
        _ = try save(text, to: definition.path, base: existing ?? "")
    }
}

/// A relation's Target and a reverse's Of list only types (Tauri #930): the
/// sidebar's Types, by name, with a stored key that is no longer a type kept
/// at the end so it is never dropped.
struct TypeChoice: Identifiable, Equatable {
    /// The folded key, empty for "Any note".
    let key: String
    let name: String
    let icon: String?
    var id: String { key }

    static func targets(_ types: [NoteType], current: String, anyNote: Bool) -> [TypeChoice] {
        var out = anyNote ? [TypeChoice(key: "", name: "Any note", icon: nil)] : []
        out += types.map { TypeChoice(key: $0.key, name: $0.name, icon: $0.shownIcon) }
        let folded = NoteType.fold(current)
        if !folded.isEmpty, !out.contains(where: { $0.key == folded }) {
            let last = folded.split(separator: "/").last.map(String.init) ?? folded
            out.append(TypeChoice(key: folded, name: last.prefix(1).uppercased() + last.dropFirst(), icon: nil))
        }
        return out
    }
}

extension Array {
    /// A list's own drag, without SwiftUI: `destination` counts the places
    /// before the move.
    mutating func relocate(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.map { self[$0] }
        for index in source.reversed() { remove(at: index) }
        insert(contentsOf: moving, at: destination - source.filter { $0 < destination }.count)
    }
}
