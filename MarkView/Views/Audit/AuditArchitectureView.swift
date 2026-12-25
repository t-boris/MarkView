import AppKit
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
    let openSource: (String, Int?) -> Void
    /// Opens the plan, where the batches are looked through and fixed.
    let openPlan: () -> Void

    /// What is picked in the picture: a component of a layer, or one dependency against the rule.
    private enum Pick: Equatable {
        case node(String), edge(String)
    }

    /// What stands over the screen for the layers: the choice of a mode, or their editor, with a proposal or without.
    private enum LayersSheet: Identifiable {
        case choose, edit
        case review(AuditHost.LayersReview)

        var id: String {
            switch self {
            case .choose: return "choose"
            case .edit: return "edit"
            case .review(let review): return review.id.uuidString
            }
        }
    }

    @State private var picked: Pick?
    @State private var placesPage = 0
    @State private var opened: LayersSheet?
    private static let placesShown = 8
    private static let perBand = 7
    private static let allowedDrawn = 36
    private static let bandHeight: CGFloat = 78
    private static let nodeSize = CGSize(width: 116, height: 36)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if run.layers == nil { AuditLayersView(host: host, run: run, define: defineLayers) { opened = .edit } }
            if let architecture = run.architecture, !architecture.nodes.isEmpty {
                columns(architecture)
                moduleList(architecture)
            } else {
                AuditPanel(title: "Architecture") {
                    Text("The components of this project are not known yet. Check everything now works them out.")
                        .uiFont(size: 12).foregroundColor(palette.text)
                }
            }
        }
        .sheet(item: layersSheet, content: sheet)
        .onChange(of: picked) { _ in placesPage = 0 }
        .onAppear { host.followLayersFile() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in host.followLayersFile() }
    }

    // MARK: Defining the layers

    /// A proposal that arrived opens by itself; closing it lets it go.
    private var layersSheet: Binding<LayersSheet?> {
        Binding(get: { host.layersReview.map(LayersSheet.review) ?? opened },
                set: { sheet in
                    opened = sheet
                    if sheet == nil { host.closeLayersReview() }
                })
    }

    @ViewBuilder
    private func sheet(_ sheet: LayersSheet) -> some View {
        let close = { layersSheet.wrappedValue = nil }
        switch sheet {
        case .choose:
            AuditLayersChooser(reader: host.layersReader, choose: { mode in
                close()
                host.defineLayers(mode)
            }, close: close)
        case .edit: AuditLayersEditor(host: host, run: run, review: nil, close: close)
        case .review(let review): AuditLayersEditor(host: host, run: run, review: review, close: close)
        }
    }

    /// The assistant starts at once on a project without layers; one that has layers asks for the mode first.
    private func defineLayers(_ mode: AuditHost.LayersMode?) {
        if mode == nil, host.savedLayers != nil { opened = .choose } else { host.defineLayers(mode) }
    }

    /// The graph has a drawing limit. Every module and its exact files remain reachable here.
    private func moduleList(_ architecture: AuditArchitecture) -> some View {
        let groups = Dictionary(grouping: architecture.nodes) { $0.layer ?? "" }
        let names = Array(architecture.layers.reversed()) + (groups[""] == nil ? [] : [""])
        return AuditPanel(title: "Modules by layer") {
            ForEach(names, id: \.self) { name in
                let nodes = groups[name] ?? []
                DisclosureGroup("\(name.isEmpty ? "No layer" : name) · \(nodes.count.formatted())") {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(nodes) { node in
                            let paths = node.paths ?? []
                            DisclosureGroup {
                                LazyVStack(alignment: .leading) {
                                    ForEach(paths, id: \.self) { path in
                                        Button(path) { openSource(path, nil) }.buttonStyle(.plain).foregroundColor(palette.accent)
                                    }
                                }
                            } label: {
                                Button("\(node.name) · \(paths.count.formatted()) files") { picked = .node(node.id) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func columns(_ architecture: AuditArchitecture) -> some View {
        HStack(alignment: .top, spacing: 14) {
            diagramPanel(architecture)
            VStack(spacing: 14) {
                facts(architecture)
                componentEvidence(architecture)
                violations(architecture)
            }
            .frame(width: 320)
        }
    }

    @ViewBuilder
    private func componentEvidence(_ architecture: AuditArchitecture) -> some View {
        if case .node(let id) = picked, let node = architecture.nodes.first(where: { $0.id == id }) {
            let evidence = Array(host.components.evidence(of: node.component).prefix(Self.placesShown))
            AuditPanel(title: "\(node.name) · source evidence") {
                if evidence.isEmpty {
                    Text("The index did not find a supported component boundary for these files.")
                        .uiFont(size: 12).foregroundColor(palette.text)
                }
                ForEach(evidence, id: \.self) { site in
                    Button("\(site.filePath):\(site.line)") { openSource(site.filePath, site.line) }
                        .buttonStyle(.plain).uiFont(size: 11).foregroundColor(palette.accent)
                        .help("Open source at line \(site.line)")
                }
            }
        }
    }

    private func diagramPanel(_ architecture: AuditArchitecture) -> some View {
        AuditPanel(title: architecture.layers.isEmpty ? "Components and what depends on what" : "Layers and what depends on what") {
            diagram(architecture)
            HStack(spacing: 14) {
                key(palette.textDim, architecture.layers.isEmpty ? "dependency" : "allowed dependency")
                if !architecture.layers.isEmpty { key(palette.red, "against the rule, with the number of places") }
                Spacer()
                Text(architecture.layers.isEmpty ? "The largest components and their \(Self.allowedDrawn) strongest dependencies are drawn."
                     : "An inner layer is lower; a dependency may only point down. Click a component or a red line to see its "
                       + "places and fix them.")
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
                ForEach(architecture.edges.filter { $0.forbidden > 0 }) { edge in
                    countButton(edge, in: architecture, positions: positions)
                }
            }
            // A click on a red line picks that dependency; a click on nothing clears the choice. The components are
            // buttons and take their own clicks first.
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture(coordinateSpace: .local).onEnded { tap in
                picked = edge(at: tap.location, in: architecture, positions: positions).map(Pick.edge)
            })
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
        let chosen = pickedEdges(architecture)
        return Canvas { context, _ in
            for edge in drawn(architecture.edges, among: positions).reversed() {
                guard let from = positions[edge.from], let to = positions[edge.to] else { continue }
                // With something picked, the rest of the picture steps back.
                let weight: CGFloat = chosen == nil ? 1 : (chosen?.contains(edge.id) == true ? 1.6 : 0.2)
                draw(edge, from: from, to: to, weight: weight, in: &context)
            }
        }
        .allowsHitTesting(false)
    }

    /// The number of places on a line against the rule: the handle to pick that line by.
    @ViewBuilder
    private func countButton(_ edge: AuditArchitecture.Edge, in architecture: AuditArchitecture, positions: [String: CGPoint]) -> some View {
        if let from = positions[edge.from], let to = positions[edge.to] {
            let chosen = pickedEdges(architecture)
            let names = "\(architecture.nodes.first { $0.id == edge.from }?.name ?? "") → \(architecture.nodes.first { $0.id == edge.to }?.name ?? "")"
            Button { picked = picked == .edge(edge.id) ? nil : .edge(edge.id) } label: {
                Text("\(edge.forbidden)").uiFont(size: 10.5, weight: .bold).foregroundColor(palette.red).monospacedDigit()
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(palette.bg.opacity(0.9))
                    .overlay(Capsule().stroke(picked == .edge(edge.id) ? palette.accent : palette.red.opacity(0.6), lineWidth: 1))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .opacity(chosen == nil || chosen?.contains(edge.id) == true ? 1 : 0.25)
            .accessibilityLabel("\(names), \(edge.forbidden) against the rule")
            .help("\(names): \(edge.forbidden) \(edge.forbidden == 1 ? "place" : "places") against the rule. Click to see them.")
            .position(EdgeRoute(from: from, to: to, halfNode: Self.nodeSize.height / 2).point(at: 0.3))
        }
    }

    /// The dependencies against the rule that the pick stands for, or nil while nothing is picked.
    private func pickedEdges(_ architecture: AuditArchitecture) -> Set<String>? {
        switch picked {
        case nil: return nil
        case .edge(let id): return [id]
        case .node(let id): return Set(architecture.edges.filter { $0.forbidden > 0 && ($0.from == id || $0.to == id) }.map(\.id))
        }
    }

    /// The dependency against the rule whose line passes closest to a click, within reach of the pointer.
    private func edge(at point: CGPoint, in architecture: AuditArchitecture, positions: [String: CGPoint]) -> String? {
        var best: (id: String, distance: CGFloat)?
        for edge in architecture.edges where edge.forbidden > 0 {
            guard let from = positions[edge.from], let to = positions[edge.to] else { continue }
            let distance = EdgeRoute(from: from, to: to, halfNode: Self.nodeSize.height / 2).distance(to: point)
            if distance < 9, distance < (best?.distance ?? .infinity) { best = (edge.id, distance) }
        }
        return best?.id
    }

    @ViewBuilder
    private func nodeButton(_ node: AuditArchitecture.Node, in architecture: AuditArchitecture, at center: CGPoint?) -> some View {
        if let center {
            let broken = architecture.edges.contains { $0.forbidden > 0 && $0.from == node.id }
            let isPicked = picked == .node(node.id)
            Button { picked = isPicked ? nil : .node(node.id) } label: {
                Text(node.name).uiFont(size: 11.5, weight: .medium).foregroundColor(palette.textBright).lineLimit(1)
                    .padding(.horizontal, 6).frame(width: Self.nodeSize.width, height: Self.nodeSize.height)
                    .background(broken ? palette.red.opacity(0.22) : palette.bgSidebar)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(isPicked ? palette.accent : (broken ? palette.red : palette.border), lineWidth: isPicked ? 2 : 1))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help("\(node.name): \(node.lines.formatted()) lines\(node.layer.map { ", layer \($0)" } ?? ""). Click to see its places against the rule.")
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

    /// `weight` is 1 for the picture at rest, above it for a picked line and below it for the lines beside a pick.
    private func draw(_ edge: AuditArchitecture.Edge, from: CGPoint, to: CGPoint, weight: CGFloat, in context: inout GraphicsContext) {
        let route = EdgeRoute(from: from, to: to, halfNode: Self.nodeSize.height / 2)
        var path = Path()
        path.move(to: route.start)
        path.addCurve(to: route.end, control1: route.control1, control2: route.control2)
        let color = (edge.forbidden > 0 ? palette.red : palette.textDim.opacity(0.45)).opacity(min(1, weight))
        context.stroke(path, with: .color(color), lineWidth: (edge.forbidden > 0 ? 2 : 1) * max(1, weight))
        context.fill(arrowhead(for: route), with: .color(color))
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
            if let conformance = host.settings.conformance(of: run) {
                Text("\(conformance) %").uiFont(size: 28, weight: .semibold).foregroundColor(palette.textBright).monospacedDigit()
                Text("of \(architecture.dependencies.formatted()) dependencies between components follow the rule.")
                    .uiFont(size: 12).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                if let coverage = run.layers?.coverage, !coverage.isComplete {
                    Text("Checked on \(coverage.text). The rest is in no layer, or in a language whose links are not read.")
                        .uiFont(size: 12).foregroundColor(palette.orange).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Not judged").uiFont(size: 20, weight: .semibold).foregroundColor(palette.textBright)
                Text(notJudged(architecture))
                    .uiFont(size: 12).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
            }
            if let check = run.layers {
                fact("Inner layer depends on outer", check.violations.filter { $0.rule == .outward }.count, .dependsOutward)
                fact("Pure layer uses a framework", check.violations.filter { $0.rule == .pure }.count, .pureLayer)
                fact("Cycles between layers", check.cycles.count, .layerCycle)
                pairs(check)
                unplaced("Files in no layer", check.unassigned.count)
                unplaced("Components in no layer", architecture.nodes.filter { $0.layer == nil }.count)
                if !check.notCovered.isEmpty {
                    Text("Not checked, their links are not read: \(check.notCovered.joined(separator: ", ")).")
                        .uiFont(size: 11).foregroundColor(palette.textDim).fixedSize(horizontal: false, vertical: true)
                }
                AuditLayersAgainView(host: host, define: defineLayers) { opened = .edit }
            }
        }
    }

    /// Why there is no percentage.
    private func notJudged(_ architecture: AuditArchitecture) -> String {
        if architecture.isDraft == true { return "Proposed by X-Ray Code. Accept the layers to check dependencies." }
        if architecture.layers.isEmpty { return "The project declares no layers, so no dependency is against a rule yet." }
        if !host.settings.isOn(.dependsOutward) { return "The rule \"\(AuditRule.dependsOutward.title)\" is turned off for this project (Rules)." }
        return "No component depends on another yet."
    }

    /// The places against the rule for each pair of layers, most first (REQ-004).
    @ViewBuilder
    private func pairs(_ check: AuditLayerCheck) -> some View {
        let pairs = check.pairs
        if !pairs.isEmpty {
            Text("BY LAYERS").uiFont(size: 10, weight: .semibold).foregroundColor(palette.textDim).padding(.top, 4)
            ForEach(pairs.prefix(Self.pairsShown), id: \.layers) { pair in
                HStack {
                    Text(pair.layers).uiFont(size: 12).foregroundColor(palette.text).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(pair.count.formatted()).uiFont(size: 12, weight: .medium).foregroundColor(palette.red).monospacedDigit()
                }
            }
            if pairs.count > Self.pairsShown {
                Text("and \((pairs.count - Self.pairsShown).formatted()) more pairs").uiFont(size: 11).foregroundColor(palette.textDim)
            }
        }
    }

    /// At most this many pairs of layers are listed.
    private static let pairsShown = 12

    private func unplaced(_ title: String, _ count: Int) -> some View {
        HStack {
            Text(title).uiFont(size: 12).foregroundColor(palette.text)
            Spacer()
            Text(count.formatted()).uiFont(size: 12, weight: .medium).foregroundColor(count == 0 ? palette.green : palette.yellow).monospacedDigit()
        }
    }

    /// The count of one rule; a rule that is turned off has no row.
    @ViewBuilder
    private func fact(_ title: String, _ count: Int, _ rule: AuditRule) -> some View {
        if host.settings.isOn(rule) { factRow(title, count, rule) }
    }

    private func factRow(_ title: String, _ count: Int, _ rule: AuditRule) -> some View {
        HStack {
            Text(title).uiFont(size: 12).foregroundColor(palette.text)
            Spacer()
            Button(count.formatted()) { seeRule(rule) }.buttonStyle(.plain).uiFont(size: 12, weight: .medium)
                .foregroundColor(count == 0 ? palette.green : palette.red).monospacedDigit().disabled(count == 0)
        }
    }

    /// The places against the rule: all of them, or those of the component or the line picked in the picture.
    @ViewBuilder
    private func violations(_ architecture: AuditArchitecture) -> some View {
        let all = host.problems.filter { $0.group == .architecture }
        let chosen = pickedEdges(architecture)
        let broken = chosen.map { places(of: $0, among: all) } ?? all
        if !all.isEmpty {
            AuditPanel(title: "\(pickTitle(architecture) ?? "Against the rule") · \(broken.count.formatted())") {
                // The actions stay above the list, where a long list cannot push them out of sight.
                violationActions(broken)
                if broken.isEmpty { Text("Nothing here is against the rule.").uiFont(size: 12).foregroundColor(palette.text) }
                ForEach(AuditPager.rows(of: broken, page: placesPage, size: Self.placesShown)) { problem in
                    violationRow(problem)
                }
                AuditPager(count: broken.count, page: $placesPage, size: Self.placesShown)
                if case .node(let id) = picked, let node = architecture.nodes.first(where: { $0.id == id }) {
                    Button("Every problem of \(node.name)") { seeComponent(node.component) }.controlSize(.small)
                        .help("Opens Problems with this component chosen: not only the architecture")
                }
            }
        }
    }

    private func places(of edges: Set<String>, among problems: [AuditProblem]) -> [AuditProblem] {
        guard let check = run.layers else { return [] }
        let edgeOf = AuditArchitecture.edges(of: check, components: host.components)
        return problems.filter { problem in edgeOf["\(problem.path)|\(problem.symbol)"].map(edges.contains) == true }
    }

    /// What is picked, in words: "Cart → Price" for a line, "Cart in Domain" for a component.
    private func pickTitle(_ architecture: AuditArchitecture) -> String? {
        func name(_ id: String) -> String { architecture.nodes.first { $0.id == id }?.name ?? id }
        switch picked {
        case nil: return nil
        case .node(let id): return name(id) + (architecture.nodes.first { $0.id == id }?.layer.map { " in \($0)" } ?? "")
        case .edge(let id):
            guard let edge = architecture.edges.first(where: { $0.id == id }) else { return nil }
            return "\(name(edge.from)) → \(name(edge.to))"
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
            Button(picked == nil ? "Fix all \(broken.count.formatted())…" : "Fix these \(broken.count.formatted())…") {
                host.addToPlan(Set(broken.map(\.key)))
                openPlan()
            }
            .controlSize(.small).disabled(broken.isEmpty)
            .help("Groups them into batches and opens the plan, where you look through them and start the fix")
            if picked == nil {
                Button("See all") { seeRule(.dependsOutward) }.controlSize(.small)
            } else {
                Button("Clear") { picked = nil }.controlSize(.small).help("Show every place against the rule again")
            }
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

    var control1: CGPoint { CGPoint(x: start.x, y: middle) }
    var control2: CGPoint { CGPoint(x: end.x, y: middle) }

    /// The point of the curve at `t`, 0 at its start and 1 at its end.
    func point(at t: CGFloat) -> CGPoint {
        let u = 1 - t
        let first = u * u * u, second = 3 * u * u * t, third = 3 * u * t * t, last = t * t * t
        return CGPoint(x: first * start.x + second * control1.x + third * control2.x + last * end.x,
                       y: first * start.y + second * control1.y + third * control2.y + last * end.y)
    }

    /// How far a point is from the curve, measured at steps along it.
    func distance(to point: CGPoint) -> CGFloat {
        (0...32).map { step -> CGFloat in
            let on = self.point(at: CGFloat(step) / 32)
            return hypot(on.x - point.x, on.y - point.y)
        }
        .min() ?? .infinity
    }

    init(from: CGPoint, to: CGPoint, halfNode half: CGFloat) {
        let down = to.y > from.y
        let sameRow = abs(to.y - from.y) < 1
        start = sameRow ? CGPoint(x: from.x, y: from.y + half) : CGPoint(x: from.x, y: from.y + (down ? half : -half))
        end = sameRow ? CGPoint(x: to.x, y: to.y + half) : CGPoint(x: to.x, y: to.y + (down ? -half : half))
        middle = sameRow ? from.y + half + 14 : (start.y + end.y) / 2
        arrowDirection = sameRow ? -1 : (down ? 1 : -1)
    }
}
