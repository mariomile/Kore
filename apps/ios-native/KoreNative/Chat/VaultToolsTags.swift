import Foundation

// The chat's tag tools, as Kore's (core ai/chat/tag-tools.ts, tools-io.ts,
// tags/tag-icon-catalog.ts): what the types look like now (list_tags), the
// icons the app can draw (list_tag_icons), and the two writers that change a
// type's definition note, tags/<key>.md: its icon and its property schema.
// Like the other native writers they save at once and carry an Undo; the
// definition goes through TypeDefinition, so the file format stays core's.

/// The refusals of the tag tools, as core words them.
enum TagToolText {
    static let invalidTag = "Not a type: type names are single words like \"book\" or \"project/atlas\"."
    static let privateDefinition = "This note is marked private. The assistant cannot read or change it."
    static let unmarkedDefinition = "A regular note lives at this type\u{2019}s definition path (tags/<name>.md), so the type cannot be configured from chat. The user can convert it from the type\u{2019}s page."
    static let unknownIcon = "Not an icon in this app. Call list_tag_icons and pick one of its names, or pass a single emoji."
    static let iconUnchanged = "The type already has this icon."
    static let schemaUnchanged = "The type already has exactly this schema."
    static let schemaKey = "Every property needs a name and a frontmatter key made of letters, numbers, \"-\" or \"_\", and the key cannot be reserved app metadata (id, title, aliases, private, pinned, icon, properties\u{2026})."
    static let schemaDuplicate = "Two properties claim the same frontmatter key: each key appears once in a schema."
    static let schemaComputed = "Rollup, reverse and formula properties are computed from a configuration this tool cannot write: the user sets those up on the type\u{2019}s page. Keep the ones the type already has (same key and property type) and leave them out of new properties."
    static let schemaRename = "A \"replaces\" key must name a property the type\u{2019}s schema has right now: list the type\u{2019}s collection first to see its keys."
}

/// One property as the model proposed it, before validation.
struct ProposedTypeProperty: Equatable {
    var name: String
    var key: String?
    var type: String
    var options: [String]?
    var target: String?
    var replaces: String?
}

enum TagToolRules {
    static let maxSchemaProperties = 40
    static let computedTypes: Set<String> = ["rollup", "reverse", "formula"]

    /// A type name as the tag grammar allows (core isTagName), without the #.
    static func tagName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: #"^#+"#, with: "", options: .regularExpression)
        return name.range(of: #"^\p{L}[\p{L}\p{N}/_-]*$"#, options: .regularExpression) != nil ? name : nil
    }

    /// What a model wrote as an icon, as the `icon:` value to store (core
    /// resolveTagIconInput): a catalog name or `icon:<name>` becomes
    /// `icon:<name>`, one emoji stays, anything else is nil.
    static func resolveIcon(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = trimmed.hasPrefix("icon:") ? String(trimmed.dropFirst(5)) : trimmed
        if TagSymbols.names.contains(bare) { return "icon:" + bare }
        if trimmed.count == 1, trimmed.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0xA8) }) { return trimmed }
        return nil
    }

    static func isPropertyKey(_ key: String) -> Bool {
        TypeDefinition.keyPattern.firstMatch(in: key, range: NSRange(key.startIndex..., in: key)) != nil && !BaseRun.reservedKeys.contains(key)
    }

    /// "Read on" becomes "read-on" (core propertyKeyForName); "" when no valid key comes of it.
    static func key(forName name: String) -> String {
        let slug = name.precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return isPropertyKey(slug) ? slug : ""
    }

    /// The schema an accepted proposal would write, or the one refusal the model
    /// has to fix first (core resolveTagSchema). The list is the whole schema:
    /// what it leaves out is removed. A computed property is only carried over
    /// from `current` by key and type.
    static func resolveSchema(_ proposed: [ProposedTypeProperty], current: [TypeProperty]) throws -> (properties: [TypeProperty], renames: [(from: String, to: String)]) {
        func refuse(_ message: String) -> VaultTools.ToolError { .noMatch(message) }
        let byKey = Dictionary(current.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        var properties: [TypeProperty] = []
        var renames: [(from: String, to: String)] = []
        var claimed = Set<String>()
        for entry in proposed {
            let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let given = (entry.key ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let key = given.isEmpty ? Self.key(forName: name) : given
            guard !name.isEmpty, isPropertyKey(key) else { throw refuse(TagToolText.schemaKey) }
            guard claimed.insert(key).inserted else { throw refuse(TagToolText.schemaDuplicate) }
            let replaces = (entry.replaces ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !replaces.isEmpty, replaces != key {
                guard byKey[replaces] != nil else { throw refuse(TagToolText.schemaRename) }
                renames.append((replaces, key))
            }
            if computedTypes.contains(entry.type) {
                guard var existing = byKey[key], existing.type == entry.type else { throw refuse(TagToolText.schemaComputed) }
                existing.name = name
                properties.append(existing)
                continue
            }
            var property = TypeProperty(name: name, key: key, type: entry.type)
            property.options = (entry.options ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            property.target = NoteType.fold(entry.target ?? "")
            // A default the type already had for this field (under its old key when renamed) stays.
            if let before = byKey[key] ?? byKey[replaces], before.type == entry.type { property.defaultValue = before.defaultValue }
            properties.append(property)
        }
        return (properties, renames)
    }

    /// `text` with each present rename's value moved to its new key (nil: nothing to move).
    static func moving(_ text: String, renames: [(from: String, to: String)]) -> String? {
        let values = NoteText.frontmatterValues(text)
        let present = renames.filter { rename in values.contains { $0.key == rename.from } }
        guard !present.isEmpty else { return nil }
        if present.count == 1, let rename = present.first, !values.contains(where: { $0.key == rename.to }) {
            return NoteText.renamingProperty(text, from: rename.from, to: rename.to)
        }
        let moved = present.compactMap { rename in values.first { $0.key == rename.from }.map { (rename.to, $0.value) } }
        var next = text
        for rename in present { next = NoteText.settingProperty(next, key: rename.from, value: nil) }
        for (to, value) in moved { next = NoteText.settingProperty(next, key: to, value: value) }
        return next
    }
}

extension VaultTools {
    // MARK: Definitions

    static let tagDefinitions: [[String: Any]] = [
        tool("list_tag_icons", "List the symbol icons this app can draw for a type: the only icon names set_tag_icon accepts besides a single emoji. Each entry is the stored name plus a short hint (theme group and glyph words). Pick from these names exactly; never invent one.",
             [:], required: []),
        tool("set_tag_icon", "Set a new icon for a type: a symbol name from list_tag_icons or one emoji (null removes it). It is saved at once and the user can undo it from the chat. Unknown icon names are refused, so list the icons first.",
             ["tag": str("The type to change (case-insensitive, without the #)"),
              "icon": ["type": ["string", "null"], "description": "A symbol name from list_tag_icons (e.g. \"buildings\"), or one emoji. Pass null to remove the type\u{2019}s icon."]],
             required: ["tag", "icon"]),
        tool("set_tag_schema", "Set the property schema of a type: the columns its collection shows and the fields every note of that type gets. Pass the whole schema you want, in order: read the current one first (list_collection returns it) and repeat the properties you keep, because anything left out is removed. To rename a property\u{2019}s key, set \"replaces\" to the old key so the notes\u{2019} stored values move with it. It is saved at once and the user can undo it from the chat.",
             ["tag": str("The type to configure (case-insensitive, without the #)"),
              "properties": ["type": "array", "description": "The type\u{2019}s whole schema after the change, in column order, not just what you are adding. Read the current schema first (list_tags for the count, list_collection for the keys) and repeat every property you are keeping; anything you leave out is removed. An empty list clears the schema.",
                             "items": ["type": "object", "additionalProperties": false, "required": ["name", "type"], "properties": [
                                 "name": str("Display label for the column and the note field (\"Read on\")"),
                                 "key": ["type": ["string", "null"], "description": "The frontmatter key the value lives under (\"read-on\"). Omit it to derive one from the name. Keep an existing property\u{2019}s key exactly, or the values stored under it are orphaned."],
                                 "type": ["type": "string", "enum": TypeKinds.quick + TypeKinds.more, "description": "The property\u{2019}s value kind. rollup, reverse and formula are computed and cannot be created here: carry an existing one over unchanged (same key and type) or leave it out."],
                                 "options": ["type": ["array", "null"], "items": ["type": "string"], "description": "Choices for select, multiselect and status; ignored for other types."],
                                 "target": ["type": ["string", "null"], "description": "For relation, relations and person: the type whose notes the picker offers (no #). Omit for any note."],
                                 "replaces": ["type": ["string", "null"], "description": "Set only when this property renames an existing one: the key it had before. The notes\u{2019} stored values then move to the new key."],
                             ]]]],
             required: ["tag", "properties"]),
    ]

    // MARK: list_tags, list_tag_icons

    /// The tag list with each type's icon and property count (core list_tags);
    /// a type no note carries yet still lists, with zero notes. A private
    /// definition is left out, so its icon and schema never reach a cloud model.
    func tagListing(_ found: [TagCount]) -> String {
        let types = Dictionary(vault.noteTypes().filter { !hidden($0.path) }.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        func line(_ tag: String, _ count: Int, _ type: NoteType?) -> String {
            var parts = ["\(count) \(count == 1 ? "note" : "notes")"]
            if let type { parts += ["icon: " + (type.icon ?? "none"), "\(type.properties.count) \(type.properties.count == 1 ? "property" : "properties")"] }
            return "#\(tag) (" + parts.joined(separator: ", ") + ")"
        }
        var seen = Set<String>()
        var lines = found.map { count -> String in
            let key = NoteType.fold(count.tag)
            seen.insert(key)
            return line(count.tag, count.count, types[key])
        }
        lines += types.values.filter { !seen.contains($0.key) }.sorted { $0.key < $1.key }.map { line($0.tag, 0, $0) }
        return lines.prefix(200).joined(separator: ", ")
    }

    func listTagIcons() -> Output {
        let text = TagSymbols.all.map { "- \($0.name): \($0.hint)" }.joined(separator: "\n")
        return Output(text: text, activity: ToolActivity(tool: "list_tag_icons", summary: "Looked up icons"))
    }

    // MARK: Writers

    /// A type's definition note as it is now: refused when private or a regular
    /// note (core readTagDefinition); a missing or blank note reads as a new
    /// definition, which the write creates.
    private func definitionNow(_ tag: String) throws -> (path: String, text: String?, definition: TypeDefinition) {
        let path = "tags/" + NoteType.fold(tag) + ".md"
        guard FileManager.default.fileExists(atPath: vault.url(for: path).path) else {
            return (path, nil, TypeDefinition(tag: tag, properties: [], isNew: true))
        }
        guard let text = try? vault.read(path) else { throw VaultTools.ToolError.noMatch("Couldn\u{2019}t read the definition of #\(tag) right now.") }
        if hidden(path) { throw VaultTools.ToolError.noMatch(TagToolText.privateDefinition) }
        let definition = TypeDefinition.read(tag: tag, text: text)
        if definition.needsConversion, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw VaultTools.ToolError.noMatch(TagToolText.unmarkedDefinition)
        }
        return (path, text, definition)
    }

    /// A definition with its `kore: tag` marker, for a note that has none yet.
    private func marked(_ definition: TypeDefinition, over text: String?) throws -> String {
        do { return try definition.written(over: text) } catch TypeDefinitionError.brokenFrontmatter {
            throw VaultTools.ToolError.noMatch("The definition note\u{2019}s frontmatter never closes, so nothing was written.")
        }
    }

    func setTagIcon(tag raw: String, icon rawIcon: String?) throws -> Output {
        guard let tag = TagToolRules.tagName(raw) else { throw VaultTools.ToolError.noMatch(TagToolText.invalidTag) }
        var icon: String?
        if let rawIcon {
            guard let resolved = TagToolRules.resolveIcon(rawIcon) else { throw VaultTools.ToolError.noMatch(TagToolText.unknownIcon) }
            icon = resolved
        }
        let (path, text, definition) = try definitionNow(tag)
        let yaml = text.flatMap { NoteText.splitFrontmatter($0.replacingOccurrences(of: "\r\n", with: "\n")).0 }
        let previous = (yaml.map(TypeYAML.parse)?["icon"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        guard previous != icon else { throw VaultTools.ToolError.noMatch(TagToolText.iconUnchanged) }
        let base = text == nil || definition.needsConversion ? try marked(definition, over: text) : text ?? ""
        let next = NoteText.settingProperty(base, key: "icon", value: icon.map { .string($0) })
        _ = try vault.save(next, to: path, base: text ?? "")
        let summary = icon.map { "Set the icon of #\(tag) to \($0)" } ?? "Removed the icon of #\(tag)"
        return Output(text: summary + ".", activity: ToolActivity(tool: "set_tag_icon", summary: summary, paths: [path], changes: [change(path, before: text)]), wrote: [path])
    }

    func setTagSchema(tag raw: String, properties input: [Any]) throws -> Output {
        guard let tag = TagToolRules.tagName(raw) else { throw VaultTools.ToolError.noMatch(TagToolText.invalidTag) }
        guard input.count <= TagToolRules.maxSchemaProperties else { throw VaultTools.ToolError.badInput("a type takes at most \(TagToolRules.maxSchemaProperties) properties") }
        let known = Set(TypeKinds.labels.keys)
        let proposed: [ProposedTypeProperty] = try input.map { item in
            guard let map = item as? [String: Any], let name = map["name"] as? String, !name.isEmpty, let type = map["type"] as? String, known.contains(type) else {
                throw VaultTools.ToolError.badInput("each property needs a name and a type (\(known.sorted().joined(separator: ", ")))")
            }
            return ProposedTypeProperty(name: name, key: map["key"] as? String, type: type, options: map["options"] as? [String], target: map["target"] as? String, replaces: map["replaces"] as? String)
        }
        let (path, text, definition) = try definitionNow(tag)
        // Option colours have no place in this app's copy of a schema: writing it would drop them.
        if let text, NoteText.splitFrontmatter(text).0?.contains("colors:") == true {
            throw VaultTools.ToolError.noMatch("This type gives its options colours, which this iPhone cannot keep yet. Change its properties on the type's page on the Mac.")
        }
        let resolved = try TagToolRules.resolveSchema(proposed, current: definition.properties)
        var next = definition
        next.properties = resolved.properties
        // What a save would write, as core compares it: a reorder, a new label or a changed option list is a change.
        guard next.propertiesBlock() != definition.propertiesBlock() else { throw VaultTools.ToolError.noMatch(TagToolText.schemaUnchanged) }
        let written = try marked(next, over: text)
        _ = try vault.save(written, to: path, base: text ?? "")
        var changes = [change(path, before: text)]
        var moved: [String] = []
        // A renamed key takes each note's stored value along, one more change to undo per note.
        if !resolved.renames.isEmpty {
            for note in vault.listNotes().notes where note.path != path && !hidden(note.path) {
                guard let before = try? vault.read(note.path), let after = TagToolRules.moving(before, renames: resolved.renames), after != before else { continue }
                _ = try vault.save(after, to: note.path, base: before)
                changes.append(change(note.path, before: before))
                moved.append(note.path)
            }
        }
        var summary = resolved.properties.isEmpty ? "Cleared the properties of #\(tag)" : "Set the properties of #\(tag): " + resolved.properties.map(\.key).joined(separator: ", ")
        if !moved.isEmpty { summary += " (moved the values in \(moved.count) \(moved.count == 1 ? "note" : "notes"))" }
        return Output(text: summary + ".", activity: ToolActivity(tool: "set_tag_schema", summary: summary, paths: [path] + moved, changes: changes), wrote: [path] + moved)
    }
}
