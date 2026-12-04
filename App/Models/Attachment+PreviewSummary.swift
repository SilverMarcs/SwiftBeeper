import Foundation

extension Attachment {
    /// A photo's image or a video's poster frame, with the symbol shown
    /// while it loads. Nil for audio and files.
    var previewThumbnail: (source: String?, symbol: String)? {
        switch type {
        case .image: (resolvedURL, "photo")
        case .video, .reel: (posterImg, "video")
        default: nil
        }
    }
}

extension [Attachment] {
    /// What the attachments are, for previews without a caption: "Photo",
    /// "3 Photos", "Audio · 0:12", a file's name, or "2 Attachments" when
    /// the kinds are mixed. Nil when there are none.
    var previewSummary: String? {
        guard let first else { return nil }
        guard count > 1 else {
            if first.type == .audio, let duration = first.duration, duration >= 1 {
                let durationText = Duration.seconds(duration).formatted(.time(pattern: .minuteSecond))
                return "\(first.previewLabel) · \(durationText)"
            }
            return first.previewLabel
        }
        return "\(count) \(isSameKind ? first.pluralPreviewLabel : "Attachments")"
    }

    /// SF Symbol for the attachments: their shared kind's, or a paperclip
    /// when the kinds are mixed. Nil when there are none.
    var previewSymbol: String? {
        guard let first else { return nil }
        return isSameKind ? first.previewSymbol : "paperclip"
    }

    private var isSameKind: Bool {
        guard let first else { return true }
        return allSatisfy { $0.previewSymbol == first.previewSymbol }
    }
}
