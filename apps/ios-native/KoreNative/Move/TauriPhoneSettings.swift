import Foundation

/// The old iPhone app's settings.json as this app's settings
/// (packages/core/src/settings/schema.ts). What was chosen here stays; a
/// value this app doesn't know is left out, and so is search by meaning: off
/// there meant its model was never downloaded, and this one needs no download.
@MainActor
enum TauriPhoneSettings {
    /// `root`: where the vault that was on this iPhone is now.
    static func apply(_ document: [String: Any], root: URL?, defaults: UserDefaults = .standard) {
        stored(document, defaults)
        appearance(document)
        routines(document, root: root)
        _ = TauriAISettings.providers(document)
        _ = TauriAISettings.prompts(document)
        _ = TauriAISettings.transcription(document, defaults)
        TauriAISettings.chat(document, defaults)
    }

    // MARK: Plain values

    /// Tauri key, this app's key, the values it knows.
    private static let choices: [(String, String, Set<String>)] = [
        ("dateFormat", DatePrefs.dateFormatKey, Set(DatePrefs.DateFormat.allCases.map(\.rawValue))),
        ("timeFormat", DatePrefs.timeFormatKey, Set(DatePrefs.TimeFormat.allCases.map(\.rawValue))),
        ("weekStartDay", DatePrefs.weekStartKey, Set(DatePrefs.WeekStart.allCases.map(\.rawValue))),
        ("pasteLinkLookYouTube", "links.youtube", Set(LinkLook.allCases.map(\.rawValue))),
        ("pasteLinkLookX", "links.x", Set(LinkLook.allCases.map(\.rawValue))),
        ("pasteLinkLookOther", "links.other", Set(LinkLook.allCases.map(\.rawValue))),
        ("allNotesView", "kore.allNotes.layout", ["list", "grid"]),
        ("allNotesSort", "kore.allNotes.sort", ["updated-desc", "updated-asc", "opened-desc", "title-asc", "title-desc"]),
        ("backlinksSort", "kore.backlinks.sort", ["date-desc", "date-asc", "title-asc", "title-desc", "mentions-desc", "mentions-asc"]),
        ("taskView", "kore.tasks.view", Set(TaskView.allCases.map(\.rawValue))),
    ]

    private static let switches: [(String, String)] = [
        ("editorSpellCheck", "editor.spellCheck"),
        ("editorDefaultBullet", "editor.defaultBullet"),
        ("editorBulletAfterHeading", "editor.bulletAfterHeading"),
        ("editorSmoothCaretAnimation", "editor.smoothCaret"),
        ("editorLineAuthors", EditorPrefs.lineAuthorsKey),
        ("taskReminders", DatePrefs.taskRemindersKey),
        ("contactsEnabled", ContactSuggestions.key),
        ("calendarEnabled", CalendarPrefs.key),
    ]

    static func stored(_ document: [String: Any], _ defaults: UserDefaults) {
        func put(_ value: Any, _ key: String) {
            if defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
        }
        for (old, key, known) in choices {
            if let value = document[old] as? String, known.contains(value) { put(value, key) }
        }
        for (old, key) in switches {
            if let value = document[old] as? Bool { put(value, key) }
        }
        if let name = document["editorTextSize"] as? String,
           let size = EditorPrefs.choices.first(where: { $0.title.lowercased() == name })?.size { put(Double(size), "editor.textSize") }
        if let folders = document["folderPagesWithSubfolders"] as? [String], !folders.isEmpty {
            put(folders.sorted().joined(separator: "\n"), "kore.folder.withSubfolders")
        }
        if let agent = document["activeAgentProfile"] as? String, !agent.isEmpty { put(agent, AgentProfiles.activeKey) }
        if let shown = document["taskFilters"] as? [String: Bool] {
            var filters = TaskFilters()
            for (key, field) in [("pinned", \TaskFilters.pinned), ("current", \.current), ("overdue", \.overdue),
                                 ("upcoming", \.upcoming), ("other", \.other), ("archived", \.archived)] {
                if let on = shown[key] { filters[keyPath: field] = on }
            }
            put(filters.rawValue, "kore.tasks.filters")
        }
    }

    // MARK: Appearance

    /// This app writes every appearance key at launch, so a choice made here
    /// is one that differs from the default.
    private static func appearance(_ document: [String: Any]) {
        func take<Choice: RawRepresentable & Equatable>(_ key: String, _ current: inout Choice, default initial: Choice) where Choice.RawValue == String {
            if current == initial, let value = (document[key] as? String).flatMap(Choice.init(rawValue:)) { current = value }
        }
        take("theme", &Appearance.theme, default: .system)
        // The old app stored its default, indigo, whether or not it was chosen.
        if document["accentColor"] as? String != AccentChoice.indigo.rawValue {
            take("accentColor", &Appearance.accent, default: .gray)
        }
        take("uiRadius", &Appearance.corners, default: .standard)
        take("editorFontFamily", &Appearance.font, default: .sans)
        take("editorLineSpacing", &Appearance.spacing, default: .normal)
        if document["hapticFeedback"] as? Bool == false { Appearance.haptics = false }
        Tokens.bodySize = Tokens.scaledBody()
        AppearanceSignal.shared.apply()
    }

    // MARK: Automations and connected apps

    /// An automation belongs to a vault by its folder: the one that was on
    /// this iPhone moved, the ones in iCloud Drive did not.
    private static func routines(_ document: [String: Any], root: URL?) {
        var all = AgentRoutineStore.load()
        for entry in document["agentRoutines"] as? [[String: Any]] ?? [] {
            guard let data = try? JSONSerialization.data(withJSONObject: entry),
                  var routine = try? JSONDecoder().decode(AgentRoutine.self, from: data),
                  !all.contains(where: { $0.id == routine.id }) else { continue }
            if let old = routine.graphRoot, !old.contains("/Mobile Documents/") { routine.graphRoot = root?.path }
            all.append(routine)
        }
        AgentRoutineStore.save(all)
    }

    /// Carries the sync window over, so a source goes on from its last run
    /// instead of importing everything again. Runs once the moved vault is
    /// open: a source that is on writes into whichever vault is.
    static func connectors(_ document: [String: Any]) {
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for id in ConnectorID.allCases {
            guard let old = (document["connectors"] as? [String: Any])?[id.rawValue] as? [String: Any], old["enabled"] as? Bool == true else { continue }
            func date(_ key: String) -> Date? {
                (old[key] as? String).flatMap { dates.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
            }
            ConnectorSettingsStore.adoptDevice(id, lastSyncedAt: date("lastSyncedAt"), importFrom: date("importFrom"))
        }
    }
}
