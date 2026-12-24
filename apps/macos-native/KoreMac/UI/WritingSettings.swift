import AppKit
import SwiftUI

/// Settings > Writing (Tauri's Writing group): Editor, Date & time, Daily
/// notes and Note templates. Every change shows at once in open notes.
struct WritingSettings: View {
    @AppStorage(MacAppearance.marksKey) private var marks = MarkdownMarks.hide.rawValue
    @AppStorage(MacAppearance.textSizeKey) private var textSize = NoteTextSize.medium.rawValue
    @AppStorage(MacAppearance.noteFontKey) private var font = NoteFont.sans.rawValue
    @AppStorage(MacAppearance.lineSpacingKey) private var spacing = LineSpacing.normal.rawValue
    @AppStorage(MacAppearance.fullWidthKey) private var fullWidth = false
    @AppStorage(MacAppearance.spellKey) private var spellCheck = true
    @AppStorage(MacAppearance.defaultBulletKey) private var defaultBullet = true
    @AppStorage(MacAppearance.bulletAfterHeadingKey) private var bulletAfterHeading = true
    @AppStorage(MacSmoothCaret.key) private var smoothCaret = true
    @AppStorage(QuickEntry.enabledKey) private var quickEntry = true
    @AppStorage(DailyLayoutPref.key) private var dailyLayout = DailyLayoutPref.page.rawValue
    @AppStorage(LineAuthors.showAllKey) private var lineAuthors = false
    @AppStorage(MacAppearance.dateStyleKey) private var dateStyle = DateStyle.mdy.rawValue
    @AppStorage(MacAppearance.timeStyleKey) private var timeStyle = TimeStyle.h12.rawValue
    @AppStorage(MacAppearance.weekStartKey) private var weekStart = WeekStart.monday.rawValue

    var body: some View {
        SettingsSection("Editor") {
            SettingsField("Markdown syntax", "How literal markdown characters (**, `, etc.) are displayed while editing.") {
                OptionCards(MarkdownMarks.allCases, selected: $marks, label: \.label, detail: \.detail)
            }
            SettingsField("Text size", "The reading size of the note editor.") {
                OptionCards(NoteTextSize.allCases, selected: $textSize, label: \.label, detail: \.detail)
            }
            SettingsField("Font", "The typeface notes are written in.") {
                OptionCards(NoteFont.allCases, selected: $font, label: \.label, detail: \.detail)
            }
            SettingsField("Line spacing", "The vertical rhythm of note text.") {
                OptionCards(LineSpacing.allCases, selected: $spacing, label: \.label, detail: \.detail)
            }
            SettingsField("Daily notes", "How the daily notes are laid out on the Mac.") {
                OptionCards(DailyLayoutPref.allCases, selected: $dailyLayout, label: \.label, detail: \.detail)
            }
            SettingsSwitch("Full-width notes", "Stretch note text across the window with a small edge margin.", isOn: $fullWidth)
            SettingsSwitch("Show who wrote each line", "Tint what each agent last wrote in its own color. Without it, an agent’s lines stay tinted for a day after it writes.", isOn: $lineAuthors)
            SettingsSwitch("Check spelling", "Underline misspelled words while you type.", isOn: $spellCheck)
            SettingsSwitch("Start with a bullet", "New and empty notes open with a single bullet point, ready to type.", isOn: $defaultBullet)
            SettingsSwitch("Bullet after a heading", "Pressing Return at the end of a heading starts a new bullet.", isOn: $bulletAfterHeading)
            SettingsSwitch("Smooth caret animation", "Animate the text cursor as it moves while editing.", isOn: $smoothCaret)
            SettingsSwitch("Quick Entry", "Open a focused window from anywhere and add a line to today’s note.", isOn: $quickEntry)
            if quickEntry {
                LabeledRow("Quick Entry shortcut", "Click the shortcut, then press the key combination you want to use anywhere.") {
                    QuickEntryShortcutField()
                }
            }
        }
        .onChange(of: marks) { _, _ in MacAppearance.changed() }
        .onChange(of: lineAuthors) { _, _ in MacAppearance.changed() }
        .onChange(of: font) { _, _ in MacAppearance.changed() }
        .onChange(of: textSize) { _, _ in MacAppearance.changed() }
        .onChange(of: spacing) { _, _ in MacAppearance.changed() }
        .onChange(of: fullWidth) { _, _ in MacAppearance.changed() }
        .onChange(of: quickEntry) { _, on in QuickEntry.shared.setEnabled(on) }

        SettingsSection("Date & time") {
            SettingsField("Date format", "The style for dates shown throughout Kore, including daily note titles.") {
                SettingsMenu(selection: $dateStyle, options: DateStyle.allCases.map { ($0.rawValue, DateDisplay.full(.now, $0)) })
            }
            SettingsField("Start week on", "The first day shown in calendars.") {
                SettingsMenu(selection: $weekStart, options: WeekStart.allCases.map { ($0.rawValue, $0.label) })
            }
            SettingsField("Time format", "How times are shown throughout Kore: 8:22pm or 20:22.") {
                SettingsMenu(selection: $timeStyle, options: TimeStyle.allCases.map { ($0.rawValue, $0.label) })
            }
        }
        .onChange(of: dateStyle) { _, _ in MacAppearance.changed() }
        .onChange(of: timeStyle) { _, _ in MacAppearance.changed() }
        .onChange(of: weekStart) { _, _ in MacAppearance.changed() }

        DailyNotesSettings()
        TemplatesSettings()
        TaskRemindersSettings()
        LinksSettings()
        PastedResourcesSettings()
        BrowserSettings()
    }
}

// MARK: Browser

/// Settings > Writing > Browser (browser-section.tsx): the search engine of
/// Kore's browser, and whether web links in notes open there.
private struct BrowserSettings: View {
    @AppStorage(MacBrowser.engineKey) private var engine = MacBrowser.Engine.duckduckgo.rawValue
    @AppStorage(MacBrowser.inAppKey) private var inApp = true

    var body: some View {
        SettingsSection("Browser") {
            SettingsField("Search engine", "Used when you type a query instead of a URL in the browser address bar.") {
                OptionCards(MacBrowser.Engine.allCases, selected: $engine, columns: 3, label: \.label, detail: \.detail)
            }
            SettingsSwitch("Open links in the in-app browser", "Web links in notes open here. Option-click always does the opposite.", isOn: $inApp)
        }
    }
}

// MARK: Pasted links & files

/// Settings > Writing > Pasted links & files (pasted-resources-section.tsx):
/// whether a paste also files a card under Links, Images, PDFs or Files.
/// Every kind starts off; cards already made stay where they are.
private struct PastedResourcesSettings: View {
    @AppStorage(PastedResources.Kind.link.key) private var links = false
    @AppStorage(PastedResources.keepTextKey) private var keepText = true
    @AppStorage(PastedResources.Kind.image.key) private var images = false
    @AppStorage(PastedResources.Kind.pdf.key) private var pdfs = false
    @AppStorage(PastedResources.Kind.file.key) private var files = false

    var body: some View {
        SettingsSection("Pasted links & files") {
            SettingsSwitch("Save pasted links", "A pasted web link also gets its own card under Links, with every note it was pasted in.", isOn: $links)
            if links {
                SettingsSwitch("Keep the page text", "Saved link cards also keep the article’s text or the video’s transcript. Never for private notes.", isOn: $keepText)
            }
            SettingsSwitch("Save pasted images", "A pasted or dropped image also gets a card under Images.", isOn: $images)
            SettingsSwitch("Save pasted PDFs", "A pasted or dropped PDF also gets a card under PDFs.", isOn: $pdfs)
            SettingsSwitch("Save other pasted files", "Any other pasted or dropped file also gets a card under Files.", isOn: $files)
        }
    }
}

// MARK: Links

/// Settings > Writing > Links (links-section.tsx): how a link pasted on its
/// own line reads, per site. Applied at paste time, so changing it never
/// restyles a note; one link changes from its own menu. The keys are the
/// shared LinkLooks.defaultLook ones, the iPhone's too.
private struct LinksSettings: View {
    @AppStorage("links.youtube") private var youtube = LinkLook.preview.rawValue
    @AppStorage("links.x") private var x = LinkLook.preview.rawValue
    @AppStorage("links.other") private var other = LinkLook.card.rawValue

    private static let looks = LinkLook.allCases.map { ($0.rawValue, $0.title) }

    var body: some View {
        SettingsSection("Links") {
            SettingsNote("How a link you paste on its own line reads. Right-click any link to change it.")
            site("YouTube videos", mark: Image("BrandYouTube"), look: $youtube)
            site("X posts", mark: Image("BrandX"), look: $x)
            site("Other links", mark: Image(KoreIcon.asset("Globe", size: 16)), look: $other)
        }
    }

    private func site(_ label: String, mark: Image, look: Binding<String>) -> some View {
        HStack(spacing: MacTokens.space3) {
            mark.renderingMode(.template).resizable().scaledToFit()
                .frame(width: 16, height: 16)
                .foregroundStyle(MacTokens.text)
                .frame(width: 32, height: 32)
                .background(Circle().fill(MacTokens.surfaceActive))
                .accessibilityHidden(true)
            Text(label).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text).lineLimit(1)
            Spacer(minLength: MacTokens.space4)
            SettingsMenu(selection: look, options: Self.looks, width: 144)
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 6)
    }
}

// MARK: Tasks

/// Settings > Writing > Tasks (tasks-section.tsx): reminders for due tasks.
private struct TaskRemindersSettings: View {
    @Environment(MacSession.self) private var session
    @AppStorage(MacReminders.key) private var on = false

    var body: some View {
        SettingsSection("Tasks") {
            SettingsSwitch("Due-task reminders", "A morning summary of date-only due and overdue tasks, plus a notification at the @HH:MM on a timed task.", isOn: $on)
        }
        .onChange(of: on) { _, now in
            Task {
                if now { await TaskReminders.requestIfNeeded() }
                await session.store?.loadTasks()
            }
        }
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
        SettingsSection("Daily notes") {
            if let store = session.store {
                let problem = DailyLayout.problem(folder: folder, format: format)
                let changed = folder != store.daily.folder || format != store.daily.format
                HStack(spacing: 6) {
                    KoreIcon(name: "CalendarDays", size: 14)
                    Text(store.daily.source.label).font(MacTokens.font(MacTokens.textXs))
                }
                .foregroundStyle(MacTokens.textMuted)
                .padding(.horizontal, MacTokens.space4).padding(.top, 14)
                LabeledRow("Folder", "Where daily notes live. Empty means the vault root.") {
                    SettingsTextField(placeholder: "Vault root", text: $folder)
                }
                LabeledRow("File name", "YYYY, MM, DD, MMMM, dddd and the rest of Obsidian’s date tokens.") {
                    SettingsTextField(placeholder: "YYYY-MM-DD", text: $format, mono: true)
                }
                HStack(spacing: MacTokens.space2) {
                    if let message = problem ?? failure {
                        Text(message).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.warning)
                    } else {
                        Text("Today → \(store.daily.path(for: .now))")
                            .font(.system(size: 11, design: .monospaced)).foregroundStyle(MacTokens.textSecondary)
                    }
                    Spacer()
                    if changed {
                        SettingsButton(title: "Save", kind: .primary, disabled: problem != nil) { apply(folder, store) }
                    } else if store.daily.source == .custom {
                        SettingsButton(title: "Use what Kore finds") { apply(nil, store) }
                    } else {
                        Text("/ makes a subfolder").font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted)
                    }
                }
                .padding(.horizontal, MacTokens.space4).padding(.bottom, 14).padding(.top, 2)
            } else {
                SettingsNote("Open a vault to set where its daily notes live.")
            }
        }
        .task(id: session.store?.vaultID) {
            guard let store = session.store else { return }
            folder = store.daily.folder
            format = store.daily.format
        }
    }

    private func apply(_ chosen: String?, _ store: VaultStore) {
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

// MARK: Note templates

/// The vault's templates (Tauri's templates-section.tsx): rename, delete, add.
private struct TemplatesSettings: View {
    @Environment(MacSession.self) private var session
    @State private var templates: [NoteTemplates.Entry] = []
    @State private var renaming: NoteTemplates.Entry?
    @State private var deleting: NoteTemplates.Entry?
    @State private var name = ""

    var body: some View {
        SettingsSection("Note templates") {
            if let store = session.store {
                SettingsField("Note templates", "Markdown files in your vault’s templates/ folder, inserted from the / menu in a note.") {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(templates) { template in
                            TemplateRow(template: template, rename: { name = template.title; renaming = template }, delete: { deleting = template })
                        }
                        SettingsButton(title: "New template", icon: "Plus") { name = ""; renaming = NoteTemplates.Entry(path: "", title: "") }
                            .padding(.top, templates.isEmpty ? 0 : MacTokens.space2)
                    }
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

    private struct TemplateRow: View {
        let template: NoteTemplates.Entry
        let rename: () -> Void
        let delete: () -> Void
        @State private var hovering = false

        var body: some View {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: "Note", size: 14).foregroundStyle(MacTokens.textMuted)
                Text(template.title).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text)
                Spacer()
                StripButton(icon: "Pencil", help: "Rename \(template.title)", action: rename)
                StripButton(icon: "Close", help: "Delete \(template.title)", action: delete)
            }
            .padding(.horizontal, MacTokens.space2)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
            .onHover { hovering = $0 }
        }
    }

    /// Tauri's note-templates.ts: slugged file names, the name as `title:`.
    private func save(_ template: NoteTemplates.Entry) async {
        guard let store = session.store else { return }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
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

/// Tauri's settings select: a bordered menu button showing the chosen value.
struct SettingsMenu: View {
    @Binding var selection: String
    let options: [(String, String)]
    var width: CGFloat = 176

    var body: some View {
        Menu {
            ForEach(options, id: \.0) { value, label in
                Button(label) { selection = value }
            }
        } label: {
            SettingsMenuLabel(text: options.first { $0.0 == selection }?.1 ?? selection, width: width) {}
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// What a Settings menu shows closed: the pick, after its mark when it has one.
struct SettingsMenuLabel<Mark: View>: View {
    let text: String
    let width: CGFloat
    @ViewBuilder let mark: Mark

    var body: some View {
        HStack {
            mark
            Text(text)
                .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text).lineLimit(1)
            Spacer(minLength: 4)
            KoreIcon(name: "ChevronDown", size: 12).foregroundStyle(MacTokens.textMuted)
        }
        .padding(.horizontal, 10)
        .frame(width: width, height: 32)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surface))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(MacTokens.textMuted.opacity(0.22), lineWidth: 1).allowsHitTesting(false))
        .contentShape(Rectangle())
    }
}

/// Tauri's settings input: a bordered field on the page surface. Without a width it fills the room it is in.
struct SettingsTextField: View {
    let placeholder: String
    @Binding var text: String
    var mono = false
    var width: CGFloat? = 240
    var secure = false

    var body: some View {
        Group {
            if secure {
                SecureField("", text: $text, prompt: Text(placeholder).foregroundStyle(MacTokens.textMuted))
            } else {
                TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(MacTokens.textMuted))
            }
        }
            .textFieldStyle(.plain)
            .font(mono ? .system(size: 13, design: .monospaced) : MacTokens.font(MacTokens.textSm))
            .foregroundStyle(MacTokens.text)
            .padding(.horizontal, 10)
            .frame(width: width, height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surface))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(MacTokens.textMuted.opacity(0.22), lineWidth: 1).allowsHitTesting(false))
    }
}

/// Tauri's QuickEntryShortcutField: click, then press the chord; Esc cancels.
private struct QuickEntryShortcutField: View {
    @State private var chord = QuickEntry.shortcut
    @State private var recording = false
    @State private var error: String?
    @State private var monitor: Any?

    var body: some View {
        VStack(alignment: .trailing, spacing: MacTokens.space1) {
            Button { recording ? stop() : start() } label: {
                HStack(spacing: MacTokens.space4) {
                    Text(recording ? "Press shortcut…" : chord.label)
                        .font(recording ? MacTokens.font(MacTokens.textXs) : Font(MacTokens.mono(12)))
                        .foregroundStyle(recording ? MacTokens.textMuted : MacTokens.text)
                    Text(recording ? "Esc to cancel" : "Change")
                        .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                }
                .padding(.horizontal, 10)
                .frame(minWidth: 176, minHeight: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(MacTokens.surface))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(recording ? MacTokens.accent : MacTokens.textMuted.opacity(0.22), lineWidth: recording ? 2 : 1)
                    .allowsHitTesting(false))
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .accessibilityIdentifier("settings.quickEntryShortcut")
            .accessibilityLabel("Quick Entry shortcut")
            .accessibilityValue(recording ? "Press shortcut" : chord.label)
            if let error {
                Text(error).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        error = nil
        QuickEntry.shared.suspend(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { record(event) }
            return nil
        }
    }

    private func record(_ event: NSEvent) {
        if event.keyCode == 53 { stop(); return } // Esc
        guard let next = QuickEntryShortcut(event: event) else {
            // A modifier alone keeps the recorder armed, as on Tauri.
            if QuickEntryShortcut.isModifier(event) { return }
            error = "Use a letter, number, arrow, or punctuation key with Command, Ctrl, or Alt."
            return
        }
        chord = next
        QuickEntry.shared.setShortcut(next)
        stop()
    }

    private func stop() {
        guard recording || monitor != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { recording = false; QuickEntry.shared.suspend(false) }
    }
}
