import SwiftUI

/// The pieces a type's settings are built from: headings, grouped rows, pills.

struct SectionHeading: View {
    let title: String
    var count: Int?

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            Text(title).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
            if let count { Text("\(count)").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted) }
            Spacer(minLength: 0)
        }
    }
}

/// Rows on one rounded card, as the Properties list.
struct SettingGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: MacTokens.space1) { content }
            .padding(MacTokens.space1)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceApp))
    }
}

/// A row's quiet icon button: move, remove.
struct SettingIconButton: View {
    @Environment(\.isEnabled) private var enabled
    let icon: String
    let help: String
    let action: () -> Void

    init(_ icon: String, _ help: String, action: @escaping () -> Void) {
        self.icon = icon
        self.help = help
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 14).foregroundStyle(MacTokens.textMuted)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .opacity(enabled ? 1 : 0.4)
        .iconHelp(help)
    }
}

/// What was just taken out of a list, with its Undo.
struct RemovedRow: View {
    let name: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            Text("Removed \(name)").font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            Button("Undo", action: undo)
                .buttonStyle(.korePlain).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.accent)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(minHeight: MacTokens.rowSingle)
    }
}

/// One setting (tag-setting-row.tsx): glyph, title over its line, the control on the right.
struct SettingLine<Control: View>: View {
    let icon: String
    let title: String
    let detail: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: icon, size: 16).foregroundStyle(MacTokens.textMuted).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text)
                Text(detail).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            }
            Spacer(minLength: MacTokens.space3)
            control
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(minHeight: 48)
    }
}

/// An empty type's starter: a row that acts on a click.
struct TypeStarterRow: View {
    let icon: String
    let title: String
    let detail: String
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: icon, size: 16).foregroundStyle(tint).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text)
                    Text(detail).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
    }
}

/// The editor's pill control face: its value, then a chevron.
struct PillLabel: View {
    let title: String
    var icon: String?
    var chevron = true

    var body: some View {
        HStack(spacing: 4) {
            if let icon { KoreIcon(name: icon, size: 12).foregroundStyle(MacTokens.textSecondary) }
            Text(title).font(MacTokens.control).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
            if chevron { KoreIcon(name: "ChevronDown", size: 12).foregroundStyle(MacTokens.textMuted) }
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(height: 28)
        .frame(maxWidth: 200)
        .background(Capsule().fill(MacTokens.surfaceHover))
        .contentShape(Capsule())
    }
}
