import Foundation

/// What the forward sheet sends: one message, or every part of a photo
/// gallery, in timeline order.
struct ForwardRequest: Identifiable {
    let id = UUID()
    let messages: [Message]
}
