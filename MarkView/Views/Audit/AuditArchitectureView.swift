import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// How far the project follows its layers (Project Audit, REQ-013): the components in their layers, what depends on
/// what, the dependencies against the rule in red with their count, and the places that break it.
struct AuditArchitectureView: View {
    @Environment(\.palette) private var palette
    @ObservedObject var host: AuditHost
    let run: AuditRun
    let show: (AuditProblem) -> Void
    let seeRule: (AuditRule) -> Void
    let seeComponent: (String) -> Void
    /// Opens the plan, where the batches are looked through and fixed.
    let openPlan: () -> Void

    private static let perBand = 7
    private static let allowedDrawn = 36
    private static let bandHeight: CGFloat = 78
    private static let nodeSize = CGSize(width: 116, height: 36)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if run.rulesProblem != nil || run.layers == nil { AuditLayersView(host: host, run: run) }
            if let architecture = run.architecture, !architecture.nodes.isEmpty {
                columns(architecture)
            } else {
                AuditPanel(title: "Architecture") {
                    Text("The components of this project are not known yet. Check everything now works them out.")
                        .uiFont(size: 12).foregroundColor(palette.text)
                }
            }
        }
    }

    private func columns(_ architecture: AuditArchitecture) -> some View {
        HStack(alignment: .top, spacing: 14) {
            diagramPanel(architecture)
            VStack(spacing: 14) {
                facts(architecture)
                violations
            }
            .frame(width: 320)
        }
    }

    private func diagramPanel(_ architecture: AuditArchitecture) -> some View {
        AuditPanel(title: architecture.layers.isEmpty ? "Components and what depends on what" : "Layers and what depends on what") {
            diagram(architecture)
            HStack(spacing: 14) {
                key(palette.textDim, "allowed dependency")
                if !architecture.layers.isEmpty { key(palette.red, "against the rule, with the number of places") }
                Spacer()
                Text(architecture.layers.isEmpty ? "The largest components and their \(Self.allowedDrawn) strongest dependencies are drawn."
                     : "The largest components of each layer are drawn, with the strongest dependencies. An inner layer is lower; "
                       + "a dependency may only point down.")
                    .uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
    }

    private func key(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1).fill(color).frame(width: 14, height: 3)
            Text(text).uiFont(size: 11).foregroundColor(palette.textDim)
        }
    }

    // MARK: The diagram

    /// The bands top to bottom (outer layers first) with the nodes drawn in each.
    private func bands(_ architecture: AuditArchitecture) -> [(name: String, nodes: [AuditArchitecture.Node], hidden: Int)] {
        // A node that takes part in a dependency against the rule is always drawn.
        let marked = Set(architecture.edges.filter { $0.forbidden > 0 }.flatMap { [$0.from, $0.to] })
        func chosen(_ nodes: [AuditArchitecture.Node]) -> ([AuditArchitecture.Node], Int) {
            let ordered = nodes.sorted { (marked.contains($0.id) ? 0 : 1, -$0.lines, $0.id) < (marked.contains($1.id) ? 0 : 1, -$1.lines, $1.id) }
            return (Array(ordered.prefix(Self.perBand)), max(0, ordered.count - Self.perBand))
        }
        guard !architecture.layers.isEmpty else {
            // No layers declared: the components in rows, the largest first.
            let ordered = architecture.nodes.sorted { ($1.lines, $0.id) < ($0.lines, $1.id) }
            let rows = stride(from: 0, to: min(ordered.count, Self.perBand * 3), by: Self.perBand).map { Array(ordered[$0..<min($0 + Self.perBand, ordered.count)]) }
            return rows.enumerated().map { index, row in
                (index == 0 ? "Not layered" : "", row, index == rows.count - 1 ? max(0, ordered.count - Self.perBand * 3) : 0)
            }
        }
        var result: [(String, [AuditArchitecture.Node], Int)] = architecture.layers.reversed().map { layer in
            let (nodes, hidden) = chosen(architecture.nodes.filter { $0.layer == layer })
            return (layer, nodes, hidden)
        }
        let loose = architecture.nodes.filter { $0.layer == nil }
        if !loose.isEmpty {
            let (nodes, hidden) = chosen(loose)
            result.append(("No layer", nodes, hidden))
        }
        return result
    }

    private func diagram(_ architecture: AuditArchitecture) -> some View {
        let bands = bands(architecture)
        return GeometryReader { area in
            let positions = positions(bands, width: area.size.width)
            ZStack(alignment: .topLeading) {
                ForEach(Array(bands.enumerated()), id: \.offset) { index, band in
                    bandStrip(band, at: index, width: area.size.width)
                }
                edgeCanvas(architecture, positions: positions)
                ForEach(bands.flatMap(\.nodes)) { node in
                    nodeButton(node, in: architecture, at: positions[node.id])
                }
            }
        }
        .frame(height: CGFloat(bands.count) * Self.bandHeight)
    }

    /// The background of one band with its name.
    @ViewBuilder
    private func bandStrip(_ band: (name: String, nodes: [AuditArchitecture.Node], hidden: Int), at index: Int, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 7).fill(palette.bgInput.opacity(0.55))
            .frame(width: width, height: Self.bandHeight - 10)
            .offset(y: CGFloat(index) * Self.bandHeight)
        VStack(alignment: .leading, spacing: 2) {
            Text(band.name.uppercased()).uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim)
            if band.hidden > 0 { Text("+\(band.hidden) smaller").uiFont(size: 10).foregroundColor(palette.textDim) }
        }
        .offset(x: 10, y: CGFloat(index) * Self.bandHeight + 8)
    }

    private func edgeCanvas(_ architecture: AuditArchitecture, positions: [String: CGPoint]) -> some View {
        Canvas { context, _ in
            for edge in drawn(architecture.edges, among: positions).reversed() {
                guard let from = positions[edge.from], let to = positions[edge.to] else { continue }
                draw(edge, from: from, to: to, in: &context)
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func nodeButton(_ node: AuditArchitecture.Node, in architecture: AuditArchitecture, at center: CGPoint?) -> some View {
        if let center {
            let broken = architecture.edges.contains { $0.forbidden > 0 && $0.from == node.id }
            Button { seeComponent(node.component) } label: {
                Text(node.name).uiFont(size: 11.5, weight: .medium).foregroundColor(palette.textBright).lineLimit(1)
                    .padding(.horizontal, 6).frame(width: Self.nodeSize.width, height: Self.nodeSize.height)
                    .background(broken ? palette.red.opacity(0.22) : palette.bgSidebar)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(broken ? palette.red : palette.border, lineWidth: 1))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain).help("\(node.name): \(node.lines.formatted()) lines\(node.layer.map { ", layer \($0)" } ?? "")")
            .position(center)
        }
    }

    /// Every dependency against the rule, and of the allowed ones the strongest: a line for each pair of components is a
    /// grey cloud that says nothing.
    private func drawn(_ edges: [AuditArchitecture.Edge], among positions: [String: CGPoint]) -> [AuditArchitecture.Edge] {
        let visible = edges.filter { positions[$0.from] != nil && positions[$0.to] != nil }
        let allowed = visible.filter { $0.forbidden == 0 }.sorted { ($1.count, $0.id) < ($0.count, $1.id) }
        return visible.filter { $0.forbidden > 0 } + allowed.prefix(Self.allowedDrawn)
    }

    private func positions(_ bands: [(name: String, nodes: [AuditArchitecture.Node], hidden: Int)], width: CGFloat) -> [String: CGPoint] {
        var result: [String: CGPoint] = [:]
        let left: CGFloat = 112
        for (row, band) in bands.enumerated() {
            let space = max(1, width - left - 8)
            let step = space / CGFloat(max(1, band.nodes.count))
            for (column, node) in band.nodes.enumerated() {
                result[node.id] = CGPoint(x: left + step * (CGFloat(column) + 0.5), y: CGFloat(row) * Self.bandHeight + (Self.bandHeight - 10) / 2)
            }
        }
        return result
    }

    private func draw(_ edge: AuditArchitecture.Edge, from: CGPoint, to: CGPoint, in context: inout GraphicsContext) {
        let route = EdgeRoute(from: from, to: to, halfNode: Self.nodeSize.height / 2)
        var path = Path()
        path.move(to: route.start)
        path.addCurve(to: route.end, control1: CGPoint(x: route.start.x, y: route.middle), control2: CGPoint(x: route.end.x, y: route.middle))
        let color = edge.forbidden > 0 ? palette.red : palette.textDim.opacity(0.45)
        context.stroke(path, with: .color(color), lineWidth: edge.forbidden > 0 ? 2 : 1)
        context.fill(arrowhead(for: route), with: .color(color))
        if edge.forbidden > 0 {
            context.draw(Text("\(edge.forbidden)").font(.system(size: 11, weight: .bold)).foregroundColor(palette.red),
                         at: CGPoint(x: route.start.x + 12, y: route.start.y + route.countOffset))
        }
    }

    /// The arrowhead points along the last stretch of the curve, which is vertical.
    private func arrowhead(for route: EdgeRoute) -> Path {
        let tip = route.end
        let direction = route.arrowDirection
        var head = Path()
        head.move(to: tip)
        head.addLine(to: CGPoint(x: tip.x - 4, y: tip.y - 7 * direction))
        head.addLine(to: CGPoint(x: tip.x + 4, y: tip.y - 7 * direction))
        head.closeSubpath()
        return head
    }

    // MARK: The numbers beside it

    private func facts(_ architecture: AuditArchitecture) -> some View {
        AuditPanel(title: "Clean architecture") {
            if let conformance = architecture.conformance {
                Text("\(conformance) %").uiFont(size: 28, weight: .semibold).foregroundColor(palette.textBright).monospacedDigit()
                Text("of \(architecture.dependencies.formatted()) dependencies between components follow the rule.")
                    .uiFont(size: 12).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Not judged").uiFont(size: 20, weight: .semibold).foregroundColor(palette.textBright)
                Text(architecture.layers.isEmpty ? "The project declares no layers, so no dependency is against a rule yet."
                     : "No component depends on another yet.")
                    .uiFont(size: 12).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
            if let check = run.layers {
                fact("Inner layer depends on outer", check.violations.filter { $0.rule == .outward }.count, .dependsOutward)
                fact("Pure layer uses a framework", check.violations.filter { $0.rule == .pure }.count, .pureLayer)
                fact("Cycles between layers", check.cycles.count, .layerCycle)
                HStack {
                    Text("Files in no layer").uiFont(size: 12).foregroundColor(palette.text)
                    Spacer()
                    Text(check.unassigned.count.formatted()).uiFont(size: 12, weight: .medium)
                        .foregroundColor(check.unassigned.isEmpty ? palette.green : palette.yellow).monospacedDigit()
                }
                if !check.notCovered.isEmpty {
                    Text("Not checked, their imports are not resolved: \(check.notCovered.joined(separator: ", ")).")
                        .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                }
                Button("Edit layers…") { host.editRules() }.controlSize(.small).disabled(host.isBusy)
            }
        }
    }

    private func fact(_ title: String, _ count: Int, _ rule: AuditRule) -> some View {
        HStack {
            Text(title).uiFont(size: 12).foregroundColor(palette.text)
            Spacer()
            Button(count.formatted()) { seeRule(rule) }.buttonStyle(.plain).uiFont(size: 12, weight: .medium)
                .foregroundColor(count == 0 ? palette.green : palette.red).monospacedDigit().disabled(count == 0)
        }
    }

    @ViewBuilder
    private var violations: some View {
        let broken = host.problems.filter { $0.group == .architecture }
        if !broken.isEmpty {
            AuditPanel(title: "Against the rule · \(broken.count.formatted())") {
                ForEach(broken.prefix(8)) { problem in
                    violationRow(problem)
                }
                violationActions(broken)
            }
        }
    }

    private func violationRow(_ problem: AuditProblem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(problem.detail).uiFont(size: 12).foregroundColor(palette.textBright).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if !problem.path.isEmpty {
                Button { show(problem) } label: {
                    Text(problem.place).uiFont(size: 11, design: .monospaced).foregroundColor(palette.accent).lineLimit(1).truncationMode(.middle)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func violationActions(_ broken: [AuditProblem]) -> some View {
        HStack(spacing: 8) {
            if broken.count > 8 { Button("See all") { seeRule(.dependsOutward) }.controlSize(.small) }
            Button("Fix all \(broken.count.formatted())…") {
                host.addToPlan(Set(broken.map(\.key)))
                openPlan()
            }
            .controlSize(.small).help("Groups them into batches and opens the plan, where you look through them and start the fix")
        }
    }
}

/// How the line of one dependency runs: from the edge of one node to the edge of another, below them when they share a row.
private struct EdgeRoute {
    let start, end: CGPoint
    /// The height of both control points of the curve.
    let middle: CGFloat
    /// 1 when the line arrives going down, -1 when it arrives going up.
    let arrowDirection: CGFloat
    /// Where the number of places sits, below or above the start.
    let countOffset: CGFloat

    init(from: CGPoint, to: CGPoint, halfNode half: CGFloat) {
        let down = to.y > from.y
        let sameRow = abs(to.y - from.y) < 1
        start = sameRow ? CGPoint(x: from.x, y: from.y + half) : CGPoint(x: from.x, y: from.y + (down ? half : -half))
        end = sameRow ? CGPoint(x: to.x, y: to.y + half) : CGPoint(x: to.x, y: to.y + (down ? -half : half))
        middle = sameRow ? from.y + half + 14 : (start.y + end.y) / 2
        arrowDirection = sameRow ? -1 : (down ? 1 : -1)
        countOffset = sameRow ? 8 : (down ? 9 : -9)
    }
}
