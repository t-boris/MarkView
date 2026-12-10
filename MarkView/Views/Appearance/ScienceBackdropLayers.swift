import AppKit
import QuartzCore

extension BackdropBuilder {
    /// A fixed drawing coordinate space keeps the science scenes proportional during window resizing.
    func scienceStage(width: CGFloat = 680, height: CGFloat = 460) -> CALayer {
        let stage = layer(frame: CGPoint(x: size.width / 2, y: size.height / 2), width: width, height: height)
        let fit = min(size.width * 0.96 / width, size.height * 0.94 / height, 1.65)
        stage.setAffineTransform(CGAffineTransform(scaleX: fit, y: fit))
        return stage
    }

    func scienceDisc(at point: CGPoint, radius: CGFloat, color: NSColor, name: String? = nil) -> CALayer {
        let disc = layer(frame: point, width: radius * 2, height: radius * 2)
        disc.cornerRadius = radius
        disc.backgroundColor = color.cgColor
        disc.name = name
        return disc
    }

    func scienceFrames<Value>(
        _ target: CALayer, _ keyPath: String, values: [Value], seconds: Double,
        phase: Double = 0, times: [CGFloat]? = nil, mode: CAAnimationCalculationMode = .linear
    ) {
        guard animated else { return }
        let frames = CAKeyframeAnimation(keyPath: keyPath)
        frames.values = values
        frames.keyTimes = times?.map { NSNumber(value: Double($0)) }
        frames.calculationMode = mode
        frames.duration = seconds
        frames.timeOffset = phase * seconds
        frames.repeatCount = .infinity
        target.add(frames, forKey: keyPath)
    }

    func sciencePulse(_ target: CALayer, _ keyPath: String, from: Double, to: Double, seconds: Double, offset: Double = 0) {
        guard animated else { return }
        target.add(basic(keyPath, from: from, to: to, seconds: seconds, offset: offset, reverses: true, eased: true), forKey: keyPath)
    }
}

func sciencePoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

func scienceOval(at point: CGPoint, rx: CGFloat, ry: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: point.x - rx, y: point.y - ry, width: rx * 2, height: ry * 2), transform: nil)
}

func scienceLine(_ points: [CGPoint]) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: points)
    return path
}

final class MolecularDiffusionBackdrop: BackdropDrawing {
    static let descriptor = BackdropDescriptor.scene("molecular-diffusion", title: "Molecular Diffusion", symbol: "circle.grid.3x3.fill", order: 160,
        previewDescription: "Two populations begin on opposite sides of a chamber. Each particle takes random steps. Over time the populations intermingle and the initial concentration gradient fades.")

    static func layers(_ builder: BackdropBuilder) -> [CALayer] {
        [builder.molecularDiffusion()]
    }
}

final class ThermalConvectionBackdrop: BackdropDrawing {
    static let descriptor = BackdropDescriptor.scene("thermal-convection", title: "Thermal Convection", symbol: "thermometer", order: 180,
        previewDescription: "A fluid is heated from below and cooled from above. Warmer fluid rises and cooler fluid sinks, forming adjacent circulation rolls that turn in opposite directions.")

    static func layers(_ builder: BackdropBuilder) -> [CALayer] {
        [builder.thermalConvection()]
    }
}

private extension BackdropBuilder {
    func molecularDiffusion() -> CALayer {
        let stage = scienceStage()
        let chamber = CGRect(x: 38, y: 50, width: 604, height: 360)
        let border = CGPath(roundedRect: chamber, cornerWidth: 18, cornerHeight: 18, transform: nil)
        stage.addSublayer(shape(border, stroke: colors.cyan.withAlphaComponent(0.48), fill: colors.cyan.withAlphaComponent(0.055), width: 2))
        let separator = shape(scienceLine([sciencePoint(340, 54), sciencePoint(340, 406)]),
                              stroke: colors.dim.withAlphaComponent(0.52), width: 1.4)
        separator.lineDashPattern = [3, 7]
        separator.name = "initial-partition"
        stage.addSublayer(separator)
        scienceFrames(separator, "opacity", values: [1, 1, 0, 0, 1], seconds: 18, times: [0, 0.02, 0.12, 0.91, 1])

        let cloud = layer(frame: sciencePoint(340, 230), width: 680, height: 460)
        stage.addSublayer(cloud)
        scienceFrames(cloud, "opacity", values: [0, 1, 1, 0, 0], seconds: 18, times: [0, 0.045, 0.91, 0.99, 1])

        var random = BackdropRandom(seed: seed)
        let travel = chamber.insetBy(dx: 11, dy: 11)
        for side in 0..<2 {
            let color = side == 0 ? colors.cyan : colors.orange
            for _ in 0..<98 {
                let startX = side == 0 ? random.range(travel.minX, 328) : random.range(352, travel.maxX)
                let start = sciencePoint(startX, random.range(travel.minY, travel.maxY))
                var trajectory = [start]
                for _ in 0..<72 {
                    // Independent steps along each axis. A wall reflects the portion of a step past it.
                    let current = trajectory[trajectory.count - 1]
                    let dx = random.range(-13, 13) + random.range(-13, 13) + random.range(-13, 13)
                    let dy = random.range(-13, 13) + random.range(-13, 13) + random.range(-13, 13)
                    trajectory.append(sciencePoint(reflect(current.x + dx, lower: travel.minX, upper: travel.maxX),
                                                   reflect(current.y + dy, lower: travel.minY, upper: travel.maxY)))
                }
                let particle = scienceDisc(at: trajectory[7], radius: random.range(2.3, 5.3),
                                           color: color.withAlphaComponent(random.range(0.51, 0.92)), name: "diffusing-particle")
                particle.borderWidth = 0.8
                particle.borderColor = colors.bright.withAlphaComponent(0.36).cgColor
                cloud.addSublayer(particle)
                // Hold the mixed state through the fade. Reposition at the chamber's next start while hidden.
                trajectory += Array(repeating: trajectory[trajectory.count - 1], count: 9)
                scienceFrames(particle, "position", values: trajectory.map(NSValue.init(point:)), seconds: 18)
            }
        }
        return stage
    }

    func thermalConvection() -> CALayer {
        let stage = scienceStage()
        let bath = CAGradientLayer()
        bath.frame = CGRect(x: 31, y: 52, width: 618, height: 356)
        bath.colors = [colors.orange.withAlphaComponent(0.26).cgColor, colors.orange.withAlphaComponent(0.05).cgColor,
                       colors.cyan.withAlphaComponent(0.05).cgColor, colors.cyan.withAlphaComponent(0.25).cgColor]
        bath.locations = [0, 0.27, 0.73, 1]
        bath.cornerRadius = 14
        stage.addSublayer(bath)

        for (y, tint) in [(58.0, colors.orange), (402.0, colors.cyan)] {
            stage.addSublayer(shape(scienceLine([sciencePoint(48, y), sciencePoint(632, y)]),
                                    stroke: tint.withAlphaComponent(0.85), width: 3.8))
        }

        var random = BackdropRandom(seed: seed)
        for roll in 0..<4 {
            let center = sciencePoint(120 + CGFloat(roll) * 147, 230)
            let rotation: CGFloat = roll.isMultiple(of: 2) ? 1 : -1
            for lane in 0..<3 {
                // A rounded circulation path. Neighboring rolls carry fluid in the same direction at their common edge.
                let width = 35 + CGFloat(lane) * 16
                let height = 71 + CGFloat(lane) * 39
                let samples = (0...48).map { index -> CGPoint in
                    let angle = rotation * CGFloat(index) * .pi / 24
                    return sciencePoint(center.x + width * cos(angle), center.y + height * sin(angle) * (1 + 0.22 * abs(cos(angle))))
                }
                let streamline = shape(scienceLine(samples), stroke: colors.dim.withAlphaComponent(0.25), width: 1.45)
                streamline.name = "circulation-roll"
                stage.addSublayer(streamline)

                let duration = 7 + Double(lane) * 2
                let thermalColors = samples.map { point -> CGColor in
                    let coldShare = min(1, max(0, (point.y - 73) / 314))
                    return (colors.orange.blended(withFraction: coldShare, of: colors.cyan) ?? colors.cyan).withAlphaComponent(0.90).cgColor
                }
                let positions = samples.map(NSValue.init(point:))
                for index in 0..<8 {
                    let phase = (Double(index) + Double(random.range(0, 0.71))) / 8
                    let sample = Int(phase * 48)
                    let parcel = scienceDisc(at: samples[sample], radius: random.range(2.8, 4.6), color: colors.bright, name: "fluid-parcel")
                    parcel.backgroundColor = thermalColors[sample]
                    parcel.borderWidth = 0.8
                    parcel.borderColor = colors.bright.withAlphaComponent(0.37).cgColor
                    stage.addSublayer(parcel)
                    scienceFrames(parcel, "position", values: positions, seconds: duration, phase: phase, mode: .cubic)
                    scienceFrames(parcel, "backgroundColor", values: thermalColors, seconds: duration, phase: phase)
                }
            }
        }
        return stage
    }

    func reflect(_ value: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        if value < lower { return 2 * lower - value }
        if value > upper { return 2 * upper - value }
        return value
    }
}
