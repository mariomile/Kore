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
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_Slash), UInt32(cmdKey | shiftKey), id,
                                         GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr { print("[kore-mac] quick_entry_hotkey_taken \(status)") }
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

/// The panel's face: Kore's Quick Entry card (icon tile, title, where the line
/// goes, Esc to close), then the one field.
private struct QuickEntryView: View {
    let done: () -> Void
    @State private var text = ""
    @State private var asTask = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            HStack(spacing: 10) {
                KoreIcon(name: asTask ? "Checklist" : "NotePlus", size: 16)
                    .foregroundStyle(MacTokens.accentSoftText)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.accentSoft))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Quick Entry").font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                    Text(asTask ? "Task, saved to today’s note" : "Saved to today’s note")
                        .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 0)
                Button { asTask.toggle() } label: {
                    Text("Task  ⌘T")
                        .font(MacTokens.font(MacTokens.textXs, asTask ? .medium : .regular))
                        .foregroundStyle(asTask ? MacTokens.accentSoftText : MacTokens.textSecondary)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(Capsule().fill(asTask ? MacTokens.accentSoft : MacTokens.surfaceHover))
                }
                .buttonStyle(.korePlain)
                .keyboardShortcut("t")
                Text("esc  Close").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            }
            TextField(asTask ? "Call Anna tomorrow" : "What do you want to remember?", text: $text)
                .textFieldStyle(.plain)
                .font(MacTokens.font(MacTokens.textBase))
                .foregroundStyle(MacTokens.text)
                .focused($focused)
                .onSubmit(submit)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 548)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surface))
        // Floating over any app, the card needs its edge (Tauri's border-border).
        .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.textMuted.opacity(0.18)).allowsHitTesting(false))
        .koreGlass(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous), tint: MacTokens.surface.opacity(0.6), interactive: false)
        .padding(6)
        .animation(MacTokens.snappy, value: asTask)
        .onAppear { focused = true }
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
