import AppKit
import QuartzCore

final class WaveInterferenceBackdrop: BackdropDrawing {
    static let descriptor = BackdropDescriptor.scene("wave-interference", title: "Wave Interference", symbol: "waveform.path", order: 170)
        .explained("Two sources send out circular waves in step. Bright crests and blue troughs move outward. Where they meet in phase the motion is stronger. Along the quiet bands the two waves largely cancel.")

    static func layers(_ builder: BackdropBuilder) -> [CALayer] {
        [builder.waveInterference()]
    }
}

private extension BackdropBuilder {
    func waveInterference() -> CALayer {
        let stage = scienceStage()
        stage.addSublayer(scienceWash(colors.blue, colors.purple))
        let left = sciencePoint(size.width * 0.18, size.height * 0.34)
        let right = sciencePoint(size.width * 0.77, size.height * 0.68)
        let ripples = layer(frame: sciencePoint(size.width / 2, size.height / 2), width: size.width, height: size.height)
        ripples.name = "superposed-wave-field"
        ripples.magnificationFilter = .linear
        stage.addSublayer(ripples)

        let ratio = size.width / size.height
        let sampleSize = CGSize(width: max(48, min(242, 180 * ratio)), height: max(48, min(204, 242 / ratio)))
        let fringe = WaveField(sampleSize: sampleSize, extent: size, sources: [left, right])
        let frames = fringe.frames(count: animated ? 24 : 1, crest: colors.cyan, trough: colors.blue,
                                   strength: colors.isDark ? 0.78 : 0.74)
        ripples.contents = frames.first
        scienceFrames(ripples, "contents", values: frames, timing: FrameTiming(seconds: 5.2, mode: .discrete))

        for point in [left, right] {
            let core = glow(at: point, radius: 22, tint: colors.cyan)
            core.opacity = 0.55
            core.name = "wave-source"
            stage.addSublayer(core)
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
        let wavelength = max(32, min(extent.width, extent.height) * 0.16)
        for row in 0..<height {
            let y = (1 - (Double(row) + 0.5) / Double(height)) * extent.height
            for column in 0..<width {
                let x = (Double(column) + 0.5) * extent.width / Double(width)
                var sine = 0.0
                var cosine = 0.0
                for source in sources {
                    let radius = hypot(x - source.x, y - source.y)
                    let angle = radius * 2 * .pi / wavelength
                    let envelope = 0.54 / sqrt(1 + radius / (wavelength * 2.75))
                    sine += sin(angle) * envelope
                    cosine += cos(angle) * envelope
                }
                samples.append((sine, cosine))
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
