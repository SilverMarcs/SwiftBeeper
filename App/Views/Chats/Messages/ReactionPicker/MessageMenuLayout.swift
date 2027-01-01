#if os(iOS)
import UIKit

/// The room a message's context menu has in its window. UIKit floats the
/// reaction bar above the preview without making room for it, so near the
/// top of the screen the bar ran under the status bar and Dynamic Island.
/// These insets start the preview below the bar, and the keyboard, which
/// stays up under the menu, closes the room from below.
@MainActor
struct MessageMenuLayout {
    /// UIKit's own margin around a menu's preview and list.
    private static let margin: CGFloat = 16
    /// UIKit's gap between the preview and the list below it.
    private static let listSpacing: CGFloat = 16

    /// The insets for UIKit to lay the preview and list out in.
    let edgeInsets: UIEdgeInsets
    /// The height the preview and the list below it share.
    private let height: CGFloat

    init(window: UIWindow, accessoryHeight: CGFloat) {
        let safeArea = window.safeAreaInsets
        let accessoryRoom = accessoryHeight > 0 ? accessoryHeight + ReactionContextMenuAccessory.spacing : 0
        edgeInsets = UIEdgeInsets(
            top: safeArea.top + Self.margin + accessoryRoom,
            left: safeArea.left + Self.margin,
            bottom: safeArea.bottom + Self.margin,
            right: safeArea.right + Self.margin
        )
        var bottom = window.bounds.maxY - edgeInsets.bottom
        if let keyboardTop = KeyboardFrameTracker.shared.top(in: window) {
            bottom = min(bottom, keyboardTop - Self.margin)
        }
        height = max(0, bottom - edgeInsets.top)
    }

    /// The tallest preview that still leaves a list this tall room below it.
    func maxPreviewHeight(listHeight: CGFloat) -> CGFloat {
        height - Self.listSpacing - listHeight
    }
}
#endif
