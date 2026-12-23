import SwiftUI

// The diagram of the transitions editor: its legend, the states that can be clicked and dragged, and the drawing of lanes,
// arrows and names on the canvas.

extension WorkflowTransitionsEditor {
    var legend: some View {
        let used = Self.kindOrder.filter { kind in rules.contains { $0.kind == kind } }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(used, id: \.self) { kind in legendEntry(kind) }
        }
    }

    private func legendEntry(_ kind: TransitionKind) -> some View {
        HStack(spacing: 4) {
            Capsule().fill(kindColor(kind)).frame(width: 14, height: 3)
            Text(kind.editorTitle).uiFont(size: 10).foregroundColor(palette.textDim)
        }
    }

    var diagramView: some View {
        let width = available > 0 ? available : 760
        // The diagram grows with the tab, and is cut down to fit a narrow one: every length, text size and line width follows the zoom.
        let zoom = WorkflowDiagram.zoom(statuses: statuses, rules: rules, available: width)
        let diagram = WorkflowDiagram(statuses: statuses, rules: rules, width: width, metrics: WorkflowDiagram.Metrics(zoom: zoom))
        // What the pointer is over lights up as a selection does, so the path of a transition can be followed without a click.
        let focus = hover ?? selection
        // The drawing is an overlay of an empty box that takes the width it is given: its own width must not ask the tab for more
        // room than the window has (the tab could then never be narrower than the diagram).
        return Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: diagram.size.height)
            .overlay(alignment: .topLeading) { drawing(diagram, focus: focus) }
    }

    private func drawing(_ diagram: WorkflowDiagram, focus: Selection?) -> some View {
        let involved = involvedStates(focus)
        return ZStack(alignment: .topLeading) {
            canvas(diagram, focus: focus)
            ForEach(diagram.nodes) { node in
                nodeView(node, involved: involved.contains(node.id), focused: focus == .state(node.id), diagram: diagram)
            }
        }
        .frame(width: diagram.size.width, height: diagram.size.height, alignment: .topLeading)
        .coordinateSpace(name: Self.space)
        .onContinuousHover { phase in updateHover(phase, in: diagram) }
    }

    private func canvas(_ diagram: WorkflowDiagram, focus: Selection?) -> some View {
        Canvas { context, _ in draw(&context, diagram, focus: focus) }
            .frame(width: diagram.size.width, height: diagram.size.height)
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in selectArrow(at: tap.location, in: diagram) })
    }

    private func selectArrow(at location: CGPoint, in diagram: WorkflowDiagram) {
        if let rule = diagram.rule(near: location, tolerance: 7 * diagram.metrics.zoom) { selection = .rule(rule) } else { selection = nil }
    }

    private func updateHover(_ phase: HoverPhase, in diagram: WorkflowDiagram) {
        var next: Selection?
        if case .active(let point) = phase {
            if let node = diagram.node(at: point) { next = .state(node.id) }
            else if let rule = diagram.rule(near: point, tolerance: 7 * diagram.metrics.zoom) { next = .rule(rule) }
        }
        if hover != next { hover = next }
    }

    /// The states the focused transition starts from and ends at.
    private func involvedStates(_ focus: Selection?) -> Set<String> {
        guard case .rule(let index)? = focus, rules.indices.contains(index) else { return [] }
        return rules[index].from.union([rules[index].to])
    }

    private func nodeView(_ node: WorkflowDiagram.Node, involved: Bool, focused: Bool, diagram: WorkflowDiagram) -> some View {
        let zoom = diagram.metrics.zoom
        let color = roleColor(node.role)
        let lit = selection == .state(node.id) || isPullTarget(node, in: diagram)
        return Text(node.title).uiFont(size: 11.5 * zoom, weight: .medium).lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, 8 * zoom)
            .frame(width: node.frame.width, height: node.frame.height)
            .background(RoundedRectangle(cornerRadius: 6 * zoom).fill(color.opacity(0.18)))
            .background(RoundedRectangle(cornerRadius: 6 * zoom).fill(palette.bg))
            .overlay(nodeBorder(color, lit: lit, emphasized: focused || involved, zoom: zoom))
            .contentShape(Rectangle())
            .onTapGesture { selection = .state(node.id) }
            .gesture(pullGesture(from: node, in: diagram))
            .help(node.id)
            .accessibilityLabel(Text(node.title))
            .offset(x: node.frame.minX, y: node.frame.minY)
    }

    /// The arrow being dragged from another state ends on this one.
    private func isPullTarget(_ node: WorkflowDiagram.Node, in diagram: WorkflowDiagram) -> Bool {
        pull.flatMap { diagram.node(at: $0.at) }?.id == node.id && pull?.from != node.id
    }

    private func nodeBorder(_ color: Color, lit: Bool, emphasized: Bool, zoom: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6 * zoom).stroke(lit ? palette.accent : (emphasized ? color : color.opacity(0.55)),
                                                        lineWidth: (lit ? 2 : (emphasized ? 1.6 : 1)) * max(1, zoom))
    }

    private func pullGesture(from node: WorkflowDiagram.Node, in diagram: WorkflowDiagram) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.space))
            .onChanged { pull = Pull(from: node.id, at: $0.location) }
            .onEnded { value in connect(node.id, droppedAt: value.location, in: diagram) }
    }

    private func connect(_ source: String, droppedAt location: CGPoint, in diagram: WorkflowDiagram) {
        pull = nil
        guard let end = diagram.node(at: location), end.id != source else { return }
        var all = rules
        if let index = WorkflowDiagram.connect(source, end.id, statuses: statuses, rules: &all) {
            setRules(all)
            selection = .rule(index)
        }
    }

    // MARK: Drawing

    private func draw(_ context: inout GraphicsContext, _ diagram: WorkflowDiagram, focus: Selection?) {
        let zoom = diagram.metrics.zoom
        for lane in diagram.lanes { drawLane(&context, lane, metrics: diagram.metrics) }
        // Focusing a state lights the arrows into and out of it; focusing an arrow lights that one. The lit ones are drawn last, over the others.
        let lit = litRules(focus)
        for arrow in diagram.arrows.sorted(by: { (lit.contains($0.rule) ? 1 : 0) < (lit.contains($1.rule) ? 1 : 0) }) {
            drawArrow(&context, arrow, zoom: zoom, selected: lit.contains(arrow.rule), dimmed: !lit.isEmpty && !lit.contains(arrow.rule))
        }
        // The names last, over every line, each where the layout put it (BUG-116). The name of the step and who moves it
        // ("Completion · automatic") is the one the story gives (BUG-115).
        for label in diagram.labels { drawName(&context, label, lit: lit, zoom: zoom) }
        drawPull(&context, diagram)
    }

    private func litRules(_ focus: Selection?) -> Set<Int> {
        switch focus {
        case .rule(let index)?: return [index]
        case .state(let id)?: return Set(rules.indices.filter { rules[$0].to == id || rules[$0].from.contains(id) })
        case nil: return []
        }
    }

    private func drawLane(_ context: inout GraphicsContext, _ lane: WorkflowDiagram.Lane, metrics: WorkflowDiagram.Metrics) {
        let zoom = metrics.zoom
        let frame = Path(roundedRect: lane.frame, cornerRadius: 8 * zoom)
        context.fill(frame, with: .color(palette.bgInput.opacity(0.55)))
        context.stroke(frame, with: .color(palette.border), lineWidth: 1)
        context.draw(Text(WorkflowDiagram.laneTitle(lane.role, statuses: statuses, rules: rules)).font(.system(size: 11.5 * zoom, weight: .semibold)).foregroundColor(roleColor(lane.role)),
                     at: CGPoint(x: lane.frame.minX + 12 * zoom, y: 15 * zoom), anchor: .leading)
        if let bar = lane.bar { drawEntryBar(&context, bar, of: lane, metrics: metrics) }
    }

    private func drawEntryBar(_ context: inout GraphicsContext, _ bar: ClosedRange<CGFloat>, of lane: WorkflowDiagram.Lane,
                              metrics: WorkflowDiagram.Metrics) {
        let zoom = metrics.zoom
        let color = kindColor(lane.entryRules.first.flatMap { rules.indices.contains($0) ? rules[$0].kind : nil } ?? .spec)
        var line = Path()
        line.move(to: CGPoint(x: lane.frame.minX + metrics.barInset, y: bar.lowerBound))
        line.addLine(to: CGPoint(x: lane.frame.minX + metrics.barInset, y: bar.upperBound))
        context.stroke(line, with: .color(color.opacity(0.8)), style: StrokeStyle(lineWidth: 3.5 * zoom, lineCap: .round))
        if lane.isClique {
            context.draw(Text("any order").font(.system(size: 10.5 * zoom, weight: .medium)).foregroundColor(color),
                         at: CGPoint(x: lane.frame.maxX - 10 * zoom, y: lane.frame.maxY - 11 * zoom), anchor: .trailing)
        }
    }

    private func drawArrow(_ context: inout GraphicsContext, _ arrow: WorkflowDiagram.Arrow, zoom: CGFloat, selected: Bool, dimmed: Bool) {
        let color = kindColor(arrow.kind).opacity(selected ? 1 : (dimmed ? 0.2 : 0.85))
        let width: CGFloat = (selected ? 3.4 : 2) * zoom
        for branch in arrow.branches {
            var path = Path()
            for tail in branch.tails { path.addLines(tail) }
            path.addLines(branch.stub)
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            let direction: CGFloat = branch.pointsRight ? 1 : -1
            var head = Path()
            head.move(to: branch.tip)
            head.addLine(to: CGPoint(x: branch.tip.x - direction * 10 * zoom, y: branch.tip.y - 5 * zoom))
            head.addLine(to: CGPoint(x: branch.tip.x - direction * 10 * zoom, y: branch.tip.y + 5 * zoom))
            head.closeSubpath()
            context.fill(head, with: .color(color))
        }
    }

    private func drawName(_ context: inout GraphicsContext, _ label: WorkflowDiagram.Label, lit: Set<Int>, zoom: CGFloat) {
        let selected = lit.contains(label.rule)
        let dimmed = !lit.isEmpty && !lit.contains(label.rule)
        let kind = rules.indices.contains(label.rule) ? rules[label.rule].kind : TransitionKind.spec
        let color = kindColor(kind).opacity(selected ? 1 : (dimmed ? 0.25 : 0.95))
        let weight: Font.Weight = selected ? .bold : .medium
        // A name on two lines is drawn a line at a time, each centred: a drawn Text has no alignment of its own.
        let lines = label.text.components(separatedBy: "\n").map { line -> (text: GraphicsContext.ResolvedText, size: CGSize) in
            let resolved = context.resolve(Text(line).font(.system(size: 10.5 * zoom, weight: weight)).foregroundColor(color))
            return (resolved, resolved.measure(in: CGSize(width: 240 * zoom, height: 24 * zoom)))
        }
        let width = lines.map(\.size.width).max() ?? 0
        let height = lines.reduce(CGFloat(0)) { $0 + $1.size.height }
        // The name sits on a plate of the page's colour so that the curves that cross it do not cut it up.
        let plate = CGRect(x: label.anchor.x - width / 2 - 3 * zoom, y: label.anchor.y - height / 2 - 1.5 * zoom, width: width + 6 * zoom, height: height + 3 * zoom)
        context.fill(Path(roundedRect: plate, cornerRadius: 3 * zoom), with: .color(palette.bg.opacity(0.92)))
        var top = label.anchor.y - height / 2
        for line in lines {
            context.draw(line.text, at: CGPoint(x: label.anchor.x, y: top), anchor: .top)
            top += line.size.height
        }
    }

    /// The arrow being dragged, from its state to the pointer.
    private func drawPull(_ context: inout GraphicsContext, _ diagram: WorkflowDiagram) {
        let zoom = diagram.metrics.zoom
        if let pull, let from = diagram.nodes.first(where: { $0.id == pull.from }) {
            var line = Path()
            line.move(to: CGPoint(x: from.frame.midX, y: from.frame.midY))
            line.addLine(to: pull.at)
            context.stroke(line, with: .color(palette.accent), style: StrokeStyle(lineWidth: 2 * zoom, lineCap: .round, dash: [5 * zoom, 4 * zoom]))
        }
    }
}
