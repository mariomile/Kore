import Foundation

/// What an Obsidian vault can hold that Kore does not draw (Tauri's
/// `packages/core/src/vault-compat`): Dataview queries, Templater commands,
/// Admonition blocks, Mermaid diagrams the renderer lacks, Excalidraw
/// drawings. A read-only report; no file changes.
struct VaultCompatGroup: Identifiable, Sendable {
    struct Note: Identifiable, Sendable {
        let path: String
        let title: String
        let details: [String]
        var id: String { path }
    }

    let kind: String
    let label: String
    let hint: String
    let notes: [Note]
    var id: String { kind }
}

struct VaultCompatReport: Sendable {
    let groups: [VaultCompatGroup]
    let affectedNotes: Int
    let scanned: Int
    /// Notes not read: still in iCloud, or unreadable.
    let skipped: Int
}

extension Vault {
    /// True for a vault with Obsidian settings: the only vaults the report is for.
    var isObsidian: Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(".obsidian").path)
    }

    private static let compatKinds: [(id: String, label: String, hint: String)] = [
        ("dataview", "Dataview queries", "Shown as code. Obsidian Bases (.base) are the query format Kore renders."),
        ("templater", "Templater commands", "Left as plain text: Kore does not run <% %> commands."),
        ("admonition", "Admonition blocks", "Shown as code. Rewrite them as Obsidian callouts (> [!note]), which render in Kore with icons and folding."),
        ("mermaid", "Unsupported Mermaid diagrams", "Every diagram type built into Mermaid draws, charts included; ZenUML and other Mermaid plugins show an error."),
        ("excalidraw", "Excalidraw drawings", "Drawings show as their raw data instead of a picture."),
    ]

    /// Reads every note in `paths` and groups what Kore draws differently.
    func compatReport(of paths: [String]) -> VaultCompatReport {
        var byKind: [String: [VaultCompatGroup.Note]] = [:]
        var scanned = 0, skipped = 0
        for path in paths.sorted() {
            let url = self.url(for: path)
            // A note still in iCloud is skipped, never downloaded for a report.
            if (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus == .notDownloaded {
                skipped += 1
                continue
            }
            guard let source = try? String(contentsOf: url, encoding: .utf8) else { skipped += 1; continue }
            scanned += 1
            var details: [String: [String]] = [:]
            for finding in Self.compatFindings(path: path, source: source) {
                details[finding.kind, default: []].append(contentsOf: finding.detail.map { [$0] } ?? [])
            }
            let title = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            for (kind, kindDetails) in details {
                byKind[kind, default: []].append(.init(path: path, title: title, details: kindDetails))
            }
        }
        let groups = Self.compatKinds.compactMap { kind in
            byKind[kind.id].map { VaultCompatGroup(kind: kind.id, label: kind.label, hint: kind.hint, notes: $0) }
        }
        return VaultCompatReport(groups: groups, affectedNotes: Set(groups.flatMap { $0.notes.map(\.path) }).count, scanned: scanned, skipped: skipped)
    }

    private struct Finding: Hashable {
        let kind: String
        let detail: String?
    }

    /// Mermaid headers the renderer draws (every type built into Mermaid 12).
    private static let renderedMermaid = try! Regex(
        #"^(?:graph|flowchart|sequencediagram|classdiagram|statediagram|erdiagram|journey|gantt|pie|quadrantchart|requirement(?:diagram)?|gitgraph|c4(?:context|container|component|dynamic|deployment)|mindmap|timeline|sankey|xychart|block|packet|kanban|architecture|radar|treemap|info|agentflow|swimlane|eventmodeling|treeview|ishikawa|railroad|venn|wardley|cynefin|usecase)(?:-|$)"#
    )
    private static let fenceOpen = try! Regex(#"^ {0,3}(`{3,}|~{3,})\s*([^\s`]*)"#)
    private static let fenceClose = try! Regex(#"^ {0,3}(`{3,}|~{3,})\s*$"#)
    private static let templater = try! Regex(#"<%[*+_-]?\s"#)
    private static let dataviewInline = try! Regex(#"`\$?=\s[^`]*`"#)
    private static let linkTarget = try! Regex(#"\[\[([^\]|#^]+)|\]\(([^)\s]+)\)"#)

    private static func compatFindings(path: String, source: String) -> [Finding] {
        var found = Set<Finding>()
        if path.lowercased().hasSuffix(".excalidraw.md") { found.insert(Finding(kind: "excalidraw", detail: nil)) }
        var fence: (marker: String, language: String, body: [String])?
        func close(_ open: (marker: String, language: String, body: [String])) {
            let language = open.language.lowercased()
            if language == "dataview" || language == "dataviewjs" {
                found.insert(Finding(kind: "dataview", detail: nil))
            } else if language.hasPrefix("ad-") {
                found.insert(Finding(kind: "admonition", detail: nil))
            } else if language == "mermaid", let type = mermaidType(open.body), (try? renderedMermaid.firstMatch(in: type)) == nil {
                found.insert(Finding(kind: "mermaid", detail: type))
            }
        }
        for line in source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init) {
            if let open = fence {
                if let match = try? fenceClose.firstMatch(in: line), let marker = match.output[1].substring,
                   marker.first == open.marker.first, marker.count >= open.marker.count {
                    close(open)
                    fence = nil
                } else {
                    fence?.body.append(line)
                }
                continue
            }
            if let match = try? fenceOpen.firstMatch(in: line), let marker = match.output[1].substring {
                fence = (String(marker), match.output[2].substring.map(String.init) ?? "", [])
                continue
            }
            if (try? templater.firstMatch(in: line)) != nil { found.insert(Finding(kind: "templater", detail: nil)) }
            if (try? dataviewInline.firstMatch(in: line)) != nil { found.insert(Finding(kind: "dataview", detail: nil)) }
            for match in line.matches(of: linkTarget) {
                let target = (match.output[1].substring ?? match.output[2].substring).map { String($0).removingPercentEncoding?.lowercased() ?? String($0).lowercased() } ?? ""
                if target.hasSuffix(".excalidraw") || target.hasSuffix(".excalidraw.md") { found.insert(Finding(kind: "excalidraw", detail: nil)) }
            }
        }
        // An unclosed fence runs to the end of the note.
        if let open = fence { close(open) }
        return Array(found)
    }

    /// The first word of a Mermaid diagram's header, past `%%` comments and a `---` config block.
    private static func mermaidType(_ body: [String]) -> String? {
        var inConfig = false, seenContent = false
        for raw in body {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == "---", inConfig || !seenContent {
                inConfig.toggle()
                seenContent = true
                continue
            }
            if inConfig || line.isEmpty || line.hasPrefix("%%") { continue }
            return line.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }.lowercased().nilIfEmpty
        }
        return nil
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
