import XCTest
@testable import RobbieKit

private func node(_ id: String, _ kind: String, _ label: String? = nil, _ detail: String? = nil, space: String = "s") -> GraphNode {
    GraphNode(id: id, kind: kind, label: label ?? id, spaceId: space, detail: detail)
}

private func edge(_ source: String, _ target: String, _ kind: String) -> GraphEdge {
    GraphEdge(source: source, target: target, kind: kind)
}

final class GraphTests: XCTestCase {

    private let wire = """
        {"nodes":[
          {"id":"c1","kind":"claim","label":"The budget is fixed","space_id":"s","detail":"constraint","at":"2026-12-17T10:00:00Z"},
          {"id":"c2","kind":"claim","label":"Hire a second editor","space_id":"s","detail":"decision","at":null},
          {"id":"e1","kind":"evidence","label":"Planning note","space_id":"s","detail":"audio","at":null},
          {"id":"e2","kind":"evidence","label":"Supplier email","space_id":"s"},
          {"id":"m1","kind":"mission","label":"Launch","space_id":"s","detail":"active"},
          {"id":"x1","kind":"person","label":"Someone","space_id":"s"}],
         "edges":[
          {"source":"e1","target":"c1","kind":"supports","detail":"supports"},
          {"source":"e2","target":"c1","kind":"refutes"},
          {"source":"c2","target":"c1","kind":"depends_on","detail":"assumes"},
          {"source":"c1","target":"m1","kind":"in_mission"},
          {"source":"c2","target":"gone","kind":"contradicts"}],
         "truncated":true,"generated_by":"a newer server"}
        """

    private func graph() throws -> BeliefGraph { try decode(BeliefGraph.self, wire) }

    func testTheServersGraphDecodesUnknownKindsIncluded() throws {
        let graph = try graph()
        XCTAssertEqual(graph.nodes.count, 6)
        XCTAssertEqual(graph.edges.count, 5)
        XCTAssertTrue(graph.truncated)
        XCTAssertEqual(graphNodeName("person"), "person")
    }

    func testNeighboursReadEachLineFromThePointBeingLookedAt() throws {
        let around = try graph().neighbours("c1").map { "\(graphEdgeName($0.edge.kind, outgoing: $0.outgoing)) \($0.other.label)" }
        XCTAssertEqual(around, [
            "supports this: Planning note", "counts against this: Supplier email",
            "rests on this: Hire a second editor", "belongs to Launch",
        ])
        XCTAssertEqual(try graph().neighbours("c2").map(\.other.id), ["c1"])
    }

    func testACaptionNamesItsQualifierOnlyWhenItAddsSomething() throws {
        XCTAssertEqual(
            try graph().neighbours("c1").map { graphEdgeCaption($0.edge, outgoing: $0.outgoing) },
            ["Supports this:", "Counts against this:", "Rests on this (assumes):", "Belongs to"]
        )
    }

    func testAnEntityReadsAsNamedByItsClaims() {
        let graph = BeliefGraph(
            nodes: [node("c", "claim", "Mariana owns the rollout"), node("p", "entity", "Mariana", "person")],
            edges: [edge("c", "p", "mentions")]
        )
        XCTAssertEqual(graphEdgeCaption(graph.neighbours("p")[0].edge, outgoing: false), "Named by:")
        XCTAssertEqual(graphEdgeCaption(graph.neighbours("c")[0].edge, outgoing: true), "Names")
        XCTAssertEqual(entityKindName("person"), "Person")
        XCTAssertEqual(entityKindName("organization"), "Company or group")
    }

    func testTheMostConnectedComeFirstClaimsBeforeNotesOnATie() throws {
        let top = try graph().mostConnected(10)
        XCTAssertEqual(top.first?.node.id, "c1")
        XCTAssertEqual(top.first?.degree, 4)
        XCTAssertFalse(top.contains { $0.node.id == "x1" })
        XCTAssertEqual(try graph().mostConnected(2).count, 2)
        let tied = BeliefGraph(
            nodes: [node("e", "evidence", "A note"), node("c", "claim", "Z claim")], edges: [edge("e", "c", "supports")]
        )
        XCTAssertEqual(tied.mostConnected(5).map(\.node.id), ["c", "e"])
    }

    func testTheLayoutIsDeterministicCentredAndSurvivesNothing() throws {
        let graph = try graph()
        let first = layoutGraph(graph.nodes, graph.edges)
        XCTAssertEqual(first, layoutGraph(graph.nodes, graph.edges))
        XCTAssertEqual(Set(first.keys), Set(graph.nodes.map(\.id)))
        XCTAssertEqual((first.values.map(\.x).min()! + first.values.map(\.x).max()!) / 2, 0, accuracy: 0.01)
        XCTAssertEqual((first.values.map(\.y).min()! + first.values.map(\.y).max()!) / 2, 0, accuracy: 0.01)
        XCTAssertEqual(Set(first.values.map { "\(Int($0.x)) \(Int($0.y))" }).count, first.count)
        XCTAssertTrue(layoutGraph([], []).isEmpty)
        XCTAssertEqual(layoutGraph(Array(graph.nodes.prefix(1)), []).values.first, GraphPoint(x: 0, y: 0))
    }

    func testATapPicksTheNearestPointWithinReachOrNone() {
        let points = ["a": GraphPoint(x: 10, y: 10), "b": GraphPoint(x: 30, y: 10)]
        XCTAssertEqual(nearestPoint(points, x: 24, y: 12, radius: 20), "b")
        XCTAssertNil(nearestPoint(points, x: 100, y: 100, radius: 20))
    }
}

final class GraphExplorerTests: XCTestCase {

    private let graph = BeliefGraph(
        nodes: [
            node("c1", "claim", "Lucia owns the rollout"), node("c2", "claim", "The rollout slips to March"),
            node("c3", "claim", "Budget is fixed"), node("e1", "evidence", "Planning note"),
            node("p1", "entity", "Lucia", "person"), node("m1", "mission", "Launch"), node("x", "entity", "Lone", "place"),
        ],
        edges: [
            edge("e1", "c1", "supports"), edge("c1", "p1", "mentions"), edge("c1", "c2", "contradicts"),
            edge("c3", "c1", "depends_on"), edge("c1", "m1", "in_mission"),
        ]
    )

    func testKindsDifferByShapeAndEdgesByStroke() {
        XCTAssertEqual(Set(graphNodeKinds.map { "\(nodeShape($0))" }).count, 4)
        XCTAssertTrue(edgeStyle("contradicts").badge && edgeStyle("contradicts").danger)
        XCTAssertEqual(edgeStyle("contradicts").dash, .dotted)
        XCTAssertEqual(edgeStyle("refutes").end, .bar)
        XCTAssertEqual(edgeStyle("depends_on").end, .openArrow)
        XCTAssertEqual(edgeStyle("mentions").end, .dot)
        XCTAssertFalse(edgeStyle("in_mission").arrowAtTarget)
        XCTAssertFalse(edgeStyle("supports").danger)
        let strokes = graphEdgeKinds.map { edgeStyle($0) }.map { "\($0.dash) \($0.end) \($0.width)" }
        XCTAssertEqual(Set(strokes).count, strokes.count)
    }

    func testAContradictionFlagsBothClaimsAndADoubtFlagsOne() {
        let index = GraphIndex(graph, doubtIds: ["c3"])
        XCTAssertEqual(index.status["c1"]?.contested, true)
        XCTAssertEqual(index.status["c2"]?.contested, true)
        XCTAssertEqual(index.status["c3"]?.contested, false)
        XCTAssertEqual(index.status["c3"]?.needsReview, true)
        XCTAssertEqual(index.status["c3"]?.warning, true)
        XCTAssertEqual(index.status["c2"]?.caption, "Accepted · contested")
    }

    func testStateEncodesAsOutlineAndFading() {
        XCTAssertEqual(ClaimStatus(state: .proposed).outline, .dashed)
        XCTAssertEqual(ClaimStatus(state: .tentative).outline, .dotted)
        XCTAssertEqual(ClaimStatus().outline, .solid)
        XCTAssertTrue(ClaimStatus(state: .retracted).faded)
        XCTAssertTrue(ClaimStatus(state: .superseded).faded)
        XCTAssertFalse(ClaimStatus().faded)
        XCTAssertFalse(ClaimStatus(state: .retracted, contested: true).warning)
        XCTAssertEqual(claimStatus(node("a", "claim", nil, "superseded"), contradicted: [], doubtIds: []).state, .superseded)
        XCTAssertEqual(claimStatus(node("a", "claim", nil, "decision"), contradicted: [], doubtIds: []).state, .accepted)
    }

    func testTheFirstViewIsTheBestConnectedAndSaysWhatIsHidden() {
        let view = visibleGraph(GraphIndex(graph), filter: GraphFilter(), selected: nil, expanded: [], initial: 1)
        XCTAssertEqual(view.nodeIds, ["c1"])
        XCTAssertEqual(view.hidden["c1"], 5)
        XCTAssertTrue(view.edges.isEmpty)
    }

    func testSelectingShowsTheNeighbourhoodAndExpandingAddsMore() {
        let index = GraphIndex(graph)
        let selected = visibleGraph(index, filter: GraphFilter(), selected: "e1", expanded: [], initial: 1)
        XCTAssertEqual(selected.nodeIds, ["c1", "e1"])
        XCTAssertEqual(selected.edges.count, 1)
        let expanded = visibleGraph(index, filter: GraphFilter(), selected: "e1", expanded: ["c1"], initial: 1)
        XCTAssertEqual(expanded.nodeIds, ["c1", "e1", "p1", "c2", "c3", "m1"])
        XCTAssertTrue(expanded.hidden.isEmpty)
    }

    func testFiltersRemoveKindsStatesAndEdgeKinds() {
        let index = GraphIndex(graph)
        func view(_ index: GraphIndex, _ filter: GraphFilter) -> VisibleGraph {
            visibleGraph(index, filter: filter, selected: "c1", expanded: [])
        }
        XCTAssertFalse(view(index, GraphFilter(hiddenKinds: ["evidence"])).nodeIds.contains("e1"))
        XCTAssertFalse(view(index, GraphFilter(hiddenEdgeKinds: ["contradicts"])).edges.contains { $0.kind == "contradicts" })
        var withdrawn = graph
        withdrawn.nodes[1].detail = "retracted"
        XCTAssertFalse(view(GraphIndex(withdrawn), GraphFilter(hiddenStates: [.retracted])).nodeIds.contains("c2"))
        XCTAssertTrue(GraphFilter(hiddenKinds: ["claim"]).active)
        XCTAssertFalse(GraphFilter().active)
    }

    func testImportanceGrowsWithDegreeAndSizesTheNode() {
        XCTAssertEqual(nodeImportance(degree: 0, maxDegree: 5), 0)
        XCTAssertLessThan(nodeImportance(degree: 2, maxDegree: 10), nodeImportance(degree: 5, maxDegree: 10))
        XCTAssertEqual(nodeImportance(degree: 10, maxDegree: 10), 1, accuracy: 0.001)
        XCTAssertGreaterThan(nodeRadius(1), nodeRadius(0))
    }

    func testLabelsAreCutAtAWordAndNeverExceedTheLimit() {
        XCTAssertEqual(truncateLabel("  Short ", 20), "Short")
        let cut = truncateLabel("The rollout slips to March because of supplier delays", 24)
        XCTAssertLessThanOrEqual(cut.count, 24)
        XCTAssertTrue(cut.hasSuffix("…"))
        XCTAssertEqual(truncateLabel("a\n\n b", 10), "a b")
    }

    func testLabelsThatWouldOverlapAreDroppedLowerPriorityFirst() {
        func label(_ id: String, _ x: Float, _ y: Float, _ priority: Float) -> LabelCandidate {
            LabelCandidate(id: id, x: x, y: y, width: 80, height: 14, priority: priority)
        }
        let a = label("a", 100, 100, 2), b = label("b", 120, 105, 1), c = label("c", 300, 100, 0)
        XCTAssertEqual(pickLabels([b, c, a]), ["a", "c"])
        XCTAssertEqual(pickLabels([a, c], obstacles: [LabelObstacle(x: 100, y: 105, radius: 10)]), ["c"])
        XCTAssertEqual(pickLabels([a, c], limit: 1).count, 1)
    }

    func testTheCameraFitsEveryPointAndZoomKeepsThePinchPointStill() {
        let points = [GraphPoint(x: 0, y: 0), GraphPoint(x: 100, y: 50)]
        let camera = fitCamera(points, w: 400, h: 800, padding: 20, maxScale: 10)
        for p in points {
            XCTAssertTrue((20...380).contains(camera.toScreenX(p.x)))
            XCTAssertTrue((0...800).contains(camera.toScreenY(p.y)))
        }
        let zoomed = camera.zoomAbout(px: 150, py: 300, factor: 2, minScale: 0.1, maxScale: 50)
        XCTAssertEqual(zoomed.toWorldX(150), camera.toWorldX(150), accuracy: 0.001)
        XCTAssertEqual(zoomed.toWorldY(300), camera.toWorldY(300), accuracy: 0.001)
        XCTAssertEqual(fitCamera([GraphPoint(x: 5, y: 5)], w: 100, h: 100, padding: 10, maxScale: 3).scale, 3)
    }

    func testSearchFoldsAccentsAndPutsPrefixesAndBusyNodesFirst() {
        let index = GraphIndex(graph)
        XCTAssertEqual(searchNodes(index, "lucía").map(\.id), ["c1", "p1"])
        XCTAssertTrue(searchNodes(index, "  ").isEmpty)
    }
}

/// A repeatable source of numbers for generated graphs.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

final class GraphLayoutTests: XCTestCase {

    private func generated(_ size: Int, seed: UInt64) -> BeliefGraph {
        var random = Seeded(state: seed)
        func unit() -> Float { Float.random(in: 0..<1, using: &random) }
        func upTo(_ n: Int) -> Int { Int.random(in: 0..<n, using: &random) }
        var nodes: [GraphNode] = [], edges: [GraphEdge] = []
        let hubs = max(2, size / 25), missions = max(1, size / 60)
        for i in 0..<hubs { nodes.append(node("p\(i)", "entity", "Porto \(i)", "person")) }
        for i in 0..<missions { nodes.append(node("m\(i)", "mission")) }
        var c = 0, e = 0
        while nodes.count < size {
            if unit() < 0.6 {
                let id = "c\(c)"
                c += 1
                nodes.append(node(id, "claim"))
                edges.append(edge(id, "p\(Int(unit() * unit() * Float(hubs)))", "mentions"))
                if unit() < 0.4 { edges.append(edge(id, "m\(upTo(missions))", "in_mission")) }
                if c > 1, unit() < 0.3 { edges.append(edge(id, "c\(c - 2 - upTo(min(c - 1, 8)))", "depends_on")) }
                if c > 1, unit() < 0.05 { edges.append(edge(id, "c\(upTo(c - 1))", "contradicts")) }
            } else if c > 0, unit() < 0.9 {
                let id = "e\(e)"
                e += 1
                nodes.append(node(id, "evidence", nil, "audio"))
                edges.append(edge(id, "c\(c - 1 - upTo(min(c, 8)))", "supports"))
                if unit() < 0.3 { edges.append(edge(id, "c\(c - 1 - upTo(min(c, 8)))", "supports")) }
            } else {
                nodes.append(node("x\(nodes.count)", "entity", nil, "place"))
            }
        }
        return BeliefGraph(nodes: nodes, edges: edges)
    }

    private func distance(_ a: GraphPoint, _ b: GraphPoint) -> Float {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    private func spread(_ layout: [String: GraphPoint]) -> (w: Float, h: Float) {
        let xs = layout.values.map(\.x), ys = layout.values.map(\.y)
        return (xs.max()! - xs.min()!, ys.max()! - ys.min()!)
    }

    func testNoTwoNodesOverlap() {
        for (size, seed) in [(34, 1), (34, 2), (200, 3), (1000, 4)] {
            let graph = generated(size, seed: UInt64(seed))
            let layout = layoutGraph(graph.nodes, graph.edges, aspect: 1.8)
            XCTAssertEqual(layout.count, size)
            let index = GraphIndex(graph)
            let ids = graph.nodes.map(\.id)
            var closest = Float.greatestFiniteMagnitude
            for i in ids.indices {
                for j in (i + 1)..<ids.count {
                    let gap = distance(layout[ids[i]]!, layout[ids[j]]!) - index.radius(ids[i]) - index.radius(ids[j])
                    closest = min(closest, gap)
                }
            }
            XCTAssertGreaterThanOrEqual(closest, layoutGap * 0.98, "\(size) points")
        }
    }

    func testConnectedPointsEndUpNearAndThePictureStaysCompact() {
        let graph = generated(200, seed: 7)
        let layout = layoutGraph(graph.nodes, graph.edges)
        let lengths = graph.edges.map { distance(layout[$0.source]!, layout[$0.target]!) }.sorted()
        let ids = graph.nodes.map(\.id)
        let pairs = (0..<2000).map { distance(layout[ids[($0 * 7919) % ids.count]]!, layout[ids[($0 * 104_729 + 13) % ids.count]]!) }.sorted()
        XCTAssertLessThan(lengths[lengths.count / 2], pairs[pairs.count / 2] * 0.4)
        let size = spread(layout)
        XCTAssertTrue(size.w < 5000 && size.h < 5000, "\(size)")
        XCTAssertTrue(size.w > 800 && size.h > 800, "\(size)")
    }

    func testAPortraitAspectMakesTheLayoutTallerThanWideAndItRepeats() {
        let graph = generated(200, seed: 9)
        let layout = layoutGraph(graph.nodes, graph.edges, aspect: 2)
        let size = spread(layout)
        XCTAssertGreaterThan(size.h, size.w * 1.2)
        XCTAssertEqual(layout, layoutGraph(graph.nodes, graph.edges, aspect: 2))
    }

    func testPointsStackedOnOneSpotArePulledApart() {
        var x = [Double](repeating: 0, count: 5), y = x
        separate(&x, &y, [Double](repeating: 10, count: 5), gap: 4)
        for i in 0..<5 {
            for j in (i + 1)..<5 {
                XCTAssertGreaterThanOrEqual(((x[i] - x[j]) * (x[i] - x[j]) + (y[i] - y[j]) * (y[i] - y[j])).squareRoot(), 23.9)
            }
        }
    }

    func testEveryOrganizationIsOnScreenAndLaidOutApartInOrder() {
        func star(_ space: String, _ size: Int) -> ([GraphNode], [GraphEdge]) {
            (
                (0..<size).map { node("\(space)\($0)", "entity", space: space) },
                (1..<size).map { edge("\(space)0", "\(space)\($0)", "mentions") }
            )
        }
        let (busy, busyEdges) = star("m", 30), (quiet, quietEdges) = star("h", 3)
        let index = GraphIndex(BeliefGraph(nodes: busy + quiet, edges: busyEdges + quietEdges))
        let shown = visibleGraph(index, filter: GraphFilter(), selected: nil, expanded: [], initial: 8).nodeIds
        XCTAssertTrue(shown.isSuperset(of: ["h0", "h1", "h2"]))
        XCTAssertEqual(shown.filter { $0.hasPrefix("m") }.count, 4)

        let (a, aEdges) = star("m", 6), (b, bEdges) = star("h", 6)
        let layout = layoutBySpace(b + a, aEdges + bEdges, spaceOrder: ["m", "h"])
        let lowestOfFirst = a.map { layout[$0.id]!.y }.max()!
        let highestOfSecond = b.map { layout[$0.id]!.y }.min()!
        XCTAssertGreaterThanOrEqual(highestOfSecond - lowestOfFirst, layoutSpaceGap - 0.5)
    }

    func testAPinchKeepsTheWorldPointUnderTheFingersWithinTheZoomLimits() {
        let camera = Camera(scale: 2, offsetX: 100, offsetY: 50)
        let next = camera.transform(cx: 310, cy: 395, panX: 10, panY: -5, zoom: 2, minScale: 0.5, maxScale: 10)
        XCTAssertEqual(next.scale, 4)
        XCTAssertEqual(next.toWorldX(310), camera.toWorldX(300), accuracy: 0.001)
        XCTAssertEqual(next.toWorldY(395), camera.toWorldY(400), accuracy: 0.001)
        XCTAssertEqual(
            camera.transform(cx: 200, cy: 200, panX: 30, panY: 40, zoom: 1, minScale: 0.5, maxScale: 10),
            Camera(scale: 2, offsetX: 130, offsetY: 90)
        )
        XCTAssertEqual(camera.transform(cx: 300, cy: 400, panX: 0, panY: 0, zoom: 100, minScale: 0.5, maxScale: 10).scale, 10)
        XCTAssertEqual(camera.transform(cx: 0, cy: 0, panX: 0, panY: 0, zoom: 0.001, minScale: 0.5, maxScale: 10).scale, 0.5)
    }

    func testZoomingOutTurnsNodesIntoDotsAndKeepsOnlyImportantLabels() {
        let far = nodeLook(0.2), near = nodeLook(2)
        XCTAssertFalse(far.icons || far.badges)
        XCTAssertTrue(near.icons && near.badges)
        XCTAssertLessThan(far.labels, near.labels)
        XCTAssertGreaterThan(far.labelImportance, near.labelImportance)
        for z in [minZoom, 0.3, 0.7, 1, 1.5, 3, maxZoom] { XCTAssertLessThanOrEqual(nodeLook(z).sizeFactor, z + 1e-6) }
        XCTAssertLessThan(drawnRadius(26, maxZoom), 26 * 3)
        XCTAssertGreaterThanOrEqual(drawnRadius(15, minZoom), 2.5)
    }
}
