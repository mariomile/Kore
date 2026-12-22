import SwiftUI

/// The connector settings block under a source in Settings > Connected apps
/// (Readwise, X, Granola), the same block as the iPhone's sheet
/// (ConnectorShapeSections): where the notes go and their file name, type
/// and tags, properties (on or off, key renamable), body sections (on or
/// off, dragged into order), the daily-note link, and Apply to N notes.
struct ConnectorShapeSettings<Status: ConnectorShapeStatus>: View {
    let model: CloudSyncModel<Status>
    /// Prefixes the elements' identifiers, as `readwise`.
    let id: String
    /// Text not saved yet, by field: the preview follows it, and Apply saves it first.
    @State private var drafts: [ShapeField: String] = [:]

    var body: some View {
        // A Worker before the settings sends none: nothing to set yet.
        if let status = model.status, let shape = status.settings, let offers = status.offers {
            SettingsSection("Where notes go") { place(shape, offers); problem(.place) }
            SettingsSection("What they are") { kind(shape); problem(.kind) }
            SettingsSection("Properties") { properties(shape, offers); problem(.properties) }
            SettingsSection("Note body") { sections(shape, offers); problem(.body) }
            if offers.daily { SettingsSection("Daily note") { daily(shape); problem(.daily) } }
            apply(status)
        }
    }

    private func save(_ change: ConnectorShapeChange) { Task { await model.save(change) } }

    private func field(_ field: ShapeField, _ value: String, placeholder: String, mono: Bool = false, width: CGFloat = 240) -> some View {
        SettingsCommitField(value: value, placeholder: placeholder, mono: mono, width: width,
                            draft: Binding(get: { drafts[field] }, set: { drafts[field] = $0 })) { save(field.change($0)) }
    }

    /// Why a card's last edit did not go through, in that card.
    @ViewBuilder private func problem(_ part: ShapePart) -> some View {
        if let problem = model.shapeProblem(part) {
            Text(problem).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                .padding(.horizontal, MacTokens.space4).padding(.bottom, MacTokens.space3)
                .accessibilityIdentifier("\(id)-problem")
        }
    }

    @ViewBuilder private func place(_ shape: ConnectorShape, _ offers: ConnectorOffers) -> some View {
        LabeledRow("Folder", "Where new notes land.") {
            field(.folder, shape.folder, placeholder: "Vault root", mono: true)
        }
        LabeledRow("File name", ConnectorShapeRules.preview(folder: drafts[.folder] ?? shape.folder, pattern: drafts[.pattern] ?? shape.pattern,
                                                            source: Status.source, offers: offers)) {
            field(.pattern, shape.pattern, placeholder: Status.source.defaultPattern, mono: true)
        }
        HStack(spacing: MacTokens.space2) {
            Text("Add a field. A / makes a subfolder").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            ForEach(offers.patternFields, id: \.self) { field in
                Button { save(shape.addingField(field, to: drafts[.pattern])) } label: {
                    Text(field).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.accentSoftText)
                        .padding(.horizontal, MacTokens.space2).frame(height: MacTokens.space6)
                        .background(Capsule().fill(MacTokens.accentSoft))
                        .contentShape(Capsule())
                }
                .buttonStyle(.korePlain)
                .accessibilityLabel("Add \(field) to the file name")
                .accessibilityIdentifier("\(id)-field-\(field)")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.bottom, MacTokens.space3)
    }

    @ViewBuilder private func kind(_ shape: ConnectorShape) -> some View {
        LabeledRow("Type", "The notes’ type, and their first tag.") {
            field(.type, shape.type, placeholder: Status.source.label)
        }
        LabeledRow("Tags", "More tags, comma separated.") {
            field(.tags, shape.tags.joined(separator: ", "), placeholder: "None")
        }
    }

    @ViewBuilder private func properties(_ shape: ConnectorShape, _ offers: ConnectorOffers) -> some View {
        ForEach(offers.properties) { field in
            let key = shape.properties[field.key] ?? .key(field.key)
            HStack(spacing: MacTokens.space3) {
                SettingsKnob(field.label, isOn: Binding(get: { key != .off }, set: {
                    drafts[.property(field.key)] = nil
                    save(shape.turning(property: field.key, on: $0))
                }))
                    .accessibilityIdentifier("\(id)-property-\(field.key)")
                Text(field.label).font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(key == .off ? MacTokens.textMuted : MacTokens.text)
                Spacer(minLength: MacTokens.space4)
                if let name = key.key {
                    self.field(.property(field.key), name, placeholder: field.key, mono: true, width: 180)
                }
            }
            .padding(.horizontal, MacTokens.space4)
            .padding(.vertical, MacTokens.space2)
        }
        SettingsNote("\(Status.source.idKey) is always written, so a note never lands twice.")
    }

    @ViewBuilder private func sections(_ shape: ConnectorShape, _ offers: ConnectorOffers) -> some View {
        ForEach(shape.body) { section in
            let label = offers.sections.first { $0.id == section.id }?.label ?? section.id
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: "SortVertical", size: 13).foregroundStyle(MacTokens.textMuted)
                Text(label).font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(section.on ? MacTokens.text : MacTokens.textMuted)
                Spacer(minLength: MacTokens.space4)
                SettingsKnob(label, isOn: Binding(get: { section.on }, set: { save(shape.turning(section: section.id, on: $0)) }))
                    .accessibilityIdentifier("\(id)-section-\(section.id)")
            }
            .padding(.horizontal, MacTokens.space4)
            .padding(.vertical, MacTokens.space2)
            .contentShape(Rectangle())
            .draggable(section.id)
            .dropDestination(for: String.self) { dropped, _ in
                guard let moved = dropped.first, let change = shape.moving(section: moved, onto: section.id) else { return false }
                save(change)
                return true
            }
        }
        SettingsNote("Drag a section to change the order. Notes already written keep their text.")
    }

    @ViewBuilder private func daily(_ shape: ConnectorShape) -> some View {
        SettingsSwitch("Link in today’s note", "A new note gets a line in that day’s daily note.",
                       isOn: Binding(get: { shape.daily != .off }, set: { drafts[.daily] = nil; save(shape.turning(daily: $0, source: Status.source)) }))
            .accessibilityIdentifier("\(id)-daily")
        if let heading = shape.daily.key {
            LabeledRow("Under", "The heading the line goes under.") {
                field(.daily, heading, placeholder: heading)
            }
        }
    }

    @ViewBuilder private func apply(_ status: Status) -> some View {
        let notes = status.notes ?? 0
        let working = model.shapeEdits.applying
        problem(.apply)
        HStack(alignment: .center, spacing: MacTokens.space4) {
            Text(ConnectorShapeRules.applyLine(notes: notes, applying: status.applying, last: status.lastApplied))
                .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.accentSoftText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(id)-apply-line")
            Spacer(minLength: MacTokens.space4)
            SettingsButton(title: ConnectorShapeRules.applyTitle(notes: notes, working: working), kind: .primary,
                           disabled: notes == 0 || working) {
                let unsaved = drafts.map { $0.key.change($0.value) }
                Task { await model.applyToNotes(unsaved: unsaved) }
            }
                .accessibilityIdentifier("\(id)-apply")
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, MacTokens.space3)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.accentSoft))
        .padding(.bottom, MacTokens.space8)
        // One started before (or on another device) goes on while this is open.
        .onAppear { if status.applying != nil { Task { await model.applyToNotes() } } }
    }
}
