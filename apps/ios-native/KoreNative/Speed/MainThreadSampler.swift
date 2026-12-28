import Darwin
import Foundation

/// What the main thread was running while a turn held a frame up: its call
/// stack, read every millisecond from a thread of its own. MotionProbe adds it
/// to the turns over a frame, so a red animation test names the work to move.
/// Only with the probe on, and only on a Mac with an Apple chip, never on a
/// phone: it stops the main thread for each look.
final class MainThreadSampler: @unchecked Sendable {
    /// Deep enough for a SwiftUI update down to the run loop: `tree` starts there.
    private static let depth = 192
    private let main: thread_act_t
    private let lock = NSLock()
    private var awake = false
    private var stacks: [[UInt]] = []
    /// Nothing may be allocated while the main thread is stopped: it could
    /// hold the allocator's lock.
    private let frames = UnsafeMutablePointer<UInt>.allocate(capacity: MainThreadSampler.depth)

    /// Call on the main thread, once.
    init() {
        main = mach_thread_self()
        let thread = Thread { [self] in
            // Once with the main thread running: what Swift sets up on a first
            // call allocates.
            _ = walk()
            while true {
                look()
                usleep(1000)
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func turnBegan() { lock.withLock { awake = true; stacks = [] } }

    /// The stacks of the turn that ends here, innermost address first.
    func turnEnded() -> [[UInt]] { lock.withLock { awake = false; return stacks } }

    private func look() {
        lock.lock()
        defer { lock.unlock() }
        guard awake, thread_suspend(main) == KERN_SUCCESS else { return }
        let count = walk()
        thread_resume(main)
        if count > 0 { stacks.append((0..<count).map { frames[$0] }) }
    }

    /// Follows the frame pointers, reading with a call that fails instead of
    /// crashing on a bad address.
    private func walk() -> Int {
        #if arch(arm64) && (targetEnvironment(simulator) || os(macOS))
        var state = arm_thread_state64_t()
        var size = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let read = withUnsafeMutablePointer(to: &state) { pointer in
            pointer.withMemoryRebound(to: natural_t.self, capacity: Int(size)) { thread_get_state(main, ARM_THREAD_STATE64, $0, &size) }
        }
        guard read == KERN_SUCCESS else { return 0 }
        frames[0] = UInt(state.__pc)
        var count = 1
        var next = UInt(state.__fp)
        while count < Self.depth, next != 0 {
            var pair: (UInt, UInt) = (0, 0)
            var got: vm_size_t = 0
            let result = withUnsafeMutablePointer(to: &pair) {
                vm_read_overwrite(mach_task_self_, vm_address_t(next), 16, vm_address_t(UInt(bitPattern: $0)), &got)
            }
            guard result == KERN_SUCCESS, pair.1 != 0 else { break }
            frames[count] = pair.1
            count += 1
            guard pair.0 > next else { break }
            next = pair.0
        }
        return count
        #else
        return 0
        #endif
    }

    /// Whose work it was: the functions that were running in the most looks,
    /// with what they called, Kore's first and then the system's.
    static func summary(_ stacks: [[UInt]]) -> [String] {
        guard !stacks.isEmpty else { return [] }
        let names = names(in: stacks)
        var looks: [String: Int] = [:]
        for stack in stacks {
            for function in Set(stack.compactMap { names[$0] }) { looks[function, default: 0] += 1 }
        }
        // What is in every look is the way in (main, the run loop), not the work.
        let work = looks.filter { stacks.count < 4 || $0.value < stacks.count }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
        func told(_ ours: Bool) -> [String] {
            work.filter { $0.key.hasPrefix("Kore Native") == ours }.prefix(6)
                .map { "\($0.value)/\(stacks.count) \($0.key)" }
        }
        return told(true) + told(false)
    }

    private final class Call {
        var looks = 0
        var next: [String: Call] = [:]
    }

    /// A turn of many things in a row, as a tree of its calls from the run
    /// loop in, each with its looks. A call that only hands its looks on to
    /// the next, and one seen in under a 25th of them, is left out.
    static func tree(_ stacks: [[UInt]]) -> [String] {
        let names = names(in: stacks), root = Call(), least = max(3, stacks.count / 25)
        for stack in stacks {
            var call = root
            for address in stack.reversed() {
                let called = names[address] ?? "?"
                let next = call.next[called] ?? Call()
                call.next[called] = next
                next.looks += 1
                call = next
            }
        }
        var lines: [String] = []
        func tell(_ call: Call, _ depth: Int) {
            for (called, next) in call.next.sorted(by: { ($1.value.looks, $0.key) < ($0.value.looks, $1.key) }) where next.looks >= least {
                let heaviest = next.next.values.map(\.looks).max() ?? 0
                let passes = next.looks - heaviest < least && !called.hasPrefix("Kore Native")
                if !passes, lines.count < 150 { lines.append(String(repeating: ".", count: depth) + "\(next.looks)/\(stacks.count) \(called)") }
                tell(next, passes ? depth : depth + 1)
            }
        }
        tell(root, 0)
        return lines
    }

    /// Looking a name up walks the whole symbol table: once per address.
    private static func names(in stacks: [[UInt]]) -> [UInt: String] {
        Dictionary(Set(stacks.joined()).map { ($0, name($0)) }, uniquingKeysWith: { first, _ in first })
    }

    /// The image and the function an address is in.
    private static func name(_ address: UInt) -> String {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let file = info.dli_fname else { return "?" }
        let image = (String(cString: file) as NSString).lastPathComponent
        let symbol = info.dli_sname.map { String(cString: $0) } ?? "?"
        return "\(image): \(symbol)"
    }
}
