import Foundation

/*
 How what the brain believes hangs together: `GET /v1/graph`. Kinds are kept as strings so a
 server that learns a new one does not break an older phone.
 */

public struct GraphNode: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var kind: String
    public var label: String
    public var spaceId: String
    /// Claim type, evidence source type, or mission state.
    public var detail: String?
    public var at: String?
    public var reviewState: String?
    @Default<Defaults.False> public var needsReview: Bool
    public var needsReviewReason: String?
    @Default<Defaults.False> public var contested: Bool

    enum CodingKeys: String, CodingKey {
        case id, kind, label, detail, at, contested
        case spaceId = "space_id"
        case reviewState = "review_state"
        case needsReview = "needs_review"
        case needsReviewReason = "needs_review_reason"
    }

    public init(
        id: String, kind: String, label: String, spaceId: String = "", detail: String? = nil, at: String? = nil,
        reviewState: String? = nil, needsReview: Bool = false, needsReviewReason: String? = nil, contested: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.label = label
        self.spaceId = spaceId
        self.detail = detail
        self.at = at
        self.reviewState = reviewState
        self.needsReview = needsReview
        self.needsReviewReason = needsReviewReason
        self.contested = contested
    }
}

public struct GraphEdge: Codable, Sendable, Equatable {
    public var source: String
    public var target: String
    public var kind: String
    public var detail: String?

    public init(source: String, target: String, kind: String, detail: String? = nil) {
        self.source = source
        self.target = target
        self.kind = kind
        self.detail = detail
    }
}

/// A line seen from one of its ends: `outgoing` when the point being read is the source.
public struct GraphNeighbour: Sendable, Equatable {
    public var edge: GraphEdge
    public var other: GraphNode
    public var outgoing: Bool
}

public struct BeliefGraph: Codable, Sendable, Equatable {
    @Default<Defaults.List<GraphNode>> public var nodes: [GraphNode]
    @Default<Defaults.List<GraphEdge>> public var edges: [GraphEdge]
    /// More claims exist than the server sent; the newest were kept.
    @Default<Defaults.False> public var truncated: Bool

    public init(nodes: [GraphNode] = [], edges: [GraphEdge] = [], truncated: Bool = false) {
        self.nodes = nodes
        self.edges = edges
        self.truncated = truncated
    }

    /// Everything one line away from `id`, as text: the picture is never the only way to read it.
    public func neighbours(_ id: String) -> [GraphNeighbour] {
        let byId = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        return edges.compactMap { edge in
            if edge.source == id { return byId[edge.target].map { GraphNeighbour(edge: edge, other: $0, outgoing: true) } }
            if edge.target == id { return byId[edge.source].map { GraphNeighbour(edge: edge, other: $0, outgoing: false) } }
            return nil
        }
    }

    /// The most connected points first, a way in for someone who cannot pick one out by eye.
    public func mostConnected(_ max: Int) -> [(node: GraphNode, degree: Int)] {
        var degree: [String: Int] = [:]
        for edge in edges {
            degree[edge.source, default: 0] += 1
            degree[edge.target, default: 0] += 1
        }
        let order = ["entity", "claim", "mission", "evidence"]
        let sorted = nodes.map { (node: $0, degree: degree[$0.id] ?? 0) }
            .filter { $0.degree > 0 }
            .sorted { a, b in
                if a.degree != b.degree { return a.degree > b.degree }
                let ka = order.firstIndex(of: a.node.kind) ?? order.count
                let kb = order.firstIndex(of: b.node.kind) ?? order.count
                return ka != kb ? ka < kb : a.node.label < b.node.label
            }
        return Array(sorted.prefix(max))
    }
}

/// What a point is, in words.
public func graphNodeName(_ kind: String) -> String {
    switch kind {
    case "claim": return "Claim you accepted"
    case "evidence": return "Note or file it rests on"
    case "mission": return "Mission"
    case "entity": return "Named in your claims"
    default: return kind
    }
}

/// What an entity is, from its `detail`.
public func entityKindName(_ detail: String?) -> String {
    switch detail {
    case "person": return "Person"
    case "organization": return "Company or group"
    case "project": return "Project"
    case "place": return "Place"
    default: return detail ?? "Named"
    }
}

/// What a line says, read from the end being looked at, in the web app's words.
public func graphEdgeName(_ kind: String, outgoing: Bool) -> String {
    let name: String
    switch kind {
    case "supports": name = "supports"
    case "refutes": name = "counts against"
    case "depends_on": name = "rests on"
    case "contradicts": name = "contradicts"
    case "in_mission": name = "belongs to"
    case "mentions": name = outgoing ? "names" : "named by"
    default: name = kind.replacingOccurrences(of: "_", with: " ")
    }
    if outgoing { return name }
    return kind == "mentions" ? "\(name):" : "\(name) this:"
}

/// A line in words, with its qualifier when it adds something.
public func graphEdgeCaption(_ edge: GraphEdge, outgoing: Bool) -> String {
    let name = graphEdgeName(edge.kind, outgoing: outgoing).capitalizedFirst
    let detail = edge.detail?.trimmed.replacingOccurrences(of: "_", with: " ")
    guard let detail, !detail.isEmpty, detail != edge.kind.replacingOccurrences(of: "_", with: " ") else { return name }
    return name.hasSuffix(":") ? "\(name.dropLast()) (\(detail)):" : "\(name) (\(detail))"
}
