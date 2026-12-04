import SwiftUI

/// Opens the forward sheet. Supplied by the timeline, since the context menu
/// that offers it dismisses on tap.
struct ForwardMessagesAction {
    let action: (ForwardRequest) -> Void

    /// Forwards `message`, with a gallery's other parts. Deleted parts and
    /// the album notice WhatsApp sends ahead of the photos are left out.
    func callAsFunction(_ message: Message, galleryMessages: [Message] = []) {
        let messages = ([message] + galleryMessages)
            .filter { !$0.isDeletedMessage && !$0.isAlbumAnnouncement }
            .sorted { $0.numericSortKey < $1.numericSortKey }
        guard !messages.isEmpty else { return }
        action(ForwardRequest(messages: messages))
    }
}

extension EnvironmentValues {
    @Entry var forwardMessages = ForwardMessagesAction { _ in }
}

extension View {
    /// Provides `forwardMessages` to the timeline rows and presents its sheet.
    func forwardsMessages() -> some View {
        modifier(ForwardMessagesPresenter())
    }
}
