// The layers every animated backdrop is built from.
import AppKit
import XCTest

@testable import MarkView

private extension WelcomeBackdrop {
    static let matrix = WelcomeBackdrop(rawValue: "matrix")!, bugs = WelcomeBackdrop(rawValue: "bugs")!, deepsea = WelcomeBackdrop(rawValue: "deepsea")!, warp = WelcomeBackdrop(rawValue: "warp")!
}

/// Images, layer counts, stillness and animations.
enum WelcomeLayerChecks: WelcomeCheckGroup {
    @MainActor
    static func run() {
        let darkColors = BackdropColors(AppPalette(themePalette(.classicDark)))
        let lightColors = BackdropColors(AppPalette(themePalette(.classicLight)))
        check(darkColors.isDark && !lightColors.isDark, "colours: the theme says whether it is dark")
        stripImage(darkColors)
        bugImages()
        animatedScenes(dark: darkColors, light: lightColors)
        WelcomeDevLayerChecks.run(darkColors)
        atmosphereDetail(darkColors)
        matrixLayers(darkColors)
        bugLayers(darkColors)
        emptyLayers(darkColors)
    }

    @MainActor
    private static func stripImage(_ darkColors: BackdropColors) {
        let font = NSFont.monospacedSystemFont(ofSize: 15, weight: .medium)
        let glyphs = Array("ｦｱｳｴｵｶｷｹｺｻｼｽｾﾀﾂﾃﾅﾆ")
        if let image = BackdropBuilder.stripImage(glyphs: glyphs, cell: CGSize(width: 16, height: 19), font: font, colors: darkColors, scale: 2),
           let measured = pixels(of: image) {
            check(image.width == 32 && image.height == 19 * glyphs.count * 2, "strip image: the size of its symbols at 2x", "\(image.width)x\(image.height)")
            check(measured.alphaTop < measured.alphaBottom * 0.5, "strip image: the tail (top) is fainter than the head (bottom)", "top \(measured.alphaTop), bottom \(measured.alphaBottom)")
            check(measured.alphaBottom > 0.03, "strip image: the head is drawn", "\(measured.alphaBottom)")
            check(measured.brightBottom > 0.6, "strip image: the head has a bright pixel", "\(measured.brightBottom)")
        } else {
            check(false, "strip image: it can be drawn")
        }
    }

    @MainActor
    private static func bugImages() {
        for kind in [BugScene.Kind.ant, .ladybug] {
            if let image = BackdropBuilder.bugImage(kind: kind, length: 18, color: .systemGreen, scale: 2), let measured = pixels(of: image) {
                check(measured.alphaAll > 0.1, "bug image: \(kind) is drawn, not empty", "\(measured.alphaAll)")
                check(image.width > 10 && image.height > 10, "bug image: \(kind) has a size", "\(image.width)x\(image.height)")
            } else {
                check(false, "bug image: \(kind) can be drawn")
            }
        }
    }

    @MainActor
    private static func animatedScenes(dark darkColors: BackdropColors, light lightColors: BackdropColors) {
        for kind in WelcomeBackdrop.animated {
            for (colorName, colors) in [("dark", darkColors), ("light", lightColors)] {
                for size in [CGSize(width: 700, height: 500), CGSize(width: 1142, height: 1068), CGSize(width: 2600, height: 1400)] {
                    scene(kind, colors: colors, size: size, label: "\(kind.rawValue) \(colorName) \(Int(size.width))x\(Int(size.height))")
                }
            }
        }
    }

    @MainActor
    private static func scene(_ kind: WelcomeBackdrop, colors: BackdropColors, size: CGSize, label: String) {
        let moving = BackdropBuilder(size: size, colors: colors, scale: 2, animated: true, seed: 11).layers(for: kind)
        let still = BackdropBuilder(size: size, colors: colors, scale: 2, animated: false, seed: 11).layers(for: kind)
        check(!moving.isEmpty && moving.count <= 1400, "\(label): \(moving.count) layers")
        check(moving.count == still.count, "\(label): the still picture has the same layers")
        let all = moving.flatMap(allLayers), allStill = still.flatMap(allLayers)
        finiteAndAnimation(all, still: allStill, label: label)
        // Whatever is drawn stays near the window: a few layers of a moving scene start outside it by design (matrix strips, bugs).
        let reach = CGRect(x: -size.width, y: -size.height, width: size.width * 3, height: size.height * 3)
        check(allStill.allSatisfy { reach.contains($0.position) || $0 is CAShapeLayer }, "\(label): the still picture stays around the window")
    }

    @MainActor
    private static func finiteAndAnimation(_ all: [CALayer], still allStill: [CALayer], label: String) {
        check(all.allSatisfy { finite($0.position.x) && finite($0.position.y) && finite($0.bounds.width) && finite($0.bounds.height) }, "\(label): no layer has a NaN position or size")
        check(allStill.allSatisfy { ($0.animationKeys() ?? []).isEmpty }, "\(label): the still picture has no animation (Reduce Motion)")
        check(all.contains { !($0.animationKeys() ?? []).isEmpty }, "\(label): the moving picture is animated")
        check(all.flatMap { layer in (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) } }.allSatisfy { $0.repeatCount == .infinity && $0.duration > 0 },
              "\(label): every animation repeats for ever (no timer restarts it)")
    }

    @MainActor
    private static func atmosphereDetail(_ darkColors: BackdropColors) {
        // Deep Sea and Warp (AtmosphereBackdropLayers.swift): a busier project draws more, and even the busiest picture stays small.
        for kind in [WelcomeBackdrop.deepsea, .warp] {
            func layerCount(_ detail: Int) -> Int {
                BackdropBuilder(size: CGSize(width: 1142, height: 1068), colors: darkColors, scale: 2, animated: true, seed: 11, detail: detail)
                    .layers(for: kind).flatMap(allLayers).count
            }
            check(layerCount(4) > layerCount(1), "\(kind.rawValue): a busier project draws more layers (\(layerCount(1)) at detail 1, \(layerCount(4)) at detail 4)")
            check(layerCount(4) <= 260, "\(kind.rawValue): at most 260 layers at the highest detail (\(layerCount(4)))")
        }
    }

    @MainActor
    private static func matrixLayers(_ darkColors: BackdropColors) {
        let matrix = BackdropBuilder(size: CGSize(width: 800, height: 600), colors: darkColors, scale: 2, animated: true, seed: 11).layers(for: .matrix)
        check(matrix.allSatisfy { Set($0.animationKeys() ?? []) == ["fall", "flicker"] }, "matrix: every strip falls and flickers")
        let flicker = matrix.compactMap { $0.animation(forKey: "flicker") as? CAKeyframeAnimation }
        check(flicker.allSatisfy { $0.values?.count == MatrixScene.variantsPerLength && $0.calculationMode == .discrete }, "matrix: the symbols change in steps, not in a blur")
        let fall = matrix.compactMap { $0.animation(forKey: "fall") as? CABasicAnimation }
        check(fall.allSatisfy { ($0.fromValue as? Double ?? 0) > ($0.toValue as? Double ?? 1) }, "matrix: strips move downwards")
        check(Set(fall.map(\.duration)).count > 10, "matrix: strips fall at many different speeds")
    }

    @MainActor
    private static func bugLayers(_ darkColors: BackdropColors) {
        let bugs = BackdropBuilder(size: CGSize(width: 800, height: 600), colors: darkColors, scale: 2, animated: true, seed: 11).layers(for: .bugs)
        let walkers = bugs.compactMap { $0.animation(forKey: "walk") as? CAKeyframeAnimation }
        check(walkers.count == bugs.count && walkers.allSatisfy { $0.rotationMode == .rotateAuto && $0.path != nil && $0.calculationMode == .paced },
              "bugs: every bug walks a path at an even pace and faces the way it goes")
        let stillBugs = BackdropBuilder(size: CGSize(width: 800, height: 600), colors: darkColors, scale: 2, animated: false, seed: 11).layers(for: .bugs)
        check(stillBugs.allSatisfy { abs($0.transform.m11 * $0.transform.m11 + $0.transform.m12 * $0.transform.m12 - 1) < 0.0001 }, "bugs: a still bug is turned, not skewed")
    }

    @MainActor
    private static func emptyLayers(_ darkColors: BackdropColors) {
        check(BackdropBuilder(size: CGSize(width: 10, height: 10), colors: darkColors, scale: 2, animated: true, seed: 1).layers(for: .matrix).isEmpty, "a window too small gets no layers")
        check(WelcomeBackdrop.all.filter { $0 == .off || $0 == .shuffle }.allSatisfy {
            BackdropBuilder(size: CGSize(width: 800, height: 600), colors: darkColors, scale: 2, animated: true, seed: 1).layers(for: $0).isEmpty }, "Off and Shuffle draw no layers of their own")
    }

    @MainActor
    private static func pixels(of image: CGImage) -> (alphaTop: Double, alphaBottom: Double, brightBottom: Double, alphaAll: Double)? {
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Memory row 0 is the top of the image.
        func alpha(rows: Range<Int>) -> Double {
            var sum = 0.0
            for row in rows { for column in 0..<width { sum += Double(data[(row * width + column) * 4 + 3]) } }
            return sum / Double(rows.count * width * 255)
        }
        let band = max(1, height / 4)
        let bottomRows = (height - band)..<height
        // The brightest pixel that is mostly opaque (the colours are premultiplied).
        var bright = 0.0
        for row in bottomRows {
            for column in 0..<width {
                let i = (row * width + column) * 4
                guard data[i + 3] > 200 else { continue }
                bright = max(bright, (Double(data[i]) + Double(data[i + 1]) + Double(data[i + 2])) / (3 * 255))
            }
        }
        return (alpha(rows: 0..<band), alpha(rows: bottomRows), bright, alpha(rows: 0..<height))
    }
}
