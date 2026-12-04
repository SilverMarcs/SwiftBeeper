import SwiftUI

/// What's being forwarded, and Send, below the picked chats.
struct ForwardComposer: View {
    @Environment(\.dismiss) private var dismiss
    let model: ForwardModel

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                ForwardPreview(messages: model.messages)
                ChatPickerSendButton(isSending: model.isSending, canSend: model.canSend, send: send)
            }
            if let errorMessage = model.errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }

    private func send() async {
        if await model.send() {
            dismiss()
        }
    }
}
