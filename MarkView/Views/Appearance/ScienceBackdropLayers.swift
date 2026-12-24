import AppKit
import QuartzCore

/// The clock of a keyframed science animation: one cycle, the fraction of it already passed, and how the frames are timed and joined.
struct FrameTiming {
    var seconds: Double
    var phase: Double = 0
    var times: [CGFloat]? = nil
    var mode: CAAnimationCalculationMode = .linear
}

/// One there-and-back of a science animation: how long it takes and where in it the layer starts, in seconds.
struct PulseBeat {
    var seconds: Double
    var offset: Double = 0
}

extension BackdropBuilder {
    /// Common brightness and time scale for the window-sized science backgrounds.
    func scienceStage() -> CALayer {
        let stage = layer(frame: sciencePoint(size.width / 2, size.height / 2), width: size.width, height: size.height)
        stage.name = "ambient-science-stage"
        stage.allowsGroupOpacity = true
        stage.opacity = colors.isDark ? 0.28 : 0.30
        stage.speed = 0.72
        return stage
    }

    /// A proportional drawing placed in the window using normalized coordinates.
    func scienceMotif(x: CGFloat, y: CGFloat, fraction: CGFloat, angle: CGFloat = 0) -> CALayer {
        let holder = layer(frame: sciencePoint(x * size.width, y * size.height), width: 680, height: 460)
        let scale = min(size.width / 560, size.height / 365) * fraction
        holder.setAffineTransform(CGAffineTransform(rotationAngle: angle).scaledBy(x: scale, y: scale))
        return holder
    }

    func scienceWash(_ top: NSColor, _ bottom: NSColor) -> CAGradientLayer {
        let wash = CAGradientLayer()
        wash.frame = CGRect(origin: .zero, size: size)
        wash.startPoint = sciencePoint(0.2, 1)
        wash.endPoint = sciencePoint(0.8, 0)
        wash.colors = [top.withAlphaComponent(0.36).cgColor, top.withAlphaComponent(0.15).cgColor,
                       bottom.withAlphaComponent(0.31).cgColor]
        wash.locations = [0, 0.53, 1]
        return wash
    }

    func scienceDisc(at point: CGPoint, radius: CGFloat, color: NSColor, name: String? = nil) -> CALayer {
        let disc = layer(frame: point, width: radius * 2, height: radius * 2)
        disc.cornerRadius = radius
        disc.backgroundColor = color.cgColor
        disc.name = name
        return disc
    }

    func scienceFrames<Value>(_ target: CALayer, _ keyPath: String, values: [Value], timing: FrameTiming) {
        guard animated else { return }
        let frames = CAKeyframeAnimation(keyPath: keyPath)
        frames.values = values
        frames.keyTimes = timing.times?.map { NSNumber(value: Double($0)) }
        frames.calculationMode = timing.mode
        frames.duration = timing.seconds
        frames.timeOffset = timing.phase * timing.seconds
        frames.repeatCount = .infinity
        target.add(frames, forKey: keyPath)
    }

    func sciencePulse(_ target: CALayer, _ keyPath: String, from: Double, to: Double, beat: PulseBeat) {
        guard animated else { return }
        target.add(basic(keyPath, from: from, to: to, seconds: beat.seconds, style: .swaying(at: beat.offset)), forKey: keyPath)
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
    static let descriptor = BackdropDescriptor.scene("molecular-diffusion", title: "Molecular Diffusion", symbol: "circle.grid.3x3.fill", order: 160)
        .explained("Molecules wander and mix by diffusion. Nearby molecules can briefly associate and drift apart again.")

    static func layers(_ builder: BackdropBuilder) -> [CALayer] {
        [builder.molecularDiffusion()]
    }
}

final class ThermalConvectionBackdrop: BackdropDrawing {
    static let descriptor = BackdropDescriptor.scene("thermal-convection", title: "Thermal Convection", symbol: "thermometer", order: 180)
        .explained("Fluid heated from below rises in plumes. Cooler fluid sinks. Lines trace the calculated buoyant flow.")

    static func layers(_ builder: BackdropBuilder) -> [CALayer] {
        [builder.convectionBackdrop()]
    }
}

private extension BackdropBuilder {
    func molecularDiffusion() -> CALayer {
        let stage = scienceStage()
        stage.addSublayer(scienceWash(colors.blue, colors.orange))
        var random = BackdropRandom(seed: seed)
        let extent = min(size.width, size.height)
        let spread = min(96, extent * 0.12)

        // Six bands of starting positions populate the whole window. Brownian bridges sew the
        // playback loop closed while keeping the local Gaussian displacement.
        for column in 0..<6 {
            for row in 0..<4 {
                addDiffusingMolecule(to: stage, cell: (column, row), spread: spread, random: &random)
            }
        }
        for column in 0..<4 {
            addAssociatingPair(to: stage, column: column, spread: spread, random: &random)
        }
        return stage
    }

    private func addDiffusingMolecule(to stage: CALayer, cell: (column: Int, row: Int), spread: CGFloat, random: inout BackdropRandom) {
        let x = (CGFloat(cell.column) + random.range(0.16, 0.84)) / 6
        let y = (CGFloat(cell.row) + random.range(0.13, 0.87)) / 4
        let point = sciencePoint(x * size.width, y * size.height)
        let tint = cell.column < 3 ? colors.cyan : colors.orange
        let scale = random.range(0.8, 1.35)
        let molecule = layer(frame: point, width: 44, height: 36)
        molecule.name = "diffusing-molecule"
        stage.addSublayer(molecule)
        drawMolecule(in: molecule, tint: tint, scale: scale, bent: cell.row.isMultiple(of: 2))
        let phase = Double(random.unit())
        let duration = Double(random.range(28, 44))
        let track = diffusionTrack(from: point, spread: spread, random: &random)
        scienceFrames(molecule, "position", values: track.map(NSValue.init(point:)), timing: FrameTiming(seconds: duration, phase: phase))
        sciencePulse(molecule, "transform.rotation.z", from: -0.55, to: 0.55, beat: PulseBeat(seconds: duration * 0.42, offset: phase * duration))
    }

    /// Two molecules that wander together, linked only while they are close.
    private func addAssociatingPair(to stage: CALayer, column: Int, spread: CGFloat, random: inout BackdropRandom) {
        let point = sciencePoint(size.width * (CGFloat(column) + 0.5) / 4,
                                 size.height * [0.76, 0.23, 0.73, 0.27][column])
        let pair = layer(frame: point, width: 100, height: 90)
        pair.name = "reversible-association"
        stage.addSublayer(pair)
        let timing = FrameTiming(seconds: 46 + Double(column) * 4, phase: 0.19 * Double(column))
        let center = sciencePoint(50, 45)
        let separation = associationTrack(angle: CGFloat(column) * 1.13 - 0.76, random: &random)
        addAssociationLink(to: pair, center: center, separation: separation, timing: timing)

        for side: CGFloat in [-1, 1] {
            let positions = separation.map { vector in
                sciencePoint(center.x + side * vector.x / 2, center.y + side * vector.y / 2)
            }
            let unit = layer(frame: positions[0], width: 44, height: 36)
            drawMolecule(in: unit, tint: side < 0 ? colors.blue : colors.cyan, scale: 0.82, bent: true)
            pair.addSublayer(unit)
            scienceFrames(unit, "position", values: positions.map(NSValue.init(point:)), timing: timing)
        }
        let track = diffusionTrack(from: point, spread: spread * 0.48, random: &random)
        scienceFrames(pair, "position", values: track.map(NSValue.init(point:)), timing: timing)
    }

    private func addAssociationLink(to pair: CALayer, center: CGPoint, separation: [CGPoint], timing: FrameTiming) {
        let linkPaths = separation.map { vector in
            let distance = hypot(vector.x, vector.y)
            let halfLink = max(0, distance / 2 - 5)
            let x = vector.x * halfLink / distance
            let y = vector.y * halfLink / distance
            return scienceLine([sciencePoint(center.x - x, center.y - y), sciencePoint(center.x + x, center.y + y)])
        }
        let link = shape(linkPaths[0], stroke: colors.cyan.withAlphaComponent(0.79), width: 1.4)
        link.name = "association-link"
        link.lineDashPattern = [2, 3]
        let visibility = separation.map { vector in
            min(1, max(0, (24 - hypot(vector.x, vector.y)) / 4))
        }
        link.opacity = Float(visibility[0])
        pair.addSublayer(link)
        scienceFrames(link, "path", values: linkPaths, timing: timing)
        scienceFrames(link, "opacity", values: visibility, timing: timing)
    }

    func drawMolecule(in holder: CALayer, tint: NSColor, scale: CGFloat, bent: Bool) {
        let center = sciencePoint(22, 18)
        let sites = bent ? [sciencePoint(22 - scale * 10, 18 - scale * 6), center, sciencePoint(22 + scale * 10, 18 - scale * 6)]
            : [sciencePoint(22 - scale * 8, 18), sciencePoint(22 + scale * 8, 18)]
        let bond = shape(scienceLine(sites), stroke: tint.withAlphaComponent(0.82), width: 1.65 * scale)
        bond.name = "molecular-bond"
        holder.addSublayer(bond)
        for (index, site) in sites.enumerated() {
            let radius = bent && index == 1 ? 4.5 * scale : 3.1 * scale
            let atom = scienceDisc(at: site, radius: radius, color: tint.withAlphaComponent(0.92), name: "molecular-atom")
            holder.addSublayer(atom)
        }
    }

    /// Overdamped relative diffusion in a short-range Morse potential. A link is
    /// visible only while the separation places the pair inside the attraction well.
    func associationTrack(angle: CGFloat, random: inout BackdropRandom) -> [CGPoint] {
        let rest: CGFloat = 18
        let timeStep: CGFloat = 0.53
        let diffusivity: CGFloat = 5.7
        let inverseRange: CGFloat = 0.17
        let wellDepth: CGFloat = 1.85  // In thermal energy units.
        var vector = sciencePoint(cos(angle) * 27, sin(angle) * 27)
        var track = [vector]
        for _ in 0..<100 {
            let distance = max(4, hypot(vector.x, vector.y))
            let tail = exp(-inverseRange * (distance - rest))
            let force = max(-2.1, min(2.1, 2 * wellDepth * inverseRange * (tail * tail - tail)))
            let drift = force * diffusivity * timeStep / distance
            let thermal = gaussianDisplacement(sigma: sqrt(2 * diffusivity * timeStep), random: &random)
            vector = sciencePoint(vector.x * (1 + drift) + thermal.x, vector.y * (1 + drift) + thermal.y)
            let length = hypot(vector.x, vector.y)
            if length > 55 {
                let reflectedLength = 110 - length
                vector = sciencePoint(vector.x * reflectedLength / length, vector.y * reflectedLength / length)
            }
            track.append(vector)
        }
        // Brownian association is reversible. Retrace one sampled path to make a seam-free visual loop.
        return track + track.dropLast().reversed()
    }

    func gaussianDisplacement(sigma: CGFloat, random: inout BackdropRandom) -> CGPoint {
        let radius = sigma * sqrt(-2 * log(max(random.unit(), 1e-8)))
        let angle = random.range(0, 2 * .pi)
        return sciencePoint(radius * cos(angle), radius * sin(angle))
    }

    func diffusionTrack(from start: CGPoint, spread: CGFloat, random: inout BackdropRandom) -> [CGPoint] {
        let steps = 60
        let sigma = spread / sqrt(CGFloat(steps))
        var walk = [CGPoint.zero]
        for _ in 0..<steps {
            // Box–Muller gives orthogonal Gaussian increments with equal variance.
            let displacement = gaussianDisplacement(sigma: sigma, random: &random)
            let previous = walk[walk.count - 1]
            walk.append(sciencePoint(previous.x + displacement.x, previous.y + displacement.y))
        }
        let end = walk[steps]
        return walk.enumerated().map { index, step in
            let progress = CGFloat(index) / CGFloat(steps)
            return sciencePoint(reflect(start.x + step.x - progress * end.x, limit: size.width),
                                reflect(start.y + step.y - progress * end.y, limit: size.height))
        }
    }

    func reflect(_ value: CGFloat, limit: CGFloat) -> CGFloat {
        let cycle = (value.truncatingRemainder(dividingBy: 2 * limit) + 2 * limit).truncatingRemainder(dividingBy: 2 * limit)
        return min(cycle, 2 * limit - cycle)
    }
}
