import AppKit
import QuartzCore

final class CrystalGrowthBackdrop: BackdropDrawing {
    static let descriptor = BackdropDescriptor.scene("crystal-growth", title: "Crystal Growth", symbol: "cube", order: 150)
        .explained("Ions attach and detach at exposed crystal edges. Purple sodium and larger green chloride ions occupy alternating sites in a salt lattice.")

    static func layers(_ builder: BackdropBuilder) -> [CALayer] {
        [builder.crystalGrowth()]
    }
}

private extension BackdropBuilder {
    func crystalGrowth() -> CALayer {
        let stage = scienceStage()
        stage.addSublayer(scienceWash(colors.purple, colors.green))
        var random = BackdropRandom(seed: seed)
        for index in 0..<72 {
            let x = (CGFloat(index % 12) + random.unit()) * size.width / 12
            let y = (CGFloat(index / 12) + random.unit()) * size.height / 6
            let tint = index.isMultiple(of: 2) ? colors.green : colors.purple
            let ion = scienceDisc(at: sciencePoint(x, y), radius: random.range(1.3, 3.9),
                                  color: tint.withAlphaComponent(0.51), name: "dissolved-ion")
            stage.addSublayer(ion)
            sciencePulse(ion, "position.x", from: Double(x - 9), to: Double(x + 9),
                         beat: PulseBeat(seconds: Double(random.range(9, 18)), offset: Double(index)))
            sciencePulse(ion, "position.y", from: Double(y - 7), to: Double(y + 7),
                         beat: PulseBeat(seconds: Double(random.range(11, 21)), offset: Double(index)))
        }

        let placements: [(CGFloat, CGFloat, CGFloat, CGFloat, Int, Double, Double)] = [
            (0.16, 0.31, 0.64, 0.12, 3, 96, 0.27),
            (0.79, 0.62, 0.62, -0.21, 4, 112, 0.05),
            (0.44, 0.83, 0.53, 0.49, 2, 82, 0.69),
            (0.57, 0.16, 0.47, -0.12, 2, 90, 0.45)
        ]
        for (x, y, scale, angle, radius, duration, phase) in placements {
            let holder = scienceMotif(x: x, y: y, fraction: scale, angle: angle)
            holder.name = "salt-crystal"
            stage.addSublayer(holder)
            drawCrystal(in: holder, radius: radius, duration: duration, phase: phase, random: &random)
        }
        return stage
    }

    func drawCrystal(in holder: CALayer, radius: Int, duration: Double, phase: Double, random: inout BackdropRandom) {
        let sites = (-radius...radius).flatMap { row in
            (-radius...radius).map { column in SaltSite(row: row, column: column) }
        }
        let seed = SaltSite(row: 0, column: 0)
        let growth = saltEvents(sites: sites, occupied: [seed], attaching: true, random: &random)
        let dissolution = saltEvents(sites: sites, occupied: Set(sites), attaching: false, random: &random)
        let arrival = growth.reduce(into: [seed: CGFloat(0)]) { $0[$1.site] = 0.15 + 0.39 * $1.time / (growth.last?.time ?? 1) }
        let departure = dissolution.reduce(into: [seed: CGFloat(1)]) { $0[$1.site] = 0.62 + 0.26 * $1.time / (dissolution.last?.time ?? 1) }

        for site in sites {
            let point = crystalSite(row: site.row, column: site.column)
            for adjacent in [SaltSite(row: site.row - 1, column: site.column), SaltSite(row: site.row, column: site.column - 1)] {
                guard let a = arrival[adjacent], let b = departure[adjacent], let entered = arrival[site], let left = departure[site] else { continue }
                let connects = max(a, entered)
                let disconnects = min(b, left)
                let end = crystalSite(row: adjacent.row, column: adjacent.column)
                let tie = shape(scienceLine([point, end]), stroke: colors.cyan.withAlphaComponent(0.53), width: 1.65)
                tie.name = "ionic-lattice-connection"
                holder.addSublayer(tie)
                scienceFrames(tie, "opacity", values: [0, 0, 1, 1, 0, 0],
                              timing: FrameTiming(seconds: duration, phase: phase, times: [0, connects, connects + 0.014, disconnects - 0.012, disconnects, 1]))
            }
        }

        for site in sites {
            let point = crystalSite(row: site.row, column: site.column)
            let chloride = (site.row + site.column).isMultiple(of: 2)
            let ion = crystalIon(at: point, chloride: chloride, opacity: 1)
            ion.name = chloride ? "lattice-chloride" : "lattice-sodium"
            holder.addSublayer(ion)
            guard site != seed, let entered = arrival[site], let left = departure[site] else { continue }

            let angle = atan2(point.y - 230, point.x - 340) + random.range(-0.42, 0.42)
            let proximity = random.range(17, 28)
            let start = sciencePoint(point.x + cos(angle) * random.range(42, 79), point.y + sin(angle) * random.range(42, 79))
            let near = sciencePoint(point.x + cos(angle) * proximity, point.y + sin(angle) * proximity)
            let wake = sciencePoint(near.x - sin(angle) * 12, near.y + cos(angle) * 12)
            let end = sciencePoint(start.x - sin(angle) * 26, start.y + cos(angle) * 26)
            let positions = [start, start, near, point, point, wake, end, end].map(NSValue.init(point:))
            scienceFrames(ion, "position", values: positions,
                          timing: FrameTiming(seconds: duration, phase: phase, times: [0, entered - 0.10, entered - 0.035, entered, left, left + 0.034, left + 0.10, 1]))
            scienceFrames(ion, "opacity", values: [0, 0, 0.52, 1, 1, 0.55, 0, 0],
                          timing: FrameTiming(seconds: duration, phase: phase, times: [0, entered - 0.10, entered - 0.059, entered, left, left + 0.035, left + 0.10, 1]))
        }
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


private struct SaltSite: Hashable {
    let row: Int
    let column: Int

    var neighbors: [SaltSite] {
        [SaltSite(row: row - 1, column: column), SaltSite(row: row + 1, column: column),
         SaltSite(row: row, column: column - 1), SaltSite(row: row, column: column + 1)]
    }
}

/// A kinetic lattice model. Attachment favors sites with more exposed neighbors;
/// dissolution favors less coordinated ions. Waiting times are exponentially distributed.
private func saltEvents(sites: [SaltSite], occupied initialSites: Set<SaltSite>, attaching: Bool,
                        random: inout BackdropRandom) -> [(site: SaltSite, time: CGFloat)] {
    let seed = SaltSite(row: 0, column: 0)
    var occupied = initialSites
    var remaining = attaching ? sites.filter { $0 != seed } : sites.filter { $0 != seed }.reversed().map { $0 }
    var events: [(site: SaltSite, time: CGFloat)] = []
    var elapsed: CGFloat = 0
    while !remaining.isEmpty {
        let rates = remaining.map { site -> CGFloat in
            let neighbors = site.neighbors.filter { occupied.contains($0) }.count
            if attaching { return neighbors > 0 ? exp(0.54 * CGFloat(neighbors - 1)) : 0 }
            return neighbors < 4 ? exp(0.72 * CGFloat(3 - neighbors)) : 0
        }
        let total = rates.reduce(0, +)
        guard total > 0 else { break }
        elapsed += -log(max(random.unit(), 1e-8)) / total
        var threshold = random.unit() * total
        let index = rates.firstIndex { rate in
            threshold -= rate
            return threshold < 0
        } ?? remaining.index(before: remaining.endIndex)
        let site = remaining.remove(at: index)
        if attaching { occupied.insert(site) } else { occupied.remove(site) }
        events.append((site, elapsed))
    }
    return events
}
