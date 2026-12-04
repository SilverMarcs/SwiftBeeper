#if os(iOS)
import UIKit
import UniformTypeIdentifiers

/// Pasted images and files become pending attachments, as ⌘V does on the
/// Mac. Text pastes into the draft as before.
///
/// The edit menu, ⌘V and the keyboard's "Paste from …" suggestion all ask
/// `canPerformAction` before calling `paste(_:)`; a text view says no to a
/// pasteboard without text, so the suggestion did nothing.
extension ComposerEditor {
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        // Only the types are read, which doesn't ask permission to paste.
        if action == #selector(paste(_:)), onPasteAttachments != nil,
           (UIPasteboard.general.types(forItemSet: nil) ?? []).contains(where: Self.isAttachment) {
            return true
        }
        return super.canPerformAction(action, withSender: sender)
    }

    /// Hands the pasteboard's images and files to the composer. Returns
    /// whether there were any, in which case its text is left out.
    func pasteAttachments() -> Bool {
        let attachments = UIPasteboard.general.itemProviders.filter { Self.isAttachment($0.registeredTypeIdentifiers) }
        guard let onPasteAttachments, !attachments.isEmpty else { return false }
        onPasteAttachments(attachments)
        return true
    }

    /// An item that's an image, or a file: data without text or a link.
    /// Copied text always carries plain text, even when it's rich.
    private static func isAttachment(_ typeIdentifiers: [String]) -> Bool {
        let types = typeIdentifiers.compactMap { UTType($0) }
        if types.contains(where: { $0.conforms(to: .image) }) { return true }
        return types.contains { $0.conforms(to: .data) }
            && !types.contains { $0.conforms(to: .text) || $0.conforms(to: .url) }
    }
}
#endif
