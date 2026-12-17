import Foundation

/// The parts of the core's chat the chat picker shows, in the app and the
/// share extension alike.
struct PickerChat: AvatarChat, Decodable {
    let id: String
    let title: String
    let type: ChatKind?
    let imgURL: String?
    let participants: ChatParticipants?
    let accountID: String?
    private let preview: Preview?

    var previewSenderName: String? { preview?.senderName }

    private struct Preview: Decodable {
        let senderName: String?
    }
}
