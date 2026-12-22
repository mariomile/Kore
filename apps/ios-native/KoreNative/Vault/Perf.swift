import Foundation
import Observation
import os

/// Timings for the comparison with the Tauri app. Every measurement goes to
/// three places: an os_signpost interval (Instruments), one stdout line
/// `[kore-native] <name> <ms>` (read by the harness from
/// `xcrun simctl launch --console`), and the in-memory log the perf sheet shows.
/// The shipped app's own times also go to the speed log (Speed/SpeedRecorder).
/// Main-thread only.
@Observable
final class Perf {
    static let shared = Perf()

    struct Sample: Identifiable {
        let id = UUID()
        let name: String
        let ms: Double
    }

    private(set) var samples: [Sample] = []

    @ObservationIgnored private let log = OSLog(subsystem: "app.kore.native.proto", category: .pointsOfInterest)
    @ObservationIgnored private var open: [String: (start: UInt64, id: OSSignpostID)] = [:]

    func begin(_ name: String) {
        let id = OSSignpostID(log: log)
        os_signpost(.begin, log: log, name: "kore", signpostID: id, "%{public}s", name)
        open[name] = (DispatchTime.now().uptimeNanoseconds, id)
        SpeedRecorder.shared.began(name)
    }

    /// The app leaves the screen: what is still running would count the time away.
    func dropRunning() {
        for (name, started) in open { os_signpost(.end, log: log, name: "kore", signpostID: started.id, "%{public}s", name) }
        open = [:]
    }

    /// Ends `name` if it is running. Safe to call twice: the second call is a no-op,
    /// so "first frame" hooks can fire on every appearance.
    /// `bytes`: the size of the note's text, where one opened.
    func end(_ name: String, bytes: Int? = nil) {
        guard let started = open.removeValue(forKey: name) else { return }
        os_signpost(.end, log: log, name: "kore", signpostID: started.id, "%{public}s", name)
        record(name, ms: Double(DispatchTime.now().uptimeNanoseconds - started.start) / 1_000_000, bytes: bytes)
    }

    /// Milliseconds since `name` began, while it runs.
    func elapsed(_ name: String) -> Double? {
        open[name].map { Double(DispatchTime.now().uptimeNanoseconds - $0.start) / 1_000_000 }
    }

    func record(_ name: String, ms: Double, bytes: Int? = nil) {
        SpeedRecorder.shared.measured(name, ms: ms, bytes: bytes)
        print(String(format: "[kore-native] %@ %.2f", name, ms))
        samples.append(Sample(name: name, ms: ms))
        if samples.count > 400 { samples.removeFirst(samples.count - 400) }
    }

    /// Wall time since the kernel started this process: the honest launch
    /// number, covering dyld and everything before `main`.
    static func msSinceProcessStart() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return -1 }
        let start = info.kp_proc.p_un.__p_starttime
        let startSeconds = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
        return (Date().timeIntervalSince1970 - startSeconds) * 1000
    }

    /// Resident memory in MB (phys_footprint, what Xcode's gauge shows).
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    /// Median and p95 per name, for the perf sheet and the final report line.
    func summary() -> [(name: String, count: Int, median: Double, p95: Double)] {
        Dictionary(grouping: samples, by: \.name).map { name, group in
            let sorted = group.map(\.ms).sorted()
            let p95 = sorted[min(sorted.count - 1, Int((Double(sorted.count) * 0.95).rounded(.down)))]
            return (name, sorted.count, sorted[sorted.count / 2], p95)
        }
        .sorted { $0.name < $1.name }
    }
}
