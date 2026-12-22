import SwiftUI

/// "Let ChatGPT use your notes?": an app's page in the browser opened Kore.
/// Picking the page's number is the approval; iOS gives no way back to the
/// browser, so the sheet then says where to tap.
struct AgentApprovalSheet: View {
    @State private var approval: AgentApproval
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    init(link: ApprovalLink) { _approval = State(initialValue: AgentApproval(link: link)) }

    var body: some View {
        content
            .task { await approval.load() }
            .animation(.koreSnappy, value: approval.phase)
            .interactiveDismissDisabled(approval.answering)
            .onChange(of: approval.phase) { _, phase in
                switch phase {
                case .allowed: Haptics.notify(.success)
                case .over(.refused): dismiss()
                case .over: Haptics.notify(.error)
                case .loading, .asking: break
                }
            }
            // The tap back to the browser was the last thing it was for.
            .onChange(of: scenePhase) { _, scene in
                if scene == .background, case .allowed = approval.phase { dismiss() }
            }
    }

    @ViewBuilder private var content: some View {
        switch approval.phase {
        case .loading:
            AgentSheet(title: "An app asks to use your notes") { kore } content: {
                if approval.problem == nil {
                    ProgressView().frame(minHeight: KoreLayout.target)
                } else {
                    notice
                    VaultPrimaryButton(title: "Try again") { Task { await approval.load() } }
                }
            }
        case .asking(let request):
            AgentSheet(title: "Let \(request.name) use your notes?", detail: "It asks from \(request.host)") {
                HStack(spacing: Tokens.space3) {
                    kore
                    AgentLogo(mark: request.app?.mark, size: 52)
                }
            } content: { asking(request) }
        case .allowed(let request):
            AgentSheet(title: "One more tap", detail: "Tap ‹ at the top left to go back to \(request.name). It finishes there.") {
                KoreIcon(name: "ArrowRight", size: 28).rotationEffect(.degrees(-135))
                    .foregroundStyle(Color(token: Tokens.accent)).accessibilityHidden(true)
            } content: { EmptyView() }
        case .over(let ending):
            AgentSheet(title: ending.title, detail: ending.detail) { kore } content: {
                VaultPrimaryButton(title: "Done") { dismiss() }
            }
        }
    }

    private var kore: some View {
        Image("KoreLogo").resizable().scaledToFit().frame(width: 56, height: 56).accessibilityHidden(true)
    }

    @ViewBuilder private var notice: some View {
        if let problem = approval.problem { VaultNotice(tone: .error, problem) }
    }

    @ViewBuilder private func asking(_ request: AgentRequest) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            AgentSheetBlock {
                option(.write, "Read and edit", "Search, read, add and change notes")
                option(.read, "Read only", "Search and read")
            }
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: "Lock", size: 16)
                Text("Notes marked private never leave your devices.").font(.kore(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .padding(.horizontal, Tokens.space3)
        }
        notice
        VStack(spacing: Tokens.space3) {
            Text("Tap the number in your browser to allow").font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text))
            HStack(spacing: Tokens.space2) {
                ForEach(request.numbers, id: \.self) { number in
                    Button { Task { await approval.allow(number) } } label: {
                        Text(String(number)).font(.kore(.title)).monospacedDigit()
                            .foregroundStyle(Color(token: Tokens.accentSoftText))
                            .frame(maxWidth: .infinity, minHeight: KoreLayout.rowNote)
                            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.accentSoft)))
                            .contentShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityIdentifier("approve-\(number)")
                }
            }
            Button { Task { await approval.deny() } } label: {
                Text("Don’t allow").font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityIdentifier("approve-deny")
        }
        .disabled(approval.answering)
        .opacity(approval.answering ? 0.5 : 1)
    }

    private func option(_ access: AgentAccess, _ title: String, _ detail: String) -> some View {
        let chosen = approval.access == access
        return Button {
            Haptics.selection()
            approval.access = access
        } label: {
            KoreRow(title: title, subtitle: detail, trailingView: AnyView(
                ZStack {
                    if chosen {
                        Circle().fill(Color(token: Tokens.accentFill))
                        KoreIcon(name: "Check", size: 14).foregroundStyle(Color(token: Tokens.textOnAccent))
                    } else {
                        Circle().strokeBorder(Color(token: Tokens.rule), lineWidth: 1.5)
                    }
                }
                .frame(width: 22, height: 22)
            ))
            .padding(.horizontal, Tokens.space3)
        }
        .buttonStyle(KorePressStyle())
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("access-\(access.rawValue)")
    }
}
