import AppKit

/// Settings > Appearance > Text size (Interface, Chat) and Density (Tauri's
/// uiTextSize, chatTextSize and uiDensity): steps every SwiftUI font, the
/// chat's reading size and the sidebar's row height. Read on every draw, so
/// a change shows as soon as the pages draw again.
enum UITextSize: String, CaseIterable, Identifiable {
    case small, `default`, large
    var id: String { rawValue }
    var label: String { rawValue == "default" ? "Default" : rawValue.capitalized }
    /// The desktop's root size: 15, 16 or 17 px.
    var scale: CGFloat { switch self { case .small: 0.9375; case .default: 1; case .large: 1.0625 } }
    nonisolated static let key = "kore.mac.uiTextSize"
}

enum ChatTextSize: String, CaseIterable, Identifiable {
    case small, medium, large
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var size: CGFloat { switch self { case .small: MacTokens.textXs; case .medium: MacTokens.textSm; case .large: MacTokens.textBase } }
    nonisolated static let key = "kore.mac.chatTextSize"
}

enum UIDensity: String, CaseIterable, Identifiable {
    case compact, `default`, comfortable
    var id: String { rawValue }
    var label: String { rawValue == "default" ? "Default" : rawValue.capitalized }
    var sidebarRow: CGFloat { switch self { case .compact: 24; case .default: 28; case .comfortable: 32 } }
    nonisolated static let key = "kore.mac.uiDensity"
}

/// Settings > Appearance > Corners (Tauri's corners): one radius ramp for
/// every card, row and chip, from the shared generated tokens.
enum UICorners: String, CaseIterable, Identifiable {
    case sharp, small, `default`, round
    var id: String { rawValue }
    var label: String { rawValue == "default" ? "Default" : rawValue.capitalized }
    var ramp: KoreTokensGen.Corners { KoreTokensGen.Corners(rawValue: rawValue) ?? .standard }
    nonisolated static let key = "kore.mac.corners"
}

extension MacAppearance {
    nonisolated static let hapticsKey = "kore.mac.haptics"

    nonisolated(unsafe) static var uiScale: CGFloat = stored(UITextSize.key, UITextSize.default).scale
    nonisolated(unsafe) static var chatSize: CGFloat = stored(ChatTextSize.key, ChatTextSize.medium).size
    nonisolated(unsafe) static var density: UIDensity = stored(UIDensity.key, UIDensity.default)
    nonisolated(unsafe) static var corners: KoreTokensGen.Corners = stored(UICorners.key, UICorners.default).ramp

    /// After an Interface, Chat or Density pick.
    @MainActor static func scaleChanged() {
        uiScale = stored(UITextSize.key, UITextSize.default).scale
        chatSize = stored(ChatTextSize.key, ChatTextSize.medium).size
        density = stored(UIDensity.key, UIDensity.default)
        corners = stored(UICorners.key, UICorners.default).ramp
        MacTokens.resetFonts()
        changed()
    }

    /// A Force Touch knock when a switch flips or a task is done (Settings >
    /// Appearance > Haptic feedback).
    /// `.alignment` when something snaps into place (a column back to its width).
    @MainActor static func knock(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .generic) {
        guard UserDefaults.standard.object(forKey: hapticsKey) as? Bool ?? true else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}
