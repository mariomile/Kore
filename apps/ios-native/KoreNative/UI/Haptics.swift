import SwiftUI
import UIKit

/// Every haptic in the app goes through here, so Settings, Appearance,
/// Haptic feedback silences all of them at once.
enum Haptics {
    static func selection() {
        guard Appearance.haptics else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard Appearance.haptics else { return }
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }

    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        guard Appearance.haptics else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

extension View {
    /// `sensoryFeedback`, off while Haptic feedback is.
    func koreFeedback<T: Equatable>(_ feedback: SensoryFeedback, trigger: T, condition: @escaping (T, T) -> Bool = { _, _ in true }) -> some View {
        sensoryFeedback(trigger: trigger) { old, new in
            Appearance.haptics && condition(old, new) ? feedback : nil
        }
    }
}
