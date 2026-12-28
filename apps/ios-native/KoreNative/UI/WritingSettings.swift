import SwiftUI

// Settings, Writing: the Dates, Templates and Tasks sections of
// Kore's Writing group (components/settings/date-time-section.tsx,
// templates-section.tsx, tasks-section.tsx). Each is drawn on the Writing page
// and, as every section is, inside Settings search.

// MARK: - Dates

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
        KoreSection(label: "Dates", footer: "Dates and times as Kore shows them, daily note titles included. The first day of the week sets the calendars. Daily note names stay YYYY-MM-DD.") {
            KoreMenuRow(title: "Date", options: dateFormats, selection: $dateFormat)
                .onChange(of: dateFormat) { _, value in DatePrefs.dateFormat = value; AppearanceSignal.shared.apply() }
            KoreMenuRow(title: "Week starts on", options: Self.weekStarts, selection: $weekStart)
                .onChange(of: weekStart) { _, value in DatePrefs.weekStart = value; AppearanceSignal.shared.apply() }
            KoreMenuRow(title: "Time", options: Self.timeFormats, selection: $timeFormat)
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
            KoreToggleRow(title: "Remind me of due tasks", isOn: $reminders)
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

// MARK: - Templates

/// The templates folder as a settings card: a row opens a template in the
/// editor, rename moves the file to the new name's slug, the bin sends it to
/// the vault's trash (recoverable), and New template creates one.
struct TemplatesControls: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.closeSettings) private var closeSettings
    @State private var templates: [NoteTemplates.Entry] = []
    @State private var naming: NameAsk?
    @State private var trashing: TrashAsk?
    @State private var failure: String?

    private var folder: String { NoteTemplates.Layout.load(root: store.vault.root).folder }

    var body: some View {
        KoreSection(label: "Templates", footer: "Insert them from the / menu in a note. They live in your vault’s \(folder)/ folder.") {
            ForEach(templates) { template in
                HStack(spacing: 0) {
                    Button { open(template.path) } label: {
                        KoreRow(title: template.title, subtitle: template.path).padding(.leading, Tokens.rowPadding)
                    }
                    .buttonStyle(KorePressStyle())
                    KoreIconButton(icon: "Pencil", label: "Rename \(template.title)", kind: .content, tint: Tokens.textSecondary) {
                        naming = NameAsk(title: "Rename template", name: template.title, hint: "Its title and its file take the new name.") { rename(template, to: $0) }
                    }
                    KoreIconButton(icon: "Trash", label: "Move \(template.title) to Trash", kind: .content, tint: Tokens.textSecondary) {
                        trashing = TrashAsk(name: template.title, onlyHere: TrashAsk.onlyHere(template.path, in: store)) { trash(template) }
                    }
                }
                .padding(.trailing, Tokens.space1)
                .accessibilityIdentifier("template-\(template.path)")
            }
            KoreButtonRow(row: KoreRow(glyph: "Plus", title: "New template", tint: Tokens.accent, glyphTint: Tokens.accent)) {
                naming = NameAsk(title: "New template", hint: "A Markdown file in your vault’s \(folder)/ folder.", save: create)
            }
            .accessibilityIdentifier("template-new")
        }
        .task { reload() }
        .asksName($naming)
        .asksTrash($trashing)
        .alert("Template", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private func reload() { templates = NoteTemplates.list(in: store.vault) }

    private func open(_ path: String) {
        IntentInbox.shared.openPath = path
        closeSettings?()
    }

    private func create(_ name: String) {
        do {
            let path = try NoteTemplates.create(named: name, in: store.vault)
            store.onLocalChange?(nil)
            reload()
            open(path)
        } catch { failure = error.localizedDescription }
    }

    private func rename(_ template: NoteTemplates.Entry, to name: String) {
        do {
            try NoteTemplates.rename(template.path, to: name, in: store.vault)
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
