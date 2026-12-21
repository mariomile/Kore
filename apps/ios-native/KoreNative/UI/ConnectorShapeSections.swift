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
    @State private var folderDraft: String?
    @State private var patternDraft: String?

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

    // MARK: Where notes go

    @ViewBuilder private func place(_ shape: ConnectorShape, _ offers: ConnectorOffers) -> some View {
        Section {
            CommitField(label: "Folder", value: shape.folder, placeholder: "Vault root", draft: $folderDraft) { save(.init(folder: $0)) }
            CommitField(label: "File name", value: shape.pattern, placeholder: Status.source.defaultPattern, draft: $patternDraft, plain: true) {
                save(.init(pattern: $0))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.space2) {
                    ForEach(offers.patternFields, id: \.self) { field in
                        Button { save(shape.addingField(field, to: patternDraft)) } label: {
                            Text(field)
                                .font(.kore(.secondary, .medium))
                                .foregroundStyle(Color(token: Tokens.accentSoftText))
                                .padding(.horizontal, Tokens.space3)
                                .frame(minHeight: 32)
                                .background(Capsule().fill(Color(token: Tokens.accentSoft)))
                                .frame(minHeight: KoreLayout.target)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle())
                        .accessibilityLabel("Add \(field) to the file name")
                        .accessibilityIdentifier("\(id)-field-\(field)")
                    }
                }
            }
        } header: { SectionTitle(text: "Where notes go") } footer: {
            Text(ConnectorShapeRules.preview(ConnectorShape(folder: folderDraft ?? shape.folder, pattern: patternDraft ?? shape.pattern,
                                                            type: shape.type, tags: shape.tags, daily: shape.daily,
                                                            properties: shape.properties, body: shape.body),
                                             source: Status.source, offers: offers))
                .font(.kore(.secondary).monospaced())
                .accessibilityIdentifier("\(id)-preview")
        }
        .listRowSeparator(.hidden)
    }

    // MARK: What they are

    @ViewBuilder private func kind(_ shape: ConnectorShape) -> some View {
        Section {
            CommitField(label: "Type", value: shape.type, placeholder: Status.source.label, draft: .constant(nil)) { save(.init(type: $0)) }
            CommitField(label: "Tags", value: shape.tags.joined(separator: ", "), placeholder: "None", draft: .constant(nil), plain: true) {
                save(.init(tags: ConnectorPlacement.parseTags($0)))
            }
        } header: { SectionTitle(text: "What they are") } footer: {
            Text("Every note is a \(shape.type), its first tag; more tags after it, comma separated.").font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)
    }

    // MARK: Properties

    @ViewBuilder private func properties(_ shape: ConnectorShape, _ offers: ConnectorOffers) -> some View {
        Section {
            ForEach(offers.properties) { field in
                PropertyRow(label: field.label, key: shape.properties[field.key] ?? .key(field.key), id: "\(id)-property-\(field.key)",
                            turn: { save(shape.turning(property: field.key, on: $0)) },
                            rename: { save(shape.renaming(property: field.key, to: $0)) })
            }
        } header: { SectionTitle(text: "Properties") } footer: {
            Text("\(Status.source.idKey) is always written, so a note never lands twice.").font(.kore(.secondary))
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
            Text("Hold a section and drag it to change the order. Notes already written keep their text.").font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)
    }

    // MARK: Daily note

    @ViewBuilder private func daily(_ shape: ConnectorShape) -> some View {
        Section {
            Toggle("Link in today’s note", isOn: Binding(get: { shape.daily != .off }, set: { on in
                save(.init(daily: on ? .key(dailyFallback) : .off))
            }))
            .tint(Color(token: Tokens.accent))
            .frame(minHeight: KoreLayout.rowSingle)
            .accessibilityIdentifier("\(id)-daily")
            if let heading = shape.daily.key {
                CommitField(label: "Under", value: heading, placeholder: dailyFallback, draft: .constant(nil)) { save(.init(daily: .key($0))) }
            }
        } header: { SectionTitle(text: "Daily note") } footer: {
            Text("A new note gets a line in that day’s daily note, under this heading.").font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)
    }

    /// The heading a link goes under when it is turned back on.
    private var dailyFallback: String { Status.source.dailyHeading ?? "Links" }

    // MARK: Apply

    @ViewBuilder private func apply(_ status: Status) -> some View {
        let notes = status.notes ?? 0
        let working = status.applying != nil || model.applyRunning
        Section {
            Button { Task { await model.applyToNotes() } } label: {
                HStack(spacing: Tokens.space2) {
                    if working { ProgressView().tint(Color(token: Tokens.textOnAccent)) }
                    Text(working ? "Updating…" : "Apply to \(notes == 1 ? "1 note" : "\(notes) notes")")
                }
                .font(.kore(.control, .medium))
                .foregroundStyle(Color(token: Tokens.textOnAccent))
                .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                .background(Capsule().fill(Color(token: Tokens.accentFill)).opacity(notes == 0 || working ? 0.4 : 1))
            }
            .buttonStyle(PressScaleStyle())
            .disabled(notes == 0 || working || model.busy)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: Tokens.space2, leading: 0, bottom: Tokens.space2, trailing: 0))
            .accessibilityIdentifier("\(id)-apply")
        } footer: {
            Text(ConnectorShapeRules.applyLine(notes: notes, applying: status.applying, last: status.lastApplied)
                 + " Apply moves, renames and retypes them; it never changes their text.")
                .font(.kore(.secondary))
                .accessibilityIdentifier("\(id)-apply-line")
        }
        .listRowSeparator(.hidden)
    }
}

/// One source field: on or off, and the property key it is written under.
private struct PropertyRow: View {
    let label: String
    let key: KeyOrOff
    let id: String
    let turn: (Bool) -> Void
    let rename: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Tokens.space3) {
            Toggle(label, isOn: Binding(get: { key != .off }, set: turn))
                .labelsHidden()
                .tint(Color(token: Tokens.accent))
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
            Text(label).foregroundStyle(Color(token: key == .off ? Tokens.textMuted : Tokens.text))
            Spacer(minLength: Tokens.space2)
            if key != .off {
                TextField(label, text: $text)
                    .font(.kore(.secondary).monospaced())
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($focused)
                    .frame(maxWidth: 160)
                    .onSubmit(done)
                    .accessibilityIdentifier("\(id)-key")
            }
        }
        .frame(minHeight: KoreLayout.rowSingle)
        .onAppear { text = key.key ?? "" }
        .onChange(of: key) { _, new in if !focused { text = new.key ?? "" } }
        .onChange(of: focused) { _, isFocused in if !isFocused { done() } }
    }

    private func done() {
        if text != key.key { rename(text) }
        if !focused { text = key.key ?? "" }
    }
}
