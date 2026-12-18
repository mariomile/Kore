import Foundation
#if os(iOS)
import WidgetKit
#endif

/// The app's side of the Today widget, off the main thread and one pass at a
/// time: its ticks go in their notes first, or they would come back.
enum TodayWidgetSync {
    #if os(iOS)
    private static let queue = DispatchQueue(label: "app.kore.today-widget", qos: .utility)
    #endif

    static func refresh(_ vault: Vault) {
        #if os(iOS)
        queue.async {
            guard let store = TodayDigestStore.shared else { return }
            let ticked = store.applyTicks(to: vault)
            for path in ticked { VaultChangeSignal.post(path) }
            do {
                let changed = try store.publish(from: vault)
                if changed || !ticked.isEmpty { WidgetCenter.shared.reloadTimelines(ofKind: TodayWidgetKind.name) }
            } catch {
                print("[kore-native] today_widget_error \(error.localizedDescription)")
            }
        }
        #endif
    }

    static func clear() {
        #if os(iOS)
        queue.async {
            if TodayDigestStore.shared?.clear() == true { WidgetCenter.shared.reloadTimelines(ofKind: TodayWidgetKind.name) }
        }
        #endif
    }
}
