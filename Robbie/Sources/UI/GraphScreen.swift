import RobbieKit
import SwiftUI
import UIKit

/**
 How what the brain believes hangs together. It opens on the best-connected handful; a tap
 focuses a node, lights its neighbours and gives the full text and the actions. Kind is shape,
 icon and hue, a claim's state is outline, fading and glyph, a line's kind is dash and
 arrowheads, and the whole graph is also a list for anyone the canvas cannot serve.
 */
struct GraphScreen: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State var scene = MapScene()
    @State var listMode = UIAccessibility.isVoiceOverRunning
    @State var legendOpen = false
    @State var searching = false
    @State var query = ""
    @State var withdrawing: Belief?

    private var spaces: [Space] { model.spaces.inDisplayOrder() }
    private var together: Bool { model.graphSpace == nil && spaces.count > 1 }

    private var doubtIds: Set<String> {
        Set((model.review ?? []).filter(\.inDoubt).map(\.id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.loadingGraph { ProgressView().progressViewStyle(.linear) }
            if let error = model.error {
                Text(error)
                    .font(RobbieFont.bodySmall)
                    .foregroundStyle(Theme.error)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
            selector
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(aspectReader)
        .background(Theme.background)
        .navigationTitle("How it connects")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { actions }
        .robbieSnackbar()
        .onAppear { appeared() }
        // Both, whichever is reported first: the fit needs the new nodes and their places.
        .onChange(of: model.graph) { redraw() }
        .onChange(of: doubtIds) { rebuild() }
        .onChange(of: model.graphLayout) { redraw() }
        .onChange(of: listMode) { scene.listMode = listMode }
        .onChange(of: reduceMotion) { scene.reduceMotion = reduceMotion }
        .sheet(item: $withdrawing) { belief in
            WithdrawSheet(statement: spokenVoices(belief.statement)) { model.withdrawBelief(belief, reason: $0) }
        }
    }

    /// The layout is stretched towards the shape of the screen it will mostly be seen on.
    private var aspectReader: some View {
        GeometryReader { proxy in
            Color.clear.onAppear {
                model.screenAspect = Float(proxy.size.height * 0.85 / max(proxy.size.width, 1))
                refresh()
            }
        }
    }

    private func refresh() {
        model.loadGraph()
        model.loadReview()
    }

    private func appeared() {
        scene.listMode = listMode
        scene.reduceMotion = reduceMotion
        // Coming back to the screen keeps the camera where it was.
        if scene.index == nil { redraw() }
    }

    private func rebuild() {
        scene.load(model.graph, doubtIds: doubtIds)
    }

    private func redraw() {
        rebuild()
        scene.layout = model.graphLayout
        scene.fitAll(animate: false)
    }

    @ToolbarContentBuilder private var actions: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                searching.toggle()
                if !searching { query = "" }
            } label: { LucideIcon(.search, size: 22) }
                .accessibilityLabel("Search the graph")
            Button { listMode.toggle() } label: { LucideIcon(listMode ? .circleDot : .listTree, size: 22) }
                .accessibilityLabel(listMode ? "Show graph view" : "Show list view")
            Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                .disabled(model.loadingGraph)
                .accessibilityLabel("Reload graph")
        }
    }

    /**
     Personal, each organization by name, and All: one of them is always the one shown. It
     wraps rather than scrolls, and each name beside its colour is the legend when all are shown.
     */
    @ViewBuilder private var selector: some View {
        if spaces.count > 1 {
            FlowLayout(spacing: 8, lineSpacing: 6) {
                ForEach(spaces, id: \.id) { space in
                    FilterChip(label: space.label, selected: model.graphSpace == space.id) {
                        choose(space.id)
                    } leading: {
                        Circle().fill(spaceTint(model.spaces, space.id)).frame(width: 12, height: 12)
                    }
                }
                FilterChip(label: "All", selected: model.graphSpace == nil) { choose(nil) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
    }

    private func choose(_ spaceId: String?) {
        if spaceId == model.graphSpace { return }
        scene.clear()
        searching = false
        query = ""
        model.chooseGraphSpace(spaceId)
    }

    @ViewBuilder private var content: some View {
        if let index = scene.index, let visible = scene.visible {
            if index.graph.nodes.isEmpty {
                KindEmptyState(
                    shape: .circle, color: GraphColors.entity, icon: .share2, title: "Nothing to connect yet",
                    detail: "Accept a claim in Review and it shows up here, with the notes it rests on."
                )
            } else {
                if searching { searchBar(index) }
                GraphFilterRow(
                    scene: scene, index: index, legendOpen: $legendOpen,
                    canReset: scene.filter.active || !scene.expanded.isEmpty || scene.selected != nil,
                    onReset: {
                        searching = false
                        query = ""
                        scene.reset()
                    }
                )
                stage(index, visible)
            }
        }
    }

    private func searchBar(_ index: GraphIndex) -> some View {
        GraphSearchBar(query: $query, index: index) { node in
            searching = false
            query = ""
            scene.pick(node.id)
        }
    }

    private func stage(_ index: GraphIndex, _ visible: VisibleGraph) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                if listMode {
                    GraphList(index: index, filter: scene.filter, selected: scene.selected) { scene.select($0) }
                } else {
                    GraphCanvas(scene: scene, spaces: together ? spaces : [], allSpaces: model.spaces)
                }
                count(index, visible)
                if !listMode { zoomControls }
                if legendOpen { legend }
                details(index, visible, maxHeight: proxy.size.height * 0.5)
            }
            .onChange(of: proxy.size, initial: true) { _, size in
                let first = scene.size.width == 0
                scene.size = size
                if first { scene.fitAll(animate: false) }
            }
        }
    }

    private func count(_ index: GraphIndex, _ visible: VisibleGraph) -> some View {
        Text(
            "Showing \(visible.nodeIds.count) of \(index.graph.nodes.count)"
                + (index.graph.truncated ? " · newest claims only" : "")
        )
        .font(RobbieFont.labelSmall)
        .foregroundStyle(Theme.onSurfaceVariant)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(Theme.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
        .padding(8)
        .allowsHitTesting(false)
    }

    /// Zoom in, zoom out and fit: the pinch for anyone who cannot or would rather not.
    private var zoomControls: some View {
        VStack(spacing: 0) {
            zoomButton(.zoomIn, "Zoom in") { scene.zoom(by: 1.6) }
            zoomButton(.zoomOut, "Zoom out") { scene.zoom(by: 1 / 1.6) }
            Divider().frame(width: 28)
            zoomButton(.maximize, "Fit graph to screen") { scene.fitAll(sheet: scene.selected != nil) }
        }
        .background(Theme.dock.opacity(0.94), in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .topTrailing)
    }

    private func zoomButton(_ icon: Lucide, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            LucideIcon(icon, size: 22).frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .accessibilityLabel(name)
    }

    private var legend: some View {
        GraphLegend { legendOpen = false }
            .padding(.top, 32)
            .padding(.horizontal, 8)
    }

    private func details(_ index: GraphIndex, _ visible: VisibleGraph, maxHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if let node = scene.selectedNode {
                GraphDetails(
                    index: index, node: node, hiddenCount: visible.hidden[node.id] ?? 0,
                    onClose: { scene.select(nil) },
                    onSelect: { scene.select($0) },
                    onExpand: { scene.expand(node.id) },
                    onOpenNote: { router.open(.note(node.id)) },
                    onOpenReview: { router.open(.review) },
                    onWithdraw: {
                        withdrawing = Belief(
                            id: node.id, spaceId: node.spaceId, statement: node.label, claimType: node.detail
                        )
                    }
                )
                .frame(maxHeight: maxHeight, alignment: .bottom)
                .transition(reduceMotion ? .identity : .move(edge: .bottom))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: scene.selected == nil)
    }
}
