import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Draw locally in the extension when the Discord server has a name but no photo.
nonisolated enum DiscordMonogram {
    static func initials(_ name: String) -> String {
        let words = name.split { $0.isWhitespace || $0.isPunctuation }
        let letters = String(words.prefix(2).compactMap(\.first))
        return letters.isEmpty ? String(name.prefix(1)) : String(letters.uppercased().prefix(2))
    }

    static func png(_ name: String) -> Data? {
        let size = 128
        guard let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, 60, nil),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        context.setFillColor(red: 88 / 255, green: 101 / 255, blue: 242 / 255, alpha: 1)
        context.fillEllipse(in: rect)

        let text = NSAttributedString(string: initials(name), attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
        ])
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let scale = min(1, 96 / max(1, bounds.width))
        context.translateBy(x: rect.midX, y: rect.midY)
        context.scaleBy(x: scale, y: scale)
        context.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
        CTLineDraw(line, context)

        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
