import SwiftUI

/// "Let ChatGPT use your notes?": an app's page in the browser opened Kore.
/// Picking the page's number is the approval; the browser then goes on by itself.
struct AgentApprovalDialog: View {
    @State private var approval: AgentApproval
    @Environment(MacSession.self) private var session
    @Environment(\.koreDismiss) private var dismiss
    @Environment(\.koreDialogGuard) private var guardian

    init(link: ApprovalLink) { _approval = State(initialValue: AgentApproval(link: link)) }

    var body: some View {
        content
            // An answer on its way is worth seeing.
            .onAppear { [approval] in guardian.shouldClose = { !approval.answering } }
            .task { await approval.load() }
            .animation(MacTokens.snappy, value: approval.phase)
            .onChange(of: approval.phase) { _, phase in
                switch phase {
                case .allowed(let request):
                    dismiss()
                    session.notify("Approved. Your browser finishes connecting \(request.name).", seconds: 5)
                case .over(.refused): dismiss()
                case .loading, .asking, .over: break
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch approval.phase {
        case .loading:
            AgentDialog(title: "An app asks to use your notes") { kore } content: {
                if let problem = approval.problem {
                    AgentDialogProblem(text: problem)
                    SettingsButton(title: "Try again", kind: .primary, wide: true) { Task { await approval.load() } }
                } else {
                    ProgressView().controlSize(.small).frame(height: 36)
                }
            }
        case .asking(let request), .allowed(let request):
            AgentDialog(title: "Let \(request.name) use your notes?", detail: "It asks from \(request.host)") {
                HStack(spacing: MacTokens.space3) {
                    kore
                    AgentDialogMark(mark: request.app?.mark)
                }
            } content: { asking(request) }
        case .over(let ending):
            AgentDialog(title: ending.title, detail: ending.detail) { kore } content: {
                SettingsButton(title: "Done", kind: .primary, wide: true) { dismiss() }
            }
        }
    }

    private var kore: some View {
        Image("KoreLogo").resizable().scaledToFit().frame(width: 56, height: 56).accessibilityHidden(true)
    }

    @ViewBuilder private func asking(_ request: AgentRequest) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            AgentDialogCard {
                option(.write, "Read and edit", "Search, read, add and change notes")
                option(.read, "Read only", "Search and read")
            }
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: "Lock", size: 14)
                Text("Notes marked private never leave your devices.").font(MacTokens.font(MacTokens.text2xs))
            }
            .foregroundStyle(MacTokens.textSecondary)
            .padding(.horizontal, MacTokens.space3)
        }
        if let problem = approval.problem { AgentDialogProblem(text: problem) }
        VStack(spacing: MacTokens.space3) {
            Text("Tap the number in your browser to allow").font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
            HStack(spacing: MacTokens.space2) {
                ForEach(request.numbers, id: \.self) { number in
                    NumberButton(number: number) { Task { await approval.allow(number) } }
                }
            }
            SettingsButton(title: "Don’t allow", kind: .quiet, wide: true) { Task { await approval.deny() } }
                .accessibilityIdentifier("approve-deny")
        }
        .disabled(approval.answering)
        .opacity(approval.answering ? 0.5 : 1)
    }

    private func option(_ access: AgentAccess, _ title: String, _ detail: String) -> some View {
        let chosen = approval.access == access
        return Button { approval.access = access } label: {
            HStack(spacing: MacTokens.space3) {
                SettingsLabel(title: title, detail: detail)
                Spacer(minLength: 0)
                ZStack {
                    if chosen {
                        Circle().fill(MacTokens.accentFill)
                        KoreIcon(name: "Check", size: 11).foregroundStyle(MacTokens.textOnAccent)
                    } else {
                        Circle().strokeBorder(MacTokens.textMuted.opacity(0.5), lineWidth: 1.5)
                    }
                }
                .frame(width: 18, height: 18)
            }
            .padding(.horizontal, MacTokens.space3).padding(.vertical, MacTokens.space2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("access-\(access.rawValue)")
    }

    private struct NumberButton: View {
        let number: Int
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                Text(String(number)).font(MacTokens.font(MacTokens.textXl, .semibold)).monospacedDigit()
                    .foregroundStyle(hovering ? MacTokens.textOnAccent : MacTokens.accentSoftText)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(hovering ? MacTokens.accentFill : MacTokens.accentSoft))
                    .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
            }
            .buttonStyle(.korePlain)
            .onHover { hovering = $0 }
            .accessibilityIdentifier("approve-\(number)")
        }
    }
}
