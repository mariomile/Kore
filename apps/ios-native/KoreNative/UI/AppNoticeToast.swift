import SwiftUI

extension View {
    /// Shows what `IntentInbox.tell` says over this screen: the app's root,
    /// and a sheet that stays up while what it did can still be undone.
    /// `keyboard` is the root's, whose tab bar the line stands over.
    func showsNotices(over keyboard: KeyboardWatch? = nil) -> some View { modifier(AppNoticeToast(keyboard: keyboard)) }
}

private struct AppNoticeToast: ViewModifier {
    let keyboard: KeyboardWatch?
    @State private var inbox = IntentInbox.shared

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let notice = inbox.notice {
                    toast(notice)
                        .id(notice.id)
                        .task(id: notice.id) {
                            try? await Task.sleep(for: .seconds(notice.undo == nil ? 4 : LivePageActs.offered))
                            if !Task.isCancelled { inbox.forget(notice.id) }
                        }
                }
            }
            .animation(.koreSnappy, value: inbox.notice?.id)
    }

    @ViewBuilder private func toast(_ notice: PropertyNotice) -> some View {
        let line = GlassToast(text: notice.text, icon: notice.icon, action: notice.undo.map { undo in (notice.button, { inbox.forget(notice.id); undo() }) })
        if let keyboard { line.tabBarRoom(keyboard) } else { line.environment(\.tabBarClearance, 0) }
    }
}
