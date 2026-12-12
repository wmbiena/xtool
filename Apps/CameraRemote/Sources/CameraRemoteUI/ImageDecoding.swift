import CoreGraphics
import Foundation
import ImageIO

/// A decoded frame. CGImage is immutable, so sharing it across tasks is safe.
public struct DecodedImage: @unchecked Sendable {
    public let cgImage: CGImage
}

enum ImageDecoding {
    /// Decodes (and optionally downsamples) JPEG/HEIF/RAW data off the main actor.
    nonisolated static func decode(_ data: Data, maxPixelSize: Int? = nil) async -> DecodedImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let image: CGImage?
        if let maxPixelSize {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        return image.map(DecodedImage.init(cgImage:))
    }

    /// A 64-bin luminance histogram, normalized so the tallest bin is 1.
    nonisolated static func histogram(of image: DecodedImage) async -> [Double] {
        let width = 160
        let height = max(1, Int(Double(width) * Double(image.cgImage.height) / Double(max(image.cgImage.width, 1))))
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .low
            context.draw(image.cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return [] }
        var bins = [Double](repeating: 0, count: 64)
        for pixel in pixels {
            bins[Int(pixel) >> 2] += 1
        }
        let peak = bins.max() ?? 1
        return peak > 0 ? bins.map { $0 / peak } : bins
    }
}
