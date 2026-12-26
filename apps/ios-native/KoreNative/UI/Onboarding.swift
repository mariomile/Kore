import SwiftUI

/// What covers the app while no vault is open: a wait for iCloud, the
/// first-run choice, or the news that the vault's iCloud is gone.
struct VaultGate: View {
    @Environment(VaultSession.self) private var session

    var body: some View {
        Group {
            switch session.phase {
            case .ready:
                EmptyView()
            case .resolving:
                ProgressView().controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
            case .onboarding:
                OnboardingScreen()
            case .unavailable(let message):
                UnavailableScreen(message: message)
            }
        }
        .transition(.opacity)
    }
}

/// The first page, and what shows after the open vault is deleted: a new
/// vault where there are no notes yet, else the vaults found in iCloud Drive
/// and on this iPhone. A folder in Files or a GitHub repository opens too.
struct OnboardingScreen: View {
    @Environment(VaultSession.self) private var session
    @State private var opening: VaultEntry.ID?
    @State private var creating = false
    @State private var error: String?
    @State private var asksNew = false
    @State private var github = false
    @State private var picking = false
    /// Kore Cloud fills a vault kept on this iPhone, so iCloud Drive's are not offered with it.
    @State private var cloudOn = KoreCloudSync.isOn

    private var storage: VaultSession.Storage { session.storage }
    private var busy: Bool { opening != nil || creating }
    private var inICloud: [VaultEntry] { cloudOn ? [] : storage.icloud }
    /// iCloud Drive can take long to answer: this iPhone's vaults and a new
    /// one never wait for it.
    private var asksICloud: Bool { storage.resolving && !cloudOn }
    private var hasVaults: Bool { !inICloud.isEmpty || !storage.device.isEmpty }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: Tokens.space6) {
                VaultWelcome(title: "Welcome to Kore", message: welcome)
                if let lost = session.lostFolder {
                    VStack(alignment: .leading, spacing: Tokens.space2) {
                        VaultNotice(tone: .error, VaultLibraryError.folderLost(lost.name).localizedDescription)
                        KorePill(title: "Open \(lost.name) again", icon: "FolderOpen") { picking = true }
                            .disabled(busy)
                            .accessibilityIdentifier("onboarding-repick")
                    }
                }
                if asksICloud {
                    HStack(spacing: Tokens.space2) {
                        ProgressView()
                        Text("Checking iCloud Drive…").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                    .frame(maxWidth: .infinity)
                }
                vaults("In iCloud Drive", inICloud)
                vaults("On this iPhone", storage.device)
                // Not while iCloud may still bring vaults: the form would go
                // away under the fingers. New vault stays below meanwhile.
                if !hasVaults, !asksICloud {
                    NewVaultForm(busy: $creating)
                        .padding(Tokens.space4)
                        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
                }
                KoreSection(label: hasVaults || asksICloud ? "Something else" : "Already have notes?") {
                    if hasVaults || asksICloud { row(KoreRow(glyph: "Plus", title: "New vault", accessory: .chevron)) { asksNew = true } }
                    row(KoreRow(glyph: "FolderOpen", title: "Open a folder", subtitle: "Any folder in Files, Obsidian vaults too", accessory: .chevron)) { picking = true }
                        .accessibilityIdentifier("onboarding-open-folder")
                    row(KoreRow(glyph: "GithubMark", title: "Open from GitHub", accessory: .chevron)) { github = true }
                }
                if let error { VaultNotice(tone: .error, error) }
            }
            .padding(.horizontal, KoreLayout.margin)
            .padding(.vertical, Tokens.space6)
            .panelWidth(upTo: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
        .sheet(isPresented: $asksNew) { NewVaultSheet() }
        .sheet(isPresented: $github) { OpenFromGitHubSheet() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            guard case let .success(url) = result else { return }
            run("folder") { try await session.openFolder(url) }
        }
        .accessibilityIdentifier("onboarding")
    }

    private var welcome: String {
        if cloudOn, !hasVaults { return "This iPhone is connected to Kore Cloud. Make a vault and your notes arrive from your Mac." }
        if !inICloud.isEmpty { return "We found your notes in iCloud Drive. Open them, or start a new vault." }
        if hasVaults { return "Your notes are on this iPhone. Open them, or start a new vault." }
        return "A vault is a folder of plain text notes that you own."
    }

    @ViewBuilder private func vaults(_ label: String, _ entries: [VaultEntry]) -> some View {
        if !entries.isEmpty {
            KoreSection(label: label) {
                ForEach(entries) { vault in
                    row(KoreRow(glyph: "Folder", title: vault.name, accessory: opening == vault.id ? .none : .chevron,
                                trailingView: opening == vault.id ? AnyView(ProgressView()) : nil)) {
                        run(vault.id) { try await session.switchTo(vault) }
                    }
                }
            }
        }
    }

    private func row(_ row: KoreRow, action: @escaping () -> Void) -> some View {
        KoreButtonRow(row: row, action: action).disabled(busy)
    }

    private func run(_ id: String, _ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        opening = id
        error = nil
        Task {
            do { try await work() } catch { self.error = error.localizedDescription }
            opening = nil
        }
    }
}

/// Kore's icon, a title and one line: how a page with no vault open begins.
private struct VaultWelcome: View {
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: Tokens.space2) {
            Image("KoreLogo").resizable().scaledToFit().frame(width: 64, height: 64)
                .padding(.bottom, Tokens.space2)
                .accessibilityHidden(true)
            Text(title)
                .font(.kore(.title))
                .foregroundStyle(Color(token: Tokens.text))
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.kore(.control))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Tokens.space4)
        .padding(.top, Tokens.space5)
    }
}

/// The vault is in iCloud and iCloud is not there. Opening an empty vault
/// instead would quietly start a second one, so this waits (Tauri parks on
/// the same message).
private struct UnavailableScreen: View {
    let message: String
    @Environment(VaultSession.self) private var session

    var body: some View {
        PageScroll {
            VStack(spacing: Tokens.space6) {
                VaultWelcome(title: "iCloud Drive isn’t available", message: message)
                VaultPrimaryButton(title: "Try again", action: session.retry)
                KoreSection(label: "Something else") {
                    KoreButtonRow(row: KoreRow(glyph: "FolderOpen", title: "Choose another vault", accessory: .chevron)) { session.chooseAnother() }
                }
            }
            .padding(.horizontal, KoreLayout.margin)
            .padding(.vertical, Tokens.space6)
            .panelWidth(upTo: 520)
            .frame(maxWidth: .infinity)
        }
        .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
    }
}
