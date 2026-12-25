import Foundation

/// A change the person makes from a live page. There are two, a task ticked
/// and a property given another of its values: a page only says which one the
/// tap was on, and Kore finds it, writes it and offers to take it back.
enum LivePageAct: Equatable, Sendable {
    case tick(TaskItem, done: Bool)
    case choose(LivePageChoice)
}

/// A property of a note and the values it can take, for Kore's own menu: a
/// page never names a value of its own.
struct LivePageChoice: Equatable, Sendable {
    let path: String
    /// The note's.
    let title: String
    let key: String
    /// The property's, as its type calls it.
    let name: String
    var options: [String]
    let current: String?
}

/// One change made from a page: what it did to one note, to take it back by.
struct LivePageDeed: Identifiable, Equatable, Sendable {
    let id = UUID()
    let path: String
    /// The task's, box left out: how the page finds it again.
    let task: String?
    let edit: NoteUndo.Edit
    /// For the message: `Done in Booking flow`.
    let words: String
}

extension Vault {
    /// The index may be a moment behind the file: a note gone or made private
    /// since is not touched.
    enum LivePageProblem: LocalizedError {
        case gone, changed
        var errorDescription: String? { self == .changed ? "The page changed a moment ago. Look at it, then try again." : nil }
    }

    /// Leaves the task done, or open; nil when it already was.
    func tick(_ task: TaskItem, done: Bool) throws -> LivePageDeed? {
        guard let edit = try act(on: task.notePath, { try Self.toggled(task, in: $0, to: done) }) else { return nil }
        return LivePageDeed(path: task.notePath, task: String(task.raw.dropFirst(3)), edit: edit,
                            words: "\(done ? "Done" : "Open again") in \(task.noteTitle)")
    }

    /// Gives the property its new value; nil when it already had it.
    func set(_ choice: LivePageChoice, to value: String) throws -> LivePageDeed? {
        guard let edit = try act(on: choice.path, { NoteText.settingProperty($0, key: choice.key, value: .string(value)) }) else { return nil }
        let words = choice.key == "status" ? "\(choice.title) is \(value.lowercased())" : "\(choice.title): \(choice.name) is \(value)"
        return LivePageDeed(path: choice.path, task: nil, edit: edit, words: words)
    }

    /// Puts back the version before the page read as `page`, unless its file
    /// holds another by now.
    func bringBack(_ page: LivePageDocument) throws {
        try edit(page.path) { onDisk in
            guard onDisk == page.html else { throw LivePageProblem.changed }
            return page.before ?? onDisk
        }
    }

    /// What `next` did to a note a page may touch; nil when nothing.
    private func act(on path: String, _ next: (String) throws -> String) throws -> NoteUndo.Edit? {
        var done: NoteUndo.Edit?
        try change(path) { onDisk in
            guard let onDisk, !NoteText.isPrivate(onDisk) else { throw LivePageProblem.gone }
            let text = try next(onDisk)
            done = text == onDisk ? nil : .init(before: onDisk, after: text)
            return done?.after
        }
        return done
    }
}

/// The changes made from one page while it is in the app: one after the
/// other, each told with its Undo, the last one first.
@MainActor final class LivePageActs {
    /// Kore's word for a hand on this device.
    #if os(macOS)
    nonisolated static let press = "click"
    #else
    nonisolated static let press = "tap"
    #endif

    /// Shows a line at the foot of the window, with what its Undo does.
    var tell: (_ words: String, _ undo: (@MainActor () -> Void)?) -> Void = { _, _ in }
    /// Kore's menu of the values, where the hand is; nil when none is picked.
    var pick: (LivePageChoice) async -> String? = { _ in nil }
    /// Puts it on the app's own Undo (⌘Z) too, and gives back what takes it
    /// off there.
    var remember: (_ undo: @escaping @MainActor () -> Void) -> @MainActor () -> Void = { _ in {} }
    /// The page's rows that were acted on have changed.
    var changed: ([LivePageDeed]) -> Void = { _ in }

    private let vault: Vault
    /// Tells the rest of the app of a write.
    private let wrote: (String) -> Void
    private var deeds: [(deed: LivePageDeed, at: Date, forget: @MainActor () -> Void)] = []
    /// The values taken away from here, by property. Where no type declares
    /// them, the last note that had one takes it off the menu, and a slip
    /// could not be put right.
    private var replaced: [String: [String]] = [:]
    /// What was done before is no news to a page that opened since.
    private var openedAt = Date.distantPast
    /// Two changes to one note would race.
    private var last: Task<Void, Never>?

    /// How long an Undo is offered, and the one before it after that.
    nonisolated static let offered: TimeInterval = 7

    init(vault: Vault, wrote: @escaping (String) -> Void) { (self.vault, self.wrote) = (vault, wrote) }

    func pageOpened() { openedAt = Date() }

    private func tellPage() { changed(deeds.filter { $0.at > openedAt }.map(\.deed)) }

    /// Does it; false when nothing changed, which the person was told or chose.
    func run(_ act: LivePageAct) async -> Bool {
        let write: @Sendable (Vault) throws -> LivePageDeed?
        switch act {
        case .tick(let task, let done): write = { try $0.tick(task, done: done) }
        case .choose(var choice):
            choice.options += (replaced[choice.key] ?? []).filter { !choice.options.contains($0) }
            guard let value = await pick(choice), value != choice.current else { return false }
            if let current = choice.current, !current.isEmpty, replaced[choice.key]?.contains(current) != true { replaced[choice.key, default: []].append(current) }
            write = { try $0.set(choice, to: value) }
        }
        return await inTurn { [self] in
            do {
                guard let deed = try await offMain(write) else { return false }
                deeds.append((deed, Date(), remember { self.undo(deed) }))
                wrote(deed.path)
                tellPage()
                offer(deed)
                return true
            } catch {
                tell("That note changed in the meantime, so nothing was done.", nil)
                return false
            }
        }
    }

    private func offer(_ deed: LivePageDeed) { tell(deed.words) { self.undo(deed) } }

    private func undo(_ deed: LivePageDeed) {
        Task {
            await inTurn { [self] in
                guard let place = deeds.firstIndex(where: { $0.deed == deed }) else { return }
                deeds.remove(at: place).forget()
                let plan = try? await offMain { try $0.undo([deed.edit], at: deed.path) }
                wrote(deed.path)
                tellPage()
                if let left = plan == nil ? .failed : plan?.left {
                    tell("This can’t be undone: \(left.words).", nil)
                } else if let before = deeds.last, before.at.timeIntervalSinceNow > -Self.offered {
                    offer(before.deed)
                }
            }
        }
    }

    private func offMain<T: Sendable>(_ work: @escaping @Sendable (Vault) throws -> T) async throws -> T {
        let vault = vault
        return try await Task.detached(priority: .userInitiated) { try work(vault) }.value
    }

    private func inTurn<T: Sendable>(_ work: @escaping @MainActor () async -> T) async -> T {
        let before = last
        let mine = Task { @MainActor in
            await before?.value
            return await work()
        }
        last = Task { _ = await mine.value }
        return await mine.value
    }
}
