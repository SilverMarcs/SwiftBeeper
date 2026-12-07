import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Prepares static images for messaging without decoding the full-resolution
/// source on the main actor. Images in a format networks take and already
/// below the byte limit pass through unchanged, as do animated images whose
/// frames must be preserved. Any other format, such as the TIFF some Mac apps
/// copy, is converted to PNG: Slack's bridge refuses it as unsupported media.
/// Images over the limit are re-encoded at shrinking sizes and qualities
/// until they fit, falling back to the smallest attempt if they never do.
nonisolated enum ImageAttachmentPreparer {
    private static let maximumByteCount = 1024 * 1024
    private static let initialMaximumPixelSize = 2_048

    /// Image formats sent as they are. Anything else is converted to PNG.
    private static let sendableTypes: [UTType] = [.jpeg, .png, .gif, .webP, .heic, .heif]

    static func prepare(_ attachment: PendingAttachment) async -> PendingAttachment {
        guard attachment.mimeType.hasPrefix("image/") else { return attachment }

        return await Task.detached(priority: .userInitiated) {
            prepareSynchronously(attachment)
        }.value
    }

    private static func prepareSynchronously(_ attachment: PendingAttachment) -> PendingAttachment {
        let sourceOptions = [
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldAllowFloat: false
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(attachment.fileData as CFData, sourceOptions),
              let sourceType = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) else {
            return attachment
        }
        let needsConversion = !sendableTypes.contains { sourceType.conforms(to: $0) }
        guard needsConversion || attachment.fileData.count > maximumByteCount else { return attachment }

        // A converted multi-page TIFF sends its first page.
        guard needsConversion || CGImageSourceGetCount(source) == 1,
              let sourceProperties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = sourceProperties[kCGImagePropertyPixelWidth] as? Int,
              let height = sourceProperties[kCGImagePropertyPixelHeight] as? Int else {
            return attachment
        }

        let sourceMaximumPixelSize = max(width, height)
        guard sourceMaximumPixelSize > 0 else { return attachment }

        let destinationType = preferredDestinationType(for: sourceType, needsConversion: needsConversion)
        let outputType = UTType(destinationType as String)
        let outputMimeType = outputType?.preferredMIMEType ?? attachment.mimeType
        let outputFileName = preparedFileName(
            attachment.fileName,
            preferredExtension: outputType?.preferredFilenameExtension
        )

        func prepared(_ data: Data) -> PendingAttachment {
            PendingAttachment(id: attachment.id, fileData: data, fileName: outputFileName, mimeType: outputMimeType)
        }

        // A converted image keeps its full size when that fits. The loop
        // below starts there for anything smaller.
        if needsConversion, sourceMaximumPixelSize > initialMaximumPixelSize,
           let image = makeThumbnail(from: source, maximumPixelSize: sourceMaximumPixelSize),
           let encoded = encode(image, type: destinationType, quality: 1),
           encoded.count <= maximumByteCount {
            return prepared(encoded)
        }

        var maximumPixelSize = min(sourceMaximumPixelSize, initialMaximumPixelSize)
        var smallestResult: Data?

        while maximumPixelSize >= 64 {
            guard let image = makeThumbnail(from: source, maximumPixelSize: maximumPixelSize) else {
                return attachment
            }

            for quality in compressionQualities(for: destinationType) {
                guard let encoded = encode(image, type: destinationType, quality: quality) else {
                    continue
                }
                if encoded.count < (smallestResult?.count ?? .max) {
                    smallestResult = encoded
                }
                if encoded.count <= maximumByteCount {
                    return prepared(encoded)
                }
            }

            maximumPixelSize = Int(Double(maximumPixelSize) * 0.8)
        }

        // A converted image never falls back to its original format.
        guard let smallestResult, needsConversion || smallestResult.count < attachment.fileData.count else {
            return attachment
        }
        return prepared(smallestResult)
    }

    private static func makeThumbnail(from source: CGImageSource, maximumPixelSize: Int) -> CGImage? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceShouldAllowFloat: false
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    /// PNG for a format networks don't take; otherwise the source's own
    /// format, or JPEG when ImageIO can't write it.
    private static func preferredDestinationType(for sourceType: UTType, needsConversion: Bool) -> CFString {
        if needsConversion { return UTType.png.identifier as CFString }
        let writableTypes = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        let type = writableTypes.contains(sourceType.identifier) ? sourceType : .jpeg
        return type.identifier as CFString
    }

    private static func compressionQualities(for type: CFString) -> [Double] {
        let uniformType = UTType(type as String)
        if uniformType?.conforms(to: .jpeg) == true || uniformType?.conforms(to: .heic) == true {
            return [0.82, 0.72, 0.62, 0.52, 0.42]
        }
        return [1]
    }

    private static func encode(_ image: CGImage, type: CFString, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else {
            return nil
        }
        let properties = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static func preparedFileName(_ fileName: String, preferredExtension: String?) -> String {
        guard let preferredExtension, !preferredExtension.isEmpty else { return fileName }
        let existingExtension = URL(filePath: fileName).pathExtension
        guard existingExtension.caseInsensitiveCompare(preferredExtension) != .orderedSame else {
            return fileName
        }
        let stem = URL(filePath: fileName).deletingPathExtension().lastPathComponent
        return "\(stem).\(preferredExtension)"
    }
}
