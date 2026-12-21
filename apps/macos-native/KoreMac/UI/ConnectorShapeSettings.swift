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

    var body: some View {
        // A Worker before the settings sends none: nothing to set yet.
        if let status = model.status, status.connected, let shape = status.settings, let offers = status.offers {
            SettingsSection("Where notes go") { place(shape, offers) }
            SettingsSection("What they are") { kind(shape) }
            SettingsSection("Properties") { properties(shape, offers) }
            SettingsSection("Note body") { sections(shape, offers) }
            if offers.daily { SettingsSection("Daily note") { daily(shape) } }
            apply(status)
        }
    }

    private func save(_ change: ConnectorShapeChange) { Task { await model.save(change) } }

    @ViewBuilder private func place(_ shape: ConnectorShape, _ offers: ConnectorOffers) -> some View {
        LabeledRow("Folder", "Where new notes land.") {
            SettingsCommitField(value: shape.folder, placeholder: "Vault root", mono: true) { save(.init(folder: $0)) }
        }
        LabeledRow("File name", ConnectorShapeRules.preview(shape, source: Status.source, offers: offers)) {
            SettingsCommitField(value: shape.pattern, placeholder: Status.source.defaultPattern, mono: true) { save(.init(pattern: $0)) }
        }
        HStack(spacing: MacTokens.space2) {
            Text("Add a field").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            ForEach(offers.patternFields, id: \.self) { field in
                Button { save(shape.addingField(field)) } label: {
                    Text(field).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.accentSoftText)
                        .padding(.horizontal, 8).frame(height: 24)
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
        .padding(.bottom, 14)
    }

    @ViewBuilder private func kind(_ shape: ConnectorShape) -> some View {
        LabeledRow("Type", "The notes’ type, and their first tag.") {
            SettingsCommitField(value: shape.type, placeholder: Status.source.label) { save(.init(type: $0)) }
        }
        LabeledRow("Tags", "More tags, comma separated.") {
            SettingsCommitField(value: shape.tags.joined(separator: ", "), placeholder: "None") { save(.init(tags: ConnectorPlacement.parseTags($0))) }
        }
    }

    @ViewBuilder private func properties(_ shape: ConnectorShape, _ offers: ConnectorOffers) -> some View {
        ForEach(offers.properties) { field in
            let key = shape.properties[field.key] ?? .key(field.key)
            HStack(spacing: MacTokens.space3) {
                Toggle(field.label, isOn: Binding(get: { key != .off }, set: { save(shape.turning(property: field.key, on: $0)) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(MacTokens.accentFill)
                    .accessibilityIdentifier("\(id)-property-\(field.key)")
                Text(field.label).font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(key == .off ? MacTokens.textMuted : MacTokens.text)
                Spacer(minLength: MacTokens.space4)
                if let name = key.key {
                    SettingsCommitField(value: name, placeholder: field.key, mono: true, width: 180) { save(shape.renaming(property: field.key, to: $0)) }
                }
            }
            .padding(.horizontal, MacTokens.space4)
            .padding(.vertical, 8)
        }
        SettingsNote("\(Status.source.idKey) is always written, so a note never lands twice.")
    }

    @ViewBuilder private func sections(_ shape: ConnectorShape, _ offers: ConnectorOffers) -> some View {
        ForEach(shape.body) { section in
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: "SortVertical", size: 13).foregroundStyle(MacTokens.textMuted)
                Text(offers.sections.first { $0.id == section.id }?.label ?? section.id).font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(section.on ? MacTokens.text : MacTokens.textMuted)
                Spacer(minLength: MacTokens.space4)
                Toggle(section.id, isOn: Binding(get: { section.on }, set: { save(shape.turning(section: section.id, on: $0)) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(MacTokens.accentFill)
                    .accessibilityIdentifier("\(id)-section-\(section.id)")
            }
            .padding(.horizontal, MacTokens.space4)
            .padding(.vertical, 8)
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
        let fallback = Status.source.dailyHeading ?? "Links"
        SettingsSwitch("Link in today’s note", "A new note gets a line in that day’s daily note.",
                       isOn: Binding(get: { shape.daily != .off }, set: { save(.init(daily: $0 ? .key(fallback) : .off)) }))
            .accessibilityIdentifier("\(id)-daily")
        if let heading = shape.daily.key {
            LabeledRow("Under", "The heading the line goes under.") {
                SettingsCommitField(value: heading, placeholder: fallback) { save(.init(daily: .key($0))) }
            }
        }
    }

    @ViewBuilder private func apply(_ status: Status) -> some View {
        let notes = status.notes ?? 0
        let working = status.applying != nil || model.applyRunning
        HStack(alignment: .center, spacing: MacTokens.space4) {
            Text(ConnectorShapeRules.applyLine(notes: notes, applying: status.applying, last: status.lastApplied)
                 + " Apply moves, renames and retypes them; it never changes their text.")
                .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.accentSoftText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(id)-apply-line")
            Spacer(minLength: MacTokens.space4)
            SettingsButton(title: working ? "Updating…" : "Apply to \(notes == 1 ? "1 note" : "\(notes) notes")", kind: .primary,
                           disabled: notes == 0 || working || model.busy) { Task { await model.applyToNotes() } }
                .accessibilityIdentifier("\(id)-apply")
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MacTokens.accentSoft))
        .padding(.bottom, MacTokens.space8)
    }
}
