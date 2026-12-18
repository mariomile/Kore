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
                VStack(spacing: Tokens.space4) {
                    ProgressView().controlSize(.large)
                    if session.movingVaults {
                        Text("Making your notes available to the share sheet and widgets")
                            .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted))
                            .multilineTextAlignment(.center)
                    }
                }
                    .padding(.horizontal, Tokens.space6)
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

/// The first-run screen (mobile/onboarding-screen.tsx): iCloud Drive leads,
/// because that is how notes reach the Mac; this device only, or a vault
/// from GitHub, sit below it. Also what shows after the open vault is deleted.
struct OnboardingScreen: View {
    @Environment(VaultSession.self) private var session
    @State private var name = ""
    @State private var typed = false
    @State private var pending: String?
    @State private var error: String?
    @State private var github = false
    @State private var picking = false
    /// Kore Cloud and iCloud Drive never carry the same vault: with Kore
    /// Cloud on, the iCloud choices are shown but closed, with the reason.
    @State private var cloudOn = KoreCloudSync.isOn

    private static let defaultName = "Notes"
    private var storage: VaultSession.Storage { session.storage }
    private var busy: Bool { pending != nil }

    /// The usual first name pre-fills only an empty container: next to
    /// existing vaults it would likely collide.
    private var fieldName: String { typed ? name : (storage.icloud.isEmpty ? Self.defaultName : "") }
    private var cleanName: String? { VaultLibrary.clean(fieldName) }
    private var nameTaken: Bool { cleanName.map { VaultLibrary.isTaken($0, in: storage.icloud) } ?? false }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.space6) {
                header
                if cloudOn { cloudOnCard } else if storage.documents != nil || storage.resolving { icloudCard } else { unavailableCard }
                if !storage.device.isEmpty { deviceCard }
                VStack(spacing: Tokens.space1) {
                    VaultQuietButton(title: cloudOn ? "Make a vault on this iPhone" : "Or, use this device only", icon: "HardDrive", disabled: busy && pending != "device", busy: pending == "device") {
                        run("device") {
                            let name = VaultLibrary.freeName("Vault", in: storage.device)
                            try await session.create(name: name, storage: .device)
                        }
                    }
                    VaultQuietButton(title: "Open a folder as a vault", icon: "FolderOpen", disabled: busy) { picking = true }
                        .accessibilityIdentifier("onboarding-open-folder")
                    VaultQuietButton(title: "Open a vault from GitHub", icon: "GithubMark", disabled: busy) { github = true }
                }
                .frame(maxWidth: .infinity)
                if let lost = session.lostFolder {
                    VaultNotice(tone: .error, VaultLibraryError.folderLost(lost.name).localizedDescription)
                    primary("Open \(lost.name) again", icon: "FolderOpen") { picking = true }
                        .accessibilityIdentifier("onboarding-repick")
                }
                if let error { VaultNotice(tone: .error, error) }
            }
            .padding(.horizontal, KoreLayout.margin)
            .padding(.top, Tokens.space6)
            .padding(.bottom, Tokens.space6)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
        .sheet(isPresented: $github) { OpenFromGitHubSheet() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            guard case let .success(url) = result else { return }
            run("folder") { try await session.openFolder(url) }
        }
        .accessibilityIdentifier("onboarding")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Tokens.space4) {
            KoreIcon(name: "Cloud", size: 28).foregroundStyle(Color(token: Tokens.accent))
            VStack(alignment: .leading, spacing: Tokens.space2) {
                Text(cloudOn ? "Start with Kore Cloud" : "Start with iCloud sync")
                    .font(.kore(.title))
                    .foregroundStyle(Color(token: Tokens.text))
                Text(cloudOn ? "This iPhone is connected to Kore Cloud. Make a vault here and your notes arrive from your Mac." : "Keep your notes up to date across iPhone, iPad, and Mac with iCloud Drive.")
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .padding(.top, Tokens.space2)
    }

    // MARK: iCloud

    private var icloudDescription: String {
        storage.icloud.isEmpty
            ? "Recommended for most people. Your notes sync through iCloud Drive and stay available offline."
            : "We found notes in iCloud Drive. Continue with one, or start fresh."
    }

    private var icloudCard: some View {
        card {
            cardHeader(title: "iCloud sync", badge: "Recommended", description: icloudDescription)
            if storage.resolving {
                HStack(spacing: Tokens.space2) {
                    ProgressView()
                    Text("Checking iCloud Drive…").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted))
                }
            } else {
                VStack(spacing: Tokens.space2) {
                    ForEach(storage.icloud) { vault in
                        continueRow(vault)
                    }
                }
                VStack(alignment: .leading, spacing: Tokens.space3) {
                    if !storage.icloud.isEmpty {
                        SectionTitle(text: "Start fresh").padding(.top, Tokens.space2)
                    }
                    VaultTextField(label: "Vault name", text: Binding(get: { fieldName }, set: { name = $0; typed = true }),
                                   prompt: storage.icloud.isEmpty ? "" : "Personal notes", invalid: nameTaken, disabled: busy, submit: createICloud)
                    if nameTaken {
                        Text("That name already exists in iCloud Drive.").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.destructive))
                    }
                    primary(pending == "icloud-create" ? "Setting up…" : "Set up vault", icon: "Cloud",
                            disabled: busy || cleanName == nil || nameTaken, action: createICloud)
                }
            }
        }
    }

    private func createICloud() {
        guard let cleanName, !nameTaken, !busy else { return }
        run("icloud-create") { try await session.create(name: cleanName, storage: .icloud) }
    }

    private var cloudOnCard: some View {
        card {
            cardHeader(title: "iCloud sync", badge: nil, description: "Off while Kore Cloud is connected.")
            VaultNotice(tone: .info, "Kore Cloud is on, so your notes stay on this iPhone and sync through Kore Cloud. iCloud Drive comes back if you disconnect Kore Cloud.")
        }
        .accessibilityIdentifier("onboarding-icloud-off")
    }

    private var unavailableCard: some View {
        card {
            cardHeader(title: "iCloud sync", badge: "Recommended", description: "Turn on iCloud Drive to keep your notes synced between devices.")
            VaultNotice(tone: .info, "Sign in to iCloud on this device, then reopen Kore.")
        }
    }

    // MARK: This device

    private var deviceCard: some View {
        card {
            cardHeader(title: "On this device", badge: nil, description: "Vaults that stay on this iPhone.")
            VStack(spacing: Tokens.space2) {
                ForEach(storage.device) { vault in continueRow(vault) }
            }
        }
    }

    private func continueRow(_ vault: VaultEntry) -> some View {
        Button {
            run(vault.id) { try await session.switchTo(vault) }
        } label: {
            KoreRow(glyph: pending == vault.id ? nil : "FolderOpen", leading: pending == vault.id ? AnyView(ProgressView()) : nil,
                    title: "Continue with \(vault.name)")
        }
        .buttonStyle(KorePressStyle())
        .disabled(busy)
    }

    // MARK: Pieces

    /// The screen's primary action: the accent pill, dimmed while it can't run.
    private func primary(_ title: String, icon: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        KorePill(title: title, icon: icon, kind: .primary, action: action)
            .disabled(disabled || busy)
            .opacity(disabled ? 0.4 : 1)
            .frame(maxWidth: .infinity)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space4, content: content)
            .padding(Tokens.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
    }

    private func cardHeader(title: String, badge: String?, description: String) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space1) {
            HStack(spacing: Tokens.space2) {
                Text(title).font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text))
                if let badge {
                    Text(badge)
                        .font(.kore(.meta, .medium))
                        .foregroundStyle(Color(token: Tokens.accentSoftText))
                        .padding(.horizontal, Tokens.space2)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(token: Tokens.accentSoft)))
                }
            }
            Text(description).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted))
        }
    }

    private func run(_ choice: String, _ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        pending = choice
        error = nil
        Task {
            do { try await work() } catch { self.error = error.localizedDescription }
            pending = nil
        }
    }
}

/// The vault is in iCloud and iCloud is not there. Opening an empty vault
/// instead would quietly start a second one, so this waits (Tauri parks on
/// the same message).
private struct UnavailableScreen: View {
    let message: String
    @Environment(VaultSession.self) private var session

    var body: some View {
        VStack(spacing: Tokens.space5) {
            EmptyState(title: "iCloud Drive isn’t available", icon: "CloudOff", message: message, action: ("Try again", session.retry))
            VaultQuietButton(title: "Choose another vault", icon: "FolderOpen") { session.chooseAnother() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
    }
}
