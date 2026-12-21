import AppKit
import Carbon.HIToolbox

/// Brings the Kore app's (Tauri's) settings over once, so Kore Native picks
/// up where it left off: AI providers and the chat's model, saved prompts,
/// MCP tools, automations, remote access, Writing, Date & time, Appearance,
/// paste and browser choices (`~/Library/Application Support/kore/settings.json`,
/// src-tauri/src/settings.rs; shapes in packages/core/src/settings/).
///
/// Kore Native wins: a setting already chosen here is never overwritten,
/// and an entry of a list already here (same id, or the same provider,
/// name or label) is not added twice. Keys stay where they are: both apps
/// file them in the Keychain under the same names, and Keychain copies one
/// over the first time it is read. Runs before anything reads a setting.
@MainActor
enum TauriSettingsImport {
    static let doneKey = "kore.mac.tauriSettingsImported"
    /// UI tests point the import at a fixture instead of the real file.
    static let pathArgument = "-KoreTauriSettings"

    /// What one import brought over, for the notice and the tests.
    struct Report: Equatable {
        var settings = 0
        var providers = 0
        var prompts = 0
        var tools = 0
        var automations = 0
        var total: Int { settings + providers + prompts + tools + automations }
    }

    /// The line the window shows once: what came over.
    static func notice(_ report: Report) -> String {
        var parts: [String] = []
        func add(_ count: Int, _ one: String, _ many: String) { if count > 0 { parts.append("\(count) \(count == 1 ? one : many)") } }
        add(report.automations, "automation", "automations")
        add(report.providers, "AI provider", "AI providers")
        add(report.tools, "MCP tool", "MCP tools")
        add(report.prompts, "prompt", "prompts")
        add(report.settings, "setting", "settings")
        return "Brought over from Kore: " + parts.joined(separator: ", ")
    }

    static var settingsFile: URL {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: pathArgument), i + 1 < args.count { return URL(fileURLWithPath: args[i + 1]) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/kore/settings.json")
    }

    /// Once per Mac: nothing happens again after a file was read, even an empty one.
    @discardableResult
    static func runOnce(defaults: UserDefaults = .standard) -> Report? {
        let args = ProcessInfo.processInfo.arguments
        let fixture = args.contains(pathArgument)
        guard fixture || !MacSession.isPreviewRun else { return nil }
        guard fixture || defaults.object(forKey: doneKey) == nil,
              let data = try? Data(contentsOf: settingsFile),
              let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        defaults.set(Date().timeIntervalSince1970, forKey: doneKey)
        return apply(doc, defaults: defaults)
    }

    static func apply(_ doc: [String: Any], defaults: UserDefaults) -> Report {
        var report = Report()
        report.settings = scalars(doc, defaults)
        report.providers = providers(doc)
        report.prompts = prompts(doc)
        report.tools = tools(doc)
        report.automations = automations(doc)
        chat(doc, defaults)
        return report
    }

    // MARK: Plain settings

    /// Tauri key, Kore Native key, and the values Kore Native knows.
    private static let strings: [(String, String, Set<String>)] = [
        ("theme", MacAppearance.themeKey, Set(KoreTheme.allCases.map(\.rawValue))),
        ("accentColor", MacAppearance.accentKey, Set(KoreAccent.allCases.map(\.rawValue))),
        ("glassIntensity", GlassIntensity.key, Set(GlassIntensity.allCases.map(\.rawValue))),
        ("uiRadius", UICorners.key, Set(UICorners.allCases.map(\.rawValue))),
        ("uiDensity", UIDensity.key, Set(UIDensity.allCases.map(\.rawValue))),
        ("uiTextSize", UITextSize.key, Set(UITextSize.allCases.map(\.rawValue))),
        ("chatTextSize", ChatTextSize.key, Set(ChatTextSize.allCases.map(\.rawValue))),
        ("editorTextSize", MacAppearance.textSizeKey, Set(NoteTextSize.allCases.map(\.rawValue))),
        ("editorMarkdownSyntax", MacAppearance.marksKey, Set(MarkdownMarks.allCases.map(\.rawValue))),
        ("editorFontFamily", MacAppearance.noteFontKey, Set(NoteFont.allCases.map(\.rawValue))),
        ("editorLineSpacing", MacAppearance.lineSpacingKey, Set(LineSpacing.allCases.map(\.rawValue))),
        ("dailyLayout", DailyLayoutPref.key, Set(DailyLayoutPref.allCases.map(\.rawValue))),
        ("dateFormat", DatePrefs.dateFormatKey, Set(DateStyle.allCases.map(\.rawValue))),
        ("timeFormat", DatePrefs.timeFormatKey, Set(TimeStyle.allCases.map(\.rawValue))),
        ("weekStartDay", DatePrefs.weekStartKey, Set(WeekStart.allCases.map(\.rawValue))),
        ("browserSearchEngine", MacBrowser.engineKey, Set(MacBrowser.Engine.allCases.map(\.rawValue))),
        ("pasteLinkLookYouTube", "links.youtube", Set(LinkLook.allCases.map(\.rawValue))),
        ("pasteLinkLookX", "links.x", Set(LinkLook.allCases.map(\.rawValue))),
        ("pasteLinkLookOther", "links.other", Set(LinkLook.allCases.map(\.rawValue))),
    ]

    private static let flags: [(String, String)] = [
        ("editorSpellCheck", MacAppearance.spellKey),
        ("editorDefaultBullet", MacAppearance.defaultBulletKey),
        ("editorBulletAfterHeading", MacAppearance.bulletAfterHeadingKey),
        ("editorFullWidth", MacAppearance.fullWidthKey),
        ("editorLineAuthors", LineAuthors.showAllKey),
        ("hapticFeedback", MacAppearance.hapticsKey),
        ("sidebarTabs", MacSession.sidebarTabsKey),
        ("taskReminders", DatePrefs.taskRemindersKey),
        ("quickCaptureEnabled", QuickEntry.enabledKey),
        ("describeAssets", AssetOCR.autoKey),
        ("remoteAccessEnabled", RemoteAccess.enabledKey),
        ("remoteAccessReadOnly", RemoteAccess.readOnlyKey),
        ("contactsEnabled", ContactSuggestions.key),
        ("browserOpenLinksInApp", MacBrowser.inAppKey),
        ("pasteCollectLinks", "kore.pasteCollectLinks"),
        ("pasteCollectImages", "kore.pasteCollectImages"),
        ("pasteCollectPdfs", "kore.pasteCollectPdfs"),
        ("pasteCollectFiles", "kore.pasteCollectFiles"),
        ("pasteSaveLinkText", "kore.pasteSaveLinkText"),
    ]

    static func scalars(_ doc: [String: Any], _ defaults: UserDefaults) -> Int {
        var count = 0
        func put(_ value: Any, _ key: String) {
            guard defaults.object(forKey: key) == nil else { return }
            defaults.set(value, forKey: key)
            count += 1
        }
        for (tauri, native, known) in strings {
            if let value = doc[tauri] as? String, known.contains(value) { put(value, native) }
        }
        for (tauri, native) in flags {
            if let value = doc[tauri] as? Bool { put(value, native) }
        }
        if let hex = doc["customAccentColor"] as? String, AccentMix.color(hex) != nil { put(hex, MacAppearance.customAccentKey) }
        // Tauri's look is one of three; Kore Native has the glass one as a switch.
        if let look = doc["visualTheme"] as? String { put(look == "liquid-glass", MacGlass.key) }
        if let binding = doc["quickCaptureShortcut"] as? String, let chord = QuickEntryShortcut(tauri: binding) {
            put(chord.stored, QuickEntry.shortcutKey)
        }
        if let width = doc["sidebarWidth"] as? Double { put(width, "kore.mac.sidebarWidth") }
        if let format = doc["transcriptionFormat"] as? Bool, defaults.object(forKey: "ai.transcription.format") == nil {
            AIStore.shared.transcriptionFormat = format
            count += 1
        }
        if let language = doc["transcriptionLanguage"] as? String, !language.isEmpty, AIStore.shared.transcriptionLanguage.isEmpty {
            AIStore.shared.transcriptionLanguage = language
            count += 1
        }
        if let models = doc["transcriptionModels"] as? [String: String] {
            for (provider, model) in models where !model.isEmpty {
                guard let id = AIProviderID(rawValue: provider), (AIStore.shared.transcriptionModels[provider] ?? "").isEmpty else { continue }
                AIStore.shared.setTranscriptionModel(id, model)
                count += 1
            }
        }
        return count
    }

    // MARK: AI

    /// The API providers; the agent CLIs (Claude Code, Codex) Kore Native
    /// finds on the Mac by itself, and Cursor's never edits.
    private static func providers(_ doc: [String: Any]) -> Int {
        let entries = (doc["aiProviders"] as? [[String: Any]] ?? []).compactMap { entry -> AIProviderConfig? in
            guard let id = entry["id"] as? String, let kind = (entry["provider"] as? String).flatMap(AIProviderID.init(rawValue:)),
                  let model = entry["model"] as? String, !model.isEmpty else { return nil }
            return AIProviderConfig(id: id, provider: kind, model: model,
                                    baseURL: kind == .openAICompatible ? entry["baseUrl"] as? String : nil,
                                    keyHint: entry["keyHint"] as? String ?? "")
        }
        return AIStore.shared.adopt(entries, defaultID: doc["defaultAiProviderId"] as? String)
    }

    private static func prompts(_ doc: [String: Any]) -> Int {
        let entries = (doc["aiPrompts"] as? [[String: Any]] ?? []).compactMap { entry -> AIPrompt? in
            guard let id = entry["id"] as? String, let label = entry["label"] as? String, !label.isEmpty,
                  let body = entry["body"] as? String, !body.isEmpty else { return nil }
            return AIPrompt(id: id, label: label, body: body, mode: (entry["mode"] as? String).flatMap(AIPrompt.Mode.init(rawValue:)) ?? .replace)
        }
        return AIStore.shared.adoptPrompts(entries)
    }

    /// The chat's model, its extra instructions: only while Kore Native has none.
    private static func chat(_ doc: [String: Any], _ defaults: UserDefaults) {
        if defaults.object(forKey: "chat.model") == nil, let selection = doc["chatModelSelection"] as? [String: Any],
           let configID = selection["configId"] as? String, let model = selection["modelId"] as? String {
            let config = (doc["aiProviders"] as? [[String: Any]] ?? []).first { $0["id"] as? String == configID }
            switch config?["provider"] as? String {
            case ClaudeCodeEngine.id: ChatSettings.model = ChatModelChoice(providerID: ClaudeCodeEngine.id, model: model)
            case CodexEngine.id: ChatSettings.model = ChatModelChoice(providerID: CodexEngine.id, model: model)
            default: if AIStore.shared.provider(configID) != nil { ChatSettings.model = ChatModelChoice(providerID: configID, model: model) }
            }
        }
        if ChatSettings.customInstructions.isEmpty, let prompt = doc["chatSystemPrompt"] as? String, !prompt.isEmpty {
            ChatSettings.customInstructions = prompt
        }
    }

    private static func tools(_ doc: [String: Any]) -> Int {
        let servers = (doc["mcpServers"] as? [[String: Any]] ?? []).compactMap { entry -> McpServer? in
            guard let id = entry["id"] as? String, let name = entry["name"] as? String,
                  let transport = entry["transport"] as? [String: Any] else { return nil }
            let made: McpServer.Transport
            switch transport["kind"] as? String {
            case "stdio":
                guard let command = transport["command"] as? String, !command.isEmpty else { return nil }
                made = .stdio(command: command, args: transport["args"] as? [String] ?? [])
            case "http":
                guard let url = transport["url"] as? String, !url.isEmpty else { return nil }
                made = .http(url: url)
            default: return nil
            }
            return McpServer(id: id, name: name, transport: made, envKeys: entry["envKeys"] as? [String] ?? [],
                             enabled: entry["enabled"] as? Bool ?? true)
        }
        return McpServers.shared.adopt(servers)
    }

    // MARK: Automations

    private static func automations(_ doc: [String: Any]) -> Int {
        let known = Routines.shared.all
        let routines = (doc["agentRoutines"] as? [[String: Any]] ?? []).compactMap(routine).filter { made in
            !known.contains { $0.id == made.id || ($0.vaultRoot == made.vaultRoot && $0.name == made.name) }
        }
        Routines.shared.adopt(routines)
        return routines.count
    }

    /// One Tauri `agentRoutineSchema` entry; nil for one bound to no vault
    /// (it could not run there either) or one Kore Native can't read.
    nonisolated static func routine(_ entry: [String: Any]) -> Routine? {
        guard let root = entry["graphRoot"] as? String, !root.isEmpty,
              let name = entry["name"] as? String, !name.isEmpty,
              let prompt = entry["prompt"] as? String, !prompt.isEmpty,
              let schedule = (entry["schedule"] as? [String: Any]).flatMap(schedule) else { return nil }
        func date(_ key: String) -> Date? { (entry[key] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } }
        let runs = (entry["runs"] as? [[String: Any]] ?? []).compactMap { run -> Routine.Run? in
            guard let started = run["startedMs"] as? Double, let status = run["status"] as? String else { return nil }
            return Routine.Run(started: Date(timeIntervalSince1970: started / 1000), ok: status != "error",
                               error: run["error"] as? String, changed: run["changedPaths"] as? [String] ?? [],
                               skipped: status == "skipped" ? true : nil)
        }
        let script = (entry["script"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var made = Routine(vaultRoot: URL(fileURLWithPath: root).standardizedFileURL.path, name: name,
                           agentSlug: entry["agentSlug"] as? String, prompt: prompt, schedule: schedule)
        if let id = (entry["id"] as? String).flatMap(UUID.init(uuidString:)) { made.id = id }
        made.script = script?.isEmpty == false ? script : nil
        made.enabled = entry["enabled"] as? Bool ?? true
        made.lastRun = date("lastRunMs")
        made.runs = Array(runs.prefix(Routines.historyLimit))
        made.failures = entry["consecutiveFailures"] as? Int ?? 0
        made.retryAt = date("retryAtMs")
        made.retryContext = entry["retryContext"] as? String
        return made
    }

    nonisolated private static func schedule(_ raw: [String: Any]) -> Routine.Schedule? {
        switch raw["kind"] as? String {
        case "daily":
            guard let time = raw["time"] as? String else { return nil }
            return .daily(time: time)
        case "weekly":
            guard let day = raw["weekday"] as? Int, let time = raw["time"] as? String else { return nil }
            return .weekly(weekday: day, time: time)
        case "event":
            guard let event = (raw["event"] as? String).flatMap(Routine.Event.init(rawValue:)),
                  let tag = raw["tag"] as? String, !tag.isEmpty else { return nil }
            return .event(event, tag: tag)
        default:
            return nil
        }
    }
}

extension QuickEntryShortcut {
    /// A Tauri binding (`Mod-Shift-Slash`, quickCaptureShortcutSchema); nil
    /// for a key Kore Native can't register.
    init?(tauri binding: String) {
        var parts = binding.split(separator: "-").map(String.init)
        guard let name = parts.popLast(), let known = Self.tauriKeys[name] else { return nil }
        var modifiers: NSEvent.ModifierFlags = []
        for part in parts {
            switch part {
            case "Mod": modifiers.insert(.command)
            case "Ctrl": modifiers.insert(.control)
            case "Alt": modifiers.insert(.option)
            case "Shift": modifiers.insert(.shift)
            default: return nil
            }
        }
        guard !modifiers.intersection([.command, .control, .option]).isEmpty else { return nil }
        self.init(keyCode: UInt32(known.code), modifiers: modifiers, key: known.label)
    }

    /// Tauri's key names (QUICK_CAPTURE_KEYS) to virtual key codes and labels.
    private static let tauriKeys: [String: (code: Int, label: String)] = {
        var keys: [String: (code: Int, label: String)] = [
            "Space": (kVK_Space, "Space"), "Slash": (kVK_ANSI_Slash, "/"), "Backslash": (kVK_ANSI_Backslash, "\\"),
            "Comma": (kVK_ANSI_Comma, ","), "Period": (kVK_ANSI_Period, "."), "Semicolon": (kVK_ANSI_Semicolon, ";"),
            "Quote": (kVK_ANSI_Quote, "'"), "BracketLeft": (kVK_ANSI_LeftBracket, "["), "BracketRight": (kVK_ANSI_RightBracket, "]"),
            "Minus": (kVK_ANSI_Minus, "-"), "Equal": (kVK_ANSI_Equal, "="), "Backquote": (kVK_ANSI_Grave, "`"),
            "ArrowUp": (kVK_UpArrow, "↑"), "ArrowDown": (kVK_DownArrow, "↓"), "ArrowLeft": (kVK_LeftArrow, "←"), "ArrowRight": (kVK_RightArrow, "→"),
        ]
        let letters = [kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I,
                       kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R,
                       kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z]
        for (i, code) in letters.enumerated() {
            let letter = String(UnicodeScalar(UInt8(65 + i)))
            keys[letter] = (code, letter)
        }
        let digits = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (i, code) in digits.enumerated() { keys[String(i)] = (code, String(i)) }
        let functions = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]
        for (i, code) in functions.enumerated() { keys["F\(i + 1)"] = (code, "F\(i + 1)") }
        return keys
    }()
}
