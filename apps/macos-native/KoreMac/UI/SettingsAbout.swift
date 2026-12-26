import AppKit
import SwiftUI

/// Settings > About Kore: the version and what's new, its updates, and
/// under Details the memory it holds and the speed it records.
struct AboutSettings: View {
    @Environment(MacSession.self) private var session
    @State private var autoUpdate = Updates.shared.installsAutomatically
    @State private var memory = MemoryUse.now()

    var body: some View {
        identity
        SettingsSection("Updates", footer: "Your notes stay plain files in your folder. The text of private notes never goes to Kore Cloud or to an AI.") {
            SettingsSwitch("Install updates automatically",
                           Updates.shared.available ? nil : "This build doesn’t update itself. Install the signed DMG from the Kore releases page.",
                           isOn: $autoUpdate)
                .disabled(!Updates.shared.available)
                .onChange(of: autoUpdate) { _, on in Updates.shared.installsAutomatically = on }
            let update = update
            LabeledRow(update.title, update.detail) {
                if case .ready = Updates.shared.phase {
                    SettingsButton(title: "Restart now", kind: .primary) { Updates.shared.restart() }
                } else {
                    SettingsButton(title: "Check now", working: Updates.shared.phase == .checking, disabled: !Updates.shared.available) { Updates.shared.check() }
                }
            }
        }
        SettingsDisclosure("Details") {
            LabeledRow("Memory in use") {
                HStack(spacing: MacTokens.space3) {
                    value(memory.footprint)
                    SettingsButton(title: "Refresh") { memory = MemoryUse.now() }
                }
            }
            LabeledRow("Highest so far") { value(memory.peak) }
            LabeledRow("Resident memory") { value(memory.resident) }
            if let file = SpeedRecorder.shared.file {
                LabeledRow("Speed data", "Only times, never your text. It stays on this Mac.") {
                    SettingsButton(title: "Show in Finder") {
                        SpeedRecorder.shared.flush()
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    }
                }
            }
        }
    }

    private var identity: some View {
        HStack(spacing: MacTokens.space4) {
            Image(nsImage: NSApp.applicationIconImage).resizable().scaledToFit()
                .frame(width: 64, height: 64)
                // The icon's own clear margin: its shape, not its canvas, stands on the page's edge.
                .padding(.leading, -5)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Kore").font(MacTokens.font(MacTokens.textXl, .semibold)).foregroundStyle(MacTokens.text)
                Text("Version \(WhatsNew.version)").font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
            }
            Spacer(minLength: 0)
            SettingsButton(title: "What’s new", kind: .soft) {
                session.showsSettings = false
                session.showsWhatsNew = true
            }
        }
        .padding(.bottom, SettingsMetrics.sectionGap)
    }

    /// What the updater is doing.
    private var update: (title: String, detail: String) {
        let daily = "Kore checks once a day on its own."
        return switch Updates.shared.phase {
        case .idle: ("New version", daily)
        case .checking: ("Checking for a new version", daily)
        case .upToDate: ("Kore is up to date", daily)
        case .downloading(let version, let progress): ("Downloading \(version)", progress.map { "\(Int($0 * 100))%" } ?? "Starting…")
        case .ready(let version): ("Kore \(version) is ready", "It installs when you quit, or restart now.")
        case .installing: ("Installing the new version", "Kore opens again by itself.")
        case .failed(let message): ("Couldn’t check for a new version", message)
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).font(MacTokens.control).monospacedDigit().foregroundStyle(MacTokens.textSecondary)
    }
}

/// This process's memory, as Activity Monitor counts it (task_vm_info).
private struct MemoryUse {
    let footprint: String
    let peak: String
    let resident: String

    static func now() -> MemoryUse {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return MemoryUse(footprint: "Unavailable", peak: "Unavailable", resident: "Unavailable") }
        func bytes(_ n: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .memory) }
        return MemoryUse(footprint: bytes(info.phys_footprint), peak: bytes(UInt64(max(0, info.ledger_phys_footprint_peak))), resident: bytes(info.resident_size))
    }
}
