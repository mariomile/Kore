import SwiftUI

/// The vault's memory script on this Mac (Tauri's useKitScript): whether it
/// may run, whether Kore ships a newer kit, and the two things to do about it.
@MainActor
@Observable
final class MemoryKitState {
    /// Nil while loading, and in a vault without a kit.
    private(set) var status: MemoryKitScript.Status?
    private(set) var busy = false
    private(set) var problem: String?

    func load(_ root: URL) async { status = try? await MemoryKitScript.status(in: root) }

    func allow(_ digest: String, in root: URL) async {
        await act(root) { try await MemoryKitScript.allow(digest, in: root) }
    }

    func disallow(in root: URL) async {
        await act(root) { try await MemoryKitScript.disallow(in: root) }
    }

    /// True once the kit Kore ships is in.
    func update(in root: URL) async -> Bool {
        await act(root) { try await MemoryKitScript.update(in: root) }
    }

    @discardableResult
    private func act(_ root: URL, _ work: () async throws -> MemoryKitScript.Status) async -> Bool {
        busy = true
        problem = nil
        defer { busy = false }
        do {
            status = try await work()
            return true
        } catch {
            problem = error.localizedDescription
            await load(root)
            return false
        }
    }
}

/// Settings, Connect agents, Advanced (agents-memory-kit-field.tsx): only the
/// script content allowed here runs; a synced edit takes that back, and so
/// does Stop allowing.
struct MemoryKitField: View {
    let kit: MemoryKitState
    let status: MemoryKitScript.Status
    let root: URL

    var body: some View {
        SettingsField("Memory (cyber-brain)", "This vault keeps memory with cyber-brain \(status.version). Kore’s chat and kore mcp write facts, loops and decisions by running the vault’s own script, the same one every other agent uses.") {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                Text("\(status.script) · \(status.digest.prefix(12))")
                    .font(Font(MacTokens.mono(12))).foregroundStyle(MacTokens.textMuted)
                    .lineLimit(1).truncationMode(.middle)
                    .help(status.script)
                switch status.trust {
                case .trusted:
                    HStack(spacing: MacTokens.space3) {
                        HStack(spacing: 4) { KoreIcon(name: "Check", size: 12); Text("Allowed to run") }
                            .font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("memoryKit.allowed")
                        SettingsButton(title: "Stop allowing", disabled: kit.busy) { Task { await kit.disallow(in: root) } }
                            .accessibilityIdentifier("memoryKit.disallow")
                    }
                case .new:
                    ask("This script isn’t allowed to run on this Mac. Memory writes wait until you allow it.")
                case .changed:
                    ask("The script changed since you allowed it (a sync or an edit). Memory writes wait until you allow this version.")
                }
                if let version = status.update {
                    words("Kore ships cyber-brain \(version). Updating changes only the kit’s scripts and skills: your notes and your part of AGENTS.md stay as they are.")
                    SettingsButton(title: kit.busy ? "Updating…" : "Update to \(version)", disabled: kit.busy) { Task { await kit.update(in: root) } }
                        .accessibilityIdentifier("memoryKit.update")
                }
                if let problem = kit.problem {
                    Text(problem).font(MacTokens.secondary).foregroundStyle(MacTokens.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private func ask(_ why: String) -> some View {
        words(why)
        SettingsButton(title: "Allow this script", disabled: kit.busy) { Task { await kit.allow(status.digest, in: root) } }
            .accessibilityIdentifier("memoryKit.allow")
    }

    private func words(_ text: String) -> some View {
        Text(text).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// "Update memory" on the Memory page (memory-kit-update.tsx): one click puts
/// in the newer kit Kore ships.
struct MemoryKitUpdateCard: View {
    let kit: MemoryKitState
    /// The version the vault runs, and the one Kore ships.
    let current: String
    let version: String
    let root: URL
    let updated: () -> Void
    @Environment(MacSession.self) private var session

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: "Refresh", size: 18)
                .foregroundStyle(MacTokens.accent)
                .frame(width: 36, height: 36)
                .background(Circle().fill(MacTokens.accentSoft))
            VStack(alignment: .leading, spacing: 1) {
                Text("cyber-brain \(version) is ready").font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                Text(kit.problem ?? "This vault runs \(current). Updating changes only the kit’s scripts and skills: your notes and your part of AGENTS.md stay as they are.")
                    .font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SettingsButton(title: kit.busy ? "Updating…" : "Update memory", kind: .primary, disabled: kit.busy) {
                Task {
                    guard await kit.update(in: root) else { return }
                    session.notify("Memory updated to cyber-brain \(version)")
                    updated()
                }
            }
            .accessibilityIdentifier("memory.updateKit")
        }
        .padding(MacTokens.space3)
        .background(RoundedRectangle(cornerRadius: MacTokens.radius2xl, style: .continuous).fill(MacTokens.surfaceHover))
    }
}

/// Overview's Health (memory-screen.tsx HealthSection): the kit's own `check`.
struct MemoryHealthCheck: View {
    let root: URL
    @State private var busy = false
    @State private var issues: [MemoryKitScript.Issue]?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            SettingsButton(title: busy ? "Checking…" : "Run the memory check", disabled: busy) { Task { await run() } }
                .accessibilityIdentifier("memory.check")
            if let problem {
                Text(problem).foregroundStyle(MacTokens.destructive)
            } else if let issues {
                if issues.isEmpty { Text("No issues.") }
                ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                    Text("\(issue.level): \(issue.place), \(issue.message)")
                        .foregroundStyle(issue.level == "error" ? MacTokens.destructive : MacTokens.textSecondary)
                }
            }
        }
        .font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .padding(.horizontal, MacTokens.space3)
        .padding(.top, MacTokens.space1)
    }

    private func run() async {
        busy = true
        problem = nil
        issues = nil
        defer { busy = false }
        do { issues = try await MemoryKitScript.check(in: root) } catch { problem = error.localizedDescription }
    }
}
