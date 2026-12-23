import AppKit
import MarkViewCore
import QuartzCore

extension BackdropBuilder {
    func convectionBackdrop() -> CALayer {
        let stage = scienceStage()
        let wash = scienceWash(colors.cyan, colors.orange)
        stage.addSublayer(wash)
        guard let field = ConvectionField.bundled else { return stage }

        let stratification = layer(frame: sciencePoint(size.width / 2, size.height / 2), width: size.width, height: size.height)
        stratification.name = "convection-temperature"
        stratification.magnificationFilter = .linear
        stratification.contents = field.heatMap(warm: colors.orange, cool: colors.cyan)
        stage.addSublayer(stratification)

        var random = BackdropRandom(seed: seed)
        for column in 0..<13 {
            for row in 0..<7 {
                let x = (CGFloat(column) + random.range(0.16, 0.84)) / 13 * field.aspect
                let y = (CGFloat(row) + random.range(0.14, 0.86)) / 7
                let flow = field.trace(from: sciencePoint(x, y))
                if flow.count >= 20 {
                    drawConvectionFlow(flow, field: field, in: stage, random: &random)
                }
            }
        }
        return stage
    }

    private func drawConvectionFlow(_ flow: [ConvectionField.Sample], field: ConvectionField, in stage: CALayer, random: inout BackdropRandom) {
        let points = flow.map { sample in
            sciencePoint(sample.point.x * size.width / field.aspect, sample.point.y * size.height)
        }
        let path = scienceLine(points)
        let width = random.range(1.15, 4.1)
        let phase = Double(random.unit())
        let tone = convectionColor(temperature: flow[flow.count / 3].temperature, opacity: 0.19)
        let streamline = shape(path, stroke: tone, width: max(0.75, width * 0.58))
        streamline.name = "convection-streamline"
        stage.addSublayer(streamline)

        let ribbon = shape(path, stroke: tone, width: width)
        ribbon.name = "convection-filament"
        ribbon.strokeStart = 0.20
        ribbon.strokeEnd = 0.32
        stage.addSublayer(ribbon)

        var lengths: [CGFloat] = [0]
        for (a, b) in zip(points, points.dropFirst()) {
            lengths.append((lengths.last ?? 0) + hypot(b.x - a.x, b.y - a.y))
        }
        guard let length = lengths.last, length > 0 else { return }
        let progress = lengths.map { $0 / length }
        // Samples are taken at equal physical time steps. The stroke advances by the corresponding
        // arc lengths, so a visible filament accelerates and slows with the simulated fluid.
        let leading = progress.map { min(1, $0 + 0.05) }
        let trailing = progress.map { max(0, $0 - 0.13) }
        let duration = max(15, Double(flow.count) * 0.47)
        let shades = flow.map { convectionColor(temperature: $0.temperature, opacity: 0.84).cgColor }
        let timing = FrameTiming(seconds: duration, phase: phase)
        scienceFrames(ribbon, "strokeStart", values: trailing, timing: timing)
        scienceFrames(ribbon, "strokeEnd", values: leading, timing: timing)
        scienceFrames(ribbon, "strokeColor", values: shades, timing: timing)
        scienceFrames(ribbon, "opacity", values: [0, 0.75, 0.75, 0], timing: FrameTiming(seconds: duration, phase: phase, times: [0, 0.12, 0.87, 1]))
    }

    private func convectionColor(temperature: CGFloat, opacity: CGFloat) -> NSColor {
        (colors.cyan.blended(withFraction: temperature, of: colors.orange) ?? colors.cyan).withAlphaComponent(opacity)
    }
}

/// A calculated Boussinesq flow field. The companion generator records the exact model and boundary conditions.
struct ConvectionField: Decodable {
    struct Sample {
        let point: CGPoint
        let temperature: CGFloat
    }

    let columns: Int
    let rows: Int
    let aspect: CGFloat
    let horizontal: [CGFloat]
    let vertical: [CGFloat]
    let temperature: [CGFloat]

    static let bundled: ConvectionField? = {
        do {
            let field = try JSONDecoder().decode(ConvectionField.self, from: Data(ConvectionFieldData.json.utf8))
            guard field.columns >= 2, field.rows >= 2, field.aspect > 0,
                  [field.horizontal, field.vertical, field.temperature].allSatisfy({ $0.count == field.columns * field.rows }) else {
                AppLog.workspace.error("The bundled convection field has inconsistent dimensions.")
                return nil
            }
            return field
        } catch {
            AppLog.workspace.error("Could not decode the bundled convection field: \(error.localizedDescription)")
            return nil
        }
    }()

    func trace(from start: CGPoint) -> [Sample] {
        let step: CGFloat = 0.29
        var point = start
        var samples: [Sample] = []
        for _ in 0..<98 {
            guard point.x >= 0, point.x < aspect, point.y > 0, point.y < 1 else { break }
            samples.append(Sample(point: point, temperature: interpolate(temperature, at: point)))
            let u = interpolate(horizontal, at: point)
            let w = interpolate(vertical, at: point)
            let middle = sciencePoint(point.x + u * step / 2, point.y + w * step / 2)
            point = sciencePoint(point.x + interpolate(horizontal, at: middle) * step,
                                 point.y + interpolate(vertical, at: middle) * step)
            if samples.count > 20, hypot(point.x - start.x, point.y - start.y) < 0.025 { break }
        }
        return samples
    }

    private func interpolate(_ values: [CGFloat], at point: CGPoint) -> CGFloat {
        let wrapped = (point.x.truncatingRemainder(dividingBy: aspect) + aspect).truncatingRemainder(dividingBy: aspect)
        let x = wrapped / aspect * CGFloat(columns)
        let y = min(1, max(0, point.y)) * CGFloat(rows - 1)
        let left = min(columns - 1, Int(x))
        let right = (left + 1) % columns
        let bottom = Int(y)
        let top = min(rows - 1, bottom + 1)
        let xf = x - CGFloat(left)
        let yf = y - CGFloat(bottom)
        let lower = values[bottom * columns + left] * (1 - xf) + values[bottom * columns + right] * xf
        let upper = values[top * columns + left] * (1 - xf) + values[top * columns + right] * xf
        return lower * (1 - yf) + upper * yf
    }

    func heatMap(warm: NSColor, cool: NSColor) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let hot = warm.usingColorSpace(.sRGB), let cold = cool.usingColorSpace(.sRGB) else { return nil }
        var data: [UInt8] = []
        data.reserveCapacity(columns * rows * 4)
        for row in (0..<rows).reversed() {
            for column in 0..<columns {
                let conductive = 0.86 * (1 - CGFloat(row) / CGFloat(rows - 1))
                let deviation = temperature[row * columns + column] - conductive
                let t = min(1, max(0, 0.5 + 2.5 * deviation))
                let alpha = 0.08 + min(0.53, 1.7 * abs(deviation))
                for (warmChannel, coldChannel) in [(hot.redComponent, cold.redComponent), (hot.greenComponent, cold.greenComponent),
                                                  (hot.blueComponent, cold.blueComponent)] {
                    let channel = min(1, max(0, warmChannel * t + coldChannel * (1 - t)))
                    data.append(UInt8(channel * alpha * 255))
                }
                data.append(UInt8(alpha * 255))
            }
        }
        guard let provider = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
