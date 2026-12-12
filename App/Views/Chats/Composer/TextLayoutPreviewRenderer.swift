#if os(iOS)
import ObjectiveC
import UIKit

/// UIKit's private `_UITextLayoutPreviewRenderer`, which draws a range of a
/// TextKit 2 layout as it is laid out (the drag-and-drop text preview). Nil
/// where UIKit lacks it.
@MainActor
struct TextLayoutPreviewRenderer {
    private let renderer: NSObject

    init?(textLayoutManager: NSTextLayoutManager, range: NSTextRange) {
        let initSelector = NSSelectorFromString("initWithTextLayoutManager:range:unifyRects:")
        let allocSelector = NSSelectorFromString("alloc")
        guard let type = NSClassFromString("_UITextLayoutPreviewRenderer"),
              ["image", "contentBounds", "addRenderingAttributes:"]
                .allSatisfy({ type.instancesRespond(to: NSSelectorFromString($0)) }),
              let allocMethod = class_getClassMethod(type, allocSelector),
              let initMethod = class_getInstanceMethod(type, initSelector) else { return nil }
        typealias Alloc = @convention(c) (AnyClass, Selector) -> Unmanaged<NSObject>
        typealias Init = @convention(c) (Unmanaged<NSObject>, Selector, NSTextLayoutManager, NSTextRange, Bool) -> Unmanaged<NSObject>?
        let allocated = unsafeBitCast(method_getImplementation(allocMethod), to: Alloc.self)(type, allocSelector)
        let initialize = unsafeBitCast(method_getImplementation(initMethod), to: Init.self)
        guard let renderer = initialize(allocated, initSelector, textLayoutManager, range, true)?.takeRetainedValue() else {
            return nil
        }
        self.renderer = renderer
    }

    /// Where the drawn text sits, in the text container's space.
    var contentBounds: CGRect {
        (renderer.value(forKey: "contentBounds") as? NSValue)?.cgRectValue ?? .zero
    }

    /// The text drawn with `attributes` laid over its own, as rendering
    /// attributes that change how it looks but not how it's laid out.
    func image(with attributes: [NSAttributedString.Key: Any]) -> UIImage? {
        renderer.perform(NSSelectorFromString("addRenderingAttributes:"), with: attributes)
        return renderer.value(forKey: "image") as? UIImage
    }
}
#endif
