#if os(iOS)
import UIKit
import ObjectiveC

/// SwiftUI refreshes the visible UIMenu after entrance. UIKit's refresh layout
/// uses a different preview attachment than its liquid-morph entrance. Keep the
/// message accessory at its initial position while those menu updates run,
/// then move it only as far as the preview itself moved.
@MainActor
enum ReactionAccessoryPlacement {
    private static var refreshKey: UInt8 = 0
    private static var installedKey: UInt8 = 0
    private static var accessoryKey: UInt8 = 0

    static func viewClass(for base: UIView.Type) -> UIView.Type? {
        let name = "RelayPlacedReactionAccessoryView"
        if let type = NSClassFromString(name) as? UIView.Type { return type }
        guard let type = objc_allocateClassPair(base, name, 0),
              let centerMethod = class_getInstanceMethod(base, NSSelectorFromString("setCenter:")),
              let windowMethod = class_getInstanceMethod(base, NSSelectorFromString("didMoveToWindow")),
              let layoutMethod = class_getInstanceMethod(base, NSSelectorFromString("layoutSubviews")) else { return nil }

        let centerSelector = NSSelectorFromString("setCenter:")
        let originalCenter = method_getImplementation(centerMethod)
        let center: @convention(block) (UIView, CGPoint) -> Void = { view, point in
            if let window = view.window,
               (objc_getAssociatedObject(window, &refreshKey) as? NSNumber)?.boolValue == true,
               window.bounds.contains(view.convert(view.bounds, to: window)) {
                return
            }
            typealias Setter = @convention(c) (UIView, Selector, CGPoint) -> Void
            unsafeBitCast(originalCenter, to: Setter.self)(view, centerSelector, point)
        }
        class_addMethod(type, centerSelector, imp_implementationWithBlock(center), method_getTypeEncoding(centerMethod))

        for (selector, method) in [(NSSelectorFromString("didMoveToWindow"), windowMethod),
                                   (NSSelectorFromString("layoutSubviews"), layoutMethod)] {
            let original = method_getImplementation(method)
            let lifecycle: @convention(block) (UIView) -> Void = { view in
                typealias Callback = @convention(c) (UIView, Selector) -> Void
                unsafeBitCast(original, to: Callback.self)(view, selector)
                installRefreshGuard(for: view)
            }
            class_addMethod(type, selector, imp_implementationWithBlock(lifecycle), method_getTypeEncoding(method))
        }
        objc_registerClassPair(type)
        return type as? UIView.Type
    }

    private static func installRefreshGuard(for accessory: UIView) {
        guard objc_getAssociatedObject(accessory, &installedKey) == nil,
              let window = accessory.window else { return }
        let selector = NSSelectorFromString("replaceVisibleMenu:withMenu:alongsideAnimations:")
        var views: [UIView] = [window]
        var installed = false
        while let view = views.popLast() {
            views.append(contentsOf: view.subviews)
            guard let base = object_getClass(view), view.responds(to: selector) else { continue }
            objc_setAssociatedObject(view, &accessoryKey, WeakView(accessory), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            let name = NSStringFromClass(base)
            if name.hasPrefix("RelayReactionMenuRefresh_") { installed = true; continue }
            if let type = refreshViewClass(for: base, selector: selector) {
                object_setClass(view, type)
                installed = true
            }
        }
        if installed {
            objc_setAssociatedObject(accessory, &installedKey, true as NSNumber, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }

    /// The open menu's accessory and preview, to move the accessory as far as
    /// a refresh moves the preview: when the room around it changes, as when
    /// iPad hides the keyboard's shortcuts bar under an open menu.
    private struct PreviewPlacement {
        let accessory: UIView
        let container: UIView
        let platter: UIView
        let previewTop: CGFloat

        init?(menuView: UIView) {
            guard let accessory = (objc_getAssociatedObject(menuView, &accessoryKey) as? WeakView)?.view,
                  let container = accessory.superview,
                  let platter = Self.firstSubview(of: container, named: "_UIContentPlatterView") else { return nil }
            self.accessory = accessory
            self.container = container
            self.platter = platter
            previewTop = platter.convert(platter.bounds, to: container).minY
        }

        func moveAccessoryWithPreview() {
            let offset = platter.convert(platter.bounds, to: container).minY - previewTop
            guard abs(offset) >= 1 else { return }
            UIView.animate(springDuration: 0.4, bounce: 0) {
                accessory.center.y += offset
            }
        }

        private static func firstSubview(of root: UIView, named name: String) -> UIView? {
            var views = [root]
            while !views.isEmpty {
                let view = views.removeFirst()
                if NSStringFromClass(type(of: view)) == name { return view }
                views.append(contentsOf: view.subviews)
            }
            return nil
        }
    }

    private final class WeakView {
        weak var view: UIView?
        init(_ view: UIView) { self.view = view }
    }

    private static func refreshViewClass(for base: AnyClass, selector: Selector) -> AnyClass? {
        let name = "RelayReactionMenuRefresh_" + NSStringFromClass(base)
        if let type = NSClassFromString(name) { return type }
        guard let method = class_getInstanceMethod(base, selector),
              method_getNumberOfArguments(method) == 5,
              let encoding = method_getTypeEncoding(method), encoding.pointee == 118,
              let type = objc_allocateClassPair(base, name, 0) else { return nil }
        let original = method_getImplementation(method)
        let refresh: @convention(block) (UIView, AnyObject?, AnyObject?, AnyObject?) -> Void = { view, old, new, animations in
            let window = view.window
            let previous = window.flatMap { objc_getAssociatedObject($0, &refreshKey) }
            if let window {
                objc_setAssociatedObject(window, &refreshKey, true as NSNumber, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
            let placement = PreviewPlacement(menuView: view)
            typealias Refresh = @convention(c) (UIView, Selector, AnyObject?, AnyObject?, AnyObject?) -> Void
            unsafeBitCast(original, to: Refresh.self)(view, selector, old, new, animations)
            if let window {
                objc_setAssociatedObject(window, &refreshKey, previous, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
            placement?.moveAccessoryWithPreview()
        }
        let imp = imp_implementationWithBlock(refresh)
        guard class_addMethod(type, selector, imp, encoding) else {
            imp_removeBlock(imp)
            objc_disposeClassPair(type)
            return nil
        }
        objc_registerClassPair(type)
        return type
    }
}
#endif
