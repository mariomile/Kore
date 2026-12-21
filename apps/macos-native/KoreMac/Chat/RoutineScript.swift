import Darwin
import Foundation

/// An automation's gate script (Tauri's routine_script.rs + routine-script.ts,
/// the silent tick): one shell command run in the vault before any model
/// wakes. Exit 0 with no output, or `{"wakeAgent": false}`, skips the tick
/// and no agent runs; other output wakes the agent with it as data; a
/// non-zero exit or a timeout is a failed run. The script gets its own
/// process group, so a timeout or Stop ends every child it started.
enum RoutineScript {
    struct Outcome: Equatable, Sendable {
        /// Exit code; nil when a signal ended it (the timeout's kill).
        var code: Int32?
        var stdout: String
        var stderr: String
        var timedOut: Bool
    }

    enum Decision: Equatable {
        case skip
        case wake(String)
        case fail(String)
    }

    /// One tick's worth of patience: scripts are checks, not jobs.
    static let timeout: TimeInterval = 30
    /// Kept of each stream; the rest is drained so the child never blocks.
    static let outputLimit = 64 * 1024

    /// Tauri's decideScriptTick.
    static func decide(_ outcome: Outcome) -> Decision {
        if outcome.timedOut { return .fail("The routine script timed out.") }
        guard outcome.code == 0 else {
            let tail = outcome.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: "\n", omittingEmptySubsequences: false).suffix(3).joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let code = outcome.code.map(String.init) ?? "unknown"
            return .fail("The routine script exited with code \(code)." + (tail.isEmpty ? "" : "\n\(tail)"))
        }
        let output = outcome.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if output.isEmpty { return .skip }
        if let object = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any],
           object["wakeAgent"] as? Bool == false { return .skip }
        return .wake(output)
    }

    /// Runs `script` with `/bin/sh -c` in `root`. Cancelling the task ends
    /// the script's whole process group and throws CancellationError.
    static func run(_ script: String, in root: URL, timeout: TimeInterval = timeout) async throws -> Outcome {
        let stop = StopFlag()
        let outcome = try await withTaskCancellationHandler {
            // It waits by blocking, so it takes a dispatch thread, not one of
            // the few Swift's tasks share.
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(with: Result { try spawnAndWait(script, cwd: root.path, timeout: timeout, stop: stop) })
                }
            }
        } onCancel: {
            stop.set()
        }
        try Task.checkCancellation()
        return outcome
    }

    private final class StopFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false
        func set() { lock.withLock { stopped = true } }
        var isSet: Bool { lock.withLock { stopped } }
    }

    private static func spawnAndWait(_ script: String, cwd: String, timeout: TimeInterval, stop: StopFlag) throws -> Outcome {
        if stop.isSet { throw CancellationError() }
        let out = Pipe(), err = Pipe()
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, out.fileHandleForWriting.fileDescriptor, 1)
        posix_spawn_file_actions_adddup2(&actions, err.fileHandleForWriting.fileDescriptor, 2)
        posix_spawn_file_actions_addchdir_np(&actions, cwd)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Its own group (pgid = its pid), so a kill reaches its children too;
        // none of the app's open files; and signals as a Terminal gives them
        // (a dispatch thread blocks most, so SIGTERM would never arrive).
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT
            | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        var blocked = sigset_t(), restored = sigset_t()
        sigemptyset(&blocked)
        sigfillset(&restored)
        sigdelset(&restored, SIGKILL)
        sigdelset(&restored, SIGSTOP)
        posix_spawnattr_setsigmask(&attributes, &blocked)
        posix_spawnattr_setsigdefault(&attributes, &restored)
        posix_spawnattr_setpgroup(&attributes, 0)

        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = AgentCLI.searchPath
        environment["PWD"] = cwd
        let argv = cStrings(["/bin/sh", "-c", script])
        let envp = cStrings(environment.map { "\($0.key)=\($0.value)" })
        defer { (argv + envp).forEach { free($0) } }

        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, "/bin/sh", &actions, &attributes, argv, envp)
        try? out.fileHandleForWriting.close()
        try? err.fileHandleForWriting.close()
        guard spawned == 0 else { throw AgentCLI.Failure(message: "Could not start the routine script (\(String(cString: strerror(spawned)))).") }

        let stdout = Drain(out.fileHandleForReading), stderr = Drain(err.fileHandleForReading)
        let deadline = Date().addingTimeInterval(timeout)
        var status: Int32 = 0
        var exited = false, timedOut = false
        // Done when the shell ended and its output did: a background child
        // still writing counts, as on the desktop.
        while true {
            if !exited { exited = waitpid(pid, &status, WNOHANG) != 0 }
            if exited, stdout.isDone, stderr.isDone { break }
            if stop.isSet || Date() >= deadline {
                timedOut = !stop.isSet
                endGroup(pid, reaped: exited, status: &status)
                break
            }
            usleep(50_000)
        }
        if stop.isSet { throw CancellationError() }
        // A signal's end leaves the low seven bits set; an exit keeps them clear.
        let code: Int32? = status & 0x7F == 0 ? (status >> 8) & 0xFF : nil
        return Outcome(code: timedOut ? nil : code, stdout: stdout.text(), stderr: stderr.text(), timedOut: timedOut)
    }

    /// A null-ended C array of copies; the caller frees them.
    private static func cStrings(_ strings: [String]) -> [UnsafeMutablePointer<CChar>?] {
        var copies: [UnsafeMutablePointer<CChar>?] = []
        for string in strings { copies.append(strdup(string)) }
        copies.append(nil)
        return copies
    }

    /// Terminate, a second's grace, then kill, then reap.
    private static func endGroup(_ pid: pid_t, reaped: Bool, status: inout Int32) {
        var reaped = reaped
        kill(-pid, SIGTERM)
        // kill answers an error once nothing is left in the group.
        for _ in 0..<20 where kill(-pid, 0) == 0 {
            if !reaped { reaped = waitpid(pid, &status, WNOHANG) != 0 }
            usleep(50_000)
        }
        kill(-pid, SIGKILL)
        if !reaped { waitpid(pid, &status, 0) }
    }

    /// Reads one pipe to its end on its own thread, keeping the first
    /// `outputLimit` bytes.
    private final class Drain: @unchecked Sendable {
        private let lock = NSLock()
        private var kept = Data()
        private var ended = false
        private let done = DispatchSemaphore(value: 0)

        init(_ handle: FileHandle) {
            Thread.detachNewThread { [self] in
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    lock.withLock {
                        if kept.count < RoutineScript.outputLimit { kept.append(chunk.prefix(RoutineScript.outputLimit - kept.count)) }
                    }
                }
                lock.withLock { ended = true }
                done.signal()
            }
        }

        var isDone: Bool { lock.withLock { ended } }

        func text() -> String {
            // A child that left the group cannot hold the pipe open forever.
            _ = done.wait(timeout: .now() + 2)
            return lock.withLock { String(decoding: kept, as: UTF8.self) }
        }
    }
}
