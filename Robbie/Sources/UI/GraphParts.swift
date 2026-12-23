import RobbieKit
import SwiftUI

/// A chip that is on or off, with something drawn before its name.
struct FilterChip<Leading: View>: View {
    var label: String
    var selected: Bool
    var struck = false
    var action: () -> Void
    var leading: Leading

    init(
        label: String, selected: Bool, struck: Bool = false, action: @escaping () -> Void,
        @ViewBuilder leading: () -> Leading
    ) {
        self.label = label
        self.selected = selected
        self.struck = struck
        self.action = action
        self.leading = leading()
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                leading
                Text(label).font(RobbieFont.labelLarge).strikethrough(struck).lineLimit(1)
            }
            .foregroundStyle(selected ? Theme.onPrimaryContainer : Theme.onSurface)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(selected ? Theme.primaryContainer : .clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.outlineVariant, lineWidth: selected ? 0 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension FilterChip where Leading == EmptyView {
    init(label: String, selected: Bool, struck: Bool = false, action: @escaping () -> Void) {
        self.init(label: label, selected: selected, struck: struck, action: action) { EmptyView() }
    }
}

/// Legend, kinds, claim states, kinds of line and the way back.
struct GraphFilterRow: View {
    var scene: MapScene
    var index: GraphIndex
    @Binding var legendOpen: Bool
    var canReset: Bool
    var onReset: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                FilterChip(label: "Legend", selected: legendOpen) { legendOpen.toggle() } leading: {
                    Image(systemName: "info.circle")
                }
                kinds
                states
                edges
                if canReset {
                    FilterChip(label: "Reset view", selected: false, action: onReset)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
    }

    private var kinds: some View {
        ForEach(graphNodeKinds.filter { kind in index.graph.nodes.contains { $0.kind == kind } }, id: \.self) { kind in
            let shown = !scene.filter.hiddenKinds.contains(kind)
            FilterChip(label: nodeKindChipName(kind), selected: shown, struck: !shown) {
                var next = scene.filter
                next.hiddenKinds.formSymmetricDifference([kind])
                scene.apply(next)
            } leading: {
                LucideIcon(icon(kind), size: 18).foregroundStyle(GraphColors.kind(kind))
            }
            .accessibilityValue(shown ? "shown" : "hidden")
        }
    }

    private func icon(_ kind: String) -> Lucide {
        graphIcon(GraphNode(id: "", kind: kind, label: "", detail: kind == "entity" ? "person" : nil)).lucide
    }

    private var states: some View {
        let present = ClaimState.allCases.filter { state in
            state != .accepted && index.status.values.contains { $0.state == state }
        }
        return ForEach(present, id: \.self) { state in
            let shown = !scene.filter.hiddenStates.contains(state)
            FilterChip(label: state.label, selected: shown, struck: !shown) {
                var next = scene.filter
                next.hiddenStates.formSymmetricDifference([state])
                scene.apply(next)
            }
            .accessibilityValue(shown ? "shown" : "hidden")
        }
    }

    private var edges: some View {
        ForEach(graphEdgeKinds.filter { kind in index.graph.edges.contains { $0.kind == kind } }, id: \.self) { kind in
            let shown = !scene.filter.hiddenEdgeKinds.contains(kind)
            FilterChip(label: edgeKindChipName(kind), selected: shown, struck: !shown) {
                var next = scene.filter
                next.hiddenEdgeKinds.formSymmetricDifference([kind])
                scene.apply(next)
            } leading: {
                EdgeSample(kind: kind, width: 22, thin: true)
            }
            .accessibilityValue(shown ? "shown" : "hidden")
        }
    }
}

/// A short stretch of a kind of line.
struct EdgeSample: View {
    var kind: String
    var width: CGFloat
    var thin = false

    var body: some View {
        Canvas { context, size in
            var style = edgeStyle(kind)
            if thin { style.width = min(style.width, 2) }
            drawGraphEdge(
                context, from: CGPoint(x: 1, y: size.height / 2), to: CGPoint(x: size.width - 1, y: size.height / 2),
                ra: 0, rb: 0, style: style, color: color(style)
            )
        }
        .frame(width: width, height: 18)
        .accessibilityHidden(true)
    }

    private func color(_ style: EdgeStyle) -> Color {
        if style.danger { return GraphColors.danger }
        if thin { return Theme.onSurfaceVariant }
        switch kind {
        case "depends_on": return GraphColors.claim
        case "mentions": return GraphColors.entity
        default: return Theme.onSurface.opacity(0.75)
        }
    }
}

struct GraphSearchBar: View {
    @Binding var query: String
    var index: GraphIndex
    var onPick: (GraphNode) -> Void
    @FocusState var typing: Bool

    var body: some View {
        let hits = searchNodes(index, query, limit: 6)
        VStack(alignment: .leading, spacing: 0) {
            field(hits.first)
            ForEach(hits) { row($0) }
            if !query.trimmingCharacters(in: .whitespaces).isEmpty && hits.isEmpty {
                Text("Nothing matches “\(query.trimmingCharacters(in: .whitespaces))”.")
                    .font(RobbieFont.bodySmall)
                    .padding(8)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .onAppear { typing = true }
    }

    private func field(_ first: GraphNode?) -> some View {
        HStack(spacing: 8) {
            LucideIcon(.search, size: 20).foregroundStyle(Theme.onSurfaceVariant)
            TextField("Find a person, claim or note", text: $query)
                .focused($typing)
                .submitLabel(.search)
                .onSubmit { if let first { onPick(first) } }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.outline, lineWidth: 1))
    }

    private func row(_ node: GraphNode) -> some View {
        Button { onPick(node) } label: {
            HStack(spacing: 10) {
                KindBadge(node: node, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(truncateLabel(spokenVoices(node.label), 70)).font(RobbieFont.bodyMedium).lineLimit(1)
                    Text(nodeSubtitle(index, node))
                        .font(RobbieFont.labelSmall)
                        .foregroundStyle(Theme.onSurfaceVariant)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The same graph as rows, the best connected first.
struct GraphList: View {
    var index: GraphIndex
    var filter: GraphFilter
    var selected: String?
    var onSelect: (String) -> Void

    private var rows: [GraphNode] {
        index.graph.nodes.filter { index.passes($0, filter) }.sorted {
            let a = index.degreeOf($0.id), b = index.degreeOf($1.id)
            return a != b ? a > b : $0.label < $1.label
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(rows) { row($0) }
            }
            .padding(EdgeInsets(top: 36, leading: 12, bottom: 12, trailing: 12))
        }
    }

    private func row(_ node: GraphNode) -> some View {
        let subtitle = nodeSubtitle(index, node)
        return Button { onSelect(node.id) } label: {
            HStack(spacing: 12) {
                KindBadge(node: node, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(subtitle).font(RobbieFont.labelSmall).foregroundStyle(Theme.onSurfaceVariant)
                    SpaceTag(spaceId: node.spaceId)
                    Text(spokenVoices(node.label)).font(RobbieFont.bodyMedium).lineLimit(3).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(
                node.id == selected ? Theme.primaryContainer : Theme.surface, in: RoundedRectangle(cornerRadius: 8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(truncateLabel(spokenVoices(node.label), 140)). \(subtitle)")
    }
}

private func nodeSubtitle(_ index: GraphIndex, _ node: GraphNode) -> String {
    let lines = index.degreeOf(node.id)
    let what: String
    switch node.kind {
    case "entity": what = entityKindName(node.detail)
    case "claim": what = index.status[node.id]?.caption ?? "Claim"
    case "evidence": what = "Note"
    case "mission": what = "Mission"
    default: what = node.kind
    }
    return "\(what) · \(lines) \(lines == 1 ? "connection" : "connections")"
}

/// A node's kind as a small badge: its shape in its colour, with its icon.
struct KindBadge: View {
    var node: GraphNode
    var size: CGFloat

    var body: some View {
        Canvas { context, canvas in
            let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
            let r = min(canvas.width, canvas.height) / 2 * 0.86
            context.fill(nodePath(nodeShape(node.kind), center: c, radius: r), with: .color(GraphColors.kind(node.kind)))
            drawIcon(context, graphIcon(node).lucide, center: c, size: r * 1.15, tint: GraphColors.onNode)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The focused node in words: where it stands, what can be done and what it connects to.
struct GraphDetails: View {
    var index: GraphIndex
    var node: GraphNode
    var hiddenCount: Int
    var onClose: () -> Void
    var onSelect: (String) -> Void
    var onExpand: () -> Void
    var onOpenNote: () -> Void
    var onOpenReview: () -> Void
    var onWithdraw: () -> Void

    private var status: ClaimStatus? { index.status[node.id] }

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(maxWidth: .infinity)
        .background(Theme.dock, in: UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24))
        .shadow(color: .black.opacity(0.25), radius: 10, y: -2)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            head
            Text(spokenVoices(node.label)).font(RobbieFont.titleMedium)
            SpaceTag(spaceId: node.spaceId)
            if !meta.isEmpty {
                Text(meta).font(RobbieFont.bodySmall).foregroundStyle(Theme.onSurfaceVariant)
            }
            buttons
            neighbours
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 16, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var head: some View {
        HStack(spacing: 12) {
            KindBadge(node: node, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(node.kind == "entity" ? entityKindName(node.detail) : graphNodeName(node.kind))
                    .font(RobbieFont.labelMedium)
                    .foregroundStyle(Theme.onSurfaceVariant)
                if let status {
                    Text(status.caption)
                        .font(RobbieFont.labelMedium.weight(status.warning ? .bold : .medium))
                        .foregroundStyle(captionColor(status.standing))
                }
            }
            Spacer(minLength: 0)
            Button(action: onClose) {
                LucideIcon(.x, size: 22).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close details")
        }
    }

    private func captionColor(_ standing: ClaimStanding) -> Color {
        switch standing {
        case .contested: return GraphColors.danger
        case .inDoubt: return GraphColors.doubt
        default: return Theme.onSurfaceVariant
        }
    }

    private var meta: String {
        var parts: [String] = []
        if node.kind == "claim", let detail = node.detail, ClaimState.fromWire(detail) == nil {
            parts.append(detail.replacingOccurrences(of: "_", with: " "))
        }
        if node.kind == "evidence", let detail = node.detail { parts.append(sourceLabel(detail)) }
        if node.kind == "mission", let detail = node.detail {
            parts.append(detail.replacingOccurrences(of: "_", with: " "))
        }
        if let at = node.at { parts.append(dayLabel(at)) }
        return parts.joined(separator: " · ")
    }

    private var buttons: some View {
        FlowLayout {
            if hiddenCount > 0 {
                Button("Show \(hiddenCount) more connection\(hiddenCount == 1 ? "" : "s")", action: onExpand)
                    .buttonStyle(.bordered)
            }
            if node.kind == "evidence" {
                Button("Open note", action: onOpenNote).buttonStyle(FilledButtonStyle(minHeight: 44)).fixedSize()
            }
            if status?.needsReview == true {
                Button("Review", action: onOpenReview).buttonStyle(FilledButtonStyle(minHeight: 44)).fixedSize()
            }
            if node.kind == "claim" && status?.faded != true {
                Button(action: onWithdraw) { Text("Withdraw…").foregroundStyle(GraphColors.danger) }
                    .buttonStyle(OutlinedButtonStyle(minHeight: 44))
                    .fixedSize()
            }
        }
    }

    /// Contradictions first, then what it rests on (the citation), then the rest.
    private var sorted: [GraphNeighbour] {
        func rank(_ kind: String) -> Int {
            switch kind {
            case "contradicts", "refutes": return 0
            case "supports": return 1
            case "depends_on": return 2
            default: return 3
            }
        }
        return index.neighbours(node.id).sorted { rank($0.edge.kind) < rank($1.edge.kind) }
    }

    @ViewBuilder private var neighbours: some View {
        let sorted = sorted
        if sorted.isEmpty {
            Text("Connected to nothing else.").font(RobbieFont.bodyMedium)
        } else {
            Divider()
            ForEach(Array(sorted.enumerated()), id: \.offset) { neighbour($0.element) }
        }
    }

    private func neighbour(_ item: GraphNeighbour) -> some View {
        let danger = edgeStyle(item.edge.kind).danger
        return Button { onSelect(item.other.id) } label: {
            HStack(spacing: 12) {
                KindBadge(node: item.other, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(graphEdgeCaption(item.edge, outgoing: item.outgoing))
                        .font(RobbieFont.labelSmall.weight(danger ? .bold : .medium))
                        .foregroundStyle(danger ? GraphColors.danger : Theme.onSurfaceVariant)
                    Text(spokenVoices(item.other.label)).font(RobbieFont.bodyMedium).lineLimit(3).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// What the shapes, the outlines and the lines mean.
struct GraphLegend: View {
    var onClose: () -> Void

    let kinds: [(String, NodeShape, Color, Lucide)] = [
        ("Person", .circle, GraphColors.entity, .user),
        ("Company or group", .circle, GraphColors.entity, .building2),
        ("Project", .circle, GraphColors.entity, .folderKanban),
        ("Place", .circle, GraphColors.entity, .mapPin),
        ("Claim", .roundedSquare, GraphColors.claim, .quote),
        ("Note", .hexagon, GraphColors.evidence, .fileText),
        ("Mission", .diamond, GraphColors.mission, .flag),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                head
                SectionLabel(text: "Shape and icon: what it is")
                FlowLayout(spacing: 12, lineSpacing: 6) {
                    ForEach(0..<kinds.count, id: \.self) { i in
                        item(kinds[i].0) {
                            NodeGlyph(shape: kinds[i].1, color: kinds[i].2, icon: kinds[i].3, size: 32, filled: true)
                        }
                    }
                }
                SectionLabel(text: "Outline and badge: where a claim stands")
                FlowLayout(spacing: 12, lineSpacing: 6) {
                    ForEach(ClaimStanding.allCases, id: \.self) { standing in
                        item(standing.label) { ClaimGlyph(standing: standing, size: 44) }
                    }
                }
                Text("A “+3” badge means three connections are not shown yet: tap it.")
                    .font(RobbieFont.bodySmall)
                SectionLabel(text: "Lines")
                FlowLayout(spacing: 12, lineSpacing: 6) {
                    ForEach(graphEdgeKinds, id: \.self) { kind in
                        item(edgeKindChipName(kind)) { EdgeSample(kind: kind, width: 40) }
                    }
                }
            }
            .padding(12)
        }
        .frame(maxHeight: 360)
        .background(Theme.dock, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
    }

    private var head: some View {
        HStack {
            Text("What you are looking at").font(RobbieFont.titleSmall).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: onClose) { LucideIcon(.x, size: 20).frame(width: 44, height: 44) }
                .accessibilityLabel("Close legend")
        }
    }

    private func item<Mark: View>(_ name: String, @ViewBuilder mark: () -> Mark) -> some View {
        HStack(spacing: 6) {
            mark()
            Text(name).font(RobbieFont.bodySmall)
        }
        .accessibilityElement(children: .combine)
    }
}
