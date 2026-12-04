import CoreGraphics
import Foundation
import Observation

/// The share sheet's state: which chat to send to, and what to send.
@MainActor
@Observable
final class ShareModel {
    let picker = ChatPickerModel(allowsMultipleSelection: false)
    var text = ""
    private(set) var attachment: PendingAttachment?
    private(set) var attachmentPreview: CGImage?
    private(set) var isSending = false
    private(set) var errorMessage: String?

    @ObservationIgnored private let providers: [NSItemProvider]
    /// The chat picked from the share sheet's suggestions, if any.
    @ObservationIgnored private let suggestedChatID: String?
    @ObservationIgnored private let complete: () -> Void
    @ObservationIgnored private let cancelRequest: () -> Void
    /// Set once the share sheet is on its way out, so nothing reopens the store.
    @ObservationIgnored private var isFinishing = false

    init(
        providers: [NSItemProvider],
        suggestedChatID: String?,
        complete: @escaping () -> Void,
        cancel: @escaping () -> Void
    ) {
        self.providers = providers
        self.suggestedChatID = suggestedChatID
        self.complete = complete
        self.cancelRequest = cancel
    }

    var canSend: Bool {
        !picker.selectedChats.isEmpty && !isSending && (attachment != nil || !trimmedText.isEmpty)
    }

    private var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func load() async {
        do {
            let content = try await SharedContentLoader.load(providers)
            attachment = content.attachment
            text = content.text
            if let attachment, attachment.mimeType.hasPrefix("image/") {
                attachmentPreview = ImageThumbnail.make(from: attachment.fileData, maximumPixelSize: 400)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        do {
            try await ShareStoreAccess.open()
        } catch {
            picker.fail(error.localizedDescription)
            return
        }
        await picker.load(suggestedChatID: suggestedChatID)
    }

    func send() async {
        guard let chat = picker.selectedChats.first, canSend else { return }
        isSending = true
        errorMessage = nil
        do {
            let uploaded = if let attachment { try await AttachmentUploader.upload(attachment) } else { nil as MessageAttachmentInput? }
            let text = trimmedText
            try await APIClient.shareMessage(chatID: chat.id, text: text.isEmpty ? nil : text, attachment: uploaded)
            // Lets iOS suggest this chat in the share sheet next time.
            await SentMessageDonation.donate(chat)
            await finish(complete)
        } catch {
            errorMessage = error.localizedDescription
            isSending = false
        }
    }

    func cancel() async {
        await finish(cancelRequest)
    }

    /// Hands the store back to the app before the share sheet closes.
    private func finish(_ action: () -> Void) async {
        guard !isFinishing else { return }
        isFinishing = true
        picker.stop()
        await ShareStoreAccess.close()
        action()
    }
}
