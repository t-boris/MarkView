import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Playwright Regression Export (feature qa-turn-a-web-finding-into-a-repeatable, REQ-001, DEC-019):
// Deterministic 8-bit sRGB PNG normalization, cropping, and pixel-level visual comparison for regional
// screenshot expectations.

enum QAVisualDiff {
    private struct RGBABuffer {
        var width: Int
        var height: Int
        var bytes: [UInt8]
    }

    /// Decodes image data and re-encodes it as a clean 8-bit sRGB RGBA PNG.
    static func normalizePNG(_ data: Data) -> Data? {
        guard let image = decodeImage(data),
              image.width > 0,
              image.height > 0 else {
            return nil
        }
        return renderNormalizedPNG(image, width: image.width, height: image.height, interpolation: .none)
    }

    /// Decodes image data, renders it at exact target pixel dimensions in 8-bit sRGB RGBA, and encodes as PNG.
    static func resizeNormalizedPNG(_ data: Data, width: Int, height: Int) -> Data? {
        guard width > 0, height > 0, let image = decodeImage(data) else {
            return nil
        }
        let interpolation: CGInterpolationQuality = (image.width == width && image.height == height) ? .none : .high
        return renderNormalizedPNG(image, width: width, height: height, interpolation: interpolation)
    }

    /// Returns the pixel dimensions of an encoded image, or nil if it cannot be decoded.
    static func imageSize(of data: Data) -> (width: Int, height: Int)? {
        guard let image = decodeImage(data), image.width > 0, image.height > 0 else {
            return nil
        }
        return (width: image.width, height: image.height)
    }

    /// Crops `data` to the top-left-origin pixel rect `(x, y, width, height)` (clamped to image bounds)
    /// and returns a normalized 8-bit sRGB PNG, or nil if the rect is invalid or out of bounds.
    static func cropPNG(_ data: Data, x: Int, y: Int, width: Int, height: Int) -> Data? {
        guard x >= 0, y >= 0, width > 0, height > 0,
              let image = decodeImage(data),
              image.width > 0, image.height > 0,
              x < image.width, y < image.height else {
            return nil
        }
        let clampedWidth = min(width, image.width - x)
        let clampedHeight = min(height, image.height - y)
        guard clampedWidth > 0, clampedHeight > 0 else {
            return nil
        }
        let cropRect = CGRect(x: x, y: y, width: clampedWidth, height: clampedHeight)
        guard let cropped = image.cropping(to: cropRect) else {
            return nil
        }
        return renderNormalizedPNG(cropped, width: clampedWidth, height: clampedHeight, interpolation: .none)
    }

    /// Compares two PNG images in normalized 8-bit sRGB RGBA pixel space under `tolerance`.
    static func compare(
        actualPNG: Data,
        referencePNG: Data,
        tolerance: QAVisualTolerance
    ) -> QAVisualComparisonResult {
        let actual = decodeRGBA(actualPNG)
        let reference = decodeRGBA(referencePNG)

        guard let actual else {
            return rejected(actualSize: (0, 0), referenceSize: (reference?.width ?? 0, reference?.height ?? 0),
                            reason: "Could not decode captured screenshot PNG for visual comparison.")
        }
        guard let reference else {
            return rejected(actualSize: (actual.width, actual.height), referenceSize: (0, 0),
                            reason: "Could not decode approved reference screenshot PNG for visual comparison.")
        }
        if actual.width != reference.width || actual.height != reference.height {
            let total = max(actual.width * actual.height, reference.width * reference.height)
            return rejected(actualSize: (actual.width, actual.height), referenceSize: (reference.width, reference.height), differing: total,
                            reason: "Image dimensions differ: captured \(actual.width)x\(actual.height) px vs reference \(reference.width)x\(reference.height) px (\(total) of \(total) pixels, diff ratio 1.0000).")
        }

        let totalPixels = actual.width * actual.height
        let diffPixels = differingPixels(actual.bytes, reference.bytes, threshold: tolerance.threshold)
        let diffRatio = Double(diffPixels) / Double(max(1, totalPixels))
        let ratioAllowed = diffRatio <= tolerance.maxDiffPixelRatio
        let countAllowed = tolerance.maxDiffPixels.map { diffPixels <= $0 } ?? true
        let matched = ratioAllowed && countAllowed

        return QAVisualComparisonResult(
            matched: matched,
            diffPixels: diffPixels,
            totalPixels: totalPixels,
            diffRatio: diffRatio,
            actualWidth: actual.width,
            actualHeight: actual.height,
            referenceWidth: reference.width,
            referenceHeight: reference.height,
            reason: summary(matched: matched, diffPixels: diffPixels, totalPixels: totalPixels, diffRatio: diffRatio, tolerance: tolerance)
        )
    }

    /// The result for pictures that cannot be compared pixel by pixel: everything counts as different.
    private static func rejected(actualSize: (width: Int, height: Int), referenceSize: (width: Int, height: Int), differing total: Int = 0,
                                 reason: String) -> QAVisualComparisonResult {
        QAVisualComparisonResult(
            matched: false,
            diffPixels: total,
            totalPixels: total,
            diffRatio: 1.0,
            actualWidth: actualSize.width,
            actualHeight: actualSize.height,
            referenceWidth: referenceSize.width,
            referenceHeight: referenceSize.height,
            reason: reason
        )
    }

    /// Pixels of which any channel differs by more than `threshold`; both buffers are RGBA of the same size.
    private static func differingPixels(_ actual: [UInt8], _ reference: [UInt8], threshold: Double) -> Int {
        var diffPixels = 0
        for index in stride(from: 0, to: actual.count, by: 4) {
            let dr = abs(Int(actual[index]) - Int(reference[index]))
            let dg = abs(Int(actual[index + 1]) - Int(reference[index + 1]))
            let db = abs(Int(actual[index + 2]) - Int(reference[index + 2]))
            let da = abs(Int(actual[index + 3]) - Int(reference[index + 3]))
            let maxChannelDiff = Double(max(max(dr, dg), max(db, da))) / 255.0
            if maxChannelDiff > threshold {
                diffPixels += 1
            }
        }
        return diffPixels
    }

    private static func summary(matched: Bool, diffPixels: Int, totalPixels: Int, diffRatio: Double, tolerance: QAVisualTolerance) -> String {
        let ratioText = String(format: "%.4f", diffRatio)
        let allowedRatioText = String(format: "%.4f", tolerance.maxDiffPixelRatio)
        let thresholdText = String(format: "%.2f", tolerance.threshold)
        let maxPixelsNote = tolerance.maxDiffPixels.map { ", max \($0) px" } ?? ""

        if matched {
            return "Visual match: \(diffPixels) of \(totalPixels) pixels differed (diff ratio \(ratioText), allowed max ratio \(allowedRatioText)\(maxPixelsNote), channel threshold \(thresholdText))."
        } else {
            return "Visual mismatch: \(diffPixels) of \(totalPixels) pixels differed (diff ratio \(ratioText), allowed max ratio \(allowedRatioText)\(maxPixelsNote), channel threshold \(thresholdText))."
        }
    }

    // MARK: - Private helpers

    private static var sRGBColorSpace: CGColorSpace {
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }

    private static func decodeImage(_ data: Data) -> CGImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func renderNormalizedPNG(
        _ image: CGImage,
        width: Int,
        height: Int,
        interpolation: CGInterpolationQuality
    ) -> Data? {
        let (pixelCount, overflowPixels) = width.multipliedReportingOverflow(by: height)
        let (bytesPerRow, overflowRow) = width.multipliedReportingOverflow(by: 4)
        let (_, overflowBytes) = pixelCount.multipliedReportingOverflow(by: 4)
        guard !overflowPixels, !overflowRow, !overflowBytes else {
            return nil
        }

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: sRGBColorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = interpolation
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let normalizedImage = context.makeImage() else {
            return nil
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, normalizedImage, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    private static func decodeRGBA(_ data: Data) -> RGBABuffer? {
        guard let image = decodeImage(data) else { return nil }
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        let (pixelCount, overflowPixels) = width.multipliedReportingOverflow(by: height)
        let (byteCount, overflowBytes) = pixelCount.multipliedReportingOverflow(by: 4)
        let (bytesPerRow, overflowRow) = width.multipliedReportingOverflow(by: 4)
        guard !overflowPixels, !overflowBytes, !overflowRow else { return nil }

        var bytes = [UInt8](repeating: 0, count: byteCount)
        let drawn = bytes.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(
                      data: baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: sRGBColorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return false
            }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        // Un-premultiply semi-transparent pixels so sRGB channel comparisons operate on straight RGBA bytes.
        for index in stride(from: 0, to: bytes.count, by: 4) {
            let alpha = Int(bytes[index + 3])
            if alpha == 0 {
                bytes[index] = 0
                bytes[index + 1] = 0
                bytes[index + 2] = 0
            } else if alpha < 255 {
                bytes[index] = UInt8(min(255, (Int(bytes[index]) * 255 + alpha / 2) / alpha))
                bytes[index + 1] = UInt8(min(255, (Int(bytes[index + 1]) * 255 + alpha / 2) / alpha))
                bytes[index + 2] = UInt8(min(255, (Int(bytes[index + 2]) * 255 + alpha / 2) / alpha))
            }
        }

        return RGBABuffer(width: width, height: height, bytes: bytes)
    }
}
