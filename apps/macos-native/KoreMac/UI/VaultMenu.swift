import AppKit
import SwiftUI

/// A vault's colour (graph-colors.ts): its square in the sidebar's foot and
/// the switch menu. Indigo follows the accent; the rest are Tauri's hues.
enum VaultColor: String, CaseIterable, Identifiable {
    case indigo, blue, teal, green, amber, orange, red, pink, purple
    var id: String { rawValue }
    var label: String { self == .indigo ? "Accent" : rawValue.capitalized }

    var color: Color {
        switch self {
        case .indigo: MacTokens.accentFill
        case .blue: Self.hex(0x3B82F6)
        case .teal: Self.hex(0x14B8A6)
        case .green: Self.hex(0x22C55E)
        case .amber: Self.hex(0xF59E0B)
        case .orange: Self.hex(0xF97316)
        case .red: Self.hex(0xEF4444)
        case .pink: Self.hex(0xEC4899)
        case .purple: Self.hex(0xA855F7)
        }
    }

    private static func hex(_ value: UInt32) -> Color {
        Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    /// The swatch as a menu image: menus draw SF Symbols as templates, so
    /// the colour is painted into the image itself.
    var menuImage: NSImage {
        let fill = NSColor(color)
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            fill.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    static let key = "kore.mac.vaultColors"

    static func of(_ root: String) -> VaultColor {
        let stored = UserDefaults.standard.dictionary(forKey: key) as? [String: String]
        return stored?[root].flatMap(VaultColor.init(rawValue:)) ?? .indigo
    }

    static func set(_ color: VaultColor, for root: String) {
        var stored = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        stored[root] = color.rawValue
        UserDefaults.standard.set(stored, forKey: key)
    }
}

/// The vaults opened on this Mac, newest first, for the switch menu: the
/// Kore app's own list, `~/Library/Application Support/kore/recent-graphs.json`
/// (recents.rs), so both apps share one list and `kore mcp`, which serves the
/// newest entry (apps/cli/src/graph.rs), follows the vault opened here. A test
/// build keeps a list of its own (`AppBuild`): the folders its tests open would
/// stand first in the person's, and their agents would find an empty vault. A
/// folder that is gone drops out when listed.
enum RecentVaults {
    static let limit = 12
    /// Where this app kept the list before it shared the Kore app's.
    static let legacyKey = AppBuild.current.own("kore.mac.recentVaults")

    struct Entry: Codable, Equatable {
        let root: String
        let name: String
        let openedMs: UInt64
    }

    static let file = file(of: .current)

    static func file(of build: AppBuild) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("kore/\(build.own("recent-graphs")).json")
    }

    static var all: [URL] {
        ((try? load(file)) ?? [])
            .filter { FileManager.default.fileExists(atPath: $0.root) }
            .map { URL(fileURLWithPath: $0.root, isDirectory: true) }
    }

    static func opened(_ root: URL, at file: URL = RecentVaults.file, defaults: UserDefaults = .standard) {
        // A list that can't be read stays as it is: writing over it would
        // lose every entry the Kore app keeps there.
        guard var list = try? load(file) else { return }
        for path in defaults.stringArray(forKey: legacyKey) ?? [] where !list.contains(where: { $0.root == path }) {
            list.append(Entry(root: path, name: URL(fileURLWithPath: path).lastPathComponent, openedMs: 0))
        }
        let path = root.standardizedFileURL.path
        list.removeAll { $0.root == path }
        list.insert(Entry(root: path, name: root.lastPathComponent, openedMs: UInt64(Date().timeIntervalSince1970 * 1000)), at: 0)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            try encoder.encode(Array(list.prefix(limit))).write(to: file, options: .atomic)
            defaults.removeObject(forKey: legacyKey)
        } catch {
            NSLog("Kore: could not record the vault in \(file.path): \(error.localizedDescription)")
        }
    }

    /// The stored list; none yet is an empty one, a broken file an error.
    static func load(_ file: URL) throws -> [Entry] {
        guard let data = try? Data(contentsOf: file) else {
            if FileManager.default.fileExists(atPath: file.path) { throw CocoaError(.fileReadUnknown) }
            return []
        }
        return try JSONDecoder().decode([Entry].self, from: data)
    }
}

/// The swatch drawn for a vault: a small rounded square.
struct VaultSwatch: View {
    let color: VaultColor
    var size: CGFloat = 14

    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(color.color)
            .frame(width: size, height: size)
    }
}
