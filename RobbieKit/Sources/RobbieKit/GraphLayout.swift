import Foundation

/// Where a point lands, in layout units: one unit is one point at zoom 1.
public struct GraphPoint: Sendable, Equatable {
    public var x: Float
    public var y: Float
    public init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }
}

/// How far apart two connected points like to sit.
public let layoutEdge: Float = 120
/// The clear space kept between two node silhouettes: room for a label line.
public let layoutGap: Float = 22
/// Room left between two organizations.
public let layoutSpaceGap: Float = 160

extension GraphIndex {
    /// Radius a node is drawn at zoom 1; the layout keeps these apart.
    public func radius(_ id: String) -> Float { nodeRadius(nodeImportance(degree: degreeOf(id), maxDegree: maxDegree)) }
}

/**
 A force layout for the belief graph. Deterministic, n log n (Barnes-Hut), and a final pass pushes
 apart silhouettes closer than `layoutGap`. `aspect` is height over width of the screen.
 */
public func layoutGraph(
    _ nodes: [GraphNode], _ edges: [GraphEdge], aspect: Float = 1, iterations: Int = 320
) -> [String: GraphPoint] {
    let n = nodes.count
    if n == 0 { return [:] }
    let index = GraphIndex(BeliefGraph(nodes: nodes, edges: edges))
    var position: [String: Int] = [:]
    for (i, node) in nodes.enumerated() { position[node.id] = i }
    let radius = (0..<n).map { Double(index.radius(nodes[$0].id)) }
    let links: [(Int, Int)] = edges.compactMap { edge in
        guard let a = position[edge.source], let b = position[edge.target], a != b else { return nil }
        return (a, b)
    }
    var degree = [Int](repeating: 0, count: n)
    for (a, b) in links {
        degree[a] += 1
        degree[b] += 1
    }

    // Seed on a golden-angle spiral, busiest first.
    let order = (0..<n).sorted { degree[$0] != degree[$1] ? degree[$0] > degree[$1] : nodes[$0].id < nodes[$1].id }
    var x = [Double](repeating: 0, count: n)
    var y = [Double](repeating: 0, count: n)
    let k = Double(layoutEdge)
    let stretch = min(max(Double(aspect), 0.4), 2.5).squareRoot()
    for (rank, i) in order.enumerated() {
        let angle = Double(rank) * 2.399963
        let r = k * 0.55 * (Double(rank) + 0.5).squareRoot()
        x[i] = r * cos(angle) / stretch
        y[i] = r * sin(angle) * stretch
    }
    if n == 1 { return [nodes[0].id: GraphPoint(x: 0, y: 0)] }

    var tree = QuadTree(n)
    var dx = [Double](repeating: 0, count: n)
    var dy = [Double](repeating: 0, count: n)
    let gravity = 2.0
    let gx = gravity * stretch, gy = gravity / stretch
    for step in 0..<iterations {
        let heat = 1 - Double(step) / Double(iterations)
        for i in 0..<n {
            dx[i] = 0
            dy[i] = 0
        }
        tree.build(x, y)
        for i in 0..<n { tree.repel(i, x[i], y[i], k * k, &dx[i], &dy[i]) }
        // Attraction along lines, damped for hubs.
        for (a, b) in links {
            let ux = x[b] - x[a], uy = y[b] - y[a]
            var d = (ux * ux + uy * uy).squareRoot()
            if d <= 0.01 { d = 0.01 }
            let f = d * d / k / Double(max(1, min(degree[a], degree[b]))).squareRoot()
            dx[a] += ux / d * f
            dy[a] += uy / d * f
            dx[b] -= ux / d * f
            dy[b] -= uy / d * f
        }
        let cap = k * 0.5 * heat + 1
        for i in 0..<n {
            dx[i] -= x[i] * gx
            dy[i] -= y[i] * gy
            let length = (dx[i] * dx[i] + dy[i] * dy[i]).squareRoot()
            if length < 1e-9 { continue }
            let move = min(length, cap)
            x[i] += dx[i] / length * move
            y[i] += dy[i] / length * move
        }
    }

    separate(&x, &y, radius, gap: Double(layoutGap))

    let mx = (x.min()! + x.max()!) / 2
    let my = (y.min()! + y.max()!) / 2
    var out: [String: GraphPoint] = [:]
    for (i, node) in nodes.enumerated() { out[node.id] = GraphPoint(x: Float(x[i] - mx), y: Float(y[i] - my)) }
    return out
}

/// `layoutGraph` for each space on its own, stacked from the top in `spaceOrder`.
public func layoutBySpace(
    _ nodes: [GraphNode], _ edges: [GraphEdge], spaceOrder: [String], aspect: Float = 1
) -> [String: GraphPoint] {
    let groups = Dictionary(grouping: nodes, by: \.spaceId)
    if groups.count <= 1 { return layoutGraph(nodes, edges, aspect: aspect) }
    let order = spaceOrder.filter { groups[$0] != nil } + groups.keys.filter { !spaceOrder.contains($0) }.sorted()
    var out: [String: GraphPoint] = [:]
    var top: Float = 0
    for space in order {
        let group = groups[space]!
        let ids = Set(group.map(\.id))
        let placed = layoutGraph(
            group, edges.filter { ids.contains($0.source) && ids.contains($0.target) },
            aspect: aspect / Float(order.count)
        )
        let minY = placed.values.map(\.y).min()!
        for (id, p) in placed { out[id] = GraphPoint(x: p.x, y: p.y - minY + top) }
        top += placed.values.map(\.y).max()! - minY + layoutSpaceGap
    }
    let middle = (top - layoutSpaceGap) / 2
    return out.mapValues { GraphPoint(x: $0.x, y: $0.y - middle) }
}

/// Push apart every two discs closer than their radii plus `gap`, half each.
func separate(_ x: inout [Double], _ y: inout [Double], _ radius: [Double], gap: Double, rounds: Int = 400) {
    let n = x.count
    if n < 2 { return }
    let cell = 2 * radius.max()! + gap
    func bucket(_ v: Double) -> Int { Int((v / cell).rounded(.down)) }
    func key(_ cx: Int, _ cy: Int) -> Int { cx &* 1_000_003 &+ cy }
    var buckets: [Int: [Int]] = [:]
    for _ in 0..<rounds {
        var moved = false
        buckets.removeAll(keepingCapacity: true)
        for i in 0..<n { buckets[key(bucket(x[i]), bucket(y[i])), default: []].append(i) }
        for i in 0..<n {
            let cx = bucket(x[i]), cy = bucket(y[i])
            for ox in -1...1 {
                for oy in -1...1 {
                    guard let near = buckets[key(cx + ox, cy + oy)] else { continue }
                    for j in near where j > i {
                        var ux = x[i] - x[j], uy = y[i] - y[j]
                        var d2 = ux * ux + uy * uy
                        if d2 >= cell * cell { continue }
                        if d2 < 1e-6 {
                            ux = 0.01 * Double(i - j)
                            uy = 0.01
                            d2 = ux * ux + uy * uy
                        }
                        let need = radius[i] + radius[j] + gap
                        if d2 >= need * need { continue }
                        let d = d2.squareRoot()
                        let push = (need - d) / 2 + 0.01
                        x[i] += ux / d * push
                        y[i] += uy / d * push
                        x[j] -= ux / d * push
                        y[j] -= uy / d * push
                        moved = true
                    }
                }
            }
        }
        if !moved { return }
    }
}

/// A Barnes-Hut quadtree over the points, rebuilt every step.
private struct QuadTree {
    private struct Cell {
        var mass = 0.0
        var mx = 0.0
        var my = 0.0
        var ox: Double
        var oy: Double
        var side: Double
        /// A point's index in a leaf, -1 when empty, -2 once split.
        var point = -1
        var child = [-1, -1, -1, -1]
    }

    private var cells: [Cell] = []
    private var stack: [Int] = []

    init(_ n: Int) {
        cells.reserveCapacity(4 * n + 8)
        stack.reserveCapacity(264)
    }

    private mutating func newCell(_ x0: Double, _ y0: Double, _ side: Double) -> Int {
        cells.append(Cell(ox: x0, oy: y0, side: side))
        return cells.count - 1
    }

    mutating func build(_ x: [Double], _ y: [Double]) {
        cells.removeAll(keepingCapacity: true)
        let x0 = x.min()!, y0 = y.min()!
        let side = max(x.max()! - x0, y.max()! - y0) + 1
        let root = newCell(x0, y0, side)
        for i in x.indices { insert(root, i, x, y) }
    }

    private mutating func childFor(_ c: Int, _ px: Double, _ py: Double) -> Int {
        let half = cells[c].side / 2
        let q = (px >= cells[c].ox + half ? 1 : 0) + (py >= cells[c].oy + half ? 2 : 0)
        if cells[c].child[q] >= 0 { return cells[c].child[q] }
        let made = newCell(cells[c].ox + Double(q & 1) * half, cells[c].oy + Double(q >> 1) * half, half)
        cells[c].child[q] = made
        return made
    }

    private mutating func insert(_ root: Int, _ i: Int, _ x: [Double], _ y: [Double]) {
        var c = root
        var depth = 0
        while true {
            let empty = cells[c].mass == 0
            let j = cells[c].point
            cells[c].mass += 1
            cells[c].mx += x[i]
            cells[c].my += y[i]
            if empty {
                cells[c].point = i
                return
            }
            // Past this depth the points coincide in practice: keep them in one leaf.
            if depth > 40 { return }
            cells[c].point = -2
            if j >= 0 {
                let cell = childFor(c, x[j], y[j])
                cells[cell].mass += 1
                cells[cell].mx += x[j]
                cells[cell].my += y[j]
                cells[cell].point = j
            }
            c = childFor(c, x[i], y[i])
            depth += 1
        }
    }

    /// Adds to (dx, dy) the push every other point gives point `i` at (px, py).
    mutating func repel(_ i: Int, _ px: Double, _ py: Double, _ k2: Double, _ dx: inout Double, _ dy: inout Double) {
        stack.removeAll(keepingCapacity: true)
        stack.append(0)
        while let c = stack.popLast() {
            let cell = cells[c]
            let m = cell.mass
            if m == 0 { continue }
            if cell.point == i && m == 1 { continue }
            var ux = px - cell.mx / m
            var uy = py - cell.my / m
            var d2 = ux * ux + uy * uy
            let leaf = cell.point >= 0
            if leaf || cell.side * cell.side < 0.64 * d2 {
                let w = m - (leaf && cell.point == i ? 1.0 : 0.0)
                if w <= 0 { continue }
                if d2 < 1e-6 {
                    ux = 0.01 * (Double(i % 7) - 3 + 0.5)
                    uy = 0.01
                    d2 = ux * ux + uy * uy
                }
                let f = k2 * w / d2
                dx += ux * f
                dy += uy * f
            } else {
                for child in cell.child where child >= 0 { stack.append(child) }
            }
        }
    }
}

/// The point nearest to (x, y) within `radius`: how a tap picks a point.
public func nearestPoint(_ points: [String: GraphPoint], x: Float, y: Float, radius: Float) -> String? {
    points.map { (id: $0.key, d2: ($0.value.x - x) * ($0.value.x - x) + ($0.value.y - y) * ($0.value.y - y)) }
        .filter { $0.d2 <= radius * radius }
        .min { ($0.d2, $0.id) < ($1.d2, $1.id) }?
        .id
}
