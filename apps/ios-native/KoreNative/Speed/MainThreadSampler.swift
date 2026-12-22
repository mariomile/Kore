import Darwin
import Foundation

/// What the main thread was running while a turn held a frame up: its call
/// stack, read every millisecond from a thread of its own. MotionProbe adds it
/// to the turns over a frame, so a red animation test names the work to move.
/// Only with the probe on, and only on a Mac with an Apple chip, never on a
/// phone: it stops the main thread for each look.
final class MainThreadSampler: @unchecked Sendable {
    private static let depth = 600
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
    static func summary(_ stacks: [[UInt]], top: Int = 6) -> [String] {
        guard !stacks.isEmpty else { return [] }
        // Looking a name up walks the whole symbol table: once per address.
        let names = Dictionary(uniqueKeysWithValues: Set(stacks.joined()).map { ($0, name($0)) })
        var looks: [String: Int] = [:]
        for stack in stacks {
            for function in Set(stack.compactMap { names[$0] }) { looks[function, default: 0] += 1 }
        }
        // What is in every look is the way in (main, the run loop), not the work.
        let work = looks.filter { stacks.count < 4 || $0.value < stacks.count }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
        func told(_ ours: Bool) -> [String] {
            work.filter { $0.key.hasPrefix("Kore Native") == ours }.prefix(top)
                .map { "\($0.value)/\(stacks.count) \($0.key)" }
        }
        return told(true) + told(false)
    }

    /// WIP, to be reverted: the calls as a tree, from the run loop in. A call
    /// that only passes its looks on to one other is left out.
    static func tree(_ stacks: [[UInt]]) -> [String] {
        final class Node { var looks = 0; var next: [String: Node] = [:] }
        let names = Dictionary(uniqueKeysWithValues: Set(stacks.joined()).map { ($0, name($0)) })
        let root = Node()
        for stack in stacks {
            var node = root
            node.looks += 1
            for address in stack.reversed() {
                let called = names[address] ?? "?"
                let child = node.next[called] ?? Node()
                node.next[called] = child
                child.looks += 1
                node = child
            }
        }
        var lines: [String] = []
        let least = max(3, stacks.count / 25)
        func tell(_ node: Node, _ depth: Int) {
            for (called, child) in node.next.sorted(by: { $0.value.looks > $1.value.looks }) where child.looks >= least {
                let heaviest = child.next.values.map(\.looks).max() ?? 0
                let passes = child.looks - heaviest < least && !called.hasPrefix("Kore Native") && !called.contains("updateValue")
                if !passes, lines.count < 220 { lines.append("tree " + String(repeating: ".", count: min(depth, 60)) + "\(child.looks) \(called)") }
                tell(child, passes ? depth : depth + 1)
            }
        }
        tell(root, 0)
        return lines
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
