import SwiftUI

enum DialogLook {
    static let titleHeight: CGFloat = 52
}

/// Lets a dialog's action through once: Return can reach both the field and
/// the button, and the card still takes a click while it goes away.
struct FirstPress {
    private var pressed = false

    mutating func callAsFunction() -> Bool {
        defer { pressed = true }
        return !pressed
    }
}

/// The one shape of a dialog that asks something: its title, what it needs,
/// and its buttons at the bottom right, the one to press last. It has a
/// Cancel, so it has no cross.
struct DialogCard<Content: View, Foot: View>: View {
    let title: String
    var width: CGFloat = 400
    @ViewBuilder let content: Content
    @ViewBuilder let foot: Foot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(MacTokens.headline)
                .foregroundStyle(MacTokens.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, MacTokens.space2)
                .frame(minHeight: DialogLook.titleHeight)
                .accessibilityAddTraits(.isHeader)
            content
            HStack(spacing: MacTokens.space2) {
                Spacer(minLength: 0)
                foot
            }
            .environment(\.inDialogFoot, true)
            .padding(.top, MacTokens.space5)
        }
        .padding(.horizontal, MacTokens.space6)
        .padding(.bottom, MacTokens.space5)
        .panelWidth(width)
    }
}

extension EnvironmentValues {
    /// A `SettingsButton` at a dialog's foot: a size up from a row's.
    @Entry var inDialogFoot = false
}

/// What a dialog says under its title.
struct DialogText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(MacTokens.row)
            .foregroundStyle(MacTokens.textSecondary)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The small line under a dialog's field; it keeps its room while empty.
struct DialogHint: View {
    let text: String
    let isProblem: Bool
    init(_ text: String, isProblem: Bool = false) { (self.text, self.isProblem) = (text, isProblem) }

    var body: some View {
        Text(text)
            .font(MacTokens.secondary)
            .foregroundStyle(isProblem ? MacTokens.destructive : MacTokens.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 18, alignment: .top)
            .padding(.top, MacTokens.space2)
    }
}

/// A dialog's field: a tone of the card, the accent around it while it is typed in.
struct DialogField: View {
    @Binding var text: String
    var name = "Name"
    var placeholder = ""
    /// A search: its icon, on a pill.
    var icon: String?
    /// What the flow tests find it by.
    var identifier = ""
    /// Takes the keyboard as the dialog opens.
    var opens = false
    var submit: () -> Void = {}
    @State private var focused = false
    /// How many clicks beside the words asked for the keyboard.
    @State private var clicks = 0

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: icon == nil ? MacTokens.radiusXl : Self.height / 2, style: .continuous)
    }
    private static let height: CGFloat = 36

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            if let icon { KoreIcon(name: icon, size: 16).foregroundStyle(MacTokens.textSecondary) }
            // Takes the keys itself: `@FocusState` could leave them where the
            // last click was, and the new name went nowhere.
            KeyField(text: $text, placeholder: placeholder, size: MacTokens.textXs, weight: .regular, accessibilityLabel: name,
                     submit: submit, enter: { focused = true }, leave: { focused = false },
                     id: identifier.isEmpty ? nil : identifier, opens: opens, focusRequest: clicks)
                .accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(height: Self.height)
        .background(shape.fill(MacTokens.surfaceHover))
        .overlay { if focused { shape.strokeBorder(MacTokens.accent, lineWidth: 1.5).allowsHitTesting(false) } }
        .contentShape(shape)
        .onTapGesture { if !focused { clicks += 1 } }
    }
}

/// Asks for a name: a note's, a folder's, a template's.
struct NameDialog: View {
    let title: String
    var initial = ""
    var placeholder = ""
    let ok: String
    /// What else the new name changes, once it is known.
    var hint: (() async -> String?)?
    /// Why a name can't be taken; nil when it can.
    var problem: ((String) -> String?)?
    /// The most characters it keeps.
    var limit: Int?
    let save: (String) -> Void
    @Environment(\.koreDismiss) private var dismiss
    @State private var name: String
    @State private var said = ""
    @State private var first = FirstPress()

    init(_ title: String, initial: String = "", placeholder: String = "Name", ok: String, limit: Int? = nil,
         hint: (() async -> String?)? = nil, problem: ((String) -> String?)? = nil, save: @escaping (String) -> Void) {
        self.title = title
        self.initial = initial
        self.placeholder = placeholder
        self.ok = ok
        self.limit = limit
        self.hint = hint
        self.problem = problem
        self.save = save
        _name = State(initialValue: initial)
    }

    private var next: String? {
        let next = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return next.isEmpty || next == initial ? nil : next
    }

    private var refusal: String? { next.flatMap { problem?($0) } }

    var body: some View {
        DialogCard(title: title) {
            DialogField(text: $name, placeholder: placeholder, opens: true, submit: commit)
            if hint != nil || problem != nil { DialogHint(refusal ?? said, isProblem: refusal != nil) }
        } foot: {
            SettingsButton(title: "Cancel", kind: .soft) { dismiss() }.keyboardShortcut(.cancelAction)
            SettingsButton(title: ok, kind: .primary, disabled: next == nil || refusal != nil, action: commit).keyboardShortcut(.defaultAction)
        }
        .task { said = await hint?() ?? "" }
        .onChange(of: name) { if let limit, name.count > limit { name = String(name.prefix(limit)) } }
    }

    private func commit() {
        guard let next, refusal == nil, first() else { return }
        dismiss()
        save(next)
    }
}

/// Asks before something that takes a moment to put back.
struct ConfirmDialog: View {
    let title: String
    let message: String
    let ok: String
    var kind = SettingsButton.Kind.primary
    /// Return says yes. Off where a stray key must not be enough.
    var onReturn = true
    let act: () -> Void
    @Environment(\.koreDismiss) private var dismiss
    @State private var first = FirstPress()

    init(title: String, message: String, ok: String, kind: SettingsButton.Kind = .primary, onReturn: Bool = true, act: @escaping () -> Void) {
        self.title = title
        self.message = message
        self.ok = ok
        self.kind = kind
        self.onReturn = onReturn
        self.act = act
    }

    var body: some View {
        DialogCard(title: title) {
            DialogText(message)
        } foot: {
            SettingsButton(title: "Cancel", kind: .soft) { dismiss() }.keyboardShortcut(.cancelAction)
            SettingsButton(title: ok, kind: kind) {
                guard first() else { return }
                dismiss()
                act()
            }
            .keyboardShortcut(onReturn ? .defaultAction : nil)
        }
    }
}

extension MacSession {
    /// Shows a dialog from an action, where no view holds its state.
    func show(_ content: some View) {
        // Dialogs are drawn over the main window; a note's own window asks there too.
        if Self.find(PaneArea.self, in: NSApp.keyWindow?.contentView) == nil {
            NSApp.windows.first { Self.find(PaneArea.self, in: $0.contentView) != nil }?.makeKeyAndOrderFront(nil)
        }
        let id = UUID()
        let close: () -> Void = { [weak self] in
            guard let self, self.dialog?.id == id else { return }
            withAnimation(MacTokens.smooth) { self.dialog = nil }
        }
        withAnimation(MacTokens.smooth) { dialog = KoreDialogItem(id: id, guardian: KoreDialogGuard(), close: close, content: content) }
    }
}
