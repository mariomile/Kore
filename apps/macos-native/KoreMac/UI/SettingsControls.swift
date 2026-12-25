import AppKit
import SwiftUI

// The controls on the right of a Settings row, and in Kore's dialogs. The
// rows are in SettingsBlocks.swift.

extension ColorScheme {
    /// What stands a step off the tone under it (a button, a picked segment):
    /// light lifts it to the surface, dark steps it up the ramp.
    var raised: Color { self == .dark ? MacTokens.surfaceActive : MacTokens.surface }
    /// A card that lies on the page: a tone under it in light, above it in dark.
    var sunken: Color { self == .dark ? MacTokens.surfaceHover : MacTokens.surfaceApp }
    /// The same card under the pointer.
    var sunkenHover: Color { self == .dark ? MacTokens.surfaceActive : MacTokens.surfaceHover }
}

/// The capsule of a control that stands off its card, a tone darker under the pointer.
struct RaisedPill: View {
    var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Capsule().fill(scheme.raised)
            .shadow(color: .black.opacity(scheme == .light ? 0.1 : 0), radius: 1, y: 0.5)
            .decoration { Capsule().fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering) }
    }
}

extension ToggleStyle where Self == KoreSwitchStyle {
    /// Every switch in the app wears it, with its `controlSize`.
    @MainActor static var kore: KoreSwitchStyle {
        KoreSwitchStyle(fill: MacTokens.accentFill, darkKnob: MacTokens.isNeutral ? MacTokens.surface : nil, size: KoreSwitchStyle.systemSize(_:))
    }
    /// The switch alone, for a row that shows the words itself.
    @MainActor static var koreBare: KoreSwitchStyle {
        var style = KoreSwitchStyle.kore
        style.isBare = true
        return style
    }
}

private extension KoreSwitchStyle {
    @MainActor static let sizes: [ControlSize: CGSize] = [.mini: measure(.mini), .small: measure(.small)]
    @MainActor static let regular = measure(.regular)

    @MainActor static func systemSize(_ size: ControlSize) -> CGSize { sizes[size] ?? regular }

    @MainActor static func measure(_ size: NSControl.ControlSize) -> CGSize {
        let control = NSSwitch()
        control.controlSize = size
        return control.intrinsicContentSize
    }
}

/// The settings switch on its own, for a row that lays out its own label.
struct SettingsKnob: View {
    let label: String
    @Binding var isOn: Bool

    init(_ label: String, isOn: Binding<Bool>) {
        self.label = label
        self._isOn = isOn
    }

    var body: some View {
        Toggle(label, isOn: $isOn).toggleStyle(.koreBare).controlSize(.small)
            .onChange(of: isOn) { MacAppearance.knock() }
    }
}

/// Kore's button: a 28 pt capsule with its words, in Settings, on cards and
/// in dialogs.
struct SettingsButton: View {
    /// `plain` stands off its card, `soft` is a tone on it, `primary` is the
    /// one to press, `danger` the one that takes something away. `quiet` is
    /// only words until the pointer is on them, `link` only words, and
    /// `removal` red words at a row's end, standing on the card's margin.
    enum Kind { case plain, soft, primary, danger, removal, link, quiet }
    let title: String
    var icon: String? = nil
    var kind: Kind = .plain
    /// A dialog's own button: taller, and as wide as its column.
    var wide = false
    /// Its work is under way: it turns, and takes no second click.
    var working = false
    var disabled = false
    /// The keys that press it, when they are not Return.
    var keys: String? = nil
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.inDialogFoot) private var inDialogFoot
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if working { ProgressView().controlSize(.small) }
                if let icon { KoreIcon(name: icon, size: 14) }
                Text(title)
                    .font(MacTokens.font(MacTokens.textXs, inDialogFoot || kind == .primary ? .medium : .regular))
                    .lineLimit(1)
                if let keys { Text(keys).font(MacTokens.secondary).opacity(0.7) }
            }
            .fixedSize(horizontal: !wide, vertical: false)
            .foregroundStyle(ink)
            .padding(.horizontal, kind == .link ? 0 : inDialogFoot ? MacTokens.space4 : MacTokens.space3)
            .frame(maxWidth: wide ? .infinity : nil)
            .frame(height: wide ? 36 : inDialogFoot ? MacTokens.space8 : MacTokens.rowSingle)
            .background {
                if kind == .plain { RaisedPill(hovering: hovering) } else { Capsule().fill(tone).toneFade(hovering) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .disabled(disabled || working)
        .opacity(disabled || !enabled ? 0.5 : 1)
        // Also on a page, where SwiftUI's own hover never fires.
        .onHover { hovering = $0 }
        .padding(.trailing, kind == .removal ? -MacTokens.space3 : 0)
    }

    private var ink: Color {
        switch kind {
        case .plain, .soft: MacTokens.text
        case .primary: MacTokens.textOnAccent
        case .danger, .removal: MacTokens.destructive
        case .link: MacTokens.accent.opacity(hovering ? 0.8 : 1)
        case .quiet: hovering ? MacTokens.text : MacTokens.textSecondary
        }
    }

    private var tone: Color {
        switch kind {
        case .soft: hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover
        case .primary: MacTokens.accentFill.opacity(hovering ? 0.88 : 1)
        case .danger: MacTokens.destructive.opacity(hovering ? 0.16 : 0.1)
        case .removal: MacTokens.destructive.opacity(hovering ? 0.1 : 0)
        case .plain, .link: .clear
        case .quiet: hovering ? MacTokens.surfaceHover : .clear
        }
    }
}

/// A command or an address to take along: a click anywhere copies it.
struct SettingsCopyPill: View {
    let text: String
    @State private var copied = false
    @State private var hovering = false

    init(_ text: String) { self.text = text }

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        } label: {
            HStack(spacing: MacTokens.space2) {
                Text(text).font(Font(MacTokens.mono(12))).foregroundStyle(MacTokens.text)
                    .lineLimit(1).truncationMode(.middle)
                KoreIcon(name: copied ? "Check" : "Copy", size: 14).foregroundStyle(MacTokens.textSecondary)
            }
            .padding(.leading, MacTokens.space3).padding(.trailing, 10)
            .frame(height: MacTokens.rowSingle)
            .background(RaisedPill(hovering: hovering))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
        .help(text)
        .accessibilityLabel("Copy \(text)")
        .accessibilityValue(copied ? "Copied" : "")
    }
}

/// One of a few values, in a menu: the pick in quiet words at the row's end.
struct SettingsMenu: View {
    @Binding var selection: String
    let options: [(String, String)]
    /// Among a form's fields, where nothing else says it can be pressed.
    var inForm = false

    var body: some View {
        Menu {
            ForEach(options, id: \.0) { value, label in
                Toggle(label, isOn: Binding(get: { value == selection }, set: { _ in selection = value }))
            }
        } label: {
            SettingsMenuLabel(text: options.first { $0.0 == selection }?.1 ?? selection, inForm: inForm) {}
        }
        .settingsMenu(inForm: inForm)
    }
}

extension View {
    /// A menu drawn by its own label; at a row's end its words, not its
    /// capsule, stand on the card's margin.
    func settingsMenu(inForm: Bool = false) -> some View {
        menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.trailing, inForm ? 0 : -SettingsMenuInset.value)
    }
}

private enum SettingsMenuInset { static let value: CGFloat = 10 }

/// What a Settings menu shows closed: the pick, after its mark when it has one.
struct SettingsMenuLabel<Mark: View>: View {
    let text: String
    var inForm = false
    @ViewBuilder let mark: Mark
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            mark
            Text(text).font(MacTokens.control).lineLimit(1)
            KoreIcon(name: "ChevronDown", size: 12)
        }
        .foregroundStyle(inForm ? MacTokens.text : MacTokens.textSecondary)
        .padding(.horizontal, SettingsMenuInset.value)
        .frame(height: MacTokens.rowSingle)
        .background {
            if inForm { RaisedPill(hovering: hovering) } else { Capsule().fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering) }
        }
        .contentShape(Capsule())
        .onHover { hovering = $0 }
    }
}

/// A field to type a setting in. Without a width it fills the room it is in.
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
        .font(mono ? Font(MacTokens.mono(12)) : MacTokens.control)
        .foregroundStyle(MacTokens.text)
        .padding(.horizontal, MacTokens.space3)
        .frame(width: width, height: 32)
        .background(SettingsFieldSurface())
    }
}

/// A few lines of free text: on a section's card in line with its rows, or
/// a field of its own in a form.
struct SettingsTextArea: View {
    let placeholder: String
    @Binding var text: String
    let height: CGFloat
    let mono: Bool
    let inForm: Bool

    init(_ placeholder: String, text: Binding<String>, height: CGFloat = 92, mono: Bool = false, inForm: Bool = false) {
        self.placeholder = placeholder
        self._text = text
        self.height = height
        self.mono = mono
        self.inForm = inForm
    }

    /// What the text view itself puts before each line.
    private static let lineInset: CGFloat = 5

    private var font: Font { mono ? Font(MacTokens.mono(12)) : MacTokens.row }

    var body: some View {
        TextEditor(text: $text)
            .font(font)
            .foregroundStyle(MacTokens.text)
            .scrollContentBackground(.hidden)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder).font(font).foregroundStyle(MacTokens.textMuted)
                        .padding(.leading, Self.lineInset)
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, (inForm ? MacTokens.space3 : SettingsMetrics.inset) - Self.lineInset)
            .padding(.vertical, MacTokens.space2)
            .frame(height: height)
            .background { if inForm { SettingsFieldSurface() } }
    }
}

/// What a field is typed on.
private struct SettingsFieldSurface: View {
    var body: some View {
        RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surface)
            .shadow(color: .black.opacity(0.1), radius: 1, y: 0.5)
    }
}

/// The Quick Entry chord: click, then press it; Esc cancels.
struct QuickEntryShortcutField: View {
    @State private var chord = QuickEntry.shortcut
    @State private var recording = false
    @State private var error: String?
    @State private var monitor: Any?

    var body: some View {
        VStack(alignment: .trailing, spacing: MacTokens.space1) {
            Button { recording ? stop() : start() } label: {
                HStack(spacing: MacTokens.space3) {
                    Text(recording ? "Press shortcut…" : chord.label)
                        .font(recording ? MacTokens.control : Font(MacTokens.mono(12)))
                        .foregroundStyle(recording ? MacTokens.textMuted : MacTokens.text)
                    if recording { Text("Esc to cancel").font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary) }
                }
                .padding(.horizontal, MacTokens.space3)
                .frame(height: MacTokens.rowSingle)
                .background(RaisedPill())
                .overlay(Capsule().strokeBorder(recording ? MacTokens.accent : .clear, lineWidth: 2).allowsHitTesting(false))
                .contentShape(Capsule())
            }
            .buttonStyle(.korePlain)
            .accessibilityIdentifier("settings.quickEntryShortcut")
            .accessibilityLabel("Quick Entry shortcut")
            .accessibilityValue(recording ? "Press shortcut" : chord.label)
            if let error {
                Text(error).font(MacTokens.secondary).foregroundStyle(MacTokens.destructive)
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
