import AppKit
import SwiftUI

/// The shape of every dialog about an AI app, as the iPhone's `AgentSheet`:
/// its marks, a centred title and a line under it, then what there is to do.
struct AgentDialog<Marks: View, Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var marks: () -> Marks
    @ViewBuilder var content: () -> Content
    @Environment(\.koreDismiss) private var dismiss

    var body: some View {
        VStack(spacing: MacTokens.space5) {
            VStack(spacing: MacTokens.space4) {
                marks()
                VStack(spacing: 6) {
                    Text(title).font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                        .accessibilityAddTraits(.isHeader)
                    if let detail {
                        Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                    }
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }
            content()
        }
        .padding(MacTokens.space6)
        .frame(width: 400)
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                KoreIcon(name: "Close", size: 14).foregroundStyle(MacTokens.textMuted).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .accessibilityLabel("Close")
            .padding(MacTokens.space3)
        }
    }
}

/// An app's mark in a round tile; the generic plug for one Kore has no logo for.
struct AgentDialogMark: View {
    let mark: String?

    var body: some View {
        ZStack {
            Circle().fill(MacTokens.surfaceActive)
            if let mark {
                Image(mark).resizable().scaledToFit().frame(width: 26, height: 26)
            } else {
                KoreIcon(name: "Plug", size: 26)
            }
        }
        .foregroundStyle(MacTokens.text)
        .frame(width: 52, height: 52)
        .accessibilityHidden(true)
    }
}

/// The sunken card a dialog groups its lines in.
struct AgentDialogCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0, content: content)
            .padding(MacTokens.space1)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MacTokens.surfaceApp))
    }
}

/// A dialog's own button: as wide as its column.
struct AgentDialogButton: View {
    enum Kind { case primary, plain, danger, quiet }
    let title: String
    var kind: Kind = .primary
    var working = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space2) {
                if working { ProgressView().controlSize(.small) }
                Text(title).font(MacTokens.font(MacTokens.textXs, .medium)).lineLimit(1)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(kind == .plain ? MacTokens.textMuted.opacity(0.22) : .clear, lineWidth: 1).allowsHitTesting(false))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .disabled(working)
        .onHover { hovering = $0 }
    }

    private var ink: Color {
        switch kind {
        case .primary: MacTokens.textOnAccent
        case .plain: MacTokens.text
        case .danger: MacTokens.destructive
        case .quiet: hovering ? MacTokens.text : MacTokens.textSecondary
        }
    }

    private var fill: Color {
        switch kind {
        case .primary: MacTokens.accentFill.opacity(hovering ? 0.88 : 1)
        case .plain: hovering ? MacTokens.surfaceHover : MacTokens.surface
        case .danger: MacTokens.destructive.opacity(hovering ? 0.16 : 0.1)
        case .quiet: hovering ? MacTokens.surfaceHover : .clear
        }
    }
}

/// What went wrong, in a dialog.
struct AgentDialogProblem: View {
    let text: String

    var body: some View {
        Text(text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An app that can use your notes: what it may do, where it is, and Disconnect.
struct ConnectedAgentDialog: View {
    let name: String
    let mark: String?
    let facts: [(label: String, value: String)]
    let disconnect: @MainActor () async throws -> Void
    @Environment(\.koreDismiss) private var dismiss
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        AgentDialog(title: name) { AgentDialogMark(mark: mark) } content: {
            SettingsPill(text: "Connected").padding(.top, -MacTokens.space3)
            if !facts.isEmpty {
                AgentDialogCard {
                    ForEach(facts, id: \.0) { fact in
                        HStack(alignment: .firstTextBaseline) {
                            Text(fact.label).foregroundStyle(MacTokens.textSecondary)
                            Spacer(minLength: MacTokens.space4)
                            Text(fact.value).foregroundStyle(MacTokens.text).multilineTextAlignment(.trailing)
                        }
                        .font(MacTokens.font(MacTokens.textXs))
                        .padding(.horizontal, MacTokens.space3).padding(.vertical, MacTokens.space2)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if let problem { AgentDialogProblem(text: problem) }
            AgentDialogButton(title: "Disconnect", kind: .danger, working: working, action: run)
                .accessibilityIdentifier("agent-disconnect")
        }
    }

    private func run() {
        Task {
            working = true
            problem = nil
            do {
                try await disconnect()
                dismiss()
            } catch { problem = error.localizedDescription }
            working = false
        }
    }
}

/// Connect an app: one button, then what is left to do there. ChatGPT gets
/// Kore as a plugin archive, which brings the name and the logo, or its link.
struct ConnectAgentDialog: View {
    let agent: AgentDestination
    let detail: String
    let setup: AgentDestination.Setup
    /// The Kore link the plugin archive carries; nil for an app that takes none.
    var pluginLink: String?
    @State private var usesLink = false
    @State private var saved: URL?
    @State private var copied = false
    @State private var problem: String?

    private var asPlugin: Bool { pluginLink != nil && !usesLink }
    private var current: AgentDestination.Setup { asPlugin ? ChatGPTPlugin.setup : setup }

    var body: some View {
        AgentDialog(title: "Connect \(agent.name)", detail: detail) { AgentDialogMark(mark: agent.mark) } content: {
            if asPlugin { archive }
            // With a page to open, leaving for it says enough.
            AgentDialogButton(title: copied && current.opens == nil ? "Copied" : current.button, action: run)
                .accessibilityIdentifier("agent-connect")
            if let problem { AgentDialogProblem(text: problem) }
            steps
            if asPlugin {
                AgentDialogButton(title: "Copy the link instead", kind: .quiet) { usesLink = true; problem = nil }
                    .accessibilityIdentifier("agent-copy-instead")
            }
        }
    }

    private var archive: some View {
        AgentDialogCard {
            HStack(spacing: MacTokens.space3) {
                Image("KoreLogo").resizable().scaledToFit().frame(width: 44, height: 44).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(saved?.lastPathComponent ?? ChatGPTPlugin.fileName).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text)
                    Text(saved == nil ? "Name, logo and your link inside" : "Saved in Downloads")
                        .font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(MacTokens.space2)
            .accessibilityElement(children: .combine)
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            ForEach(Array(current.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: MacTokens.space3) {
                    Text("\(index + 1)").font(MacTokens.font(MacTokens.text2xs, .medium)).monospacedDigit()
                        .foregroundStyle(MacTokens.textSecondary)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(MacTokens.surfaceActive))
                    Text(step).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func run() {
        problem = nil
        if asPlugin, let pluginLink {
            Task {
                do {
                    try await savePlugin(pluginLink)
                    openPage()
                } catch { problem = "The plugin could not be saved in Downloads: \(error.localizedDescription)" }
            }
            return
        }
        if let text = current.copies {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        }
        openPage()
    }

    private func openPage() {
        if let page = current.opens.flatMap(URL.init(string:)) { NSWorkspace.shared.open(page) }
    }

    private func savePlugin(_ link: String) async throws {
        // The one saved a moment ago is the same archive.
        if let saved, FileManager.default.fileExists(atPath: saved.path) { return }
        guard let logo = ChatGPTPlugin.logo,
              let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { throw CocoaError(.fileNoSuchFile) }
        saved = try await Task.detached { try ChatGPTPlugin.save(link: link, logo: logo, in: downloads) }.value
    }
}

/// The link and the key as they are, for an app Kore doesn't know: the owner
/// key on the Mac that made this Kore Cloud, else this Mac's own.
struct AnyOtherAppDialog: View {
    let link: String
    let cloud: KoreCloudSync
    let makeNewKey: (KoreAppCloud.Owner) -> Void
    @State private var owner: KoreAppCloud.Owner?
    @State private var key: String?

    var body: some View {
        AgentDialog(title: AgentDestination.anyOther.name,
                    detail: "Paste the link where the app asks for a server URL. If it asks for a key, use this one.") {
            AgentDialogMark(mark: nil)
        } content: {
            AgentDialogCard {
                field("Link", link) { SettingsCopyButton(text: link, label: "Copy").accessibilityLabel("Copy link") }
                if let key {
                    field("Key", String(repeating: "•", count: 16)) { SettingsCopyButton(text: key, label: "Copy").accessibilityLabel("Copy key") }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Your Kore link")
            if let owner {
                AgentDialogButton(title: "Make a new key…", kind: .quiet) { makeNewKey(owner) }
                    .accessibilityIdentifier("make-new-key")
            }
        }
        .task {
            if KoreAppCloud.available, let kept = KoreAppCloud.owner(), KoreAppCloud.connectorURL(kept) == link {
                owner = kept
                key = kept.ownerKey
            } else {
                key = await cloud.keyForAgents()
            }
        }
    }

    private func field(_ label: String, _ value: String, @ViewBuilder copy: () -> some View) -> some View {
        HStack(spacing: MacTokens.space3) {
            Text(label).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                .frame(width: 28, alignment: .leading)
            Text(value).font(.system(size: 12, design: .monospaced)).foregroundStyle(MacTokens.text)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            copy()
        }
        .padding(.leading, MacTokens.space3).padding(.trailing, MacTokens.space1)
        .frame(height: 36)
    }
}
