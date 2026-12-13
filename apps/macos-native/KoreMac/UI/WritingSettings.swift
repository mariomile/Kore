import SwiftUI

/// Settings > Writing (Tauri's Writing group): Editor, Date & time, Daily
/// notes and Note templates. Every change shows at once in open notes.
struct WritingSettings: View {
    @AppStorage(MacAppearance.marksKey) private var marks = MarkdownMarks.hide.rawValue
    @AppStorage(MacAppearance.noteFontKey) private var font = NoteFont.sans.rawValue
    @AppStorage(MacAppearance.lineSpacingKey) private var spacing = LineSpacing.normal.rawValue
    @AppStorage(MacAppearance.fullWidthKey) private var fullWidth = false
    @AppStorage(MacAppearance.spellKey) private var spellCheck = true
    @AppStorage(MacAppearance.defaultBulletKey) private var defaultBullet = true
    @AppStorage(MacAppearance.bulletAfterHeadingKey) private var bulletAfterHeading = true
    @AppStorage(QuickEntry.enabledKey) private var quickEntry = true
    @AppStorage(MacAppearance.dateStyleKey) private var dateStyle = DateStyle.mdy.rawValue
    @AppStorage(MacAppearance.timeStyleKey) private var timeStyle = TimeStyle.h12.rawValue
    @AppStorage(MacAppearance.weekStartKey) private var weekStart = WeekStart.monday.rawValue

    var body: some View {
        Section("Editor") {
            SettingsField("Markdown syntax", "How literal markdown characters (**, `, etc.) are displayed while editing.") {
                OptionCards(MarkdownMarks.allCases, selected: $marks, label: \.label, detail: \.detail)
            }
            SettingsField("Font", "The typeface notes are written in.") {
                OptionCards(NoteFont.allCases, selected: $font, label: \.label, detail: \.detail)
            }
            SettingsField("Line spacing", "The vertical rhythm of note text.") {
                OptionCards(LineSpacing.allCases, selected: $spacing, label: \.label, detail: \.detail)
            }
            SettingsSwitch("Full width", "Stretch note text across the window with a small edge margin.", isOn: $fullWidth)
            SettingsSwitch("Check spelling", "Underline misspelled words while you type.", isOn: $spellCheck)
            SettingsSwitch("Start with a bullet", "New and empty notes open with a single bullet point, ready to type.", isOn: $defaultBullet)
            SettingsSwitch("Bullet after a heading", "Pressing Return at the end of a heading starts a new bullet.", isOn: $bulletAfterHeading)
            SettingsSwitch("Quick Entry ⇧⌘/", "Open a focused window from anywhere and add a line to today’s note.", isOn: $quickEntry)
        }
        .onChange(of: marks) { _, _ in MacAppearance.changed() }
        .onChange(of: font) { _, _ in MacAppearance.changed() }
        .onChange(of: spacing) { _, _ in MacAppearance.changed() }
        .onChange(of: fullWidth) { _, _ in MacAppearance.changed() }
        .onChange(of: spellCheck) { _, _ in MacAppearance.changed() }
        .onChange(of: quickEntry) { _, on in QuickEntry.shared.setEnabled(on) }

        Section("Date & time") {
            SettingsField("Date format", "The style for dates shown throughout Kore, including daily note titles.") {
                OptionCards(DateStyle.allCases, selected: $dateStyle, label: { DateDisplay.full(.now, $0) }, detail: { _ in nil })
            }
            LabeledRow("Start week on", "The first day shown in calendars.") {
                let all = WeekStart.allCases
                PillToggle(options: all.map(\.label), selected: all.firstIndex { $0.rawValue == weekStart } ?? 1) { weekStart = all[$0].rawValue }
            }
            LabeledRow("Time format", "How times are shown throughout Kore: 8:22pm or 20:22.") {
                let all = TimeStyle.allCases
                PillToggle(options: all.map(\.label), selected: all.firstIndex { $0.rawValue == timeStyle } ?? 0) { timeStyle = all[$0].rawValue }
            }
        }
        .onChange(of: dateStyle) { _, _ in MacAppearance.changed() }
        .onChange(of: timeStyle) { _, _ in MacAppearance.changed() }
        .onChange(of: weekStart) { _, _ in MacAppearance.changed() }

        DailyNotesSettings()
        TemplatesSettings()
    }
}

// MARK: Daily notes

/// Where daily notes live and how their files are named (Tauri's
/// daily-notes-section.tsx), stored in the vault's `.kore.json` so every
/// Kore reads the same layout.
private struct DailyNotesSettings: View {
    @Environment(MacSession.self) private var session
    @State private var folder = ""
    @State private var format = ""
    @State private var failure: String?
    @State private var loaded = false

    var body: some View {
        Section("Daily notes") {
            if let store = session.store {
                let problem = DailyLayout.problem(folder: folder, format: format)
                LabeledRow("Folder", "Where daily notes live. Empty means the vault root.") {
                    TextField("Vault root", text: $folder).textFieldStyle(.roundedBorder).frame(width: 220)
                }
                LabeledRow("File name", "YYYY, MM, DD, MMMM, dddd and the rest of Obsidian’s date tokens. A / makes a subfolder.") {
                    TextField("YYYY-MM-DD", text: $format).textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced)).frame(width: 220)
                }
                HStack(spacing: MacTokens.space2) {
                    Text(problem ?? failure ?? "\(store.daily.source.label). Today: \(store.daily.path(for: .now))")
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle((problem ?? failure) == nil ? MacTokens.textMuted : MacTokens.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if store.daily.source == .custom {
                        Button("Use what Kore finds") { apply(nil, store) }
                    }
                    Button("Save") { apply(folder, store) }
                        .disabled(problem != nil || (folder == store.daily.folder && format == store.daily.format))
                }
            } else {
                SettingsNote("Open a vault to set where its daily notes live.")
            }
        }
        .task(id: session.vaultID) {
            guard let store = session.store else { return }
            folder = store.daily.folder
            format = store.daily.format
        }
    }

    private func apply(_ chosen: String?, _ store: VaultStore) {
        do {
            try DailyLayout.save(folder: chosen, format: format, root: store.vault.root)
            store.reloadDaily()
            folder = store.daily.folder
            format = store.daily.format
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}

// MARK: Note templates

/// The vault's templates (Tauri's templates-section.tsx): rename, delete, add.
private struct TemplatesSettings: View {
    @Environment(MacSession.self) private var session
    @State private var templates: [NoteTemplates.Entry] = []
    @State private var renaming: NoteTemplates.Entry?
    @State private var deleting: NoteTemplates.Entry?
    @State private var name = ""

    var body: some View {
        Section("Note templates") {
            if let store = session.store {
                if templates.isEmpty {
                    SettingsNote("No templates yet. A template is a note in your templates folder; type / in a note to use one.")
                } else {
                    ForEach(templates) { template in
                        HStack(spacing: MacTokens.space2) {
                            KoreIcon(name: "Note", size: 14).foregroundStyle(MacTokens.textMuted)
                            Text(template.title).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text)
                            Spacer()
                            Button("Rename") { name = template.title; renaming = template }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Rename \(template.title)")
                            Button("Delete") { deleting = template }
                                .buttonStyle(.borderless)
                                .foregroundStyle(MacTokens.destructive)
                                .accessibilityLabel("Delete \(template.title)")
                        }
                    }
                }
                HStack {
                    SettingsNote("Markdown files in your vault’s templates folder. Type / in a note to insert one.")
                    Spacer()
                    Button("New template") { name = ""; renaming = NoteTemplates.Entry(path: "", title: "") }
                }
                .task(id: store.revision) { templates = NoteTemplates.list(in: store.vault) }
            } else {
                SettingsNote("Open a vault to see its templates.")
            }
        }
        .alert(renaming?.path.isEmpty == true ? "New template" : "Rename template", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Template name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button(renaming?.path.isEmpty == true ? "Create" : "Rename") { if let renaming { Task { await save(renaming) } } }
        }
        .alert("Delete template?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { if let deleting { Task { await remove(deleting) } } }
        } message: {
            Text("“\(deleting?.title ?? "")” moves to the Trash. Notes made from it keep their text.")
        }
    }

    private func save(_ template: NoteTemplates.Entry) async {
        guard let store = session.store else { return }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if template.path.isEmpty {
            let folder = NoteTemplates.Layout.load(root: store.vault.root).folder
            let path = "\(folder)/\(title.replacingOccurrences(of: "/", with: "-")).md"
            _ = try? store.vault.save("# \(title)\n\n", to: path, base: "")
            store.noteChangedOnDisk(path)
        } else if let note = store.vault.summary(of: template.path) {
            _ = try? await store.rename(note, to: title)
        }
        templates = NoteTemplates.list(in: store.vault)
    }

    private func remove(_ template: NoteTemplates.Entry) async {
        guard let store = session.store, let note = store.vault.summary(of: template.path) else { return }
        _ = try? await store.trash(note)
        templates = NoteTemplates.list(in: store.vault)
    }
}

// MARK: Settings building blocks

/// A setting with its title and one line on what it does, the control under them.
struct SettingsField<Control: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let control: Control

    init(_ title: String, _ detail: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text)
                SettingsNote(detail)
            }
            control
        }
        .padding(.vertical, 2)
    }
}

/// A setting with its control on the right.
struct LabeledRow<Control: View>: View {
    let title: String
    let detail: String?
    @ViewBuilder let control: Control

    init(_ title: String, _ detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: MacTokens.space4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text)
                if let detail { SettingsNote(detail) }
            }
            Spacer(minLength: MacTokens.space4)
            control
        }
    }
}

/// An on/off setting (Tauri's SettingsSwitchField).
struct SettingsSwitch: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    init(_ title: String, _ detail: String, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
    }

    var body: some View {
        LabeledRow(title, detail) {
            Toggle(title, isOn: $isOn).toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
    }
}

struct SettingsNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Tauri's option cards: one rounded card per choice, its name and a line on
/// what it does; the chosen one is lit in the accent.
struct OptionCards<Option: Identifiable & RawRepresentable>: View where Option.RawValue == String {
    let options: [Option]
    @Binding var selected: String
    let label: (Option) -> String
    let detail: (Option) -> String?

    init(_ options: [Option], selected: Binding<String>, label: @escaping (Option) -> String, detail: @escaping (Option) -> String?) {
        self.options = options
        self._selected = selected
        self.label = label
        self.detail = detail
    }

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            ForEach(options) { option in
                Card(label: label(option), detail: detail(option), lit: option.rawValue == selected) { selected = option.rawValue }
            }
        }
    }

    private struct Card: View {
        let label: String
        let detail: String?
        let lit: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(lit ? MacTokens.accent : MacTokens.text)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    if let detail {
                        Text(detail).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, MacTokens.space3)
                .padding(.vertical, MacTokens.space2)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                    .fill(lit ? MacTokens.accentSoft : hovering ? MacTokens.surfaceHover : MacTokens.surfaceApp))
                .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                    .strokeBorder(lit ? MacTokens.accent.opacity(0.55) : .clear, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityAddTraits(lit ? .isSelected : [])
            .animation(MacTokens.swift, value: lit)
        }
    }
}
