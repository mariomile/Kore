import SwiftUI

/// The Library (src-tauri/src/library.rs): coding agents' home folders
/// (`~/.claude`, `~/.codex`, `~/.agents`, …) read-only inside Kore, so the
/// skills, agent definitions and memory files those tools keep can be read
/// beside the vault. This is the fence: the folders are a fixed list named by
/// id, only markdown is read, no path part may start with `.`, and the real
/// path after symlinks must stay inside one of the folders. Nothing writes.
enum Library {
    struct Root: Identifiable, Hashable {
        let id: String
        let label: String
        let url: URL
    }

    struct Level {
        var folders: [String] = []
        var files: [String] = []
    }

    private static let roots: [(id: String, rel: String, label: String)] = [
        ("claude", ".claude", "Claude Code"),
        ("codex", ".codex", "Codex"),
        ("agents", ".agents", "Agents"),
        ("gemini", ".gemini", "Gemini"),
        ("cursor", ".cursor", "Cursor"),
        ("copilot", ".copilot", "Copilot"),
        ("opencode", ".config/opencode", "OpenCode"),
        ("kiro", ".kiro", "Kiro"),
    ]

    /// Files larger than this are refused rather than drawn.
    private static let maxBytes = 2 * 1024 * 1024

    private static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// The agent folders that exist on this Mac.
    static func existingRoots() -> [Root] {
        roots.compactMap { entry in
            let url = home.appendingPathComponent(entry.rel, isDirectory: true)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return nil }
            return Root(id: entry.id, label: entry.label, url: url)
        }
    }

    static func root(_ id: String) -> Root? { existingRoots().first { $0.id == id } }

    /// The canonical folders a resolved path must stay inside.
    private static func fence() -> [String] {
        existingRoots().map { $0.url.resolvingSymlinksInPath().standardizedFileURL.path }
    }

    private static func fenced(_ fence: [String], _ real: URL) -> Bool {
        let path = real.resolvingSymlinksInPath().standardizedFileURL.path
        return fence.contains { root in
            guard path == root || path.hasPrefix(root + "/") else { return false }
            return !path.dropFirst(root.count).split(separator: "/").contains { $0.hasPrefix(".") }
        }
    }

    private static func isMarkdown(_ name: String) -> Bool { (name as NSString).pathExtension.lowercased() == "md" }

    /// `rel` inside a root: plain, visible parts only, still fenced once
    /// symlinks are followed.
    private static func resolve(_ root: Root, _ rel: String) -> URL? {
        var url = root.url
        for part in rel.split(separator: "/") {
            guard !part.hasPrefix("."), part != ".." else { return nil }
            url.appendPathComponent(String(part))
        }
        return fenced(fence(), url) ? url.resolvingSymlinksInPath() : nil
    }

    /// One level of a folder (`dir` relative to the root, "" for its top),
    /// or nil when it can't be opened.
    static func list(_ root: Root, _ dir: String) -> Level? {
        guard let url = resolve(root, dir),
              let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return nil }
        let fence = fence()
        var level = Level()
        for name in names where !name.hasPrefix(".") {
            let child = url.appendingPathComponent(name)
            guard fenced(fence, child) else { continue }
            let real = child.resolvingSymlinksInPath()
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: real.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue { level.folders.append(name) }
            else if isMarkdown(name) && isMarkdown(real.lastPathComponent) { level.files.append(name) }
        }
        level.folders.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        level.files.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        return level
    }

    /// One markdown file's text, or nil when it can't be read.
    static func read(_ rootID: String, _ path: String) -> String? {
        guard let root = root(rootID), isMarkdown(path), let url = resolve(root, path),
              isMarkdown(url.lastPathComponent),
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes + 1), data.count <= maxBytes else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Agent tools give many files one fixed name (`SKILL.md`, `AGENTS.md`):
    /// those take their folder's name, as library/title.ts does.
    static func title(_ path: String) -> String {
        let parts = path.split(separator: "/")
        let name = ((parts.last.map(String.init) ?? path) as NSString).deletingPathExtension
        let generic: Set = ["skill", "agents", "claude", "readme", "index", "gemini"]
        if generic.contains(name.lowercased()), parts.count > 1 { return String(parts[parts.count - 2]) }
        return name
    }

    static func join(_ dir: String, _ name: String) -> String { dir.isEmpty ? name : dir + "/" + name }
}

/// The sidebar's Library shelf: each agent folder as a read-only tree that
/// loads a level when it opens (`~/.claude` alone can hold ten thousand
/// files). Hidden when none of the folders exist.
struct LibraryShelf: View {
    @State private var roots: [Library.Root] = []

    var body: some View {
        // A stack, never an empty Group: a Group with no child never runs its task.
        VStack(alignment: .leading, spacing: 0) {
            if !roots.isEmpty {
                Shelf(title: "Library") {
                    ForEach(roots) { root in
                        LibraryFolder(root: root, dir: "", name: root.label, icon: "Bot", depth: 0)
                    }
                }
            }
        }
        .task { roots = Library.existingRoots() }
    }
}

private struct LibraryFolder: View {
    let root: Library.Root
    let dir: String
    let name: String
    let icon: String?
    let depth: Int
    @Environment(MacSession.self) private var session
    @AppStorage private var open: Bool
    @State private var level: Library.Level??

    init(root: Library.Root, dir: String, name: String, icon: String?, depth: Int) {
        self.root = root
        self.dir = dir
        self.name = name
        self.icon = icon
        self.depth = depth
        _open = AppStorage(wrappedValue: false, "kore.mac.library.\(root.id):\(dir)")
    }

    var body: some View {
        SidebarRow(icon: icon ?? (open ? "FolderOpen" : "Folder"), label: name, depth: depth) {
            withAnimation(MacTokens.swift) { open.toggle() }
        }
        .help(dir.isEmpty ? root.url.path : dir)
        if open {
            VStack(alignment: .leading, spacing: 1) {
                switch level {
                case .none: EmptyView()
                case .some(.none): note("This folder couldn’t be opened")
                case .some(.some(let level)) where level.folders.isEmpty && level.files.isEmpty: note("No markdown here")
                case .some(.some(let level)):
                    ForEach(level.folders, id: \.self) { folder in
                        LibraryFolder(root: root, dir: Library.join(dir, folder), name: folder, icon: nil, depth: depth + 1)
                    }
                    ForEach(level.files, id: \.self) { file in
                        let path = Library.join(dir, file)
                        SidebarRow(icon: "", label: Library.title(path), depth: depth + 1,
                                   active: session.route == .library(root.id, path)) { session.go(.library(root.id, path)) }
                            .help(path)
                    }
                }
            }
            .task(id: open) { if level == nil { level = .some(Library.list(root, dir)) } }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(MacTokens.font(MacTokens.text2xs))
            .foregroundStyle(MacTokens.textMuted)
            .padding(.leading, MacTokens.space3 + CGFloat(depth + 1) * MacTokens.space4 + MacTokens.sidebarIcon + MacTokens.space2)
            .frame(height: 24)
    }
}

/// One Library file, read-only (library-file-screen.tsx): its title, a
/// Read-only line with where it lives, its frontmatter kept visible (for a
/// skill it decides when the skill runs), then the body.
struct LibraryFilePage: View {
    let root: String
    let path: String
    @State private var text: String??

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: MacTokens.space1) {
                    Text(Library.title(path))
                        .font(MacTokens.font(MacTokens.text2xl, .semibold))
                        .foregroundStyle(MacTokens.text)
                    HStack(spacing: 6) {
                        KoreIcon(name: "Lock", size: 12)
                        Text("Read-only")
                        Text("·")
                        Text(location).lineLimit(1).truncationMode(.middle).help(location)
                    }
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textMuted)
                }
                .padding(.bottom, MacTokens.space6)
                switch text {
                case .none: EmptyView()
                case .some(.none):
                    Text("This file couldn’t be read.").font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.destructive)
                case .some(.some(let source)):
                    let (yaml, body) = NoteText.splitFrontmatter(source)
                    if let yaml, !yaml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(yaml.trimmingCharacters(in: .whitespacesAndNewlines))
                            .font(.system(size: MacTokens.textXs, design: .monospaced))
                            .foregroundStyle(MacTokens.textSecondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, MacTokens.space3)
                            .padding(.vertical, MacTokens.space2)
                            .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(MacTokens.surfaceHover))
                            .padding(.bottom, MacTokens.space6)
                    }
                    MacMarkdownText(markdown: String(body))
                }
            }
            .frame(maxWidth: MacTokens.readingWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, MacTokens.space8)
            .padding(.top, 56)
            .padding(.bottom, MacTokens.space8)
        }
        .task(id: path) { text = .some(Library.read(root, path)) }
    }

    private var location: String {
        guard let folder = Library.root(root) else { return path }
        return (folder.url.path as NSString).abbreviatingWithTildeInPath + "/" + path
    }
}
