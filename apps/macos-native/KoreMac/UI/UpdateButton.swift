import SwiftUI

/// The sidebar's update button, next to Settings (Tauri's SidebarUpdateButton):
/// it appears only once a new version is on its way, in the accent, and
/// breathes while it downloads. A click opens a short popover with the
/// version's news and Restart now; left alone, the update installs on quit.
struct UpdateButton: View {
    @Environment(MacSession.self) private var session
    @State private var open = false
    @State private var hovering = false
    private let updates = Updates.shared

    var body: some View {
        if let version = updates.pendingVersion {
            let ready = updates.phase == .ready(version: version)
            Button { open = true } label: {
                KoreIcon(name: "ArrowDown", size: 16)
                    .foregroundStyle(MacTokens.accent)
                    .phaseAnimator(ready ? [1.0] : [1.0, 0.45]) { icon, opacity in icon.opacity(opacity) }
                        animation: { _ in .easeInOut(duration: 1.1) }
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(MacTokens.accentSoft.opacity(hovering ? 1 : 0.7)).toneFade(hovering))
                    .contentShape(Circle())
            }
            .buttonStyle(KorePress())
            .onHover { hovering = $0 }
            .help(ready ? "Kore Native \(version) is ready" : "Downloading Kore Native \(version)")
            .accessibilityLabel(ready ? "Kore Native \(version) is ready to install" : "Downloading Kore Native \(version)")
            .popover(isPresented: $open, arrowEdge: .top) {
                UpdatePopover(version: version, ready: ready) {
                    open = false
                    session.showsWhatsNew = true
                } close: { open = false }
            }
            .transition(.scale(scale: 0.8).combined(with: .opacity))
        }
    }
}

/// What the button opens: the version, three plain lines of news from its
/// changelog, and the choice between now and on quit.
private struct UpdatePopover: View {
    let version: String
    let ready: Bool
    let allChanges: () -> Void
    let close: () -> Void
    private let updates = Updates.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(ready ? "Kore Native \(version) is ready" : "Downloading Kore Native \(version)")
                .font(MacTokens.font(MacTokens.textBase, .semibold))
                .foregroundStyle(MacTokens.text)
            Text(subtitle)
                .font(MacTokens.font(MacTokens.textXs))
                .monospacedDigit()
                .foregroundStyle(MacTokens.textMuted)
                .padding(.top, 2)
            if !updates.highlights.isEmpty {
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    ForEach(updates.highlights, id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                            Circle().fill(MacTokens.accent).frame(width: 6, height: 6).onFirstTextLine(MacTokens.textSm)
                            Text(line)
                                .font(MacTokens.font(MacTokens.textSm))
                                .foregroundStyle(MacTokens.text)
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, MacTokens.space3)
            }
            HStack(spacing: MacTokens.space2) {
                Button("Restart now") { updates.restart() }
                    .buttonStyle(PillStyle(accent: true))
                    .disabled(!ready)
                    .keyboardShortcut(.defaultAction)
                Button("Later", action: close)
                    .buttonStyle(PillStyle(accent: false))
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: MacTokens.space2)
                if updates.notes != nil {
                    Button("All changes", action: allChanges)
                        .buttonStyle(.korePlain)
                        .font(MacTokens.font(MacTokens.textXs, .medium))
                        .foregroundStyle(MacTokens.accent)
                }
            }
            .padding(.top, MacTokens.space4)
        }
        .padding(MacTokens.space4)
        .frame(width: 320, alignment: .leading)
    }

    private var subtitle: String {
        switch updates.phase {
        case .downloading(_, let progress?): "Downloading · \(Int(progress * 100))%"
        case .downloading: "Downloading in the background"
        case .installing: "Installing…"
        default: "Downloaded · installs when you quit"
        }
    }
}

/// The popover's two pill buttons: the accent one acts, the soft one waits.
private struct PillStyle: ButtonStyle {
    let accent: Bool
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(MacTokens.font(MacTokens.textSm, .medium))
            .foregroundStyle(accent ? MacTokens.textOnAccent : MacTokens.text)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Capsule().fill(accent ? MacTokens.accentFill : MacTokens.surfaceHover))
            .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
            .contentShape(Capsule())
    }
}
