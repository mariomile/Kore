import SwiftUI
import VisionKit

/// Settings, Sync: the state of sync in a line, what waits for a yes, the
/// devices and the space in Kore Cloud, then the two services that can carry
/// the vault.
struct SyncPage: View {
    /// A pairing link that opened the app (`korenative://pair?…`): joins at once.
    var link: String? = nil

    var body: some View {
        KorePage { SyncControls(link: link) }
            .koreCollectionTitle("Sync")
    }
}

/// What carries the vault between devices.
enum SyncMethod {
    case koreCloud, github

    var name: String {
        switch self {
        case .koreCloud: "Kore Cloud"
        case .github: "GitHub"
        }
    }
}

/// Everything on the Sync page, so Settings search can show it in place (the
/// `status` and `backup` search sections).
struct SyncControls: View {
    /// A pairing link that opened the app (`korenative://pair?…`): joins at once.
    var link: String? = nil

    @Environment(KoreCloudSync.self) private var cloud
    @Environment(GitHubSync.self) private var github
    @State private var fleet: CloudDevices?

    /// Kore Cloud when this vault has it, else GitHub, else nothing (`choosePrimary`).
    private var primary: SyncMethod? {
        if cloud.connected { return .koreCloud }
        return github.connected ? .github : nil
    }

    var body: some View {
        Group {
            SyncStanding(method: primary)
                // The devices and the space: again after each sync (it moves them) and
                // every thirty seconds while the page is open.
                .task(id: cloud.status) {
                    guard cloud.connected else { fleet = nil; return }
                    while !Task.isCancelled {
                        fleet = try? await cloud.devices()
                        try? await Task.sleep(for: .seconds(30))
                    }
                }
            if let primary { SyncReviewSections(kore: primary == .koreCloud) }
            if primary == .koreCloud, let fleet {
                KoreSection(label: "Devices", footer: "Add a device from Kore on your Mac.") {
                    ForEach(fleet.devices) { device in deviceRow(device) }
                }
                if let storage = fleet.storage {
                    KoreCard { SpaceMeter(storage: storage, files: fleet.files) }
                }
            }
            SyncServices(primary: primary, link: link)
            if let primary { DisconnectSection(method: primary) }
        }
    }

    private func deviceRow(_ device: CloudDevice) -> some View {
        let seen = device.id == cloud.access?.deviceId ? "This device" : "Seen \(device.lastSeen?.formatted(.relative(presentation: .named)) ?? "a while ago")"
        return KoreRow(glyph: device.kind == "mac" ? "Monitor" : "Sym-smartphone", title: device.name, accessory: .value(seen))
            .padding(.horizontal, Tokens.rowPadding)
            .accessibilityElement(children: .combine)
    }
}

// MARK: - Sync with

/// The services that can carry the vault: the one that does has the check,
/// a tap on the other sets it up, after asking when it takes over.
private struct SyncServices: View {
    let primary: SyncMethod?
    let link: String?

    @Environment(KoreCloudSync.self) private var cloud
    @Environment(GitHubSync.self) private var github
    /// The link opens its sheet once, not each time the rows scroll back in.
    @State private var linkTaken = false
    @State private var joining: JoinStart?
    @State private var connectingGitHub = false
    @State private var switching: SyncMethod?
    /// The method a new one takes over from once it connects.
    @State private var replacing: SyncMethod?

    var body: some View {
        KoreFootedSection(label: "Sync with") {
            row(.koreCloud, glyph: "Cloud", idle: primary == nil ? "With your Mac and your agents, in seconds" : "Use it instead of GitHub")
                .sheet(item: $joining) { start in
                    KoreCloudJoinSheet(start: start) { joining = nil }
                }
                .task {
                    guard let link, !linkTaken else { return }
                    linkTaken = true
                    joining = JoinStart(link: link)
                }
                // The method that just connected takes over from the one it replaces.
                .onChange(of: cloud.connected) { _, on in
                    if on, replacing == .github { github.disconnect(); replacing = nil }
                }
            row(.github, glyph: "GithubMark", idle: gitHubIdle)
                .sheet(isPresented: $connectingGitHub) {
                    ConnectGitHubSheet(github: github, resume: github.linkedRepo) { connectingGitHub = false }
                }
                .onChange(of: github.connected) { _, on in
                    if on, replacing == .koreCloud { cloud.disconnect(); replacing = nil }
                }
            if primary == .github, github.canConnect {
                // The sign-in lapsed: GitHub still has the vault, Kore needs a new one.
                KoreButtonRow(row: KoreRow(title: "Connect GitHub", tint: Tokens.accent)) { connectingGitHub = true }
            }
        } footer: {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                Text("The text of private notes never goes to Kore Cloud. Their pictures and files do, for your own devices only. GitHub keeps every note, private ones too.")
                if primary == .koreCloud { Text("Hidden folders and files over 95 MB stay on this iPhone.") }
                if primary == .github, !github.tooLarge.isEmpty {
                    Text("\(github.tooLarge.count) \(github.tooLarge.count == 1 ? "file is" : "files are") over 25 MB and stay\(github.tooLarge.count == 1 ? "s" : "") on this iPhone.")
                }
            }
        }
        .confirmationDialog(switching.map { "Sync with \($0.name) instead?" } ?? "",
                            isPresented: Binding(get: { switching != nil }, set: { if !$0 { switching = nil } }), titleVisibility: .visible) {
            Button("Switch") { if let switching { open(switching, replacing: primary) } }
        } message: {
            if let primary, let switching {
                Text("\(primary.name) stops syncing this vault once \(switching.name) is connected. Your notes stay on this iPhone.")
            }
        }
    }

    private var gitHubIdle: String {
        if let repo = github.linkedRepo { return "Sign in again to sync with \(repo.fullName)" }
        return primary == nil ? "With your own private repository" : "Use it instead of Kore Cloud"
    }

    @ViewBuilder private func row(_ method: SyncMethod, glyph: String, idle: String) -> some View {
        // A stack, not a Group: the sheet and the watcher each row carries
        // must outlive the moment its method takes over.
        VStack(spacing: 0) {
            if primary == method {
                KoreRow(glyph: glyph, title: method.name, subtitle: address(method), accessory: .check)
                    .padding(.horizontal, Tokens.rowPadding)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isSelected)
            } else {
                KoreButtonRow(row: KoreRow(glyph: glyph, title: method.name, subtitle: idle, accessory: .chevron)) {
                    if primary == nil { open(method, replacing: nil) } else { switching = method }
                }
            }
        }
        .accessibilityIdentifier("sync-with-\(method)")
    }

    private func address(_ method: SyncMethod) -> String? {
        switch method {
        case .koreCloud: cloud.access?.host
        case .github: github.repo?.fullName
        }
    }

    private func open(_ method: SyncMethod, replacing: SyncMethod?) {
        self.replacing = replacing
        switch method {
        case .koreCloud: joining = JoinStart(link: nil)
        case .github: connectingGitHub = true
        }
    }
}

/// Stops syncing this iPhone, after asking.
private struct DisconnectSection: View {
    let method: SyncMethod
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(GitHubSync.self) private var github
    @State private var asking = false

    var body: some View {
        let title = method == .koreCloud ? "Disconnect this iPhone" : "Disconnect GitHub"
        KoreSection {
            KoreButtonRow(row: KoreRow(title: title, tint: Tokens.destructive), role: .destructive) { asking = true }
                .confirmationDialog("\(title)?", isPresented: $asking, titleVisibility: .visible) {
                    Button("Disconnect", role: .destructive) {
                        switch method {
                        case .koreCloud: cloud.disconnect()
                        case .github: github.disconnect()
                        }
                    }
                } message: {
                    Text(method == .koreCloud
                         ? "Your notes stay on this iPhone. Sync stops until you connect it again from your Mac."
                         : "Your notes stay on this iPhone. Sync with the repository stops, and Kore forgets the GitHub sign-in.")
                }
        }
    }
}

/// The camera, looking for the Mac's pairing QR code.
private struct CodeScanner: UIViewControllerRepresentable {
    let onFound: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .fast,
                                                isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        private var done = false
        init(onFound: @escaping (String) -> Void) { self.onFound = onFound }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in items {
                guard !done, case .barcode(let code) = item, let payload = code.payloadStringValue,
                      CloudClient.parsePairingLink(payload) != nil else { continue }
                done = true
                scanner.stopScanning()
                onFound(payload)
            }
        }
    }
}

// MARK: - Connect GitHub

/// The "Connect GitHub" sheet (mobile/connect-github-drawer.tsx): pick the
/// repository, sign in, connect. Each open starts a fresh run.
struct ConnectGitHubSheet: View {
    @State private var wizard: GitHubConnectWizard
    @State private var usePat: Bool
    @State private var copied = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    init(github: GitHubSync, resume: GitHubRepoRef?, onDone: @escaping () -> Void) {
        _wizard = State(initialValue: GitHubConnectWizard(github: github, resume: resume, onDone: onDone))
        _usePat = State(initialValue: false)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(description).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardPadding, bottom: 0, trailing: Tokens.cardPadding))
                switch wizard.step {
                case .repo: repoStep
                case .auth: authStep
                case .finish: finishStep
                }
                if wizard.step != .finish, let error = wizard.error {
                    Section { errorText(error) }
                }
            }
            .listRowSeparatorTint(.clear)
            .listRowSeparator(.hidden)
            .font(.kore(.row))
            .koreList()
            .navigationTitle("Connect GitHub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
            .task(id: wizard.step) {
                if wizard.step == .auth { usePat = usePat || wizard.startWithToken; await wizard.probeSignIn() }
            }
        }
        .presentationDetents([.large])
        .onDisappear { wizard.cancel() }
    }

    private var description: String {
        switch wizard.step {
        case .repo: "Sync this vault to a private GitHub repository and with Kore on your other devices."
        case .auth: "Sign in so Kore can push your changes."
        case .finish: "Connecting your repository…"
        }
    }

    private func errorText(_ message: String) -> some View {
        Text(message).foregroundStyle(Color(token: Tokens.destructive)).font(.kore(.control))
            .accessibilityIdentifier("connect-error")
    }

    // MARK: Repository

    private var repoStep: some View {
        Group {
            Section {
                choice("Create a new private repository", selected: wizard.mode == .create) { wizard.mode = .create }
                if wizard.mode == .create {
                    TextField("Repository name", text: $wizard.repoName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { wizard.continueFromRepo() }
                        .frame(minHeight: KoreLayout.rowSingle)
                        .accessibilityIdentifier("repo-name")
                }
                choice("Use an existing repository", selected: wizard.mode == .existing) { wizard.mode = .existing }
                if wizard.mode == .existing {
                    TextField("owner/name", text: $wizard.existingRepo)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit { wizard.continueFromRepo() }
                        .frame(minHeight: KoreLayout.rowSingle)
                        .accessibilityIdentifier("repo-existing")
                }
            }
            Section { primary("Continue") { wizard.continueFromRepo() } }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.space3) {
                Text(title).foregroundStyle(Color(token: Tokens.text))
                Spacer()
                if selected { KoreIcon(name: "Check", size: 20).foregroundStyle(Color(token: Tokens.accent)) }
            }
            .frame(minHeight: KoreLayout.rowSingle)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func primary(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.textOnAccent))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.glassProminent)
        .tint(Color(token: Tokens.accentFill))
        .disabled(!enabled)
    }

    private func secondary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.kore(.control, .medium)).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.glass)
    }

    private func quietLink(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.kore(.secondary)).underline().foregroundStyle(Color(token: Tokens.textMuted)).frame(minHeight: KoreLayout.target, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    // MARK: Sign in

    @ViewBuilder private var authStep: some View {
        if let code = wizard.code {
            Section {
                VStack(spacing: Tokens.space3) {
                    Text(copied ? "Code copied. Paste it on the GitHub page:" : "GitHub will ask for this one-time code:")
                        .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    Text(code.userCode)
                        .font(.system(.title, design: .monospaced, weight: .medium))
                        .tracking(4)
                        .foregroundStyle(Color(token: Tokens.text))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("device-code")
                    HStack(spacing: Tokens.space2) {
                        ProgressView()
                        Text("Waiting for GitHub…").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Tokens.space2)
            }
            Section {
                // The code goes to the clipboard before the browser opens: GitHub's
                // page asks for it at once, and the app is out of sight by then.
                primary("Copy code and open GitHub") {
                    UIPasteboard.general.string = code.userCode
                    copied = true
                    if let url = URL(string: code.verificationURI) { openURL(url) }
                }
                secondary("Cancel") { wizard.cancelDeviceFlow() }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        } else if !usePat && !wizard.startWithToken {
            Section {
                primary("Sign in with GitHub") { wizard.startDeviceFlow() }
                quietLink("Use a personal access token instead") { usePat = true }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        } else {
            tokenSteps
        }
    }

    @ViewBuilder private var tokenSteps: some View {
        let target = wizard.tokenTarget
        let repoLabel = target.name
        if target.createFirst, let name = repoLabel {
            tokenStep(1, "Create \(name) on GitHub", "Do this first: a token can only include repositories that already exist.", button: "Create repository") {
                if let url = GitHubEndpoints.newRepoURL(name) { openURL(url) }
            }
        }
        let next = target.createFirst && repoLabel != nil ? 2 : 1
        tokenStep(next, "Create a token",
                  "On GitHub, under Repository access, choose Only select repositories, then \(repoLabel ?? "your sync repository"). Everything else is already filled in. It lasts a year.",
                  button: "Create token") {
            if let url = GitHubEndpoints.newTokenURL(owner: target.owner, name: target.name) { openURL(url) }
        }
        Section {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                HStack(alignment: .top, spacing: Tokens.space3) {
                    badge(next + 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Paste it here").font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text))
                        Text("It stays in this iPhone's Keychain, never in your vault.").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                }
                SecureField("", text: $wizard.token, prompt: Text("github_pat_…").foregroundStyle(Color(token: Tokens.textMuted)))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { Task { await wizard.saveToken() } }
                    .foregroundStyle(Color(token: Tokens.text))
                    .padding(.horizontal, Tokens.space3)
                    .frame(minHeight: KoreLayout.rowSingle)
                    .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                    .accessibilityIdentifier("github-token")
            }
            .padding(.vertical, Tokens.space1)
        }
        Section {
            primary(wizard.pending ? "Checking…" : "Save token", enabled: !wizard.pending) { Task { await wizard.saveToken() } }
            quietLink("Sign in with GitHub instead") { usePat = false; wizard.startWithToken = false }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func tokenStep(_ n: Int, _ title: String, _ hint: String, button: String, action: @escaping () -> Void) -> some View {
        Section {
            HStack(alignment: .top, spacing: Tokens.space3) {
                badge(n)
                VStack(alignment: .leading, spacing: Tokens.space2) {
                    Text(title).font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text))
                    Text(hint).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    Button(action: action) {
                        HStack(spacing: Tokens.space2) {
                            KoreIcon(name: "ExternalLink", size: 16)
                            Text(button).font(.kore(.control, .medium))
                        }
                        .frame(minHeight: KoreLayout.rowSingle)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(token: Tokens.accent))
                }
            }
            .padding(.vertical, Tokens.space1)
        }
    }

    private func badge(_ n: Int) -> some View {
        Text("\(n)")
            .font(.kore(.meta, .medium))
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .frame(width: 22, height: 22)
            .background(Circle().fill(Color(token: Tokens.surfaceActive)))
    }

    // MARK: Connect

    @ViewBuilder private var finishStep: some View {
        if let user = wizard.user {
            Section {
                Text("Signed in as \(Text(user.login).fontWeight(.semibold).foregroundStyle(Color(token: Tokens.text)))")
                    .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        switch wizard.finish {
        case .publicConfirm(let repo):
            Section {
                Text("\(repo.fullName) is public. Anyone on the internet can read everything in this vault, including notes marked private.")
                    .foregroundStyle(Color(token: Tokens.destructive))
            }
            Section {
                Button(role: .destructive) { Task { await wizard.confirmPublic() } } label: {
                    Text("Sync to a public repo").font(.kore(.control, .medium)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.glass)
                .tint(Color(token: Tokens.destructive))
                .disabled(wizard.pending)
                secondary("Choose another repo") { wizard.backToRepo() }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        case .createGuide(let repo):
            Section {
                Text("Create \(Text(repo.fullName).fontWeight(.semibold)) on GitHub. Kore will connect it as soon as it exists.")
                    .foregroundStyle(Color(token: Tokens.text))
                Text("Waiting for the repository…").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                Text(wizard.isAppSignIn
                     ? "If it doesn't connect, grant the Kore app access to just this repository."
                     : "If it doesn't connect, add it to your token's repository access.")
                    .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
            }
            Section {
                primary("Create on GitHub…") { if let url = GitHubEndpoints.newRepoURL(repo.name) { openURL(url) } }
                if wizard.isAppSignIn {
                    secondary("Grant the Kore app access") { openURL(GitHubEndpoints.installURL) }
                } else {
                    secondary("Edit the token") { openURL(GitHubEndpoints.tokensURL) }
                }
                secondary("Change repository") { wizard.backToRepo() }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        case .grantAccess(let repo):
            Section {
                if wizard.isAppSignIn {
                    Text("Give Kore access to \(Text(repo.fullName).fontWeight(.semibold)) so it can sync here.").foregroundStyle(Color(token: Tokens.text))
                    Text("On GitHub, choose Only select repositories. Kore only needs this one.").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                } else {
                    Text("Your saved token can't see \(Text(repo.fullName).fontWeight(.semibold)).").foregroundStyle(Color(token: Tokens.text))
                    Text("Add the repository to the token on GitHub (open the token, then Repository access), or paste a different token. Check the name too.")
                        .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                }
                Text("Waiting for access…").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
            }
            Section {
                if wizard.isAppSignIn {
                    primary("Grant access on GitHub…") { openURL(GitHubEndpoints.installURL) }
                } else {
                    primary("Edit token on GitHub…") { openURL(GitHubEndpoints.tokensURL) }
                    secondary("Use a different token") { usePat = true; wizard.switchToken() }
                }
                secondary("Change repository") { wizard.backToRepo() }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        case .connecting:
            Section {
                HStack(spacing: Tokens.space2) { ProgressView(); Text("Connecting…").foregroundStyle(Color(token: Tokens.textSecondary)) }
            }
        case .idle:
            EmptyView()
        }
        if wizard.finish == .idle || wizard.finish == .connecting, !wizard.pending, let error = wizard.error {
            Section { errorText(error) }
            if wizard.finish == .idle {
                Section { secondary("Change repository") { wizard.backToRepo() } }.listRowBackground(Color.clear)
            }
        }
    }
}

// MARK: - Joining Kore Cloud

/// What opened the join steps: a pairing link that opened the app, or a tap
/// on the Kore Cloud card.
struct JoinStart: Identifiable {
    let link: String?
    let id = UUID()
}

/// Joining Kore Cloud, one step at a time (`KoreCloudPairing`): scan the
/// Mac's code or paste its link, connecting, the first notes coming in, done.
struct KoreCloudJoinSheet: View {
    let start: JoinStart
    let onDone: () -> Void

    private enum Step: Equatable { case pick, ask(KoreCloudSync.Invite), connecting, pulling, done, joined }

    @Environment(KoreCloudSync.self) private var cloud
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.pick
    @State private var typed = ""
    /// The link waiting for a yes before it takes over.
    @State private var pending: String?
    @State private var error: String?
    @State private var scanning = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(description).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
                        .accessibilityIdentifier("join-description")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardPadding, bottom: 0, trailing: Tokens.cardPadding))
                switch step {
                case .pick: pickStep
                case .ask: askStep
                case .connecting, .pulling: progressStep
                case .done, .joined: doneStep
                }
            }
            .listRowSeparator(.hidden)
            .font(.kore(.row))
            .koreList()
            .navigationTitle("Connect to Kore Cloud")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { finish() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.large])
        .sheet(isPresented: $scanning) {
            CodeScanner { found in
                scanning = false
                Task { await connect(found) }
            }
            .ignoresSafeArea()
        }
        .task {
            guard step == .pick, let link = start.link else { return }
            await connect(link)
        }
        // A link that opened the app hears only now that its key is refused.
        .onChange(of: cloud.refused) { _, refused in
            if refused, step == .joined { step = .ask(.again) }
        }
        // The first pull is over once Kore Cloud reports anything but syncing.
        .onChange(of: cloud.status) { _, status in
            guard step == .pulling else { return }
            if case .synced = status { step = .done }
            if case let .failed(message) = status { error = message; step = .done }
            if case let .offline(message) = status { error = message; step = .done }
            if case .paused = status { step = .done }
        }
    }

    private var description: String {
        switch step {
        case .pick: "On your Mac: Settings, Sync, Add iPhone. Scan the code it shows, or paste the link it copies. The code works once, for ten minutes."
        case .ask where session.openIsICloud: "Kore Cloud can't sync a vault in iCloud Drive. Its notes come into a new vault on this iPhone, and the iCloud Drive folder stays as it is."
        case .ask(.again): "Kore Cloud removed this iPhone. Connecting adds it again. " + Self.differs
        case .ask(.moves): "Kore Cloud syncs another vault on this iPhone now. Connecting moves it to this vault, whose notes go to Kore Cloud. The other one keeps its notes and stops syncing. " + Self.differs
        case .ask: "This replaces the Kore Cloud this iPhone syncs with now. The notes here go to the new one. " + Self.differs
        case .joined: "This iPhone is already connected to this Kore Cloud and keeps the vault in sync. There is nothing to do."
        case .connecting: "Connecting to your Kore Cloud…"
        case .pulling: "Bringing in your notes. You can close this: it carries on."
        case .done: error == nil ? "This iPhone keeps the vault in sync with your Mac and your agents, the moment anything changes." : "Connected. Kore Cloud will try again on its own."
        }
    }

    private static let differs = "Where a note differs, Kore Cloud's version is kept and this copy moves to the trash, so nothing is lost. The text of private notes never leaves this iPhone."

    @ViewBuilder private var pickStep: some View {
        if DataScannerViewController.isSupported {
            Section {
                Button { scanning = true } label: {
                    HStack(spacing: Tokens.space3) {
                        KoreIcon(name: "Locate", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                        Text("Scan the code on your Mac").foregroundStyle(Color(token: Tokens.text))
                        Spacer()
                    }
                    .frame(minHeight: KoreLayout.rowSingle)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("join-scan")
            }
        }
        Section {
            HStack(spacing: KoreLayout.glyphGap) {
                KoreGlyph(name: "Link")
                TextField("Link from your Mac", text: $typed)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit { Task { await connect(typed) } }
                    .accessibilityIdentifier("pairing-link")
                Button {
                    Task { await connect(typed.isEmpty ? Self.pasted : typed) }
                } label: {
                    Text(typed.isEmpty ? "Paste" : "Connect")
                        .font(.kore(.control, .medium))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .padding(.horizontal, Tokens.space4)
                        .padding(.vertical, Tokens.space2)
                        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                        .frame(minHeight: KoreLayout.rowSingle)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pairing-paste")
            }
            .frame(minHeight: KoreLayout.rowSingle)
        } footer: {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                if let error {
                    Text(error).foregroundStyle(Color(token: Tokens.destructive)).accessibilityIdentifier("join-error")
                }
                Text(Self.differs)
            }
            .font(.kore(.secondary))
        }
    }

    private var progressStep: some View {
        Section {
            HStack(spacing: Tokens.space3) {
                ProgressView()
                Text(step == .connecting ? "Connecting…" : "\(cloud.notesInSync.formatted()) notes in sync")
                    .foregroundStyle(Color(token: Tokens.text))
                    .monospacedDigit()
                    .accessibilityIdentifier("join-progress")
                Spacer()
            }
            .frame(minHeight: KoreLayout.rowSingle)
        }
    }

    private var askStep: some View {
        Section {
            wideButton("Connect") {
                guard let link = pending else { return }
                step = .pick
                Task { await connect(link, sure: true) }
            }
            .accessibilityIdentifier("join-replace")
        }
    }

    private var doneStep: some View {
        Group {
            Section {
                HStack(spacing: KoreLayout.glyphGap) {
                    KoreGlyph(name: error == nil ? "Check" : "CloudOff", tint: error == nil ? Tokens.accent : Tokens.textSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Kore Cloud is on").font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text))
                        Text(error ?? "\(cloud.notesInSync.formatted()) notes in sync")
                            .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: KoreLayout.rowDouble)
                .accessibilityIdentifier("join-done")
            }
            Section {
                wideButton("Done", action: finish)
                    .accessibilityIdentifier("join-finish")
            }
        }
    }

    private func wideButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.kore(.control, .medium))
                .foregroundStyle(Color(token: Tokens.textOnAccent))
                .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                .background(Capsule().fill(Color(token: Tokens.accentFill)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    /// The clipboard as text: a link copied on the Mac can arrive as a URL
    /// item with no plain text.
    private static var pasted: String {
        UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString ?? ""
    }

    /// Connects with a link, however it came. One for the Kore Cloud this
    /// vault already syncs with changes nothing, and one that takes something
    /// over waits for a yes.
    private func connect(_ link: String, sure: Bool = false) async {
        guard step == .pick else { return }
        error = nil
        if !sure, let url = CloudClient.parsePairingLink(link)?.url {
            switch cloud.invite(to: url) {
            case .first: break
            case .known: (pending, step) = (link, .joined); return
            case let found: (pending, step) = (link, .ask(found)); return
            }
        }
        step = .connecting
        do {
            try await session.connectCloud(link: link)
            typed = ""
            if case .synced = cloud.status { step = .done } else { step = .pulling }
        } catch {
            self.error = error.localizedDescription
            step = .pick
        }
    }

    private func finish() {
        onDone()
        dismiss()
    }
}
