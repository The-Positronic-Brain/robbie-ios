import Foundation

/*
 The pure half of the graph explorer: what to show, how each thing is encoded, where the camera
 goes. Nothing here draws. Android dp are iOS points.
 */

/// Kind is never carried by colour alone: shape and icon say it too.
public enum NodeShape: Sendable { case circle, roundedSquare, hexagon, diamond }

public func nodeShape(_ kind: String) -> NodeShape {
    switch kind {
    case "claim": return .roundedSquare
    case "evidence": return .hexagon
    case "mission": return .diamond
    default: return .circle
    }
}

/// The review state of a claim; the raw value is the server's word.
public enum ClaimState: String, CaseIterable, Sendable {
    case proposed, tentative, accepted, rejected, retracted, superseded

    public var label: String {
        switch self {
        case .proposed: return "Proposed"
        case .tentative: return "Tentative"
        case .accepted: return "Accepted"
        case .rejected: return "Rejected"
        case .retracted: return "Withdrawn"
        case .superseded: return "Replaced"
        }
    }

    public static func fromWire(_ value: String?) -> ClaimState? { value.flatMap(ClaimState.init(rawValue:)) }
}

public enum Outline: Sendable { case solid, dashed, dotted }

/// Held is a solid fill, proposed a hollow dashed outline, in doubt an orange ring with a warning
/// triangle, contested a double red ring with swords, withdrawn faded and struck through.
public enum ClaimStanding: CaseIterable, Sendable {
    case held, proposed, inDoubt, contested, withdrawn

    public var label: String {
        switch self {
        case .held: return "Held"
        case .proposed: return "Proposed"
        case .inDoubt: return "In doubt"
        case .contested: return "Contested"
        case .withdrawn: return "Withdrawn"
        }
    }
}

public struct ClaimStatus: Sendable, Equatable {
    public var state: ClaimState
    public var contested: Bool
    public var needsReview: Bool

    public init(state: ClaimState = .accepted, contested: Bool = false, needsReview: Bool = false) {
        self.state = state
        self.contested = contested
        self.needsReview = needsReview
    }

    public var outline: Outline {
        switch state {
        case .proposed: return .dashed
        case .tentative: return .dotted
        default: return .solid
        }
    }

    public var faded: Bool { state == .rejected || state == .retracted || state == .superseded }
    /// A warning ring (plus a glyph) around the node.
    public var warning: Bool { !faded && (contested || needsReview) }

    /// Contested outranks in doubt.
    public var standing: ClaimStanding {
        if faded { return .withdrawn }
        if contested { return .contested }
        if needsReview { return .inDoubt }
        return state == .proposed || state == .tentative ? .proposed : .held
    }

    public var caption: String {
        var parts = [state.label]
        if contested { parts.append("contested") }
        if needsReview { parts.append("needs a re-read") }
        return parts.joined(separator: " · ")
    }
}

public func claimStatus(_ node: GraphNode, contradicted: Set<String>, doubtIds: Set<String>) -> ClaimStatus {
    if node.kind != "claim" { return ClaimStatus() }
    let state = ClaimState.fromWire(node.reviewState) ?? ClaimState.fromWire(node.detail) ?? .accepted
    return ClaimStatus(
        state: state,
        contested: node.contested || contradicted.contains(node.id),
        needsReview: node.needsReview || doubtIds.contains(node.id)
    )
}

public enum Dash: Sendable { case solid, dashed, dotted, longDash, dashDot }

/// What sits at the target end of a line.
public enum LineEnd: Sendable { case none, arrow, openArrow, bar, dot }

public struct EdgeStyle: Sendable, Equatable {
    public var dash: Dash
    public var end: LineEnd
    public var width: Float
    /// Drawn in red.
    public var danger = false
    /// A badge in the middle of the line (swords on a contradiction).
    public var badge = false

    public var arrowAtTarget: Bool { end == .arrow || end == .openArrow }
}

public func edgeStyle(_ kind: String) -> EdgeStyle {
    switch kind {
    case "supports": return EdgeStyle(dash: .solid, end: .arrow, width: 1.6)
    case "depends_on": return EdgeStyle(dash: .longDash, end: .openArrow, width: 1.8)
    case "refutes": return EdgeStyle(dash: .solid, end: .bar, width: 3, danger: true)
    case "contradicts": return EdgeStyle(dash: .dotted, end: .none, width: 3, danger: true, badge: true)
    case "in_mission": return EdgeStyle(dash: .dotted, end: .none, width: 1)
    case "mentions": return EdgeStyle(dash: .dashDot, end: .dot, width: 1.4)
    default: return EdgeStyle(dash: .solid, end: .none, width: 1)
    }
}

public let graphNodeKinds = ["entity", "claim", "evidence", "mission"]
public let graphEdgeKinds = ["supports", "refutes", "contradicts", "depends_on", "mentions", "in_mission"]

public func nodeKindChipName(_ kind: String) -> String {
    switch kind {
    case "entity": return "People & places"
    case "claim": return "Claims"
    case "evidence": return "Notes"
    case "mission": return "Missions"
    default: return kind
    }
}

public func edgeKindChipName(_ kind: String) -> String {
    switch kind {
    case "supports": return "Supports"
    case "refutes": return "Counts against"
    case "contradicts": return "Contradicts"
    case "depends_on": return "Rests on"
    case "mentions": return "Names"
    case "in_mission": return "In mission"
    default: return kind.replacingOccurrences(of: "_", with: " ")
    }
}

/// What the person has switched off; nothing hidden by default.
public struct GraphFilter: Sendable, Equatable {
    public var hiddenKinds: Set<String>
    public var hiddenStates: Set<ClaimState>
    public var hiddenEdgeKinds: Set<String>

    public init(hiddenKinds: Set<String> = [], hiddenStates: Set<ClaimState> = [], hiddenEdgeKinds: Set<String> = []) {
        self.hiddenKinds = hiddenKinds
        self.hiddenStates = hiddenStates
        self.hiddenEdgeKinds = hiddenEdgeKinds
    }

    public var active: Bool { !hiddenKinds.isEmpty || !hiddenStates.isEmpty || !hiddenEdgeKinds.isEmpty }
}

/// A graph with its adjacency worked out once.
public struct GraphIndex: Sendable {
    public let graph: BeliefGraph
    public let byId: [String: GraphNode]
    private let adjacency: [String: [GraphNeighbour]]
    public let degree: [String: Int]
    public let status: [String: ClaimStatus]
    public let maxDegree: Int

    public init(_ graph: BeliefGraph, doubtIds: Set<String> = []) {
        self.graph = graph
        let byId = Dictionary(graph.nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var adjacency: [String: [GraphNeighbour]] = [:]
        var contradicted = Set<String>()
        for edge in graph.edges {
            guard let source = byId[edge.source], let target = byId[edge.target] else { continue }
            if edge.kind == "contradicts" {
                contradicted.insert(edge.source)
                contradicted.insert(edge.target)
            }
            adjacency[source.id, default: []].append(GraphNeighbour(edge: edge, other: target, outgoing: true))
            adjacency[target.id, default: []].append(GraphNeighbour(edge: edge, other: source, outgoing: false))
        }
        self.byId = byId
        self.adjacency = adjacency
        self.degree = adjacency.mapValues(\.count)
        self.maxDegree = adjacency.values.map(\.count).max() ?? 0
        var status: [String: ClaimStatus] = [:]
        for node in graph.nodes where node.kind == "claim" {
            status[node.id] = claimStatus(node, contradicted: contradicted, doubtIds: doubtIds)
        }
        self.status = status
    }

    public func neighbours(_ id: String) -> [GraphNeighbour] { adjacency[id] ?? [] }
    public func degreeOf(_ id: String) -> Int { degree[id] ?? 0 }

    /// Whether a node survives the kind and state filters.
    public func passes(_ node: GraphNode, _ filter: GraphFilter) -> Bool {
        if filter.hiddenKinds.contains(node.kind) { return false }
        guard let status = status[node.id] else { return true }
        return !filter.hiddenStates.contains(status.state)
    }

    /// The most connected nodes, people and projects first on a tie.
    public func top(_ count: Int, _ filter: GraphFilter) -> [GraphNode] {
        let sorted = graph.nodes.filter { passes($0, filter) && degreeOf($0.id) > 0 }.sorted { a, b in
            let da = degreeOf(a.id), db = degreeOf(b.id)
            if da != db { return da > db }
            let ka = graphNodeKinds.firstIndex(of: a.kind) ?? 99
            let kb = graphNodeKinds.firstIndex(of: b.kind) ?? 99
            return ka != kb ? ka < kb : a.label < b.label
        }
        return Array(sorted.prefix(max(count, 0)))
    }
}

/// What is on screen now, and how many neighbours each shown node still has out of sight.
public struct VisibleGraph: Sendable, Equatable {
    public var nodeIds: Set<String>
    public var edges: [GraphEdge]
    public var hidden: [String: Int]
}

public let initialFocus = 18

public func visibleGraph(
    _ index: GraphIndex, filter: GraphFilter, selected: String?, expanded: Set<String>, initial: Int = initialFocus
) -> VisibleGraph {
    var shown = Set(firstShown(index, filter, initial).map(\.id))
    for id in expanded {
        if index.byId[id] != nil { shown.insert(id) }
        for neighbour in index.neighbours(id) { shown.insert(neighbour.other.id) }
    }
    if let selected, index.byId[selected] != nil {
        shown.insert(selected)
        for neighbour in index.neighbours(selected) { shown.insert(neighbour.other.id) }
    }
    let ids = shown.filter { id in index.byId[id].map { index.passes($0, filter) } == true }
    let edges = index.graph.edges.filter {
        ids.contains($0.source) && ids.contains($0.target) && !filter.hiddenEdgeKinds.contains($0.kind)
    }
    var hidden: [String: Int] = [:]
    for id in ids {
        let count = index.neighbours(id).filter {
            !ids.contains($0.other.id) && index.passes($0.other, filter) && !filter.hiddenEdgeKinds.contains($0.edge.kind)
        }.count
        if count > 0 { hidden[id] = count }
    }
    return VisibleGraph(nodeIds: ids, edges: edges, hidden: hidden)
}

/// Across several organizations each gets its share of the opening view.
private func firstShown(_ index: GraphIndex, _ filter: GraphFilter, _ initial: Int) -> [GraphNode] {
    let spaces = Set(index.graph.nodes.map(\.spaceId)).count
    if spaces <= 1 { return index.top(initial, filter) }
    let each = max(initial / spaces, 4)
    let all = index.top(index.graph.nodes.count, filter)
    return Dictionary(grouping: all, by: \.spaceId).values.flatMap { $0.prefix(each) }
}

/// 0 for a lone node to 1 for the best connected.
public func nodeImportance(degree: Int, maxDegree: Int) -> Float {
    if degree <= 0 || maxDegree <= 0 { return 0 }
    let value = Float(log(1.0 + Double(degree)) / log(1.0 + Double(max(maxDegree, 2))))
    return min(max(value, 0), 1)
}

/// Radius in points of a node of the given importance.
public func nodeRadius(_ importance: Float) -> Float { 15 + 11 * min(max(importance, 0), 1) }

/// One line of a label: whitespace collapsed, cut at a word where possible, with an ellipsis.
public func truncateLabel(_ text: String, _ limit: Int) -> String {
    let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    if clean.count <= limit { return clean }
    if limit <= 1 { return "…" }
    var base = String(clean.prefix(limit - 1))
    if let space = base.lastIndex(of: " "), base.distance(from: base.startIndex, to: space) >= limit / 2 {
        base = String(base[base.startIndex..<space])
    }
    while let last = base.last, ",;:. ".contains(last) { base.removeLast() }
    return base + "…"
}

/// A label wanting a place on screen: `x`,`y` is the centre of its top edge.
public struct LabelCandidate: Sendable {
    public var id: String
    public var x: Float
    public var y: Float
    public var width: Float
    public var height: Float
    public var priority: Float
    public init(id: String, x: Float, y: Float, width: Float, height: Float, priority: Float) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.priority = priority
    }
}

public struct LabelObstacle: Sendable {
    public var x: Float
    public var y: Float
    public var radius: Float
    public init(x: Float, y: Float, radius: Float) {
        self.x = x
        self.y = y
        self.radius = radius
    }
}

/// Which labels to draw so none overlaps another or a node, highest priority first.
public func pickLabels(_ candidates: [LabelCandidate], obstacles: [LabelObstacle] = [], limit: Int = 40) -> Set<String> {
    var placed: [LabelCandidate] = []
    for c in candidates.sorted(by: { $0.priority > $1.priority }) {
        if placed.count >= limit { break }
        let l = c.x - c.width / 2, r = c.x + c.width / 2, t = c.y, b = c.y + c.height
        let clashLabel = placed.contains {
            l < $0.x + $0.width / 2 && r > $0.x - $0.width / 2 && t < $0.y + $0.height && b > $0.y
        }
        if clashLabel { continue }
        let clashNode = obstacles.contains { o in
            let nx = min(max(o.x, l), r), ny = min(max(o.y, t), b)
            return (nx - o.x) * (nx - o.x) + (ny - o.y) * (ny - o.y) < o.radius * o.radius
        }
        if clashNode { continue }
        placed.append(c)
    }
    return Set(placed.map(\.id))
}

/// screen = point * scale + offset.
public struct Camera: Sendable, Equatable {
    public var scale: Float
    public var offsetX: Float
    public var offsetY: Float

    public init(scale: Float, offsetX: Float, offsetY: Float) {
        self.scale = scale
        self.offsetX = offsetX
        self.offsetY = offsetY
    }

    public func toScreenX(_ x: Float) -> Float { x * scale + offsetX }
    public func toScreenY(_ y: Float) -> Float { y * scale + offsetY }
    public func toWorldX(_ x: Float) -> Float { (x - offsetX) / scale }
    public func toWorldY(_ y: Float) -> Float { (y - offsetY) / scale }

    /// Zoom about a screen point, keeping the point under the finger still.
    public func zoomAbout(px: Float, py: Float, factor: Float, minScale: Float, maxScale: Float) -> Camera {
        let next = min(max(scale * factor, minScale), maxScale)
        let k = next / scale
        return Camera(scale: next, offsetX: px - (px - offsetX) * k, offsetY: py - (py - offsetY) * k)
    }

    /// One step of a pinch or drag: the fingers' centroid moved by (panX, panY) to (cx, cy).
    public func transform(cx: Float, cy: Float, panX: Float, panY: Float, zoom: Float,
                          minScale: Float, maxScale: Float) -> Camera {
        let wx = toWorldX(cx - panX), wy = toWorldY(cy - panY)
        let next = min(max(scale * zoom, minScale), maxScale)
        return Camera(scale: next, offsetX: cx - wx * next, offsetY: cy - wy * next)
    }

    public func panBy(_ x: Float, _ y: Float) -> Camera {
        Camera(scale: scale, offsetX: offsetX + x, offsetY: offsetY + y)
    }
}

public let minZoom: Float = 0.12
public let maxZoom: Float = 5

/// Semantic zoom: what a node looks like at a zoom.
public struct NodeLook: Sendable, Equatable {
    /// Multiply the node's radius by this to get its drawn radius.
    public var sizeFactor: Float
    public var icons: Bool
    public var badges: Bool
    public var labels: Int
    /// Below this importance a node gets no label unless it is in focus.
    public var labelImportance: Float
}

public func nodeLook(_ zoom: Float) -> NodeLook {
    let z = min(max(zoom, minZoom), maxZoom)
    let size = z <= 1 ? z : min(z, 1 + (z - 1) * 0.3)
    return NodeLook(
        sizeFactor: size,
        icons: z >= 0.35,
        badges: z >= 0.4,
        labels: z < 0.3 ? 6 : z < 0.5 ? 14 : z < 0.8 ? 30 : 80,
        labelImportance: z < 0.3 ? 0.4 : z < 0.5 ? 0.2 : 0
    )
}

/// Never under a few points so a far-out node is still a visible dot.
public func drawnRadius(_ radius: Float, _ zoom: Float) -> Float { max(radius * nodeLook(zoom).sizeFactor, 2.5) }

/// The camera that fits `points` in a view of w×h with `padding`, never closer than `maxScale`.
public func fitCamera(_ points: some Collection<GraphPoint>, w: Float, h: Float, padding: Float, maxScale: Float) -> Camera {
    if points.isEmpty || w <= 0 || h <= 0 { return Camera(scale: 1, offsetX: 0, offsetY: 0) }
    let xs = points.map(\.x), ys = points.map(\.y)
    let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
    let sx = (w - 2 * padding) / max(maxX - minX, 1)
    let sy = (h - 2 * padding) / max(maxY - minY, 1)
    let scale = max(min(min(sx, sy), maxScale), 0.01)
    let cx = (minX + maxX) / 2, cy = (minY + maxY) / 2
    return Camera(scale: scale, offsetX: w / 2 - cx * scale, offsetY: h / 2 - cy * scale)
}

/// Nodes matching `query`, best first: label prefix, then by degree.
public func searchNodes(_ index: GraphIndex, _ query: String, limit: Int = 30) -> [GraphNode] {
    if query.isBlank { return [] }
    let length = query.trimmed.count
    let found = index.graph.nodes.filter { containsFolded($0.label, query) }.sorted { a, b in
        let pa = containsFolded(String(a.label.prefix(length)), query) ? 0 : 1
        let pb = containsFolded(String(b.label.prefix(length)), query) ? 0 : 1
        if pa != pb { return pa < pb }
        let da = index.degreeOf(a.id), db = index.degreeOf(b.id)
        return da != db ? da > db : a.label < b.label
    }
    return Array(found.prefix(limit))
}
