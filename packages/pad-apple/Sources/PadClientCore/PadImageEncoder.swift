import Foundation
import ImageIO
import PadProtocol
import UniformTypeIdentifiers

public enum PadImageEncoder {
    /// Apply EXIF orientation, omit the original metadata and fit a single bounded TCP frame.
    public static func prepare(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        for side in [PadServiceConstants.maxImageSide, 1920, 1280, 960] {
            if Task.isCancelled { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            if side == PadServiceConstants.maxImageSide, CGImageSourceGetType(source) as String? == UTType.png.identifier,
               let png = encode(image, type: .png, options: [:]) { return png }
            for quality in [0.87, 0.68] {
                if Task.isCancelled { return nil }
                if let jpeg = encode(image, type: .jpeg, options: [kCGImageDestinationLossyCompressionQuality: quality]) {
                    return jpeg
                }
            }
        }
        return nil
    }

    private static func encode(_ image: CGImage, type: UTType, options: [CFString: Any]) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination), output.length <= PadServiceConstants.maxImageBytes else { return nil }
        return output as Data
    }
}
