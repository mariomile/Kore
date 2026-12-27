import SwiftUI

/// The conversation: a chat opened shows its end, a question sent goes to the
/// top and stays there.
struct ChatTranscript<Message: View>: View {
    let chat: ChatController
    let composing: FocusState<Bool>.Binding
    @ViewBuilder let message: (ChatMessage, ChatProgress?) -> Message
    /// Under the fade at the top; the end is a margin of its own.
    @State private var room = ChatRoom(top: Tokens.space8, gap: Tokens.space5, tail: Tokens.space5 + Tokens.space4)

    var body: some View {
        let messages = chat.current.messages, place = ChatPlace(chat.current)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Tokens.space5) {
                    ForEach(messages) { one in
                        message(one, chat.streaming && one.id == messages.last?.id ? chat.progress : nil)
                            .chatRoom($room, one.id, in: place)
                            .id(one.id)
                    }
                    // The page's bottom margin itself: a jump that stopped
                    // above it would leave the page short of its end, and the
                    // scroll anchor below holds only a page that is there.
                    Color.clear.frame(height: Tokens.space4).id("end")
                }
                .scrollTargetLayout()
                .padding(.horizontal, Tokens.space4)
                .padding(.top, Tokens.space4)
            }
            .modifier(LowersKeyboard(composing: composing))
            .modifier(ChatJumps(place: place, answering: chat.streaming, room: $room, proxy: proxy, end: "end"))
            .defaultScrollAnchor(.bottom)
            // A chat only opened keeps to its end while its rows find their height.
            .defaultScrollAnchor(room.question == nil ? .bottom : .top, for: .sizeChanges)
        }
    }
}

/// The ways out of typing on the chat's page: a tap on it, or a scroll.
struct LowersKeyboard: ViewModifier {
    let composing: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        content
            .scrollDismissesKeyboard(.immediately)
            .contentShape(Rectangle())
            .onTapGesture { composing.wrappedValue = false }
    }
}
