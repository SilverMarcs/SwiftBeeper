#if os(iOS)
import UIKit

extension ComposerEditor {
    /// Where the bubble's text lines up with the draft, and the draft's
    /// visible lines drawn for the flight.
    /// - Parameter frame: The editor's frame in SwiftUI's global space.
    func sendText(in frame: CGRect) -> (anchor: CGPoint, anchorsLastLine: Bool, picture: MessageSendPicture?) {
        layoutIfNeeded()
        let x = frame.minX + textContainerInset.left - bounds.minX
        let picture = visibleText(in: frame)
        // A draft scrolled down lines up by its last line, which is in view.
        if isGrowing, bounds.minY > 0 {
            let end = caretRect(for: endOfDocument)
            return (CGPoint(x: x, y: frame.minY + end.maxY - bounds.minY), true, picture)
        }
        return (CGPoint(x: x, y: frame.minY + textContainerInset.top - bounds.minY), false, picture)
    }

    /// The draft as the editor shows it, in the bubble's white: wrapped and
    /// scrolled while growing, or its first line cut off with an ellipsis at
    /// rest.
    private func visibleText(in frame: CGRect) -> MessageSendPicture? {
        guard hasText, bounds.width > 0, bounds.height > 0 else { return nil }
        return renderedText(in: frame) ?? drawnText(in: frame)
    }

    /// The editor's own laid-out lines, through UIKit's text preview
    /// renderer, which draws the layout fragments TextKit 2 already made for
    /// the editor: line breaks, emoji and truncation match what was on screen
    /// to the pixel, where drawing the string again can wrap differently.
    func renderedText(in frame: CGRect) -> MessageSendPicture? {
        guard let textLayoutManager,
              let renderer = TextLayoutPreviewRenderer(textLayoutManager: textLayoutManager, range: visibleTextRange(in: textLayoutManager)),
              let image = renderer.image(with: [.foregroundColor: UIColor.white]) else { return nil }
        let content = renderer.contentBounds
        // Text container space to the editor's visible window.
        let origin = CGPoint(
            x: textContainerInset.left + content.minX - bounds.minX,
            y: textContainerInset.top + content.minY - bounds.minY
        )
        let cropped = UIGraphicsImageRenderer(size: bounds.size).image { _ in
            image.draw(at: origin)
        }
        return cropped.cgImage.map { MessageSendPicture(image: $0, frame: frame) }
    }

    /// The paragraphs in the editor's visible window; a long draft scrolled
    /// down needn't draw the lines above it.
    private func visibleTextRange(in textLayoutManager: NSTextLayoutManager) -> NSTextRange {
        let document = textLayoutManager.documentRange
        let top = CGPoint(x: 0, y: max(0, bounds.minY - textContainerInset.top))
        let bottom = CGPoint(x: 0, y: bounds.maxY - textContainerInset.top)
        let start = textLayoutManager.textLayoutFragment(for: top)?.rangeInElement.location ?? document.location
        let end = textLayoutManager.textLayoutFragment(for: bottom)?.rangeInElement.endLocation ?? document.endLocation
        return NSTextRange(location: start, end: end) ?? document
    }

    /// The draft's string drawn again, for when UIKit lacks the renderer.
    func drawnText(in frame: CGRect) -> MessageSendPicture? {
        let text = NSMutableAttributedString(attributedString: attributedText)
        let whole = NSRange(location: 0, length: text.length)
        text.addAttribute(.foregroundColor, value: UIColor.white, range: whole)
        let insets = textContainerInset
        let width = bounds.width - insets.left - insets.right
        var area = CGRect(x: insets.left, y: insets.top - bounds.minY, width: width, height: .greatestFiniteMagnitude)
        var options: NSStringDrawingOptions = .usesLineFragmentOrigin
        if !isGrowing {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            text.addAttribute(.paragraphStyle, value: paragraph, range: whole)
            area = CGRect(x: insets.left, y: insets.top, width: width, height: (font ?? .preferredFont(forTextStyle: .body)).lineHeight)
            options.insert(.truncatesLastVisibleLine)
        }
        let image = UIGraphicsImageRenderer(size: bounds.size).image { _ in
            text.draw(with: area, options: options, context: nil)
        }
        return image.cgImage.map { MessageSendPicture(image: $0, frame: frame) }
    }
}
#endif
