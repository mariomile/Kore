import Foundation
import Observation

/// What the connect wizard needs from whatever keeps the vault on GitHub:
/// the iPhone's API sync (GitHubSync), the Mac's git backup.
@MainActor
protocol GitHubConnecting: AnyObject {
    func signedInUser() async throws -> GitHubUser?
    func didSignIn(_ credential: GitHubCredential)
    func forgetSignIn()
    func connectNew(_ name: String) async throws -> GitHubSync.ConnectNew
    func connectExisting(_ ref: GitHubRepoRef, allowPublic: Bool) async throws -> GitHubSync.ConnectExisting
}

/// GitHub sync on this iPhone (backup-controller.ts, mobile settings): the
/// repository the vault syncs with, the cycle that keeps both in step while the
/// app is open, and connecting and disconnecting. Nothing syncs until the user
/// connects GitHub. Edits go up ten seconds after the last keystroke (the
/// Tauri iPhone's quiet period), and the app pulls on return and every two
/// minutes while it is in the foreground.
/// What the connect wizard needs from whatever keeps the vault on GitHub:
/// the iPhone's API sync (GitHubSync), the Mac's git backup.
@MainActor
protocol GitHubConnecting: AnyObject {
    func signedInUser() async throws -> GitHubUser?
    func didSignIn(_ credential: GitHubCredential)
    func forgetSignIn()
    func connectNew(_ name: String) async throws -> GitHubSync.ConnectNew
    func connectExisting(_ ref: GitHubRepoRef, allowPublic: Bool) async throws -> GitHubSync.ConnectExisting
}

@MainActor
@Observable
final class GitHubSync: GitHubConnecting {
    enum Failure: Equatable { case auth, rejected, other }

    enum Status: Equatable {
        case idle
        case syncing
        /// GitHub could not be reached.
        case offline(String)
        case failed(Failure, String)
        case paused(GitHubSyncEngine.Paused)
    }

    enum ConnectNew { case connected, manualCreateNeeded }
    enum ConnectExisting { case connected, needsPublicConfirm, notFound }

    private(set) var link = GitHubLink.saved
    private(set) var signedIn = GitHubAuth.saved != nil
    private(set) var status: Status = .idle
    private(set) var step: SyncProgress?
    private(set) var lastSyncedAt: Date?
    private(set) var tooLarge: [String] = []

    @ObservationIgnored private let store: VaultStore
    @ObservationIgnored private var engine: GitHubSyncEngine?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var again = false
    @ObservationIgnored private var confirmNext = false
    @ObservationIgnored private var pushTimer: Task<Void, Never>?
    @ObservationIgnored private var dirtySince: Date?
    @ObservationIgnored private var pollTimer: Task<Void, Never>?
    @ObservationIgnored private var applying = false

    private static let quiet: Duration = .seconds(10)
    private static let maxWait: TimeInterval = 5 * 60
    private static let foregroundPull: Duration = .seconds(2 * 60)

    init(store: VaultStore) {
        self.store = store
    }

    /// Connected: a repository and a sign-in. A repository with no sign-in is
    /// `linkedRepo`: connecting again resumes it rather than choosing a new one.
    var connected: Bool { link != nil && signedIn }
    var repo: GitHubRepoRef? { connected ? link?.repo : nil }
    var linkedRepo: GitHubRepoRef? { link != nil && !signedIn ? link?.repo : nil }

    /// Connect GitHub is offered when nothing is connected, and to sign in again after a lapse.
    var canConnect: Bool {
        if case .failed(.auth, _) = status { return true }
        return !connected
    }

    var pausedDeletion: GitHubSyncEngine.Paused? {
        if case .paused(let held) = status { held } else { nil }
    }

    // MARK: Cycle

    /// Starts syncing when connected (launch, back to foreground).
    func resume() {
        guard let link, connected else { return }
        if engine == nil { engine = GitHubSyncEngine(link: link, vault: store.vault) }
        syncSoon()
        pollTimer?.cancel()
        pollTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.foregroundPull)
                guard !Task.isCancelled else { return }
                self?.syncSoon()
            }
        }
    }

    /// The app went to the background: no timers while suspended.
    func suspend() {
        pollTimer?.cancel()
        pushTimer?.cancel()
        dirtySince = nil
    }

    /// A note changed on this iPhone: push it once writing pauses.
    func localChanged() {
        guard connected, !applying else { return }
        let since = dirtySince ?? Date()
        dirtySince = since
        let wait = min(10, max(0, Self.maxWait - Date().timeIntervalSince(since)))
        pushTimer?.cancel()
        pushTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.dirtySince = nil
            self?.syncSoon()
        }
    }

    /// Sync now; a request during a sync folds into one more after it.
    func syncSoon() {
        guard engine != nil else { return }
        if running != nil {
            again = true
            return
        }
        running = Task { [weak self] in
            await self?.runOnce()
            guard let self else { return }
            self.running = nil
            if self.again {
                self.again = false
                self.syncSoon()
            }
        }
    }

    /// The user's yes to a cycle paused before a mass deletion.
    func confirmDeletions() {
        confirmNext = true
        syncSoon()
    }

    private func runOnce() async {
        guard let engine else { return }
        let confirm = confirmNext
        confirmNext = false
        if case .paused = status {} else { status = .syncing }
        let outcome: Status
        var large: [String] = []
        do {
            let result = try await engine.sync(confirmDeletions: confirm) { [weak self] step in
                let progress = SyncProgress(step: step)
                Task { @MainActor in self?.step = progress }
            }
            outcome = result.paused.map(Status.paused) ?? .idle
            large = result.tooLarge
        } catch let error as GitHubError {
            switch error {
            case .network: outcome = .offline(error.localizedDescription)
            case .auth(let message): outcome = .failed(.auth, message)
            case .rejected(let message): outcome = .failed(.rejected, message)
            case .rateLimited, .other: outcome = .failed(.other, error.localizedDescription)
            }
        } catch is CancellationError {
            return
        } catch {
            outcome = .failed(.other, error.localizedDescription)
        }
        // Disconnected meanwhile: this run's answer no longer applies.
        guard self.engine === engine else { return }
        step = nil
        status = outcome
        tooLarge = large
        lastSyncedAt = await engine.lastSyncedAt
        await show(engine.takeDiskChanges())
    }

    /// Tells the lists and an open editor what sync wrote.
    private func show(_ disk: (changed: [String], removed: [String])) async {
        let changed = disk.changed.filter { $0.hasSuffix(".md") }, removed = disk.removed.filter { $0.hasSuffix(".md") }
        store.vault.index?.wrote(disk.changed + disk.removed)
        Vault.filesChanged((disk.changed + disk.removed).filter { !$0.hasSuffix(".md") })
        applying = true
        defer { applying = false }
        if changed.count + removed.count > 50 {
            await store.load()
            return
        }
        for path in removed { store.noteRemovedOnDisk(path) }
        for path in changed { NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path) }
    }

    // MARK: Connect

    /// The signed-in user, or nil when there is no sign-in or GitHub rejects it
    /// (a rejected one is forgotten, so the sign-in step shows again).
    func signedInUser() async throws -> GitHubUser? {
        guard let token = try await GitHubAuth.shared.token() else { return nil }
        do {
            return try await GitHubAPI(token: token).user()
        } catch GitHubError.auth {
            GitHubAuth.saved = nil
            signedIn = false
            return nil
        }
    }

    /// A sign-in the user just made: stored, and the sync can start.
    func didSignIn(_ credential: GitHubCredential) {
        GitHubAuth.saved = credential
        signedIn = true
    }

    /// Forgets a stored sign-in (swapping a token).
    func forgetSignIn() {
        GitHubAuth.saved = nil
        signedIn = false
    }

    private func api() async throws -> GitHubAPI {
        guard let token = try await GitHubAuth.shared.token() else { throw GitHubError.auth("Connect GitHub first.") }
        return GitHubAPI(token: token)
    }

    /// A new private repository for the signed-in user, connected.
    /// `manualCreateNeeded`: this kind of token cannot create one.
    func connectNew(_ name: String) async throws -> ConnectNew {
        guard let repo = try await api().createRepo(name) else { return .manualCreateNeeded }
        let parts = repo.fullName.split(separator: "/").map(String.init)
        guard parts.count == 2 else { throw GitHubError.other("GitHub named the repository \(repo.fullName).") }
        // The account's default branch, so the first push makes the branch GitHub already shows.
        connect(GitHubRepoRef(owner: parts[0], name: parts[1]), branch: repo.defaultBranch)
        return .connected
    }

    /// An existing repository. A public one needs `allowPublic`: every note,
    /// the private ones too, would be readable by anyone.
    func connectExisting(_ ref: GitHubRepoRef, allowPublic: Bool) async throws -> ConnectExisting {
        guard let repo = try await api().repo(ref) else { return .notFound }
        if !repo.isPrivate && !allowPublic { return .needsPublicConfirm }
        // The default branch is where its history lives: another would fork a parallel one.
        connect(ref, branch: repo.defaultBranch)
        return .connected
    }

    private func connect(_ repo: GitHubRepoRef, branch: String) {
        stop()
        let link = GitHubLink(repo: repo, branch: branch)
        GitHubLink.saved = link
        self.link = link
        signedIn = true
        status = .syncing
        resume()
    }

    /// Stops syncing, forgets the repository and signs out of GitHub. The
    /// notes stay on this iPhone, and so does the local copy of the history.
    func disconnect() {
        stop()
        GitHubLink.saved = nil
        GitHubAuth.saved = nil
        GitHubSyncState.eraseAll()
        link = nil
        signedIn = false
        status = .idle
        lastSyncedAt = nil
        tooLarge = []
    }

    private func stop() {
        suspend()
        running?.cancel()
        running = nil
        engine = nil
        again = false
        confirmNext = false
    }
}

// MARK: - The connect wizard

/// "Connect GitHub" (use-connect-github-wizard.ts): the repository first, then
/// the sign-in (whose instructions can name that exact repository), then the
/// connection, built from the verified sign-in so the owner is never asked for.
/// A token that can create repositories connects in one step; one that cannot
/// is sent to GitHub's prefilled new-repository page, and the wizard connects
/// the moment the repository exists. A public repository needs an explicit yes.
@MainActor
@Observable
final class GitHubConnectWizard {
    enum Step { case repo, auth, finish }
    enum Mode { case create, existing }
    enum Finish: Equatable {
        case idle, connecting
        case publicConfirm(GitHubRepoRef)
        case createGuide(GitHubRepoRef)
        case grantAccess(GitHubRepoRef)
    }

    /// The device flow's code while the user enters it on GitHub.
    struct Code: Equatable { let userCode: String; let verificationURI: String }

    private let github: any GitHubConnecting
    private let onDone: () -> Void

    var step = Step.repo
    var mode = Mode.create
    var repoName = "kore-backup"
    var existingRepo = ""
    private(set) var user: GitHubUser?
    private(set) var isAppSignIn = false
    private(set) var finish = Finish.idle
    private(set) var pending = false
    var error: String?
    /// Open on token entry even when the guided sign-in exists (swapping a saved token).
    var startWithToken = false
    private(set) var code: Code?
    var token = ""

    @ObservationIgnored private var deviceTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var authed = false

    init(github: any GitHubConnecting, resume: GitHubRepoRef?, onDone: @escaping () -> Void) {
        self.github = github
        self.onDone = onDone
        if let resume {
            mode = .existing
            existingRepo = resume.fullName
        }
    }

    /// The repository the sign-in step's token instructions name.
    var tokenTarget: (owner: String?, name: String?, createFirst: Bool) {
        if mode == .existing {
            let ref = GitHubAPI.parseRepo(existingRepo)
            return (ref?.owner, ref?.name, false)
        }
        let name = repoName.trimmingCharacters(in: .whitespaces)
        return (nil, name.isEmpty ? nil : name, true)
    }

    func cancel() {
        deviceTask?.cancel()
        pollTask?.cancel()
    }

    // MARK: Repository

    func continueFromRepo() {
        error = nil
        if mode == .create, repoName.trimmingCharacters(in: .whitespaces).isEmpty {
            error = "Name the repository."
            return
        }
        if mode == .existing, GitHubAPI.parseRepo(existingRepo) == nil {
            error = "Enter the repository as owner/name or a GitHub URL."
            return
        }
        step = .auth
    }

    func backToRepo() {
        pollTask?.cancel()
        finish = .idle
        error = nil
        authed = false
        step = .repo
    }

    // MARK: Sign-in

    /// Already signed in with a working credential (a second vault, or after a
    /// lapse in the repository step): the sign-in step is skipped.
    func probeSignIn() async {
        guard !authed, let user = try? await github.signedInUser() else { return }
        await signedIn(as: user)
    }

    func startDeviceFlow() {
        error = nil
        deviceTask?.cancel()
        deviceTask = Task {
            do {
                let flow = try await GitHubAuth.startDeviceFlow()
                code = Code(userCode: flow.userCode, verificationURI: flow.verificationURI)
                var interval = flow.interval
                let deadline = Date().addingTimeInterval(Double(flow.expiresIn))
                while Date() < deadline {
                    try await Task.sleep(for: .seconds(interval))
                    switch try await GitHubAuth.poll(flow) {
                    case .pending: continue
                    case .slowDown(let seconds): interval = seconds
                    case .expired: throw GitHubError.auth("The sign-in code expired. Try again.")
                    case .denied: throw GitHubError.auth("GitHub sign-in was denied.")
                    case .authorized(let credential):
                        github.didSignIn(credential)
                        code = nil
                        try await verify()
                        return
                    }
                }
                throw GitHubError.auth("The sign-in code expired. Try again.")
            } catch is CancellationError {
                return
            } catch {
                code = nil
                self.error = error.localizedDescription
            }
        }
    }

    func cancelDeviceFlow() {
        deviceTask?.cancel()
        code = nil
    }

    func saveToken() async {
        let pasted = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pasted.isEmpty else {
            error = "Paste a token first."
            return
        }
        error = nil
        pending = true
        defer { pending = false }
        github.didSignIn(.pat(pasted))
        do { try await verify() } catch { self.error = error.localizedDescription }
    }

    /// The sign-in only completes with a credential GitHub actually accepts.
    private func verify() async throws {
        guard let user = try await github.signedInUser() else {
            throw GitHubError.auth("GitHub rejected that token. Check it and try again.")
        }
        await signedIn(as: user)
    }

    private func signedIn(as user: GitHubUser) async {
        guard !authed else { return }
        authed = true
        self.user = user
        if case .app = GitHubAuth.saved { isAppSignIn = true } else { isAppSignIn = false }
        step = .finish
        // Its own task: the sign-in step's task is cancelled the moment the step changes.
        Task { await connect(allowPublic: false) }
    }

    /// Forgets the saved token and returns to the sign-in step to paste another.
    func switchToken() {
        pollTask?.cancel()
        github.forgetSignIn()
        authed = false
        finish = .idle
        error = nil
        startWithToken = true
        step = .auth
    }

    // MARK: Connect

    private func target() -> GitHubRepoRef? {
        if mode == .existing { return GitHubAPI.parseRepo(existingRepo) }
        let name = repoName.trimmingCharacters(in: .whitespaces)
        guard let user, !name.isEmpty else { return nil }
        return GitHubRepoRef(owner: user.login, name: name)
    }

    func confirmPublic() async { await connect(allowPublic: true) }

    private func connect(allowPublic: Bool) async {
        pollTask?.cancel()
        error = nil
        let chosen = pendingTarget()
        pending = true
        finish = .connecting
        defer { pending = false }
        do {
            guard let ref = chosen else {
                error = mode == .existing ? "Enter the repository as owner/name or a GitHub URL." : "Name the repository."
                finish = .idle
                step = .repo
                return
            }
            switch try await github.connectExisting(ref, allowPublic: allowPublic) {
            case .connected:
                onDone()
            case .needsPublicConfirm:
                finish = .publicConfirm(ref)
            case .notFound:
                // GitHub's 404 can't tell "doesn't exist" from "no access". For an
                // existing repo that means access is the next step, not an error.
                if mode == .existing {
                    finish = .grantAccess(ref)
                    poll(ref)
                    return
                }
                switch try await github.connectNew(ref.name) {
                case .connected: onDone()
                case .manualCreateNeeded:
                    finish = .createGuide(ref)
                    poll(ref)
                }
            }
        } catch is CancellationError {
            return
        } catch {
            finish = .idle
            self.error = error.localizedDescription
        }
    }

    /// Public-confirm keeps the repository it asked about.
    private func pendingTarget() -> GitHubRepoRef? {
        if case .publicConfirm(let ref) = finish { return ref }
        return target()
    }

    /// While the create or grant-access handoff shows, connect the moment the repository
    /// exists and the app can see it (a 404 just keeps waiting).
    private func poll(_ ref: GitHubRepoRef) {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self else { return }
                do {
                    switch try await github.connectExisting(ref, allowPublic: false) {
                    case .connected:
                        onDone()
                        return
                    case .needsPublicConfirm:
                        finish = .publicConfirm(ref)
                        return
                    case .notFound: continue
                    }
                } catch {
                    continue
                }
            }
        }
    }
}
