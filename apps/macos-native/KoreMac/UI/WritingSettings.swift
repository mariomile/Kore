import AppKit
import SwiftUI

/// Settings > Writing: how the editor behaves, where daily notes live, dates
/// and tasks, links, what a paste also files, and the templates. How a note
/// looks is in Appearance. Every change shows at once in open notes.
struct WritingSettings: View {
    var body: some View {
        EditorSettings()
        DailyNotesSettings()
        DatesAndTasksSettings()
        NoteLinksSettings()
        LinksSettings()
        PastedResourcesSettings()
        TemplatesSettings()
    }
}

// MARK: Editor

private struct EditorSettings: View {
    @AppStorage(MacAppearance.marksKey) private var marks = MarkdownMarks.hide.rawValue
    @AppStorage(MacAppearance.spellKey) private var spellCheck = true
    @AppStorage(MacAppearance.defaultBulletKey) private var defaultBullet = true
    @AppStorage(MacAppearance.bulletAfterHeadingKey) private var bulletAfterHeading = true
    @AppStorage(MacAppearance.joinsDashesKey) private var joinsDashes = false
    @AppStorage(MacSmoothCaret.key) private var smoothCaret = true
    @AppStorage(ChromeRest.key) private var hidesWindow = false
    @AppStorage(LineAuthors.showAllKey) private var lineAuthors = false

    var body: some View {
        SettingsSection("Editor") {
            SettingsChoice("Markdown signs", MarkdownMarks.allCases, detail: (MarkdownMarks(rawValue: marks) ?? .hide).detail,
                           selected: $marks, label: \.label)
            SettingsSwitch("Start with a bullet", "New and empty notes open ready for a list.", isOn: $defaultBullet)
            SettingsSwitch("Bullet after a heading", isOn: $bulletAfterHeading)
            SettingsSwitch("Two dashes make a long one", isOn: $joinsDashes)
            SettingsSwitch("Check spelling", isOn: $spellCheck)
            SettingsSwitch("Smooth cursor", isOn: $smoothCaret)
            SettingsSwitch("Hide the window while writing", "Focus mode always does. The sidebar and the buttons come back when you move the pointer.", isOn: $hidesWindow)
            SettingsSwitch("Show who wrote each line", "When off, an agent’s mark leaves after a day.", isOn: $lineAuthors)
        }
        .onChange(of: marks) { MacAppearance.changed() }
        .onChange(of: lineAuthors) { MacAppearance.changed() }
    }
}

// MARK: Daily notes

/// How daily notes are laid out, where they live and how their files are
/// named (kept in the vault's `.kore.json`, so every Kore reads the same),
/// and Quick Entry, which writes to today's.
private struct DailyNotesSettings: View {
    @Environment(MacSession.self) private var session
    @AppStorage(DailyLayoutPref.key) private var layout = DailyLayoutPref.page.rawValue
    @AppStorage(QuickEntry.enabledKey) private var quickEntry = true

    var body: some View {
        SettingsSection("Daily notes") {
            SettingsChoice("Layout", DailyLayoutPref.allCases, selected: $layout, label: \.label)
            if let store = session.store {
                DailyFilesFields(store: store).id(store.vaultID)
            } else {
                SettingsNote("Open a vault to set where its daily notes live.")
            }
            SettingsSwitch("Quick Entry", "Add a line to today from any app.", isOn: $quickEntry)
            if quickEntry {
                LabeledRow("Quick Entry shortcut") { QuickEntryShortcutField() }
            }
        }
        .onChange(of: quickEntry) { _, on in QuickEntry.shared.setEnabled(on) }
    }
}

/// The daily notes' folder and file name, saved together.
private struct DailyFilesFields: View {
    let store: VaultStore
    @Environment(MacSession.self) private var session
    @State private var folder: String
    @State private var format: String
    @State private var failure: String?

    init(store: VaultStore) {
        self.store = store
        _folder = State(initialValue: store.daily.folder)
        _format = State(initialValue: store.daily.format)
    }

    var body: some View {
        let problem = DailyLayout.problem(folder: folder, format: format)
        Group {
            LabeledRow("Folder", found) {
                SettingsTextField(placeholder: "Vault", text: $folder, mono: true, width: Self.fieldWidth)
                    .accessibilityLabel("Daily notes folder")
            }
            LabeledRow("File name", "Today is \(store.daily.path(for: .now))") {
                SettingsTextField(placeholder: "YYYY-MM-DD", text: $format, mono: true, width: Self.fieldWidth)
                    .accessibilityLabel("Daily note file name")
                    .help("YYYY, MM, DD, MMMM, dddd and the rest of Obsidian’s date tokens. / makes a subfolder.")
            }
            if let message = problem ?? failure { SettingsProblem(message) }
            if folder != store.daily.folder || format != store.daily.format {
                LabeledRow("Not saved yet") {
                    SettingsButton(title: "Save", kind: .primary, disabled: problem != nil) { apply(folder) }
                }
            } else if store.daily.source == .custom {
                LabeledRow("Set by you") {
                    SettingsButton(title: "Use what Kore finds") { apply(nil) }
                }
            }
        }
    }

    private static let fieldWidth: CGFloat = 200

    /// Where Kore read the layout, when it is not its own.
    private var found: String? {
        switch store.daily.source {
        case .obsidian, .files: store.daily.source.label
        case .kore, .custom: nil
        }
    }

    /// Nil goes back to the layout Kore finds in the vault.
    private func apply(_ chosen: String?) {
        do {
            try DailyLayout.save(folder: chosen, format: format, root: store.vault.root)
            store.reloadDaily()
            Task { await store.load() }
            // The phones follow the new daily setup through Kore Cloud.
            LayoutPublisher.shared.publish(store.vault, to: session.cloud?.client)
            folder = store.daily.folder
            format = store.daily.format
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}

// MARK: Dates and tasks

private struct DatesAndTasksSettings: View {
    @Environment(MacSession.self) private var session
    @AppStorage(MacAppearance.dateStyleKey) private var dateStyle = DateStyle.mdy.rawValue
    @AppStorage(MacAppearance.timeStyleKey) private var timeStyle = TimeStyle.h12.rawValue
    @AppStorage(MacAppearance.weekStartKey) private var weekStart = WeekStart.monday.rawValue
    @AppStorage(MacReminders.key) private var reminders = false

    var body: some View {
        SettingsSection("Dates and tasks") {
            LabeledRow("Date") {
                SettingsMenu(selection: $dateStyle, options: DateStyle.allCases.map { ($0.rawValue, DateDisplay.full(.now, $0)) })
            }
            LabeledRow("Week starts on") {
                SettingsMenu(selection: $weekStart, options: WeekStart.allCases.map { ($0.rawValue, $0.label) })
            }
            LabeledRow("Time") {
                SettingsMenu(selection: $timeStyle, options: TimeStyle.allCases.map { ($0.rawValue, $0.label) })
            }
            SettingsSwitch("Remind me of due tasks", "A summary in the morning, and a notification at the time you set.", isOn: $reminders)
        }
        .onChange(of: dateStyle) { MacAppearance.changed() }
        .onChange(of: timeStyle) { MacAppearance.changed() }
        .onChange(of: weekStart) { MacAppearance.changed() }
        .onChange(of: reminders) { _, now in
            Task {
                if now { await TaskReminders.requestIfNeeded() }
                await session.store?.loadTasks()
            }
        }
    }
}

// MARK: Links between notes

private struct NoteLinksSettings: View {
    @AppStorage(LinkPlace.besideKey) private var beside = true

    var body: some View {
        SettingsSection("Links between notes") {
            SettingsSwitch("Command-click opens beside", "When off, Command-click opens another tab.", isOn: $beside)
        }
    }
}

// MARK: Links

/// How a link pasted on its own line reads, per site, where web links open
/// and the browser's search engine. A look is applied at paste time, so
/// changing it never restyles a note. The keys are the shared
/// LinkLooks.defaultLook ones, the iPhone's too.
private struct LinksSettings: View {
    @AppStorage("links.youtube") private var youtube = LinkLook.preview.rawValue
    @AppStorage("links.x") private var posts = LinkLook.preview.rawValue
    @AppStorage("links.other") private var other = LinkLook.card.rawValue
    @AppStorage(MacBrowser.engineKey) private var engine = MacBrowser.Engine.duckduckgo.rawValue
    @AppStorage(MacBrowser.inAppKey) private var inApp = true

    var body: some View {
        SettingsSection("Links", footer: "For links on their own line. Right-click one to change just that one.") {
            site("YouTube videos", look: $youtube)
            site("X posts", look: $posts)
            site("Other links", look: $other)
            SettingsSwitch("Open links inside Kore", "Option-click does the opposite.", isOn: $inApp)
            LabeledRow("Search engine") {
                SettingsMenu(selection: $engine, options: MacBrowser.Engine.allCases.map { ($0.rawValue, $0.label) })
            }
        }
    }

    private func site(_ name: String, look: Binding<String>) -> some View {
        LabeledRow(name) { SettingsMenu(selection: look, options: LinkLook.allCases.map { ($0.rawValue, $0.title) }) }
    }
}

// MARK: Pasted links and files

/// Whether a paste also files a card under Links, Images, PDFs or Files.
/// Every kind starts off; cards already made stay where they are.
private struct PastedResourcesSettings: View {
    @AppStorage(PastedResources.Kind.link.key) private var links = false
    @AppStorage(PastedResources.keepTextKey) private var keepText = true
    @AppStorage(PastedResources.Kind.image.key) private var images = false
    @AppStorage(PastedResources.Kind.pdf.key) private var pdfs = false
    @AppStorage(PastedResources.Kind.file.key) private var files = false

    var body: some View {
        SettingsSection("Also make a card for what you paste") {
            SettingsSwitch("Links", isOn: $links)
            if links {
                SettingsSwitch("Keep the text of linked pages", "The article or the video transcript. Never for private notes.", isOn: $keepText)
            }
            SettingsSwitch("Images", isOn: $images)
            SettingsSwitch("PDFs", isOn: $pdfs)
            SettingsSwitch("Other files", isOn: $files)
        }
    }
}

// MARK: Templates

/// The vault's templates, Markdown files in its templates/ folder: rename, delete, add.
private struct TemplatesSettings: View {
    @Environment(MacSession.self) private var session
    @State private var templates: [NoteTemplates.Entry] = []

    var body: some View {
        SettingsSection("Templates", footer: "Insert them from the / menu in a note.") {
            if let store = session.store {
                ForEach(templates) { template in
                    TemplateRow(template: template, rename: { rename(template) }, delete: { askDelete(template) })
                }
                SettingsAddRow("New template") { create() }
                    .task(id: store.revision) { templates = NoteTemplates.list(in: store.vault) }
            } else {
                SettingsNote("Open a vault to see its templates.")
            }
        }
    }

    private func create() {
        session.show(NameDialog("New template", placeholder: "Template name", ok: "Create") { name in
            Task { await save(NoteTemplates.Entry(path: "", title: ""), named: name) }
        })
    }

    private func rename(_ template: NoteTemplates.Entry) {
        session.show(NameDialog("Rename template", initial: template.title, placeholder: "Template name", ok: "Rename") { name in
            Task { await save(template, named: name) }
        })
    }

    private func askDelete(_ template: NoteTemplates.Entry) {
        session.show(ConfirmDialog(title: "Move “\(template.title)” to Trash?", message: "Notes made from it keep their text.", ok: "Move to Trash", kind: .danger) {
            Task { await remove(template) }
        })
    }

    private struct TemplateRow: View {
        let template: NoteTemplates.Entry
        let rename: () -> Void
        let delete: () -> Void

        var body: some View {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: "Note", size: 16).foregroundStyle(MacTokens.text)
                Text(template.title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    StripButton(icon: "Pencil", help: "Rename \(template.title)", action: rename)
                    StripButton(icon: "Trash", help: "Move \(template.title) to Trash", action: delete)
                }
                // The glyph, not its 28 pt circle, stands on the card's margin.
                .padding(.trailing, -6)
            }
            .modifier(SettingsRowFrame(tall: false))
        }
    }

    /// Tauri's note-templates.ts: slugged file names, the name as `title:`.
    private func save(_ template: NoteTemplates.Entry, named title: String) async {
        guard let store = session.store else { return }
        if template.path.isEmpty {
            if let path = try? NoteTemplates.create(named: title, in: store.vault) { store.noteChangedOnDisk(path) }
        } else if await store.settle(template.path), let path = try? NoteTemplates.rename(template.path, to: title, in: store.vault) {
            store.noteChangedOnDisk(template.path)
            store.noteChangedOnDisk(path)
            session.follow(from: template.path, to: path)
        }
        store.onLocalChange?(nil)
        templates = NoteTemplates.list(in: store.vault)
    }

    private func remove(_ template: NoteTemplates.Entry) async {
        guard let store = session.store else { return }
        if await store.settle(template.path), (try? NoteTemplates.trash(template.path, in: store.vault)) != nil {
            store.noteChangedOnDisk(template.path)
            session.leave([template.path])
        }
        store.onLocalChange?(nil)
        templates = NoteTemplates.list(in: store.vault)
    }
}
