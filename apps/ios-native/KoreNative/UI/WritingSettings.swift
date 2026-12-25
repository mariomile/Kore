import SwiftUI

// Settings, Writing: the Date & time, Note templates and Tasks sections of
// Kore's Writing group (components/settings/date-time-section.tsx,
// templates-section.tsx, tasks-section.tsx). Each is drawn on the Writing page
// and, as every section is, inside Settings search.

// MARK: - Date & time

/// Date format, first day of the week and time format. Device-local, like
/// Kore's settings document: `DatePrefs` keeps them under the same keys and
/// values, and every date, week and time Kore Native draws reads them.
struct DateTimeControls: View {
    @State private var dateFormat = DatePrefs.dateFormat
    @State private var weekStart = DatePrefs.weekStart
    @State private var timeFormat = DatePrefs.timeFormat

    private static let weekStarts: [(value: DatePrefs.WeekStart, title: String)] = [(.sunday, "Sunday"), (.monday, "Monday"), (.saturday, "Saturday")]
    private static let timeFormats: [(value: DatePrefs.TimeFormat, title: String)] = [(.h12, "12-hour"), (.h24, "24-hour")]

    /// The options show today in their own format, so the day and month order is seen, not described.
    private var dateFormats: [(value: DatePrefs.DateFormat, title: String)] {
        DatePrefs.DateFormat.allCases.map { ($0, DatePrefs.fullDate(.now, $0)) }
    }

    var body: some View {
        KoreSection(label: "Date & time", footer: "Dates and times as Kore shows them, daily note titles included. The first day of the week sets the calendars. Daily note names stay YYYY-MM-DD.") {
            KoreMenuRow(title: "Date format", options: dateFormats, selection: $dateFormat)
                .onChange(of: dateFormat) { _, value in DatePrefs.dateFormat = value; AppearanceSignal.shared.apply() }
            KoreMenuRow(title: "Start week on", options: Self.weekStarts, selection: $weekStart)
                .onChange(of: weekStart) { _, value in DatePrefs.weekStart = value; AppearanceSignal.shared.apply() }
            KoreMenuRow(title: "Time format", options: Self.timeFormats, selection: $timeFormat)
                .onChange(of: timeFormat) { _, value in DatePrefs.timeFormat = value; AppearanceSignal.shared.apply() }
        }
    }
}

// MARK: - Tasks

/// Due-task reminders (`taskReminders`). Turning it on also asks iOS for
/// notification permission; a refusal leaves the setting on and the
/// notifications withheld until it is granted in Settings, as on the Mac.
struct TasksControls: View {
    @Environment(VaultStore.self) private var store
    @State private var reminders = DatePrefs.taskReminders

    var body: some View {
        KoreSection(label: "Tasks", footer: "A daily summary of date-only due and overdue tasks, plus a notification at the @HH:MM on a timed task.") {
            KoreToggleRow(title: "Due-task reminders", isOn: $reminders)
                .accessibilityIdentifier("task-reminders")
                .onChange(of: reminders) { _, on in
                    DatePrefs.taskReminders = on
                    let tasks = store.tasks ?? []
                    Task {
                        if on { await TaskReminders.requestIfNeeded() }
                        await TaskReminders.reschedule(tasks)
                    }
                }
        }
    }
}

// MARK: - Note templates

/// The templates folder as a settings card: a row opens a template in the
/// editor, rename moves the file to the new name's slug, delete sends it to
/// the vault's trash (recoverable), and New template creates one.
struct TemplatesControls: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.closeSettings) private var closeSettings
    @State private var templates: [NoteTemplates.Entry] = []
    @State private var naming = false
    @State private var newName = ""
    @State private var renaming: NoteTemplates.Entry?
    @State private var renamed = ""
    @State private var deleting: NoteTemplates.Entry?
    @State private var failure: String?

    private var folder: String { NoteTemplates.Layout.load(root: store.vault.root).folder }

    var body: some View {
        KoreSection(label: "Note templates", footer: "Markdown files in your vault’s \(folder)/ folder, inserted from the / menu.") {
            ForEach(templates) { template in
                HStack(spacing: 0) {
                    Button { open(template.path) } label: {
                        KoreRow(title: template.title, subtitle: template.path).padding(.leading, Tokens.rowPadding)
                    }
                    .buttonStyle(KorePressStyle())
                    KoreIconButton(icon: "Pencil", label: "Rename \(template.title)", kind: .content, tint: Tokens.textSecondary) {
                        renamed = template.title
                        renaming = template
                    }
                    KoreIconButton(icon: "Trash", label: "Delete \(template.title)", kind: .content, tint: Tokens.textSecondary) { deleting = template }
                }
                .padding(.trailing, Tokens.space1)
                .accessibilityIdentifier("template-\(template.path)")
            }
            KoreButtonRow(row: KoreRow(glyph: "Plus", title: "New template", tint: Tokens.accent, glyphTint: Tokens.accent)) {
                newName = ""
                naming = true
            }
            .accessibilityIdentifier("template-new")
        }
        .task { reload() }
        .alert("New template", isPresented: $naming) {
            TextField("Template name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { create() }
        } message: { Text("A Markdown file in your vault’s \(folder)/ folder.") }
        .alert("Rename template", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Template name", text: $renamed)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let renaming { rename(renaming) } }
        } message: { Text("Renames the template: its title and its file’s slug.") }
        .confirmationDialog("Delete template?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let deleting { trash(deleting) } }
        } message: {
            Text("“\(deleting?.title ?? "")” moves to the trash and can be recovered from there.")
        }
        .alert("Template", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private func reload() { templates = NoteTemplates.list(in: store.vault) }

    private func open(_ path: String) {
        IntentInbox.shared.openPath = path
        closeSettings()
    }

    private func create() {
        do {
            let path = try NoteTemplates.create(named: newName, in: store.vault)
            store.onLocalChange?(nil)
            reload()
            open(path)
        } catch { failure = error.localizedDescription }
    }

    private func rename(_ template: NoteTemplates.Entry) {
        do {
            try NoteTemplates.rename(template.path, to: renamed, in: store.vault)
            store.onLocalChange?(nil)
            reload()
        } catch { failure = error.localizedDescription }
    }

    private func trash(_ template: NoteTemplates.Entry) {
        do {
            try NoteTemplates.trash(template.path, in: store.vault)
            store.onLocalChange?(nil)
            reload()
        } catch { failure = error.localizedDescription }
    }
}
