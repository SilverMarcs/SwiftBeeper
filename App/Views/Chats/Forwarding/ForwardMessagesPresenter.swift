import SwiftUI

/// Presents the forward sheet requested from a message's context menu.
struct ForwardMessagesPresenter: ViewModifier {
    @State private var request: ForwardRequest?

    func body(content: Content) -> some View {
        content
            .environment(\.forwardMessages, ForwardMessagesAction { request = $0 })
            .sheet(item: $request) { request in
                ForwardSheet(messages: request.messages)
            }
    }
}
