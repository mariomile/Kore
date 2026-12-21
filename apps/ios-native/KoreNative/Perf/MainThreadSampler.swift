import Darwin
import Foundation

/// What the main thread was running while a turn held a frame up: its call
/// stack, read every millisecond from a thread of its own. MotionProbe adds it
/// to the turns over a frame, so a red animation test names the work to move.
/// Only with the probe on, and it sees nothing outside the simulator on an
/// Apple chip: it stops the main thread for each look.
final class MainThreadSampler: @unchecked Sendable {
    private static let depth = 96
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
        #if targetEnvironment(simulator) && arch(arm64)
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

    /// The commonest ways into the work, most looks first: "31x inner < … <
    /// outer", Kore's own functions and the innermost few of the system's.
    static func summary(_ stacks: [[UInt]], top: Int = 5) -> [String] {
        var counts: [String: Int] = [:]
        // Looking a name up walks the whole symbol table: once per address.
        var names: [UInt: String] = [:]
        for stack in stacks {
            let named = stack.map { address in
                if let known = names[address] { return known }
                let found = name(address)
                names[address] = found
                return found
            }
            let ours = named.filter { $0.hasPrefix("*") }.prefix(5)
            let path = Array(named.prefix(7)) + ["…"] + ours
            counts[path.joined(separator: " < "), default: 0] += 1
        }
        return counts.sorted { $0.value > $1.value }.prefix(top).map { "\($0.value)x \($0.key)" }
    }

    /// The function an address is in, Kore's own with a star in front.
    private static func name(_ address: UInt) -> String {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let file = info.dli_fname else { return "?" }
        let image = (String(cString: file) as NSString).lastPathComponent
        let symbol = info.dli_sname.map { String(cString: $0) } ?? "?"
        return image.hasPrefix("Kore Native") ? "*\(symbol)" : "\(image):\(symbol)"
    }
}
