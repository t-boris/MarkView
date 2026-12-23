import AppKit
import QuartzCore

final class LivingCellBackdrop: BackdropDrawing {
    static let descriptor = BackdropDescriptor.scene("living-cell", title: "Living Cell", symbol: "circle.hexagongrid", order: 140)
        .explained("The membrane flexes around this animal cell. Gold mitochondria supply energy. Vesicles carry cargo from the blue rough ER through the orange Golgi to the membrane. Ribosomes dot the rough ER beside the smooth ER. The purple nucleus contains chromatin and a nucleolus. Fibers radiate from the centrosome. Smaller compartments include lysosomes, peroxisomes and endosomes.")

    static func layers(_ builder: BackdropBuilder) -> [CALayer] {
        [builder.livingCell()]
    }
}

/// The way one kind of vesicle travels: a cubic curve, its colour and the speed of the motor that carries it (in μm/s).
private struct CellRoute {
    let name: String
    let start, end: CGPoint
    let controls: (CGPoint, CGPoint)
    let tint: NSColor
    let motorSpeed: Double
}

private extension BackdropBuilder {
    func livingCell() -> CALayer {
        let stage = scienceStage()
        stage.addSublayer(scienceWash(colors.blue, colors.purple))
        let placements: [(CGFloat, CGFloat, CGFloat, CGFloat, Float)] = [
            (0.77, 0.62, 0.52, -0.21, 1), (0.17, 0.30, 0.37, 0.29, 0.83), (0.23, 0.85, 0.25, -0.48, 0.58)
        ]
        for (index, placement) in placements.enumerated() {
            let (x, y, fraction, angle, opacity) = placement
            let motif = scienceMotif(x: x, y: y, fraction: fraction, angle: angle)
            motif.opacity = opacity
            motif.addSublayer(cellBody(phase: Double(index) * 2.7))
            stage.addSublayer(motif)
            sciencePulse(motif, "position.y", from: Double(y * size.height - 7), to: Double(y * size.height + 7), beat: PulseBeat(seconds: 15 + Double(index) * 2, offset: Double(index) * 6))
        }
        return stage
    }

    func cellBody(phase: Double) -> CALayer {
        let cell = layer(frame: sciencePoint(340, 230), width: 680, height: 460)
        cell.name = "animal-cell"

        addCellMembrane(to: cell)
        addCellCytoskeleton(to: cell)
        addEndoplasmicReticulum(to: cell)
        addCellNucleus(to: cell)
        addGolgi(to: cell)
        addMitochondrion(to: cell, at: sciencePoint(198, 315), angle: -0.32, length: 115, phase: 0.2)
        addMitochondrion(to: cell, at: sciencePoint(466, 337), angle: 0.35, length: 105, phase: 0.6)
        addMitochondrion(to: cell, at: sciencePoint(349, 111), angle: -0.12, length: 108, phase: 0.8)
        addCellCompartments(to: cell)

        addCellTraffic(to: cell)

        sciencePulse(cell, "position.x", from: 334, to: 346, beat: PulseBeat(seconds: 9, offset: phase))
        sciencePulse(cell, "position.y", from: 225, to: 235, beat: PulseBeat(seconds: 12, offset: phase))
        return cell
    }

    /// The vesicles that carry cargo between the organelles.
    func addCellTraffic(to cell: CALayer) {
        addCellCargo(to: cell, route: CellRoute(name: "ER-to-Golgi", start: sciencePoint(337, 155), end: sciencePoint(420, 218),
                     controls: (sciencePoint(375, 145), sciencePoint(397, 166)), tint: colors.blue, motorSpeed: 0.66))
        addCellCargo(to: cell, route: CellRoute(name: "Golgi-to-membrane", start: sciencePoint(499, 229), end: sciencePoint(617, 241),
                     controls: (sciencePoint(544, 236), sciencePoint(586, 266)), tint: colors.orange, motorSpeed: 0.78))
        addCellCargo(to: cell, route: CellRoute(name: "endocytosis", start: sciencePoint(659, 302), end: sciencePoint(540, 279),
                     controls: (sciencePoint(631, 296), sciencePoint(578, 289)), tint: colors.blue, motorSpeed: 0.58))
    }

    func addCellMembrane(to cell: CALayer) {
        let center = sciencePoint(340, 230)
        for inset: CGFloat in [0, 6] {
            let paths = (0..<5).map { frame -> CGPath in
                let phase = CGFloat(frame % 4) * .pi / 2
                let points = (0..<16).map { index -> CGPoint in
                    let angle = CGFloat(index) * .pi / 8
                    let fold = 1 + 0.045 * sin(3 * angle + 0.7) + 0.033 * cos(5 * angle - phase)
                    return sciencePoint(center.x + (279 - inset) * fold * cos(angle),
                                        center.y + (172 - inset) * fold * sin(angle))
                }
                return cellOutline(points)
            }
            let outer = inset == 0
            let outline = shape(paths[0], stroke: colors.cyan.withAlphaComponent(outer ? 0.84 : 0.46),
                                fill: outer ? colors.cyan.withAlphaComponent(colors.isDark ? 0.14 : 0.12) : nil,
                                width: outer ? 3.8 : 1.3)
            outline.name = outer ? "plasma-membrane" : "inner-membrane-edge"
            cell.addSublayer(outline)
            scienceFrames(outline, "path", values: paths, timing: FrameTiming(seconds: 13, mode: .cubic))
        }
    }

    func addCellCytoskeleton(to cell: CALayer) {
        var random = BackdropRandom(seed: seed)
        let center = sciencePoint(397, 290)
        for index in 0..<18 {
            let angle = CGFloat(index) * .pi / 9
            let path = CGMutablePath()
            path.move(to: center)
            path.addQuadCurve(to: sciencePoint(340 + 254 * cos(angle), 230 + 151 * sin(angle)),
                              control: sciencePoint(390 + 115 * cos(angle + 0.25), 242 + 84 * sin(angle + 0.25)))
            cell.addSublayer(shape(path, stroke: colors.cyan.withAlphaComponent(0.19), width: 1.15))
        }
        for angle: CGFloat in [-0.24, 1.30] {
            let centriole = layer(frame: center, width: 18, height: 7)
            centriole.cornerRadius = 2
            centriole.borderColor = colors.yellow.withAlphaComponent(0.86).cgColor
            centriole.borderWidth = 1.3
            centriole.backgroundColor = colors.yellow.withAlphaComponent(0.22).cgColor
            centriole.setAffineTransform(CGAffineTransform(rotationAngle: angle))
            centriole.name = "centriole"
            cell.addSublayer(centriole)
        }
        for _ in 0..<58 {
            let angle = random.range(0, 2 * .pi)
            let distance = sqrt(random.unit())
            let point = sciencePoint(340 + 245 * distance * cos(angle), 230 + 145 * distance * sin(angle))
            let particle = scienceDisc(at: point, radius: random.range(1.1, 2.5), color: colors.cyan.withAlphaComponent(0.43),
                                       name: "free-ribosome")
            cell.addSublayer(particle)
            sciencePulse(particle, "position.y", from: Double(point.y - 2), to: Double(point.y + 2), beat: PulseBeat(seconds: Double(random.range(1.8, 3.8)), offset: Double(random.range(0, 4))))
        }
    }

    func addCellNucleus(to cell: CALayer) {
        let nucleus = layer(frame: sciencePoint(292, 245), width: 166, height: 136)
        nucleus.name = "nucleus"
        cell.addSublayer(nucleus)
        let center = sciencePoint(83, 68)
        let inner = colors.purple.withAlphaComponent(colors.isDark ? 0.38 : 0.25)
        nucleus.addSublayer(shape(scienceOval(at: center, rx: 79, ry: 61), stroke: colors.purple, fill: inner, width: 3.9))
        nucleus.addSublayer(shape(scienceOval(at: center, rx: 73, ry: 55), stroke: colors.purple.withAlphaComponent(0.59), width: 1.2))
        for index in 0..<20 {
            let angle = CGFloat(index) * .pi / 10
            nucleus.addSublayer(scienceDisc(at: sciencePoint(83 + 76 * cos(angle), 68 + 58 * sin(angle)),
                                           radius: 2, color: colors.bright.withAlphaComponent(0.7), name: "nuclear-pore"))
        }
        for index in 0..<5 {
            let y = 41 + CGFloat(index) * 11
            let path = CGMutablePath()
            path.move(to: sciencePoint(29 + CGFloat(abs(2 - index)) * 7, y))
            path.addCurve(to: sciencePoint(134 - CGFloat(abs(2 - index)) * 6, y + 8),
                          control1: sciencePoint(102, y + 34), control2: sciencePoint(62, y - 32))
            let strand = shape(path, stroke: colors.purple.withAlphaComponent(0.78), width: 1.8)
            strand.name = "chromatin"
            nucleus.addSublayer(strand)
            sciencePulse(strand, "opacity", from: 0.52, to: 1, beat: PulseBeat(seconds: 2.7, offset: Double(index) * 0.5))
        }
        let nucleolus = scienceDisc(at: sciencePoint(96, 80), radius: 18, color: colors.purple.withAlphaComponent(0.92), name: "nucleolus")
        nucleolus.borderWidth = 2
        nucleolus.borderColor = colors.bright.withAlphaComponent(0.55).cgColor
        nucleus.addSublayer(nucleolus)
        sciencePulse(nucleolus, "transform.scale", from: 0.92, to: 1.07, beat: PulseBeat(seconds: 4))
        sciencePulse(nucleus, "position.y", from: 242, to: 248, beat: PulseBeat(seconds: 5.2))
    }

    func addEndoplasmicReticulum(to cell: CALayer) {
        for row in 0..<4 {
            let points = (0...38).map { index -> CGPoint in
                let t = CGFloat(index) / 38
                return sciencePoint(140 + 207 * t + CGFloat(row) * 9,
                                    216 - 49 * sin(t * .pi * 0.77) + 7 * sin(t * 3 * .pi) - CGFloat(row) * 11)
            }
            let path = scienceLine(points)
            let tube = shape(path, stroke: colors.blue.withAlphaComponent(0.70), width: 5.6)
            tube.name = "rough-ER"
            cell.addSublayer(tube)
            for index in stride(from: 2, through: 35, by: 3) {
                let site = points[index]
                cell.addSublayer(scienceDisc(at: sciencePoint(site.x, site.y + 3.5), radius: 1.85,
                                            color: colors.bright.withAlphaComponent(0.70), name: "bound-ribosome"))
            }
        }
        for branch in 0..<4 {
            let turn = CGFloat(branch)
            let path = CGMutablePath()
            path.move(to: sciencePoint(157, 216 + turn * 5))
            path.addCurve(to: sciencePoint(132 + turn * 12, 302 + turn * 4),
                          control1: sciencePoint(60 + turn * 26, 249), control2: sciencePoint(176 - turn * 9, 259 + turn * 12))
            let tube = shape(path, stroke: colors.blue.withAlphaComponent(0.61), width: 3.8)
            tube.name = "smooth-ER"
            cell.addSublayer(tube)
        }
    }

    func addGolgi(to cell: CALayer) {
        for stack in 0..<6 {
            let x = 419 + CGFloat(stack) * 13
            let inset = CGFloat(abs(2 - stack)) * 5
            let path = CGMutablePath()
            path.move(to: sciencePoint(x - 1, 177 + inset))
            path.addCurve(to: sciencePoint(x - 9, 267 - inset),
                          control1: sciencePoint(x + 27, 193), control2: sciencePoint(x + 26, 256))
            let cisterna = shape(path, stroke: colors.orange.withAlphaComponent(0.86 - CGFloat(stack) * 0.055), width: 6.2)
            cisterna.name = "Golgi-cisterna"
            cell.addSublayer(cisterna)
            sciencePulse(cisterna, "position.x", from: -1.8, to: 1.8, beat: PulseBeat(seconds: 2.7, offset: Double(stack) * 0.31))
        }
    }

    func addMitochondrion(to cell: CALayer, at point: CGPoint, angle: CGFloat, length: CGFloat, phase: Double) {
        let holder = layer(frame: point, width: length, height: 42)
        holder.name = "mitochondrion"
        holder.setAffineTransform(CGAffineTransform(rotationAngle: angle))
        cell.addSublayer(holder)
        let center = sciencePoint(length / 2, 21)
        let gold = colors.isDark ? colors.yellow : (colors.yellow.blended(withFraction: 0.26, of: colors.bright) ?? colors.yellow)
        let body = cellOutline([sciencePoint(1, 18), sciencePoint(length * 0.18, 36), sciencePoint(length * 0.5, 36),
                                sciencePoint(length * 0.86, 40), sciencePoint(length - 1, 23),
                                sciencePoint(length * 0.81, 5), sciencePoint(length * 0.5, 9), sciencePoint(length * 0.16, 3)])
        holder.addSublayer(shape(body, stroke: gold.withAlphaComponent(0.86), fill: colors.orange.withAlphaComponent(0.24), width: 2.8))
        let folds = (0...48).map { index -> CGPoint in
            let t = CGFloat(index) / 48
            return sciencePoint(10 + (length - 20) * t, center.y + 8 * sin(t * .pi * 12) * sin(t * .pi))
        }
        let cristae = shape(scienceLine(folds), stroke: gold.withAlphaComponent(0.83), width: 2.6)
        cristae.name = "cristae"
        holder.addSublayer(cristae)
        sciencePulse(cristae, "opacity", from: 0.46, to: 1, beat: PulseBeat(seconds: 2.1, offset: phase))

        for index in 0..<3 {
            let x = length * (0.36 + CGFloat(index) * 0.18)
            let spark = scienceDisc(at: sciencePoint(x, 30), radius: 2.8, color: gold, name: "ATP")
            holder.addSublayer(spark)
            let seconds = 3.5
            scienceFrames(spark, "position.y", values: [25, 34, 50, 61], timing: FrameTiming(seconds: seconds, phase: phase + Double(index) / 3))
            scienceFrames(spark, "opacity", values: [0, 1, 0.8, 0], timing: FrameTiming(seconds: seconds, phase: phase + Double(index) / 3))
        }
    }

    func addCellCompartments(to cell: CALayer) {
        let compartments: [(String, CGPoint, CGFloat, NSColor)] = [
            ("lysosome", sciencePoint(523, 149), 22, colors.green),
            ("peroxisome", sciencePoint(326, 351), 17, colors.cyan),
            ("endosome", sciencePoint(540, 279), 19, colors.blue)
        ]
        for (name, point, radius, color) in compartments {
            let vesicle = scienceDisc(at: point, radius: radius, color: color.withAlphaComponent(0.23), name: name)
            vesicle.borderColor = color.withAlphaComponent(0.92).cgColor
            vesicle.borderWidth = 2.2
            for index in 0..<6 {
                let angle = CGFloat(index) * 1.7
                let distance = radius * (index.isMultiple(of: 2) ? 0.49 : 0.28)
                vesicle.addSublayer(scienceDisc(at: sciencePoint(radius + distance * cos(angle), radius + distance * sin(angle)),
                                               radius: 2.3, color: color.withAlphaComponent(0.80)))
            }
            cell.addSublayer(vesicle)
            sciencePulse(vesicle, "transform.scale", from: 0.88, to: 1.11, beat: PulseBeat(seconds: 3.5, offset: Double(radius) / 6))
        }
    }

    func addCellCargo(to cell: CALayer, route: CellRoute) {
        let (start, end, controls, tint) = (route.start, route.end, route.controls, route.tint)
        let path = CGMutablePath()
        path.move(to: start)
        path.addCurve(to: end, control1: controls.0, control2: controls.1)
        cell.addSublayer(shape(path, stroke: tint.withAlphaComponent(0.22), width: 1.1))
        let track = (0...32).map { segment -> CGPoint in
            let t = CGFloat(segment) / 32
            let u = 1 - t
            let weights = [u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t]
            return zip([start, controls.0, controls.1, end], weights).reduce(CGPoint.zero) { point, term in
                sciencePoint(point.x + term.0.x * term.1, point.y + term.0.y * term.1)
            }
        }
        let length = zip(track, track.dropFirst()).reduce(0.0) { sum, pair in
            sum + hypot(pair.0.x - pair.1.x, pair.0.y - pair.1.y)
        }
        // The membrane's reference diameter is 20 μm. Motor speeds are in μm/s.
        let seconds = length * (20.0 / 558) / route.motorSpeed
        for index in 0..<3 {
            let phase = Double(index) / 3
            let point = track[(index + 1) * 8]
            let cargo = scienceDisc(at: point, radius: 5.8, color: tint.withAlphaComponent(0.50), name: route.name)
            cargo.borderColor = tint.cgColor
            cargo.borderWidth = 1.7
            cell.addSublayer(cargo)
            if animated {
                cargo.add(follow(path, seconds: seconds, phase: phase), forKey: "transport")
                scienceFrames(cargo, "opacity", values: [0, 1, 0.88, 0], timing: FrameTiming(seconds: seconds, phase: phase, times: [0, 0.13, 0.82, 1]))
            }
        }
    }
}

/// A closed Catmull–Rom spline produces the same segment topology for every membrane pose.
private func cellOutline(_ points: [CGPoint]) -> CGPath {
    let path = CGMutablePath()
    path.move(to: points[0])
    for index in points.indices {
        let previous = points[(index + points.count - 1) % points.count]
        let start = points[index]
        let end = points[(index + 1) % points.count]
        let next = points[(index + 2) % points.count]
        path.addCurve(to: end,
                      control1: sciencePoint(start.x + (end.x - previous.x) / 6, start.y + (end.y - previous.y) / 6),
                      control2: sciencePoint(end.x - (next.x - start.x) / 6, end.y - (next.y - start.y) / 6))
    }
    path.closeSubpath()
    return path
}
