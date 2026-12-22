import Foundation

/// The one speed recorder of both apps, on in every shipped build. `Perf`
/// hands it each finished timer; it keeps the ones `SpeedAction` names and
/// adds them to `speed.json` on this device, off the main thread, at most
/// every 30 seconds. Nothing sends that file anywhere: it leaves when its
/// owner shares it. Main-thread only.
final class SpeedRecorder {
    static let shared = SpeedRecorder(file: standardFile)

    let file: URL?
    private let version: String
    private let device: String
    private let system: String
    private let now: () -> Date
    private let uptime: () -> UInt64

    /// What has not reached the file yet.
    private var pending = SpeedLog()
    private var saving = false
    private static let disk = DispatchQueue(label: "app.kore.native.speed", qos: .utility)

    /// The action under way, for the stalls that fall in it.
    private var current: (action: SpeedAction, until: UInt64)?
    private var mainStarted: UInt64?
    private var prewarmed = false
    /// The last note opened, by size: its animation's frames come after it.
    private var note = SpeedAction.note
    private var today: (day: String, ends: Date)?

    init(file: URL?, version: String = SpeedRecorder.appVersion, device: String = SpeedRecorder.model, system: String = SpeedRecorder.osVersion,
         now: @escaping () -> Date = Date.init, uptime: @escaping () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) {
        self.file = file
        self.version = version
        self.device = device
        self.system = system
        self.now = now
        self.uptime = uptime
    }

    // MARK: What happened

    /// `main()` runs: the clock of the launch's own part. A process iOS
    /// started ahead of time (prewarming) was waiting until now, not launching:
    /// only its own part counts.
    func launched(prewarmed: Bool = ProcessInfo.processInfo.environment["ActivePrewarm"] == "1") {
        self.prewarmed = prewarmed
        mainStarted = uptime()
        current = (.launch, uptime() + 10 * Self.second)
    }

    /// An action starts, or is seen to have been one before its time is known
    /// (a key that changed the text). It stays the one under way for a second after its end, its animation included, or ten if it never ends.
    func began(_ timer: String) {
        guard let action = timer == "note_open" ? .note : SpeedAction(timer: timer, bytes: nil) else { return }
        current = (action, uptime() + 10 * Self.second)
    }

    func measured(_ timer: String, ms: Double, bytes: Int? = nil) {
        guard let action = SpeedAction(timer: timer, bytes: bytes) else { return }
        if action == .launch || action == .launchList {
            guard let own = launchOwn(whole: ms) else { return }
            if action == .launch { add(own, .launchOwn) }
            if prewarmed { return }
        } else if ms > Self.longest {
            // The app was suspended half way: not a time anyone waited.
            return
        }
        if timer == "note_open_frame" || timer == "action.open.note" { note = action }
        // A save runs in the background: it does not end the action under way.
        if action != .save { current = (action, uptime() + Self.second) }
        add(ms, action)
    }

    /// The main thread was away from its run loop for `ms`.
    func stalled(ms: Double) {
        guard ms > Self.stall, ms <= Self.longest else { return }
        let began = uptime() - UInt64(ms * 1_000_000)
        let during = current.flatMap { began <= $0.until ? $0.action : nil }
        pending.add(ms, to: key(.stall, during: during))
        saveSoon()
    }

    /// Frames of a motion: `timer` is what moved, nil for a bare input.
    func moved(_ timer: String?, frames: Int, lost: Int) {
        let action = timer.flatMap { SpeedAction(timer: $0, bytes: nil) } ?? .input
        pending.add(frames: frames, lost: lost, to: key(action == .note ? note : action))
        saveSoon()
    }

    /// A count from Apple's daily report, on the day and version it is about.
    func reported(_ action: SpeedAction, ms: Double, count: Int, on date: Date, version: String) {
        let version = String(version.filter { $0.isNumber || $0 == "." }.prefix(12))
        pending.add(ms, count: count, to: .init(day: Self.day(date), version: version, action: action))
        saveSoon()
    }

    private func add(_ ms: Double, _ action: SpeedAction) {
        pending.add(ms, to: key(action))
        saveSoon()
    }

    /// `main()` until now. Nil when the app was started in the background and
    /// brought to the front later: that is a wait, not a launch.
    private func launchOwn(whole ms: Double) -> Double? {
        guard let mainStarted else { return nil }
        let own = Double(uptime() - mainStarted) / 1_000_000
        return own <= Self.longest ? min(own, ms) : nil
    }

    private static let second: UInt64 = 1_000_000_000
    static let stall: Double = 50
    private static let longest: Double = 60_000

    // MARK: The file

    /// Writes what is pending, and waits for it: the app is leaving.
    func flush() {
        save()
        Self.disk.sync {}
    }

    private func saveSoon() {
        guard file != nil else { pending = SpeedLog(); return }
        guard !saving else { return }
        saving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.save() }
    }

    private func save() {
        saving = false
        guard let file, !pending.isEmpty else { return }
        let (added, device, system) = (pending, device, system)
        pending = SpeedLog()
        Self.disk.async {
            var log = SpeedLog()
            // A file of another format (or a damaged one) starts over.
            if let data = try? Data(contentsOf: file), let old = try? JSONDecoder().decode(SpeedFile.self, from: data), old.format == SpeedFile.current { log = old.log }
            log.merge(added)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(SpeedFile(log, device: device, system: system)) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    private func key(_ action: SpeedAction, during: SpeedAction? = nil) -> SpeedLog.Key {
        let date = now()
        if today.map({ date >= $0.ends }) ?? true {
            let start = Calendar.current.startOfDay(for: date)
            today = (Self.day(date), Calendar.current.date(byAdding: .day, value: 1, to: start) ?? date)
        }
        return .init(day: today!.day, version: version, action: action, during: during)
    }

    static func day(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Calendar.current.timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    /// `Application Support/<bundle id>/speed.json`. None in a debug build, a
    /// test or a bench run, whose times are not the owner's;
    /// `-KoreSpeedFile <path>` names one for a test that reads it.
    private static var standardFile: URL? {
        let arguments = ProcessInfo.processInfo.arguments
        if let at = arguments.firstIndex(of: "-KoreSpeedFile"), at + 1 < arguments.count { return URL(fileURLWithPath: arguments[at + 1]) }
        #if DEBUG
        return nil
        #else
        guard !arguments.contains(where: { $0 == "-KoreVaultPath" || $0 == "-KorePerfBench" || $0 == "-KoreBench" }) else { return nil }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "app.kore.native", isDirectory: true)
            .appendingPathComponent("speed.json")
        #endif
    }

    // MARK: The device

    static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    static var osVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// `iPhone18,1`, `Mac16,8`.
    static var model: String {
        #if canImport(Darwin)
        #if os(macOS)
        let name = "hw.model"
        #else
        let name = "hw.machine"
        #endif
        var size = 0
        sysctlbyname(name, nil, &size, nil, 0)
        var bytes = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname(name, &bytes, &size, nil, 0)
        return String(cString: bytes)
        #else
        return "linux"
        #endif
    }
}
