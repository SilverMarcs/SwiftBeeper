#if DEBUG && os(iOS)
import QuartzCore
import UIKit

/// Saves the key window's lower half on each of the next frames, as the
/// screen showed it, to Documents/flight-NNN.png, logging each one's time.
@MainActor
final class FrameRecorder: NSObject {
    static let shared = FrameRecorder()
    private var link: CADisplayLink?
    private var remaining = 0
    private var index = 0
    private var images: [(Int, UIImage)] = []

    func start(frames: Int) {
        remaining = frames
        index = 0
        images = []
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        guard remaining > 0, let window = TimelineLabProbe.currentTimeline()?.window else {
            link?.invalidate()
            link = nil
            save()
            return
        }
        remaining -= 1
        let region = CGRect(x: 0, y: window.bounds.height * 0.45, width: window.bounds.width, height: window.bounds.height * 0.55)
        let format = UIGraphicsImageRendererFormat()
        format.scale = window.screen.scale
        let image = UIGraphicsImageRenderer(size: region.size, format: format).image { _ in
            _ = window.drawHierarchy(in: CGRect(origin: CGPoint(x: 0, y: -region.minY), size: window.bounds.size), afterScreenUpdates: false)
        }
        TimelineLabProbe.log("FRAME \(index)")
        images.append((index, image))
        index += 1
    }

    private func save() {
        for (index, image) in images {
            let url = URL.documentsDirectory.appending(path: String(format: "flight-%03d.png", index))
            try? image.pngData()?.write(to: url)
        }
        images = []
    }
}
#endif
