import SwiftUI

/// Leaves the composer's reply or edit. It sits in the toolbar in place of
/// the conversation's own button while there is one to leave.
struct ComposerCancelButton: View {
    @Environment(InputManager.self) private var input

    let composer: Composer

    var body: some View {
        Button(composer.isEditing ? "Cancel Edit" : "Cancel Reply", systemImage: "xmark") {
            input.cancelAction(in: composer)
        }
        // Red, as leaving an edit discards its changes.
        #if os(macOS)
        // In a macOS toolbar, bordered prominent takes the toolbar's own
        // circle; glass prominent draws a wider capsule of its own.
        .buttonStyle(.borderedProminent)
        #else
        .buttonStyle(.glassProminent)
        #endif
        .tint(.red)
        .keyboardShortcut(.cancelAction)
    }
}
