import SwiftUI

/// What's being forwarded, above the chats: who wrote it, its first photo
/// or video, what the attachments are, and the text.
struct ForwardPreview: View {
    let messages: [Message]

    var body: some View {
        HStack(spacing: 12) {
            if let thumbnail = attachments.lazy.compactMap(\.previewThumbnail).first {
                ChatMediaThumbnail(source: thumbnail.source, placeholderSymbol: thumbnail.symbol)
                    .frame(width: 48, height: 48)
                    .clipShape(.rect(cornerRadius: 8))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(senderName)
                    .font(.subheadline)
                    .bold()
                    .foregroundStyle(senderColor.nameStyle)
                    .lineLimit(1)

                if let attachmentSummary = attachments.previewSummary, let attachmentSymbol = attachments.previewSymbol {
                    Label(attachmentSummary, systemImage: attachmentSymbol)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let captionMessage {
                    Text(captionMessage.previewSource.previewAttributed)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var attachments: [Attachment] {
        messages.flatMap { $0.attachments ?? [] }
    }

    private var captionMessage: Message? {
        messages.first { $0.hasText }
    }

    private var senderName: String {
        guard let first = messages.first else { return "" }
        return first.isSender ? "You" : first.senderDisplayName
    }

    private var senderColor: IdentityColor {
        IdentityColor(id: messages.first?.senderID ?? "")
    }
}
