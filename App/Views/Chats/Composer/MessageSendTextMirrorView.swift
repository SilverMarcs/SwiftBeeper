#if os(iOS)
import UIKit

/// The UIKit view behind `MessageSendTextMirror`: a layer per text layer of
/// the hidden bubble, sharing its contents, over its spot in the bubble.
///
/// SwiftUI draws a bubble's text into drawing layers of its own, which keep
/// their contents while the flight hides the bubble. Sharing those contents
/// costs nothing, where drawing the text into an image as the flight starts
/// took a frame's worth of the main thread.
///
/// The copies are refreshed in each commit the flight redraws in, from its
/// display phase, after SwiftUI has laid the timeline out. When the echo
/// replaces the optimistic row mid-flight, the old row's layers leave the
/// tree and the new row's draw a frame or so later; the copies keep the old
/// contents until then, so the text never blinks. (A `CAPortalLayer` onto
/// the bubble showed the same text live, but blanked for that frame.)
final class MessageSendTextMirrorView: UIView {
    /// The real bubble, in global coordinates.
    var bubble: CGRect = .zero
    var fallback: (() -> MessageSendPicture?)?

    /// The bubble's text layers, found once and again when they leave.
    private var sources: [CALayer] = []
    private var copies: [CALayer] = []
    private var fallbackLayer: CALayer?
    private let hook = CommitCallbackLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        hook.onCommit = { [weak self] in self?.refresh() }
        layer.addSublayer(hook)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func setNeedsCommitCallback() {
        hook.setNeedsCommitCallback()
    }

    /// Copies the bubble's drawn text layers, where they sit in it.
    private func refresh() {
        guard let window, bubble.width > 0 else { return }
        if sources.isEmpty || sources.contains(where: { !Self.isLayer($0, in: window.layer) }) {
            sources = Self.textLayers(in: window.layer, within: bubble, window: window)
        }
        // Until a replacement row has drawn, keep showing what was drawn.
        guard !sources.isEmpty, sources.allSatisfy({ $0.contents != nil }) else {
            if copies.isEmpty { showFallback() }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        while copies.count < sources.count {
            let copy = CALayer()
            layer.insertSublayer(copy, below: hook)
            copies.append(copy)
        }
        while copies.count > sources.count {
            copies.removeLast().removeFromSuperlayer()
        }
        for (copy, source) in zip(copies, sources) {
            copy.contents = source.contents
            copy.contentsScale = source.contentsScale
            copy.contentsGravity = source.contentsGravity
            copy.contentsRect = source.contentsRect
            copy.frame = source.convert(source.bounds, to: window.layer).offsetBy(dx: -bubble.minX, dy: -bubble.minY)
        }
        fallbackLayer?.removeFromSuperlayer()
        fallbackLayer = nil
    }

    private func showFallback() {
        guard fallbackLayer == nil, let picture = fallback?() else { return }
        let fallbackLayer = CALayer()
        fallbackLayer.contents = picture.image
        fallbackLayer.contentsScale = picture.scale
        fallbackLayer.frame = picture.frame
        layer.insertSublayer(fallbackLayer, below: hook)
        self.fallbackLayer = fallbackLayer
    }

    private static func isLayer(_ layer: CALayer, in root: CALayer) -> Bool {
        var current: CALayer? = layer
        while let ancestor = current {
            if ancestor === root { return true }
            current = ancestor.superlayer
        }
        return false
    }

    /// SwiftUI's drawing layers inside the bubble, which the flight hides
    /// with an opacity of zero above them.
    private static func textLayers(in root: CALayer, within bubble: CGRect, window: UIWindow) -> [CALayer] {
        var found: [CALayer] = []
        let area = bubble.insetBy(dx: -1, dy: -1)
        func visit(_ layer: CALayer, hidden: Bool) {
            let frame = layer.convert(layer.bounds, to: window.layer)
            guard layer === root || frame.intersects(area) || !layer.masksToBounds else { return }
            let isHidden = hidden || layer.opacity == 0
            if isHidden, String(describing: type(of: layer)) == "CGDrawingLayer", !frame.isEmpty, area.contains(frame) {
                found.append(layer)
                return
            }
            layer.sublayers?.forEach { visit($0, hidden: isHidden) }
        }
        visit(root, hidden: false)
        return found
    }
}
#endif
