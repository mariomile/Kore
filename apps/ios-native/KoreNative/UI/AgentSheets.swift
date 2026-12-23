import SwiftUI

/// The shape of every sheet about an AI app: its marks, a centred title and a
/// line under it, then what there is to do. As tall as what it holds.
struct AgentSheet<Marks: View, Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var marks: () -> Marks
    @ViewBuilder var content: () -> Content
    @State private var height: CGFloat = 400

    var body: some View {
        PageScroll {
            VStack(spacing: Tokens.space5) {
                VStack(spacing: Tokens.space3) {
                    marks()
                    VStack(spacing: Tokens.space1) {
                        Text(title).font(.kore(.headline)).foregroundStyle(Color(token: Tokens.text))
                            .accessibilityAddTraits(.isHeader)
                        if let detail {
                            Text(detail).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                        }
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                }
                content()
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, KoreLayout.margin)
            .padding(.top, Tokens.space6)
            .padding(.bottom, Tokens.space4)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(token: Tokens.surface))
        .koreFittedDetent(height)
        .presentationDragIndicator(.visible)
    }
}

/// The sunken block a sheet groups its lines in.
struct AgentSheetBlock<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0, content: content)
            .padding(Tokens.cardInset)
            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
    }
}

/// An app that can use your notes: what it may do, where it signed in from,
/// and Disconnect.
struct ConnectedAgentSheet: View {
    let agent: ConnectedAgent
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        AgentSheet(title: agent.name) {
            AgentLogo(mark: agent.mark, size: 52)
        } content: {
            ConnectedPill()
            AgentSheetBlock {
                if let access = agent.access { line("Can", access == .write ? "Read and edit notes" : "Read notes") }
                if !agent.hosts.isEmpty { line("Signed in from", agent.hosts.formatted(.list(type: .and))) }
            }
            if let problem { VaultNotice(tone: .error, problem) }
            Button(action: disconnect) {
                HStack(spacing: Tokens.space2) {
                    if working { ProgressView() }
                    Text("Disconnect").font(.kore(.row, .medium))
                }
                .foregroundStyle(Color(token: Tokens.destructive))
                .frame(maxWidth: .infinity, minHeight: KoreLayout.rowDouble)
                .background(Capsule().fill(Color(token: Tokens.destructive).opacity(0.12)))
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(working)
            .accessibilityIdentifier("agent-disconnect")
        }
    }

    private func line(_ title: String, _ value: String) -> some View {
        KoreRow(title: title, accessory: .value(value))
            .padding(.horizontal, Tokens.space3)
            .accessibilityElement(children: .combine)
    }

    private func disconnect() {
        Task {
            working = true
            problem = nil
            do {
                try await cloud.disconnect(agent)
                Haptics.notify(.success)
                dismiss()
            } catch { problem = error.localizedDescription }
            working = false
        }
    }
}

/// Connect an app: one button, then what is left to do there.
struct ConnectAgentSheet: View {
    let agent: AgentDestination
    let link: String
    @Environment(\.openURL) private var openURL
    @State private var copied = false

    var body: some View {
        AgentSheet(title: "Connect \(agent.name)", detail: "Works even when your Mac is off. You choose what it can do when it asks.") {
            AgentLogo(mark: agent.mark, size: 52)
        } content: {
            if let setup = agent.setup?(link) {
                // With a page to open, leaving for it says enough.
                VaultPrimaryButton(title: copied && setup.opens == nil ? "Copied" : setup.button) {
                    if let text = setup.copies { copy(text, copied: $copied) }
                    if let page = setup.opens.flatMap(URL.init(string:)) { openURL(page) }
                }
                .accessibilityIdentifier("agent-connect")
                steps(setup.steps)
            }
        }
    }

    private func steps(_ steps: [String]) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: Tokens.space3) {
                    Text("\(index + 1)")
                        .font(.kore(.secondary, .medium)).monospacedDigit()
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color(token: Tokens.surfaceActive)))
                    Text(step).font(.kore(.control)).foregroundStyle(Color(token: Tokens.text))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Tokens.space3)
    }
}

/// The link and the key as they are, for an app Kore doesn't know. The key is
/// this iPhone's own; Kore Cloud takes it at a sign-in from Worker 0.8.8.
struct AnyOtherAppSheet: View {
    let link: String
    @Environment(KoreCloudSync.self) private var cloud
    @State private var key: String?

    var body: some View {
        AgentSheet(title: AgentDestination.anyOther.name,
                   detail: "Paste the link where the app asks for a server URL. If it asks for a key, use this one.") {
            AgentLogo(mark: nil, size: 52)
        } content: {
            AgentSheetBlock {
                CopyField(label: "Link", shows: link, copies: link, id: "copy-kore-link")
                if let key { CopyField(label: "Key", shows: String(repeating: "•", count: 16), copies: key, id: "copy-kore-key") }
            }
        }
        .task { key = await cloud.keyForAgents() }
    }
}

/// A line to copy: its label, the text, and Copy.
private struct CopyField: View {
    let label: String
    let shows: String
    let copies: String
    let id: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: Tokens.space3) {
            Text(label).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
            Text(shows).font(.system(.footnote, design: .monospaced)).foregroundStyle(Color(token: Tokens.text))
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            KoreTextButton(title: copied ? "Copied" : "Copy") { copy(copies, copied: $copied) }
                .accessibilityLabel("Copy \(label.lowercased())")
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, Tokens.space3)
    }
}

/// Copies `text`, and says so for a moment.
@MainActor
private func copy(_ text: String, copied: Binding<Bool>) {
    UIPasteboard.general.string = text
    Haptics.selection()
    copied.wrappedValue = true
    Task { try? await Task.sleep(for: .seconds(1.5)); copied.wrappedValue = false }
}
