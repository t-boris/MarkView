import AppKit
import QuartzCore

final class WaveInterferenceBackdrop: BackdropDrawing {
    static let descriptor = BackdropDescriptor.scene("wave-interference", title: "Wave Interference", symbol: "waveform.path", order: 170,
        previewDescription: "Two sources send out circular waves in step. Bright crests and blue troughs move outward. Where they meet in phase the motion is stronger. Along the quiet bands the two waves largely cancel.")

    static func layers(_ builder: BackdropBuilder) -> [CALayer] {
        [builder.waveInterference()]
    }
}

private extension BackdropBuilder {
    func waveInterference() -> CALayer {
        let stage = scienceStage()
        let left = sciencePoint(221, 175)
        let right = sciencePoint(459, 175)
        let ripples = layer(frame: sciencePoint(340, 230), width: 680, height: 460)
        ripples.name = "superposed-wave-field"
        ripples.magnificationFilter = .linear
        stage.addSublayer(ripples)

        let sampleSize = CGSize(width: 224, height: 152)
        let fringe = WaveField(sampleSize: sampleSize, extent: stage.bounds.size, sources: [left, right])
        let frames = fringe.frames(count: animated ? 24 : 1, crest: colors.cyan, trough: colors.blue,
                                   strength: colors.isDark ? 0.69 : 0.54)
        ripples.contents = frames.first
        scienceFrames(ripples, "contents", values: frames, seconds: 1.75, mode: .discrete)

        for point in [left, right] {
            let core = scienceDisc(at: point, radius: 6.5, color: colors.bright.withAlphaComponent(0.91), name: "wave-source")
            core.borderWidth = 1.9
            core.borderColor = colors.cyan.cgColor
            stage.addSublayer(core)
            let rim = shape(scienceOval(at: point, rx: 13, ry: 13), stroke: colors.cyan.withAlphaComponent(0.70), width: 1.8)
            stage.addSublayer(rim)
        }
        return stage
    }
}

/// Two coherent circular waves. Precomputed sine/cosine coefficients leave only the common time phase in each raster frame.
private struct WaveField {
    let width: Int
    let height: Int
    let samples: [(sin: Double, cos: Double)]

    init(sampleSize: CGSize, extent: CGSize, sources: [CGPoint]) {
        let width = Int(sampleSize.width)
        let height = Int(sampleSize.height)
        self.width = width
        self.height = height
        var samples: [(Double, Double)] = []
        samples.reserveCapacity(width * height)
        for row in 0..<height {
            let y = (1 - (Double(row) + 0.5) / Double(height)) * extent.height
            for column in 0..<width {
                let x = (Double(column) + 0.5) * extent.width / Double(width)
                var sine = 0.0
                var cosine = 0.0
                for source in sources {
                    let radius = hypot(x - source.x, y - source.y)
                    let angle = radius * 2 * .pi / 67
                    let envelope = 0.54 / sqrt(1 + radius / 185)
                    sine += sin(angle) * envelope
                    cosine += cos(angle) * envelope
                }
                let edge = min(x, y, extent.width - x, extent.height - y)
                let fade = min(1, edge / 58)
                samples.append((sine * fade, cosine * fade))
            }
        }
        self.samples = samples
    }

    func frames(count: Int, crest: NSColor, trough: NSColor, strength: Double) -> [CGImage] {
        let positive = WaveColor(crest)
        let negative = WaveColor(trough)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        return (0..<count).compactMap { index in
            let time = Double(index) * 2 * .pi / Double(count)
            let cosine = cos(time)
            let sine = sin(time)
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            for (index, wave) in samples.enumerated() {
                let amplitude = wave.sin * cosine - wave.cos * sine
                let shade = amplitude >= 0 ? positive : negative
                let magnitude = min(1, abs(amplitude))
                let alpha = magnitude * (0.38 + 0.62 * magnitude) * strength
                let offset = index * 4
                pixels[offset] = UInt8(shade.red * alpha * 255)
                pixels[offset + 1] = UInt8(shade.green * alpha * 255)
                pixels[offset + 2] = UInt8(shade.blue * alpha * 255)
                pixels[offset + 3] = UInt8(alpha * 255)
            }
            guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil,
                           shouldInterpolate: true, intent: .defaultIntent)
        }
    }
}

private struct WaveColor {
    let red: Double
    let green: Double
    let blue: Double

    init(_ color: NSColor) {
        let rgb = color.usingColorSpace(.sRGB) ?? .white
        red = min(1, max(0, rgb.redComponent))
        green = min(1, max(0, rgb.greenComponent))
        blue = min(1, max(0, rgb.blueComponent))
    }
}
