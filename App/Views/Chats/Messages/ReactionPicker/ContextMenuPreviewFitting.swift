#if os(iOS)
import UIKit

/// UIKit lifts a targeted preview at full size, so a tall message runs under
/// its menu, or pushes the menu under the keyboard. A preview controller can
/// be any size, so a message too tall for the room gets one showing a scaled
/// copy of the bubble. The bubble itself still drives the press and lift
/// animations.
@MainActor
enum ContextMenuPreviewFitting {
    /// The shortest a fitted preview gets, however little room is left.
    private static let minimumHeight: CGFloat = 44
    /// How much UIKit enlarges a lifted message; a preview controller
    /// shows at the size it asks for.
    private static let liftScale: CGFloat = 1.1
    /// UIKit's list padding above its first row and below its last.
    private static let listPadding: CGFloat = 20
    /// The gap UIKit leaves between a list's sections at the default text
    /// size. It grows with the text, like a row's padding.
    private static let sectionSpacing: CGFloat = 21
    /// How much taller than a line of body text UIKit makes a list row at
    /// the default text size.
    private static let rowPadding: CGFloat = 22

    static func fitIfNeeded(_ preview: UITargetedPreview, for configuration: UIContextMenuConfiguration, in window: UIWindow, layout: MessageMenuLayout, isOutgoing: Bool) {
        let size = preview.view.bounds.size
        let listHeight = estimatedListHeight(for: configuration, traits: window.traitCollection)
        let maxHeight = max(minimumHeight, layout.maxPreviewHeight(listHeight: listHeight))
        guard size.height * liftScale > maxHeight,
              configuration.responds(to: NSSelectorFromString("setPreviewProvider:")),
              // Keep a preview SwiftUI provides itself.
              configuration.value(forKey: "previewProvider") == nil,
              let snapshot = preview.view.snapshotView(afterScreenUpdates: false) else { return }
        // Keep the message's full width so UIKit places the preview, menu,
        // and reaction bar as it does for any bubble on that side; the copy
        // shrinks against the bubble's own edge.
        let controller = FittedPreviewController(
            content: snapshot,
            size: size,
            preferredSize: CGSize(width: size.width, height: maxHeight),
            isOutgoing: isOutgoing
        )
        let provider: @convention(block) () -> UIViewController? = { controller }
        configuration.setValue(provider, forKey: "previewProvider")
    }

    /// The list UIKit will show below the preview: a row per item, a gap
    /// between sections, and padding at both ends. Rows follow the text size.
    private static func estimatedListHeight(for configuration: UIContextMenuConfiguration, traits: UITraitCollection) -> CGFloat {
        guard let menu = menu(for: configuration) else { return 0 }
        var rows = 0
        var sections = 0
        func count(_ menu: UIMenu) {
            var hasRows = false
            for element in menu.children {
                if let submenu = element as? UIMenu, submenu.options.contains(.displayInline) {
                    count(submenu)
                } else {
                    rows += 1
                    hasRows = true
                }
            }
            if hasRows { sections += 1 }
        }
        count(menu)
        guard rows > 0 else { return 0 }
        let metrics = UIFontMetrics(forTextStyle: .body)
        let lineHeight = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).lineHeight
        let rowHeight = lineHeight + metrics.scaledValue(for: rowPadding, compatibleWith: traits)
        let gap = metrics.scaledValue(for: sectionSpacing, compatibleWith: traits)
        return listPadding + CGFloat(rows) * rowHeight + CGFloat(sections - 1) * gap
    }

    /// Builds the menu as UIKit is about to, from the configuration's
    /// provider, to see how many items it has.
    private static func menu(for configuration: UIContextMenuConfiguration) -> UIMenu? {
        typealias Provider = @convention(block) ([UIMenuElement]) -> UIMenu?
        guard configuration.responds(to: NSSelectorFromString("actionProvider")),
              let block = configuration.value(forKey: "actionProvider") else { return nil }
        return unsafeBitCast(block as AnyObject, to: Provider.self)([])
    }
}
#endif
