import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Quick Entry from anywhere (Tauri's quick-capture-root.tsx): ⇧⌘/ in any
/// app, or the Kore item in the menu bar, opens a small floating panel; Return
/// adds the line to today's daily note and the panel goes, without bringing
/// the Kore window forward. ⌘T reads the line as a task.
@MainActor
final class QuickEntry {
    static let shared = QuickEntry()

    private var panel: QuickEntryPanel?
    private var hotKey: EventHotKeyRef?

    /// Registers ⇧⌘/ system-wide. Carbon hot keys need no Accessibility
    /// permission; when the Kore app already holds the key, Kore's own
    /// Quick Entry answers it, which writes to the same note.
    /// Settings > Writing > Quick Entry (Tauri's quickCaptureEnabled, on by default).
    static let enabledKey = "kore.mac.quickEntry"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    private var handlerInstalled = false

    /// Turns the ⇧⌘/ shortcut on or off at once.
    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on { registerHotKey() } else if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
            close()
        }
    }

    func registerHotKey() {
        guard hotKey == nil, Self.enabled else { return }
        if !handlerInstalled {
            handlerInstalled = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                Task { @MainActor in QuickEntry.shared.toggle() }
                return noErr
            }, 1, &spec, nil, nil)
        }
        let id = EventHotKeyID(signature: OSType(0x4B4F5245), id: 1) // "KORE"
        let chord = Self.shortcut
        let status = RegisterEventHotKey(chord.keyCode, chord.carbonModifiers, id,
                                         GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr { print("[kore-mac] quick_entry_hotkey_taken \(status)") }
    }

    /// Settings > Writing > Quick Entry shortcut (Tauri's quickCaptureShortcut).
    static let shortcutKey = "kore.mac.quickEntry.shortcut"
    static var shortcut: QuickEntryShortcut {
        UserDefaults.standard.string(forKey: shortcutKey).flatMap(QuickEntryShortcut.init(stored:)) ?? .standard
    }

    /// Takes a new system-wide chord at once.
    func setShortcut(_ chord: QuickEntryShortcut) {
        UserDefaults.standard.set(chord.stored, forKey: Self.shortcutKey)
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        registerHotKey()
    }

    /// While Settings records a new chord, the old one must not open the panel.
    func suspend(_ on: Bool) {
        if on, let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil } else if !on { registerHotKey() }
    }

    func toggle() {
        if let panel, panel.isVisible { close(); return }
        show()
    }

    func show() {
        guard MacSession.current?.store != nil else {
            NSApp.activate()
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // On the display the pointer is on: the shortcut can be pressed from
        // any app, and the key window's screen may be another one.
        let pointer = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - frame.height * 0.22 - panel.frame.height))
        }
        panel.makeKeyAndOrderFront(nil)
    }

    func close() { panel?.orderOut(nil) }

    /// The panel, for the CI screenshots.
    var window: NSWindow? { panel }

    private func makePanel() -> QuickEntryPanel {
        let panel = QuickEntryPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 112),
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.contentView = NSHostingView(rootView: QuickEntryView(done: { [weak self] in self?.close() }))
        return panel
    }

    /// Adds `text` to today's daily note: a plain line, or with `asTask`
    /// a to-do. Returns false when there is no vault open.
    @discardableResult
    static func add(_ text: String, asTask: Bool) async -> Bool {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        guard !words.isEmpty, let store = MacSession.current?.store else { return false }
        let path = store.vault.todayPath()
        if asTask {
            return await store.addTask(words: words, due: nil, time: nil, priority: 0, to: path)
        }
        do {
            try store.vault.append("- " + words, to: path)
            store.noteChangedOnDisk(path)
            return true
        } catch {
            return false
        }
    }
}

/// A borderless panel that still takes the keyboard.
final class QuickEntryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

/// The panel's face: the field first, then where its line goes and the two
/// keys that finish it.
private struct QuickEntryView: View {
    private enum Target: String, CaseIterable, Identifiable {
        case note, task
        var id: Self { self }
    }

    let done: () -> Void
    @State private var text = ""
    @State private var target = Target.note.rawValue
    /// The field takes the keyboard again at each rise: as SwiftUI's own focus,
    /// it went to the picker for whoever moves between controls with the keyboard.
    @State private var focus = 0

    private var asTask: Bool { target == Target.task.rawValue }

    var body: some View {
        let card = RoundedRectangle(cornerRadius: MacTokens.radius2xl, style: .continuous)
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            KeyField(text: $text, placeholder: asTask ? "Call Anna tomorrow" : "What do you want to remember?",
                     size: 17, weight: .regular, accessibilityLabel: "Quick Entry", submit: submit, cancel: done, selectsAll: false, focusRequest: focus)
                .frame(height: 26)
            HStack(spacing: 14) {
                SegmentedPicker(Target.allCases, selected: $target) { $0 == .task ? "Task  ⌘T" : "Today’s note" }
                Spacer(minLength: 0)
                Text("↩ Add")
                Text("esc Close")
            }
            .font(MacTokens.meta)
            .foregroundStyle(MacTokens.textSecondary)
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.top, MacTokens.space4)
        .padding(.bottom, MacTokens.space3)
        .panelWidth(548)
        .background(card.fill(MacTokens.surface))
        // Floating over any app, the card needs its edge (Tauri's border-border).
        .overlay(card.strokeBorder(MacTokens.textMuted.opacity(0.18)).allowsHitTesting(false))
        .koreGlass(card, tint: MacTokens.surface.opacity(0.6), interactive: false)
        .background {
            Button("Switch between note and task") {
                withAnimation(MacTokens.snappy) { target = (asTask ? Target.note : .task).rawValue }
            }
            .keyboardShortcut("t")
            .opacity(0)
            .accessibilityHidden(true)
        }
        .padding(6)
        // The panel is kept between uses: each time it opens, the words take the keys.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if note.object is QuickEntryPanel { focus += 1 }
        }
        // A click on the picker takes the keys: hand them back to the words.
        .onChange(of: target) { focus += 1 }
    }

    private func submit() {
        let line = text
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task {
            if await QuickEntry.add(line, asTask: asTask) {
                text = ""
                done()
            }
        }
    }
}

/// One system-wide key chord: a key with Command, Control or Option, as
/// Tauri's quickCaptureBindingFromEvent allows.
struct QuickEntryShortcut: Equatable {
    let keyCode: UInt32
    let modifiers: NSEvent.ModifierFlags
    let key: String

    static let standard = QuickEntryShortcut(keyCode: UInt32(kVK_ANSI_Slash), modifiers: [.command, .shift], key: "/")

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection([.command, .control, .option, .shift])
        self.key = key
    }

    /// A pressed chord, nil when it has no Command, Control or Option or the
    /// key can't stand alone (a modifier, Return, Tab, Delete, Escape).
    init?(event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard !mods.intersection([.command, .control, .option]).isEmpty,
              let key = Self.name(event) else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: mods, key: key)
    }

    var stored: String { "\(keyCode)|\(modifiers.rawValue)|\(key)" }

    init?(stored: String) {
        let parts = stored.split(separator: "|", maxSplits: 2).map(String.init)
        guard parts.count == 3, let code = UInt32(parts[0]), let raw = UInt(parts[1]) else { return nil }
        self.init(keyCode: code, modifiers: NSEvent.ModifierFlags(rawValue: raw), key: parts[2])
    }

    var carbonModifiers: UInt32 {
        var flags = 0
        if modifiers.contains(.command) { flags |= cmdKey }
        if modifiers.contains(.shift) { flags |= shiftKey }
        if modifiers.contains(.option) { flags |= optionKey }
        if modifiers.contains(.control) { flags |= controlKey }
        return UInt32(flags)
    }

    /// As menus write it: ⌃⌥⇧⌘ then the key.
    var label: String {
        (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "") + key
    }

    static func isModifier(_ event: NSEvent) -> Bool {
        [kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift, kVK_Option, kVK_RightOption, kVK_Control, kVK_RightControl, kVK_Function].contains(Int(event.keyCode))
    }

    private static let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]

    private static func name(_ event: NSEvent) -> String? {
        switch Int(event.keyCode) {
        case kVK_Space: return "Space"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case let code where functionKeys.contains(code):
            return functionKeys.firstIndex(of: code).map { "F\($0 + 1)" }
        default:
            guard let chars = event.charactersIgnoringModifiers?.uppercased(), chars.count == 1,
                  let scalar = chars.unicodeScalars.first,
                  CharacterSet.alphanumerics.union(.punctuationCharacters).union(.symbols).contains(scalar) else { return nil }
            return chars
        }
    }
}
