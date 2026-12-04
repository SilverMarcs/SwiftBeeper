import SwiftUI

/// Send, with a spinner in place of the arrow while sending. The filled
/// circle stays put so the button keeps its size and color throughout.
struct ChatPickerSendButton: View {
    let isSending: Bool
    let canSend: Bool
    let send: () async -> Void

    var body: some View {
        Button {
            Task { await send() }
        } label: {
            Label {
                Text(isSending ? "Sending" : "Send")
            } icon: {
                Image(systemName: isSending ? "circle.fill" : "arrow.up.circle.fill")
                    .overlay {
                        if isSending {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                    }
            }
        }
        .labelStyle(.iconOnly)
        .font(.title)
        .buttonStyle(.borderless)
        // Sending keeps the button enabled so it doesn't dim; `send` ignores
        // taps until it finishes.
        .disabled(!canSend && !isSending)
        .keyboardShortcut(.defaultAction)
    }
}
