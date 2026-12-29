import SwiftUI

/// Getting around a chat on the Mac: ChatFollow, with its ↓ and the edge that
/// text leaves under.
struct MacChatJumps: ViewModifier {
    let place: ChatPlace
    let answering: Bool
    let room: ChatRoom
    let proxy: ScrollViewProxy

    func body(content: Content) -> some View {
        content.modifier(ChatFollow(place: place, answering: answering, room: room, proxy: proxy) { down in
            FloatingRoundButton(icon: "ArrowDown", help: "Latest message", action: down)
                .accessibilityIdentifier("chat-scroll-to-end")
                .padding(.bottom, MacTokens.space3)
                .frame(maxWidth: .infinity)
                .background(alignment: .bottom) {
                    // Lines leave softly under it, never cut across.
                    LinearGradient(stops: [.init(color: MacTokens.surface, location: 0),
                                           .init(color: MacTokens.surface.opacity(0.7), location: 0.55),
                                           .init(color: MacTokens.surface.opacity(0), location: 1)],
                                   startPoint: .bottom, endPoint: .top)
                        .frame(height: FloatingRoundButton.size + MacTokens.space8)
                        .allowsHitTesting(false)
                }
        })
    }
}
