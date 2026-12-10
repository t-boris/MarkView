import AppKit
import QuartzCore

final class CrystalGrowthBackdrop: BackdropDrawing {
    static let descriptor = BackdropDescriptor.scene("crystal-growth", title: "Crystal Growth", symbol: "cube", order: 150,
        previewDescription: "Dissolved sodium and chloride ions join the edges of a growing salt crystal. The cross-section shows a repeating lattice, with a sodium ion next to each neighboring chloride ion. The two colors and sizes distinguish the ions.")

    static func layers(_ builder: BackdropBuilder) -> [CALayer] {
        [builder.crystalGrowth()]
    }
}

private extension BackdropBuilder {
    func crystalGrowth() -> CALayer {
        let stage = scienceStage()
        var random = BackdropRandom(seed: seed)
        let center = sciencePoint(340, 230)
        let duration = 20.0
        let phase = 0.28
        let lattice = layer(frame: center, width: 680, height: 460)
        stage.addSublayer(lattice)

        for index in 0..<56 {
            let angle = random.range(0, 2 * .pi)
            let distance = random.range(0.66, 1)
            let point = sciencePoint(340 + 302 * distance * cos(angle), 230 + 201 * distance * sin(angle))
            let ion = crystalIon(at: point, chloride: index.isMultiple(of: 2), opacity: 0.41)
            stage.addSublayer(ion)
            sciencePulse(ion, "position.x", from: Double(point.x - 13), to: Double(point.x + 13), seconds: Double(random.range(2, 5)), offset: Double(index))
            sciencePulse(ion, "position.y", from: Double(point.y - 10), to: Double(point.y + 10), seconds: Double(random.range(2.5, 6)), offset: Double(index))
        }

        for shell in 0...4 {
            let path = CGMutablePath()
            var ions: [CALayer] = []
            var completion: CGFloat = 0
            for row in -shell...shell {
                for column in -shell...shell where max(abs(row), abs(column)) == shell {
                    let site = crystalSite(row: row, column: column)
                    let chloride = (row + column).isMultiple(of: 2)
                    let ion = crystalIon(at: site, chloride: chloride, opacity: 1)
                    ion.name = chloride ? "lattice-chloride" : "lattice-sodium"
                    ions.append(ion)
                    if shell == 0 { continue }

                    let dx = site.x - center.x
                    let dy = site.y - center.y
                    let length = hypot(dx, dy)
                    let distance = random.range(59, 101)
                    let start = sciencePoint(site.x + dx / length * distance, site.y + dy / length * distance)
                    let bend = sciencePoint((site.x + start.x) / 2 - dy / length * 15, (site.y + start.y) / 2 + dx / length * 15)
                    let arrival = CGFloat(shell) * 0.15 + random.range(0.045, 0.17)
                    let departure = arrival - 0.12
                    completion = max(completion, arrival)
                    scienceFrames(ion, "position", values: [start, start, bend, site, site].map(NSValue.init(point:)), seconds: duration,
                                  phase: phase, times: [0, departure, departure + 0.061, arrival, 1])
                    scienceFrames(ion, "opacity", values: [0, 0, 0.86, 1, 1], seconds: duration,
                                  phase: phase, times: [0, departure, departure + 0.04, arrival, 1])

                    for adjacent in [(row - 1, column), (row, column - 1), (row + 1, column), (row, column + 1)] {
                        let otherShell = max(abs(adjacent.0), abs(adjacent.1))
                        let onSameEdge = otherShell == shell && (adjacent.0 < row || adjacent.1 < column)
                        if otherShell < shell || onSameEdge {
                            path.move(to: site)
                            path.addLine(to: crystalSite(row: adjacent.0, column: adjacent.1))
                        }
                    }
                }
            }
            if shell > 0 {
                let ties = shape(path, stroke: colors.cyan.withAlphaComponent(0.40), width: 2.2)
                lattice.insertSublayer(ties, at: 0)
                scienceFrames(ties, "opacity", values: [0, 0, 1, 1], seconds: duration, phase: phase, times: [0, completion, completion + 0.06, 1])
            }
            for ion in ions { lattice.addSublayer(ion) }
        }
        scienceFrames(lattice, "opacity", values: [0, 1, 1, 0], seconds: duration, phase: phase, times: [0, 0.06, 0.91, 1])
        return stage
    }

    func crystalSite(row: Int, column: Int) -> CGPoint {
        sciencePoint(340 + 34 * CGFloat(column - row), 230 + 20.5 * CGFloat(column + row))
    }

    func crystalIon(at point: CGPoint, chloride: Bool, opacity: Float) -> CALayer {
        let color = chloride ? colors.green : colors.purple
        let radius: CGFloat = chloride ? 12.2 : 8.3
        let ion = CAGradientLayer()
        ion.position = point
        ion.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        ion.type = .radial
        ion.startPoint = sciencePoint(0.36, 0.64)
        ion.endPoint = sciencePoint(1, 0.04)
        ion.colors = [(color.blended(withFraction: 0.57, of: colors.bright) ?? color).cgColor,
                      color.cgColor, color.withAlphaComponent(0.58).cgColor]
        ion.locations = [0, 0.47, 1]
        ion.cornerRadius = radius
        ion.borderWidth = 0.9
        ion.borderColor = color.withAlphaComponent(0.87).cgColor
        ion.opacity = opacity
        return ion
    }
}
