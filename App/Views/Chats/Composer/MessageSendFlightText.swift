import SwiftUI

/// A flying bubble's text inside its fill: the draft's lines as the composer
/// drew them, then the bubble's own. Neither is laid out again from frame to
/// frame; they only move.
struct MessageSendFlightText<BubbleLines: View>: View {
    let frame: MessageSendFrame
    /// The bubble's lines, at the bubble's size.
    let bubbleLines: BubbleLines
    /// Where the bubble is, in the layer.
    let bubble: CGRect
    /// The composer's lines, where the composer drew them, in the layer.
    let composerText: MessageSendPicture?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let composerText, !frame.hasReflowed {
                Image(decorative: composerText.image, scale: composerText.scale)
                    .offset(
                        x: composerText.frame.minX + frame.composerTextOffset.width,
                        y: composerText.frame.minY + frame.composerTextOffset.height
                    )
            } else {
                bubbleLines
                    .frame(width: bubble.width, height: bubble.height, alignment: .topLeading)
                    .offset(x: bubble.minX + frame.textOffset.width, y: bubble.minY + frame.textOffset.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The fill is a window: lines the field didn't show come into view
        // as it grows into the bubble.
        .mask(alignment: .topLeading) {
            UnevenRoundedRectangle(cornerRadii: frame.cornerRadii)
                .frame(width: frame.fill.width, height: frame.fill.height)
                .offset(x: frame.fill.minX, y: frame.fill.minY)
        }
    }
}
