import RobbieKit
import SwiftUI

/// The picture itself.
struct GraphCanvas: View {
    var scene: MapScene
    /// The organizations to tell apart on the picture; empty while only one is shown.
    var spaces: [Space]
    var allSpaces: [Space]

    var body: some View {
        // Read here so that moving the camera redraws this view.
        let painter = MapPainter(scene: scene, spaces: spaces, allSpaces: allSpaces)
        Canvas { context, size in painter.draw(context, size) }
            .overlay { MapGestures(scene: scene) }
            .clipped()
            .accessibilityElement()
            .accessibilityLabel(description)
    }

    private var description: String {
        "Belief graph, \(scene.visible?.nodeIds.count ?? 0) of \(scene.index?.graph.nodes.count ?? 0) points shown. "
            + "Use the list view for a screen reader."
    }
}

/// One frame of the map, from a snapshot of the scene.
private struct MapPainter {
    var spaces: [Space]
    var allSpaces: [Space]
    var index: GraphIndex?
    var nodes: [GraphNode]
    var edges: [GraphEdge]
    var hidden: [String: Int]
    var around: Set<String>?
    var selected: String?
    var camera: Camera
    var layout: [String: GraphPoint]
    var radii: [String: Float]
    var importance: [String: Float]

    @MainActor
    init(scene: MapScene, spaces: [Space], allSpaces: [Space]) {
        self.spaces = spaces
        self.allSpaces = allSpaces
        index = scene.index
        nodes = scene.drawingOrder()
        edges = scene.visible?.edges ?? []
        hidden = scene.visible?.hidden ?? [:]
        around = scene.neighboursOfFocus()
        selected = scene.selectedNode?.id
        camera = scene.camera
        layout = scene.layout
        radii = scene.radii
        importance = scene.importance
    }

    private let dim = 0.2

    private var zoom: Float { camera.scale }
    private var look: NodeLook { nodeLook(zoom) }
    private var small: CGFloat { CGFloat(min(look.sizeFactor, 1)) }

    private func at(_ id: String) -> CGPoint? {
        layout[id].map { CGPoint(x: CGFloat(camera.toScreenX($0.x)), y: CGFloat(camera.toScreenY($0.y))) }
    }

    private func radius(_ id: String) -> CGFloat { CGFloat(drawnRadius(radii[id] ?? 0, zoom)) }

    private func onScreen(_ c: CGPoint, _ size: CGSize) -> Bool {
        c.x > -60 && c.y > -60 && c.x < size.width + 60 && c.y < size.height + 60
    }

    private func touchesFocus(_ edge: GraphEdge) -> Bool { edge.source == selected || edge.target == selected }

    func draw(_ context: GraphicsContext, _ size: CGSize) {
        // Lines: the quiet ones first, then the ones touching the focus, contradictions on top.
        func rank(_ edge: GraphEdge) -> Int { edge.kind == "contradicts" ? 2 : touchesFocus(edge) ? 1 : 0 }
        let ordered = edges.sorted { rank($0) < rank($1) }
        drawEdges(context, size, ordered)
        if look.badges { drawContradictions(context, size, ordered) }
        if selected != nil && look.icons { drawEdgeWords(context, size, ordered) }
        for node in nodes { drawNode(context, size, node) }
        drawSpaceNames(context)
        drawLabels(context, size)
    }

    private func edgeColor(_ kind: String) -> Color {
        if edgeStyle(kind).danger { return GraphColors.danger }
        switch kind {
        case "depends_on": return GraphColors.claim
        case "mentions": return GraphColors.entity
        case "in_mission": return Theme.onSurfaceVariant
        default: return Theme.onSurface
        }
    }

    private func drawEdges(_ context: GraphicsContext, _ size: CGSize, _ ordered: [GraphEdge]) {
        for edge in ordered {
            guard let a = at(edge.source), let b = at(edge.target) else { continue }
            // Both ends off the same side of the screen: nothing of it shows.
            if (a.x < 0 && b.x < 0) || (a.y < 0 && b.y < 0)
                || (a.x > size.width && b.x > size.width) || (a.y > size.height && b.y > size.height) {
                continue
            }
            let focus = selected != nil && touchesFocus(edge)
            let quiet = edge.kind == "in_mission" || edge.kind == "mentions"
            let alpha: Double = selected != nil && !focus ? dim * 0.7 : focus ? 1 : quiet ? 0.75 : 0.85
            drawGraphEdge(
                context, from: a, to: b, ra: radius(edge.source), rb: radius(edge.target),
                style: edgeStyle(edge.kind), color: edgeColor(edge.kind).opacity(alpha),
                widthScale: (focus ? 1.7 : 1) * (look.icons ? 1 : 0.7), arrows: look.icons
            )
        }
    }

    /// Contradictions get a mark in the middle, so they read without colour.
    private func drawContradictions(_ context: GraphicsContext, _ size: CGSize, _ ordered: [GraphEdge]) {
        for edge in ordered where edge.kind == "contradicts" {
            guard let a = at(edge.source), let b = at(edge.target) else { continue }
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            if !onScreen(mid, size) { continue }
            let alpha: Double = selected == nil || touchesFocus(edge) ? 1 : 0.3
            context.fill(circle(mid, 10), with: .color(GraphColors.danger.opacity(alpha)))
            drawIcon(context, .swords, center: mid, size: 13, tint: .white, alpha: alpha)
        }
    }

    /// Words on the lines around the focus.
    private func drawEdgeWords(_ context: GraphicsContext, _ size: CGSize, _ ordered: [GraphEdge]) {
        for edge in ordered where touchesFocus(edge) {
            guard let a = at(edge.source), let b = at(edge.target) else { continue }
            if hypot(a.x - b.x, a.y - b.y) < radius(edge.source) + radius(edge.target) + 80 { continue }
            let lift: CGFloat = edge.kind == "contradicts" ? 20 : 0
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - lift)
            if !onScreen(mid, size) { continue }
            let color = edgeStyle(edge.kind).danger ? GraphColors.danger : Theme.onSurfaceVariant
            let text = context.resolve(label(edgeKindChipName(edge.kind)).foregroundStyle(color))
            let measured = text.measure(in: CGSize(width: 200, height: 40))
            let box = CGRect(
                x: mid.x - measured.width / 2 - 5, y: mid.y - measured.height / 2 - 1,
                width: measured.width + 10, height: measured.height + 2
            )
            context.fill(
                Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(Theme.surface.opacity(0.92))
            )
            context.draw(text, at: mid)
        }
    }

    private func label(_ words: String) -> Text {
        Text(words).font(.system(.caption2, weight: .medium))
    }

    private func circle(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }

    private func drawNode(_ context: GraphicsContext, _ size: CGSize, _ node: GraphNode) {
        guard let c = at(node.id), onScreen(c, size) else { return }
        let r = radius(node.id)
        let shape = nodeShape(node.kind)
        let status = index?.status[node.id]
        let lit = around?.contains(node.id) ?? true
        let alpha = (lit ? 1 : dim) * (status?.faded == true ? 0.45 : 1)
        let color = GraphColors.kind(node.kind)
        if node.id == selected {
            // Outside the organization's circle when there is one.
            let clear: CGFloat = spaces.isEmpty ? 0 : 5 * small
            drawRing(context, shape, center: c, radius: r, gap: max(9 * small, 4) + clear, color: Theme.primary, width: 3)
        }
        let standing = status?.standing
        let path = nodePath(shape, center: c, radius: r)
        context.fill(path, with: .color(Theme.surface.opacity(alpha)))
        if !spaces.isEmpty {
            // A plain circle outside everything a claim's standing draws.
            context.stroke(
                circle(c, r + 8 * small), with: .color(spaceTint(allSpaces, node.spaceId).opacity(alpha)),
                lineWidth: 2.5
            )
        }
        if standing == .proposed {
            // Hollow: a suggestion nothing rests on yet.
            context.fill(path, with: .color(color.opacity(alpha * 0.16)))
            context.stroke(path, with: .color(color.opacity(alpha)), style: nodeStroke(1.75, .dashed))
        } else {
            context.fill(path, with: .color(color.opacity(alpha)))
        }
        if let standing, look.icons {
            drawClaimStanding(
                context, standing, shape, center: c, radius: r, kindColor: color, scale: small, alpha: alpha
            )
        }
        if look.icons {
            drawIcon(
                context, graphIcon(node).lucide, center: c, size: r * 1.15,
                tint: standing == .proposed ? color : GraphColors.onNode, alpha: alpha
            )
        }
        if let standing, look.badges {
            drawStandingBadge(context, standing, center: c, radius: r, badgeRadius: 9, alpha: alpha)
        }
        if look.badges, let more = hidden[node.id] {
            let badge = CGPoint(x: c.x + r * 0.85, y: c.y + r * 0.85)
            context.fill(circle(badge, 11), with: .color(Theme.surface))
            context.fill(circle(badge, 10), with: .color(Theme.primary))
            let text = Text("+\(more)").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.onPrimary)
            context.draw(text, at: badge)
        }
    }

    /// Each organization's name over its own part of the picture.
    private func drawSpaceNames(_ context: GraphicsContext) {
        for space in spaces {
            var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
            var top = CGFloat.greatestFiniteMagnitude
            for node in nodes where node.spaceId == space.id {
                guard let c = at(node.id) else { continue }
                minX = min(minX, c.x)
                maxX = max(maxX, c.x)
                top = min(top, c.y - radius(node.id))
            }
            if minX > maxX { continue }
            let name = Text(space.label)
                .font(.system(.subheadline, weight: .medium))
                .foregroundStyle(Theme.onSurface)
            context.draw(name, at: CGPoint(x: (minX + maxX) / 2, y: top - 12), anchor: .bottom)
        }
    }

    /**
     The focus, then what is next to it, then the busiest; none on top of another. Zoomed out
     only the most connected get one; zoom in and the rest appear.
     */
    private func drawLabels(_ context: GraphicsContext, _ size: CGSize) {
        var wanted: [(node: GraphNode, at: CGPoint, priority: Float)] = []
        for node in nodes {
            if let around, !around.contains(node.id) { continue }
            let weight = importance[node.id] ?? 0
            if around == nil && weight < look.labelImportance { continue }
            guard let c = at(node.id) else { continue }
            if c.x < -50 || c.y < -50 || c.x > size.width + 50 || c.y > size.height + 50 { continue }
            let priority: Float = node.id == selected ? 1000
                : around != nil ? 500 + 100 * weight : 100 * weight + (node.kind == "entity" ? 10 : 0)
            wanted.append((node, c, priority))
        }
        let limit = around != nil ? max(look.labels, 40) : look.labels
        // Measuring text is the slow part: only the likeliest winners are measured.
        let likely = wanted.sorted { $0.priority > $1.priority }.prefix(limit * 3)
        var candidates: [LabelCandidate] = []
        var texts: [String: GraphicsContext.ResolvedText] = [:]
        for item in likely {
            let id = item.node.id
            let lit = around?.contains(id) ?? true
            let words = truncateLabel(spokenVoices(item.node.label), id == selected ? 40 : 24)
            let text = context.resolve(
                label(words).foregroundStyle(lit ? Theme.onSurface : Theme.onSurfaceVariant)
            )
            let measured = text.measure(in: CGSize(width: 600, height: 60))
            texts[id] = text
            candidates.append(LabelCandidate(
                id: id, x: Float(item.at.x), y: Float(item.at.y + radius(id) + 4),
                width: Float(measured.width + 8), height: Float(measured.height), priority: item.priority
            ))
        }
        let obstacles: [LabelObstacle] = nodes.compactMap { node in
            guard let c = at(node.id), onScreen(c, size) else { return nil }
            return LabelObstacle(x: Float(c.x), y: Float(c.y), radius: Float(radius(node.id) + 2))
        }
        let shown = pickLabels(candidates, obstacles: obstacles, limit: limit)
        for candidate in candidates where shown.contains(candidate.id) {
            guard let text = texts[candidate.id] else { continue }
            let box = CGRect(
                x: CGFloat(candidate.x - candidate.width / 2), y: CGFloat(candidate.y) - 1,
                width: CGFloat(candidate.width), height: CGFloat(candidate.height) + 2
            )
            context.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(Theme.surface.opacity(0.85)))
            context.draw(text, at: CGPoint(x: CGFloat(candidate.x), y: CGFloat(candidate.y)), anchor: .top)
        }
    }
}
