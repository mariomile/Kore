import SwiftUI

/// A menu line's name and Kore icon. The icon is drawn in quiet ink: a
/// template image would take the app's accent. A destructive line keeps
/// the template, which the system draws in red.
struct MenuLabel: View {
    let title: String
    let icon: String
    let destructive: Bool
    @Environment(\.colorScheme) private var scheme

    init(_ title: String, icon: String, destructive: Bool = false) {
        self.title = title
        self.icon = icon
        self.destructive = destructive
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            if destructive { Image(icon) } else if let image = UIImage.kore(icon, size: 20)?.withTintColor(ink, renderingMode: .alwaysOriginal) { Image(uiImage: image) }
        }
    }

    /// An image holds one colour, not the pair for light and dark.
    private var ink: UIColor {
        Tokens.textSecondary.resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light))
    }
}

/// Puts something on the Notes home, or takes it off: one line in every menu.
struct PinMenuButton: View {
    let pinned: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) { MenuLabel(pinned ? "Unpin" : "Pin", icon: pinned ? "PinOff" : "Pin") }
    }
}

/// Move to Trash, last in a menu and apart from the rest.
struct TrashMenuButton: View {
    let action: () -> Void

    var body: some View {
        Section {
            Button(role: .destructive, action: action) { MenuLabel("Move to Trash", icon: "Trash", destructive: true) }
        }
    }
}
