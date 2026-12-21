import SwiftUI

/// The connector settings block in a source's sheet (Readwise, X, Granola),
/// as Mario approved it on 2026-12-21: where the notes go and what they are
/// called, their type and tags, the properties (each on or off, its key
/// renamable), the body sections (on or off, held and dragged into order),
/// the daily-note link, and Apply to N notes. Kore Cloud keeps the settings
/// (`ConnectorShapeStatus`); every edit goes there through the model.
struct ConnectorShapeSections<Status: ConnectorShapeStatus>: View {
    let model: CloudSyncModel<Status>
    /// Prefixes the elements' identifiers, as `readwise`.
    let id: String
    /// Text still being typed, by field: the preview follows it, and Apply saves it first.
    @State private var drafts: [ShapeField: String] = [:]

    var body: some View {
        // A Worker before the settings sends none: nothing to set yet.
        if let status = model.status, let shape = status.settings, let offers = status.offers {
            place(shape, offers)
            kind(shape)
            properties(shape, offers)
            sections(shape, offers)
            if offers.daily { daily(shape) }
            apply(status)
        }
    }

    private func save(_ change: ConnectorShapeChange) { Task { await model.save(change) } }
    private func draft(_ field: ShapeField) -> Binding<String?> {
        Binding(get: { drafts[field] }, set: { drafts[field] = $0 })
    }

    private func field(_ field: ShapeField, _ label: String, _ value: String, placeholder: String, plain: Bool = false) -> some View {
        CommitField(label: label, value: value, placeholder: placeholder, draft: draft(field), plain: plain) { save(field.change($0)) }
    }

    /// A card's footer: what it does, or why its last edit did not go through.
    @ViewBuilder private func footer(_ part: ShapePart, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space1) {
            if let problem = model.shapeProblem(part) {
                Text(problem).foregroundStyle(Color(token: Tokens.destructive)).accessibilityIdentifier("\(id)-problem")
            }
            Text(text)
        }
        .font(.kore(.secondary))
    }

    // MARK: Where notes go

    @ViewBuilder private func place(_ shape: ConnectorShape, _ offers: ConnectorOffers) -> some View {
        Section {
            field(.folder, "Folder", shape.folder, placeholder: "Vault root")
            field(.pattern, "File name", shape.pattern, placeholder: Status.source.defaultPattern, plain: true)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.space2) {
                    ForEach(offers.patternFields, id: \.self) { field in
                        KorePill(title: field, kind: .chip(active: true)) { add(field, shape) }
                            .accessibilityLabel("Add \(field) to the file name")
                            .accessibilityIdentifier("\(id)-field-\(field)")
                    }
                }
            }
        } header: { SectionTitle(text: "Where notes go") } footer: {
            VStack(alignment: .leading, spacing: Tokens.space1) {
                if let problem = model.shapeProblem(.place) {
                    Text(problem).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.destructive)).accessibilityIdentifier("\(id)-problem")
                }
                Text(ConnectorShapeRules.preview(folder: drafts[.folder] ?? shape.folder, pattern: drafts[.pattern] ?? shape.pattern,
                                                 source: Status.source, offers: offers))
                    .font(.kore(.secondary).monospaced())
                    .accessibilityIdentifier("\(id)-preview")
            }
        }
        .listRowSeparator(.hidden)
    }

    /// A chip adds to the file name being typed, else to the saved one.
    private func add(_ field: String, _ shape: ConnectorShape) {
        let change = shape.addingField(field, to: drafts[.pattern])
        if drafts[.pattern] != nil { drafts[.pattern] = change.pattern } else { save(change) }
    }

    // MARK: What they are

    @ViewBuilder private func kind(_ shape: ConnectorShape) -> some View {
        Section {
            field(.type, "Type", shape.type, placeholder: Status.source.label)
            field(.tags, "Tags", shape.tags.joined(separator: ", "), placeholder: "None", plain: true)
        } header: { SectionTitle(text: "What they are") } footer: {
            footer(.kind, "The type is each note’s first tag, now \(shape.type). Add more tags, comma separated.")
        }
        .listRowSeparator(.hidden)
    }

    // MARK: Properties

    @ViewBuilder private func properties(_ shape: ConnectorShape, _ offers: ConnectorOffers) -> some View {
        Section {
            ForEach(offers.properties) { field in
                PropertyRow(label: field.label, key: shape.properties[field.key] ?? .key(field.key), id: "\(id)-property-\(field.key)",
                            draft: draft(.property(field.key)),
                            turn: { drafts[.property(field.key)] = nil; save(shape.turning(property: field.key, on: $0)) },
                            rename: { save(ShapeField.property(field.key).change($0)) })
            }
        } header: { SectionTitle(text: "Properties") } footer: {
            footer(.properties, "\(Status.source.idKey) is always written, so a note never lands twice.")
        }
        .listRowSeparator(.hidden)
    }

    // MARK: Note body

    @ViewBuilder private func sections(_ shape: ConnectorShape, _ offers: ConnectorOffers) -> some View {
        Section {
            ForEach(shape.body) { section in
                Toggle(isOn: Binding(get: { section.on }, set: { save(shape.turning(section: section.id, on: $0)) })) {
                    HStack(spacing: Tokens.space3) {
                        KoreIcon(name: "SortVertical", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                        Text(offers.sections.first { $0.id == section.id }?.label ?? section.id)
                            .foregroundStyle(Color(token: section.on ? Tokens.text : Tokens.textMuted))
                    }
                }
                .tint(Color(token: Tokens.accent))
                .frame(minHeight: KoreLayout.rowSingle)
                .accessibilityIdentifier("\(id)-section-\(section.id)")
            }
            .onMove { from, to in save(shape.moving(sections: from, to: to)) }
        } header: { SectionTitle(text: "Note body") } footer: {
            footer(.body, "Hold a section and drag it to change the order. Notes already written keep their text.")
        }
        .listRowSeparator(.hidden)
    }

    // MARK: Daily note

    @ViewBuilder private func daily(_ shape: ConnectorShape) -> some View {
        Section {
            Toggle("Link in today’s note", isOn: Binding(get: { shape.daily != .off }, set: { drafts[.daily] = nil; save(shape.turning(daily: $0, source: Status.source)) }))
            .tint(Color(token: Tokens.accent))
            .frame(minHeight: KoreLayout.rowSingle)
            .accessibilityIdentifier("\(id)-daily")
            if let heading = shape.daily.key {
                field(.daily, "Under", heading, placeholder: heading)
            }
        } header: { SectionTitle(text: "Daily note") } footer: {
            footer(.daily, "A new note gets a line in that day’s daily note, under this heading.")
        }
        .listRowSeparator(.hidden)
    }

    // MARK: Apply

    @ViewBuilder private func apply(_ status: Status) -> some View {
        let notes = status.notes ?? 0
        let working = model.shapeEdits.applying
        Section {
            SheetPrimaryButton(title: ConnectorShapeRules.applyTitle(notes: notes, working: working), working: working,
                               disabled: notes == 0 || working) {
                let unsaved = drafts.map { $0.key.change($0.value) }
                Task { await model.applyToNotes(unsaved: unsaved) }
            }
            .accessibilityIdentifier("\(id)-apply")
            // One started before (or on another device) goes on while this is open.
            .onAppear { if status.applying != nil { Task { await model.applyToNotes() } } }
        } footer: {
            VStack(alignment: .leading, spacing: Tokens.space1) {
                if let problem = model.shapeProblem(.apply) { Text(problem).foregroundStyle(Color(token: Tokens.destructive)) }
                Text(ConnectorShapeRules.applyLine(notes: notes, applying: status.applying, last: status.lastApplied))
                    .accessibilityIdentifier("\(id)-apply-line")
            }
            .font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)
    }
}

/// One source field: on or off, and the property key it is written under.
private struct PropertyRow: View {
    let label: String
    let key: KeyOrOff
    let id: String
    @Binding var draft: String?
    let turn: (Bool) -> Void
    let rename: (String) -> Void

    var body: some View {
        HStack(spacing: Tokens.space3) {
            Toggle(label, isOn: Binding(get: { key != .off }, set: turn))
                .labelsHidden()
                .tint(Color(token: Tokens.accent))
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
            Text(label).foregroundStyle(Color(token: key == .off ? Tokens.textMuted : Tokens.text))
            Spacer(minLength: Tokens.space2)
            if let name = key.key {
                CommitTextField(value: name, placeholder: label, draft: $draft, plain: true, commit: rename)
                    .font(.kore(.secondary).monospaced())
                    .frame(maxWidth: 160)
                    .accessibilityIdentifier("\(id)-key")
            }
        }
        .frame(minHeight: KoreLayout.rowSingle)
    }
}
