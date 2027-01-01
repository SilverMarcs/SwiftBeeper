#if os(iOS)
import UIKit

/// Shows a copy of a message scaled to fit whatever size UIKit gives the
/// preview, held against the edge its bubble sits on. A message too long to
/// read at `minimumScale` shows its start instead, fading out at the bottom.
final class FittedPreviewController: UIViewController {
    /// The smallest the copy gets before it's cut short instead.
    private static let minimumScale: CGFloat = 0.5
    /// The height of the fade at the bottom of a message cut short.
    private static let fadeHeight: CGFloat = 32

    private let content: UIView
    private let size: CGSize
    private let isOutgoing: Bool
    private let fade = CAGradientLayer()

    init(content: UIView, size: CGSize, preferredSize: CGSize, isOutgoing: Bool) {
        self.content = content
        self.size = size
        self.isOutgoing = isOutgoing
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = preferredSize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.clipsToBounds = true
        content.bounds = CGRect(origin: .zero, size: size)
        view.addSubview(content)
        fade.colors = [UIColor.black.cgColor, UIColor.clear.cgColor]
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        let scale = min(bounds.width / size.width, max(bounds.height / size.height, Self.minimumScale), 1)
        let scaled = CGSize(width: size.width * scale, height: size.height * scale)
        let isCut = scaled.height > bounds.height + 0.5
        let isRightToLeft = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let onRight = isOutgoing != isRightToLeft
        content.transform = CGAffineTransform(scaleX: scale, y: scale)
        content.center = CGPoint(
            x: onRight ? bounds.maxX - scaled.width / 2 : bounds.minX + scaled.width / 2,
            y: isCut ? bounds.minY + scaled.height / 2 : bounds.midY
        )
        if isCut {
            // A standalone layer would animate these changes on its own.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fade.frame = bounds
            fade.startPoint = CGPoint(x: 0.5, y: 1 - min(1, Self.fadeHeight / max(1, bounds.height)))
            fade.endPoint = CGPoint(x: 0.5, y: 1)
            CATransaction.commit()
            view.layer.mask = fade
        } else {
            view.layer.mask = nil
        }
    }
}
#endif
