import SwiftUI

/// The share sheet's chat picker, picking one or more chats to send the
/// message to, attachments included, as the user's own.
struct ForwardSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: ForwardModel

    init(messages: [Message]) {
        _model = State(initialValue: ForwardModel(messages: messages))
    }

    var body: some View {
        ChatPickerView(picker: model.picker, title: "Forward", failureTitle: "Can’t Load Chats") {
            // Closing mid-send would lose a failure's error.
            if !model.isSending { dismiss() }
        } composer: {
            ForwardComposer(model: model)
        }
        .task { await model.picker.load() }
        .interactiveDismissDisabled(model.isSending)
        #if os(macOS)
        .frame(width: ChatPickerMetrics.macSize.width, height: ChatPickerMetrics.macSize.height)
        #endif
    }
}
