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
    /// Set once the share sheet is on its way out.
    @ObservationIgnored private var isFinishing = false
    /// Taking the store from the app, which closing the sheet cuts short.
    @ObservationIgnored private var opening: Task<Void, any Error>?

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
                // Decoding a camera photo would hold up the sheet's first frames.
                let data = attachment.fileData
                attachmentPreview = await Task.detached(priority: .userInitiated) {
                    ImageThumbnail.make(from: data, maximumPixelSize: 400)
                }.value
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        // Closed while the content loaded: taking the store now would leave it
        // open with nothing to hand it back.
        guard !isFinishing else { return }
        let opening = Task { try await ShareStoreAccess.open() }
        self.opening = opening
        do {
            try await opening.value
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
        opening?.cancel()
        _ = await opening?.result
        await ShareStoreAccess.close()
        action()
    }
}
