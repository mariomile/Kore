import AppKit
import SwiftUI

/// A vault's colour (graph-colors.ts): its square in the sidebar's foot and
/// the switch menu. Indigo follows the accent; the rest are Tauri's hues.
enum VaultColor: String, CaseIterable, Identifiable {
    case indigo, blue, teal, green, amber, orange, red, pink, purple
    var id: String { rawValue }
    var label: String { rawValue.capitalized }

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

/// The vaults opened on this Mac, newest first (Tauri's recent graphs),
/// for the switch menu. A folder that is gone drops out when listed.
enum RecentVaults {
    static let key = "kore.mac.recentVaults"
    static let limit = 8

    static var all: [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? [])
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func opened(_ root: URL) {
        let path = root.standardizedFileURL.path
        var list = (UserDefaults.standard.stringArray(forKey: key) ?? []).filter { $0 != path }
        list.insert(path, at: 0)
        UserDefaults.standard.set(Array(list.prefix(limit)), forKey: key)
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
