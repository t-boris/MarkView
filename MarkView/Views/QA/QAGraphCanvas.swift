import SwiftUI
#if canImport(MarkViewCore)
import MarkViewCore
#endif

// MARK: - The graph

struct QAGraphCanvas: View {
    @Environment(\.palette) private var palette
    @ObservedObject var model: QAModel
    let scenario: QAScenario
    @State private var pull: (from: String, at: CGPoint)?
    /// nil fits the whole graph into the area; a number is the scale the person chose.
    @State private var zoom: CGFloat?
    /// Where the graph's top-left corner is, from the margin: moved by dragging the background and by zooming around the cursor.
    @State private var pan: CGSize = .zero
    /// The pan a background drag started from; nil while no drag runs, and for a drag that began on a step (that one connects steps).
    @State private var dragBase: CGSize?
    @State private var dragIgnored = false
    /// The area the graph is shown in, for the buttons that zoom around its centre.
    @State private var viewport: CGSize = .zero

    private static let space = "qa-graph"
    private static let margin: CGFloat = 6
    private static let zoomRange: ClosedRange<CGFloat> = 0.1...2.5

    var body: some View {
        let layout = QAGraphLayout.make(scenario)
        let lit = litNodes
        VStack(spacing: 0) {
            toolbar
            Divider()
            GeometryReader { geometry in
                graphArea(layout, lit: lit, size: geometry.size)
            }
            .background(palette.bg)
        }
    }

    private func graphArea(_ layout: QAGraphLayout, lit: Set<String>, size: CGSize) -> some View {
        let scale = zoom ?? fitScale(layout, in: size)
        return graph(layout, lit: lit)
            .scaleEffect(scale, anchor: .topLeading)
            .offset(x: Self.margin + pan.width, y: Self.margin + pan.height)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            // One gesture for the whole area: a press that hardly moves is a click (select a step or a connection, or nothing), and a drag that
            // starts on empty space moves the graph. A drag that starts on a step connects it to another step instead (see `nodeView`).
            .simultaneousGesture(areaDrag(layout, scale: scale))
            .background(wheel(layout, size: size))
            .overlay(alignment: .bottomTrailing) { zoomControls(scale: scale, layout: layout) }
            .onAppear { viewport = size }
            .onChange(of: size) { viewport = $0 }
            // Another scenario starts fitted, not where the last one was moved to.
            .onChange(of: scenario.id) { _ in zoom = nil; pan = .zero }
    }

    private func graph(_ layout: QAGraphLayout, lit: Set<String>) -> some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in draw(&context, layout, lit: lit) }
                .frame(width: layout.size.width, height: layout.size.height)
            ForEach(layout.nodes) { node in nodeView(node, layout: layout, lit: lit) }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .coordinateSpace(name: Self.space)
    }

    private func areaDrag(_ layout: QAGraphLayout, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in dragMoved(value, layout: layout, scale: scale) }
            .onEnded { value in dragEnded(value, layout: layout, scale: scale) }
    }

    private func dragMoved(_ value: DragGesture.Value, layout: QAGraphLayout, scale: CGFloat) {
        if dragBase == nil {
            dragIgnored = layout.node(at: graphPoint(value.startLocation, scale: scale)) != nil
            dragBase = pan
        }
        guard !dragIgnored, let base = dragBase, hypot(value.translation.width, value.translation.height) >= 4 else { return }
        if zoom == nil { zoom = scale }
        pan = CGSize(width: base.width + value.translation.width, height: base.height + value.translation.height)
    }

    private func dragEnded(_ value: DragGesture.Value, layout: QAGraphLayout, scale: CGFloat) {
        defer { dragBase = nil; dragIgnored = false }
        guard hypot(value.translation.width, value.translation.height) < 4 else { return }
        select(at: graphPoint(value.location, scale: scale), in: layout)
    }

    /// A click: selects the step at the point, or the connection near it, or nothing.
    private func select(at point: CGPoint, in layout: QAGraphLayout) {
        if let node = layout.node(at: point) {
            model.selectedNode = node.id; model.selectedEdge = nil
        } else if let edge = layout.edge(near: point) {
            model.selectedEdge = QAEdge(from: edge.from, to: edge.to, label: edge.label); model.selectedNode = nil
        } else {
            model.selectedNode = nil; model.selectedEdge = nil
        }
    }

    private func wheel(_ layout: QAGraphLayout, size: CGSize) -> QAGraphWheel {
        QAGraphWheel(
            onZoom: { point, factor in zoom(by: factor, around: point, scale: zoom ?? fitScale(layout, in: size)) },
            onPan: { dx, dy in
                if zoom == nil { zoom = fitScale(layout, in: size) }
                pan = CGSize(width: pan.width + dx, height: pan.height + dy)
            })
    }

    /// The scale at which the whole graph is in the area, never above 1.
    private func fitScale(_ layout: QAGraphLayout, in size: CGSize) -> CGFloat {
        let width = (size.width - 2 * Self.margin) / max(1, layout.size.width)
        let height = (size.height - 2 * Self.margin) / max(1, layout.size.height)
        return max(0.001, min(1, width, height))
    }

    /// A point of the area in the graph's own coordinates.
    private func graphPoint(_ point: CGPoint, scale: CGFloat) -> CGPoint {
        CGPoint(x: (point.x - Self.margin - pan.width) / scale, y: (point.y - Self.margin - pan.height) / scale)
    }

    /// Changes the scale and keeps the point of the graph under `point` (in the area's own coordinates) where it is.
    private func zoom(by factor: CGFloat, around point: CGPoint, scale: CGFloat) {
        let target = min(max(scale * factor, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        let graphPoint = CGPoint(x: (point.x - Self.margin - pan.width) / scale, y: (point.y - Self.margin - pan.height) / scale)
        zoom = target
        pan = CGSize(width: point.x - Self.margin - graphPoint.x * target, height: point.y - Self.margin - graphPoint.y * target)
    }

    private func zoomControls(scale: CGFloat, layout: QAGraphLayout) -> some View {
        let centre = CGPoint(x: viewport.width / 2, y: viewport.height / 2)
        return HStack(spacing: 2) {
            Button { zoom(by: 1 / 1.25, around: centre, scale: scale) } label: { Image(systemName: "minus") }.help("Zoom out")
            Text("\(Int((scale * 100).rounded()))%").frame(minWidth: 34)
            Button { zoom = nil; pan = .zero } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.help("Fit the whole graph").accessibilityLabel("Fit the whole graph")
            Button { zoom(by: 1.25, around: centre, scale: scale) } label: { Image(systemName: "plus") }.help("Zoom in")
        }
        .buttonStyle(.borderless).uiFont(size: 10.5)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 6).fill(palette.bgBanner.opacity(0.92)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(palette.border))
        .padding(8)
    }

    private var litNodes: Set<String> {
        guard let id = model.lit else { return [] }
        return Set(id.split(separator: ">").map(String.init))
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            addStepMenu
            Button { removeSelection() } label: { Label("Delete", systemImage: "trash").labelStyle(.iconOnly) }
                .disabled(model.selectedNode == nil && model.selectedEdge == nil)
                .help("Delete the selected step or connection")
            Spacer()
            ViewThatFits(in: .horizontal) {
                Text("Wheel zooms · drag the background to move · drag from one step to another to connect them").uiFont(size: 10).foregroundColor(palette.textDim).lineLimit(1).fixedSize()
                EmptyView()
            }
        }
        .uiFont(size: 11)
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    private var addStepMenu: some View {
        Menu {
            ForEach([QANodeKind.action, .check, .alternative, .failure], id: \.self) { kind in
                Button(kindTitle(kind)) { add(kind) }
            }
        } label: { Label("Add step", systemImage: "plus") }
            .menuStyle(.borderlessButton).fixedSize()
            .help(model.selectedNode == nil ? "Adds a step; the first one becomes the start" : "Adds a step after the selected one")
    }

    private func add(_ kind: QANodeKind) {
        let parent = model.selectedNode ?? scenario.nodes.last?.id
        var created: String?
        model.edit { created = $0.addNode(kind, title: kindTitle(kind), after: $0.nodes.isEmpty ? nil : parent) }
        if let created { model.selectedNode = created; model.selectedEdge = nil }
    }

    private func removeSelection() {
        if let id = model.selectedNode {
            model.edit { $0.removeNode(id, reconnect: true) }
            model.selectedNode = nil
        } else if let edge = model.selectedEdge {
            model.edit { $0.disconnect(edge.from, edge.to) }
            model.selectedEdge = nil
        }
    }

    private func nodeView(_ node: QAGraphLayout.Node, layout: QAGraphLayout, lit: Set<String>) -> some View {
        let item = scenario.node(node.id)
        let selected = model.selectedNode == node.id
        let color = item.map { kindColor($0.kind) } ?? palette.textDim
        let target = pull.flatMap { layout.node(at: $0.at) }?.id == node.id && pull?.from != node.id
        let actor = item.flatMap { scenario.actorID(of: $0) }.flatMap { id in scenario.actors.first { $0.id == id }?.name }
        let app = item.flatMap { scenario.appID(of: $0) }.flatMap { scenario.app($0)?.name }
        let content = VStack(alignment: .leading, spacing: 2) {
            Text(item?.title ?? node.id).uiFont(size: 11.5, weight: .medium).lineLimit(2)
            Text([actor, scenario.apps.count > 1 ? app : nil].compactMap { $0 }.joined(separator: " · "))
                .uiFont(size: 9.5).foregroundColor(palette.textDim).lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(width: node.frame.width, height: node.frame.height, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7).fill(palette.bg))
        .background(RoundedRectangle(cornerRadius: 7).fill(color.opacity(lit.contains(node.id) ? 0.34 : 0.14)))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected || target ? palette.accent : color.opacity(0.6), lineWidth: selected || target ? 2 : 1))
        .contentShape(Rectangle())
        // A button, so a step can be reached from the keyboard and by assistive technology; dragging from it connects it to another step.
        return Button { model.selectedNode = node.id; model.selectedEdge = nil } label: { content }
            .buttonStyle(.plain)
            .simultaneousGesture(DragGesture(minimumDistance: 8, coordinateSpace: .named(Self.space))
                .onChanged { pull = (node.id, $0.location) }
                .onEnded { value in
                    pull = nil
                    guard let end = layout.node(at: value.location), end.id != node.id else { return }
                    model.edit { _ = $0.connect(node.id, end.id) }
                })
            .accessibilityLabel(Text(item?.title ?? node.id))
            .offset(x: node.frame.minX, y: node.frame.minY)
    }

    private func draw(_ context: inout GraphicsContext, _ layout: QAGraphLayout, lit: Set<String>) {
        for edge in layout.edges {
            let selected = model.selectedEdge.map { $0.from == edge.from && $0.to == edge.to } ?? false
            let onBranch = lit.contains(edge.from) && lit.contains(edge.to)
            var path = Path()
            path.move(to: edge.curve[0])
            path.addCurve(to: edge.curve[3], control1: edge.curve[1], control2: edge.curve[2])
            let color = selected ? palette.accent : (onBranch ? palette.text : palette.textDim.opacity(0.7))
            context.stroke(path, with: .color(color), lineWidth: selected || onBranch ? 2 : 1.2)
            // Arrow head at the end.
            let end = edge.curve[3], before = edge.curve[2]
            let angle = atan2(end.y - before.y, end.x - before.x)
            var head = Path()
            head.move(to: end)
            head.addLine(to: CGPoint(x: end.x - 8 * cos(angle - .pi / 7), y: end.y - 8 * sin(angle - .pi / 7)))
            head.addLine(to: CGPoint(x: end.x - 8 * cos(angle + .pi / 7), y: end.y - 8 * sin(angle + .pi / 7)))
            head.closeSubpath()
            context.fill(head, with: .color(color))
            if let label = edge.label, !label.isEmpty {
                context.draw(Text(label).font(.system(size: 10)).foregroundColor(palette.text), at: edge.labelPoint)
            }
        }
        if let pull, let from = layout.node(pull.from) {
            var line = Path()
            line.move(to: CGPoint(x: from.frame.maxX, y: from.frame.midY))
            line.addLine(to: pull.at)
            context.stroke(line, with: .color(palette.accent), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
    }

    private func kindColor(_ kind: QANodeKind) -> Color {
        switch kind {
        case .action: return palette.blue
        case .check: return palette.green
        case .alternative: return palette.purple
        case .failure: return palette.red
        }
    }

    private func kindTitle(_ kind: QANodeKind) -> String {
        switch kind {
        case .action: return "Action"
        case .check: return "Check"
        case .alternative: return "Alternative"
        case .failure: return "Failure"
        }
    }
}
