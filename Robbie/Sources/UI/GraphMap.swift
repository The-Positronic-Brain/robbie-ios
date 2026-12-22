import Observation
import RobbieKit
import SwiftUI
import UIKit

/**
 What the map is showing: the focus, what was opened up, the filters and where the camera is.
 The camera is read only by the canvas, so a pan redraws the picture and nothing else.
 */
@MainActor
@Observable
final class MapScene {
    private(set) var index: GraphIndex?
    private(set) var visible: VisibleGraph?
    private(set) var selected: String?
    private(set) var expanded: Set<String> = []
    private(set) var filter = GraphFilter()
    private(set) var camera = Camera(scale: 1, offsetX: 0, offsetY: 0)

    @ObservationIgnored private(set) var radii: [String: Float] = [:]
    @ObservationIgnored private(set) var importance: [String: Float] = [:]
    @ObservationIgnored var layout: [String: GraphPoint] = [:]
    @ObservationIgnored var size = CGSize.zero
    @ObservationIgnored var listMode = false
    @ObservationIgnored var reduceMotion = false
    @ObservationIgnored private var motion: Task<Void, Never>?

    var selectedNode: GraphNode? { selected.flatMap { index?.byId[$0] } }

    func load(_ graph: BeliefGraph?, doubtIds: Set<String>) {
        index = graph.map { GraphIndex($0, doubtIds: doubtIds) }
        radii = [:]
        importance = [:]
        if let index {
            for node in index.graph.nodes {
                let weight = nodeImportance(degree: index.degreeOf(node.id), maxDegree: index.maxDegree)
                importance[node.id] = weight
                radii[node.id] = nodeRadius(weight)
            }
        }
        recompute()
    }

    private func recompute() {
        guard let index else {
            visible = nil
            return
        }
        // A selection from a previous load may name a node that is gone now.
        visible = visibleGraph(index, filter: filter, selected: selectedNode?.id, expanded: expanded)
    }

    func select(_ id: String?) {
        if id == selected { return }
        selected = id
        recompute()
        if let id { fit(neighbourhood(id), sheet: !listMode, onlyIfOffscreen: true) }
    }

    func expand(_ id: String) {
        expanded.insert(id)
        recompute()
        fit(neighbourhood(id), sheet: selected != nil && !listMode)
    }

    /// Brings a node found by name into the picture and focuses it.
    func pick(_ id: String) {
        if visible?.nodeIds.contains(id) == false { expanded.insert(id) }
        selected = nil
        select(id)
    }

    func apply(_ next: GraphFilter) {
        filter = next
        recompute()
    }

    /// Back to the opening view.
    func reset() {
        clear()
        filter = GraphFilter()
        recompute()
        fitAll()
    }

    /// Forgets the focus, for another organization.
    func clear() {
        selected = nil
        expanded = []
        recompute()
    }

    private func neighbourhood(_ id: String) -> [String] {
        guard let index else { return [id] }
        return [id] + index.neighbours(id).filter { index.passes($0.other, filter) }.map(\.other.id)
    }

    // MARK: Camera

    func fitAll(animate: Bool = true, sheet: Bool = false) {
        if let visible { fit(Array(visible.nodeIds), animate: animate, sheet: sheet) }
    }

    private func fit(_ ids: [String], animate: Bool = true, sheet: Bool, onlyIfOffscreen: Bool = false) {
        let points = ids.compactMap { layout[$0] }
        if size.width == 0 || points.isEmpty { return }
        let w = Float(size.width)
        // The details cover the lower half.
        let h = Float(size.height) * (sheet ? 0.46 : 1)
        let pad: Float = 56
        if onlyIfOffscreen {
            let inside = points.allSatisfy {
                let x = camera.toScreenX($0.x), y = camera.toScreenY($0.y)
                return x >= pad && x <= w - pad && y >= pad && y <= h - pad
            }
            if inside { return }
        }
        // Never closer than a little past 1:1 on a fit, and never further out than the zoom allows.
        var target = fitCamera(points, w: w, h: h, padding: pad, maxScale: 1.3)
        if target.scale < minZoom {
            let cx = (points.map(\.x).min()! + points.map(\.x).max()!) / 2
            let cy = (points.map(\.y).min()! + points.map(\.y).max()!) / 2
            target = Camera(scale: minZoom, offsetX: w / 2 - cx * minZoom, offsetY: h / 2 - cy * minZoom)
        }
        move(to: target, animate: animate)
    }

    func zoom(by factor: Float) {
        let h = Float(size.height) * (selected != nil ? 0.46 : 1)
        zoom(by: factor, px: Float(size.width) / 2, py: h / 2)
    }

    func zoom(by factor: Float, px: Float, py: Float) {
        if size.width == 0 { return }
        move(to: camera.zoomAbout(px: px, py: py, factor: factor, minScale: minZoom, maxScale: maxZoom), animate: true)
    }

    func stopMotion() {
        motion?.cancel()
        motion = nil
    }

    /// Drag and pinch.
    func drag(at point: CGPoint, by delta: CGSize, scale: CGFloat) {
        stopMotion()
        camera = camera.transform(
            cx: Float(point.x), cy: Float(point.y), panX: Float(delta.width), panY: Float(delta.height),
            zoom: Float(scale), minScale: minZoom, maxScale: maxZoom
        )
    }

    /// A fast drag keeps gliding.
    func fling(_ velocity: CGPoint) {
        var vx = Float(velocity.x), vy = Float(velocity.y)
        if reduceMotion || vx * vx + vy * vy <= 400 * 400 { return }
        stopMotion()
        motion = Task { [weak self] in
            var last = Date()
            while vx * vx + vy * vy > 30 * 30 {
                do { try await Task.sleep(nanoseconds: 16_000_000) } catch { return }
                guard let self else { return }
                let now = Date()
                let dt = Float(now.timeIntervalSince(last))
                last = now
                self.camera = self.camera.panBy(vx * dt, vy * dt)
                let decay = exp(-4.5 * dt)
                vx *= decay
                vy *= decay
            }
        }
    }

    private func move(to target: Camera, animate: Bool) {
        stopMotion()
        if !animate || reduceMotion {
            camera = target
            return
        }
        let from = camera
        let start = Date()
        motion = Task { [weak self] in
            var t: Float = 0
            while t < 1 {
                do { try await Task.sleep(nanoseconds: 16_000_000) } catch { return }
                t = min(Float(Date().timeIntervalSince(start) / 0.32), 1)
                let e = t * t * (3 - 2 * t)
                self?.camera = Camera(
                    scale: from.scale + (target.scale - from.scale) * e,
                    offsetX: from.offsetX + (target.offsetX - from.offsetX) * e,
                    offsetY: from.offsetY + (target.offsetY - from.offsetY) * e
                )
            }
        }
    }

    // MARK: Hit testing

    /// The visible nodes, the quiet ones first and the focus last, so it is never covered.
    func drawingOrder() -> [GraphNode] {
        guard let index, let visible else { return [] }
        let around = neighboursOfFocus()
        func rank(_ id: String) -> Int { id == selected ? 2 : around?.contains(id) == true ? 1 : 0 }
        return index.graph.nodes.filter { visible.nodeIds.contains($0.id) }.sorted { rank($0.id) < rank($1.id) }
    }

    func neighboursOfFocus() -> Set<String>? {
        guard let index, let id = selectedNode?.id else { return nil }
        return Set(index.neighbours(id).map(\.other.id) + [id])
    }

    /// The node under a tap, and whether it was its "+n" badge, hit-tested exactly as drawn.
    private func hit(_ tap: CGPoint) -> (id: String, badge: Bool)? {
        let zoom = camera.scale
        let look = nodeLook(zoom)
        var best: String?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for node in drawingOrder().reversed() {
            guard let point = layout[node.id], let radius = radii[node.id] else { continue }
            let c = CGPoint(x: CGFloat(camera.toScreenX(point.x)), y: CGFloat(camera.toScreenY(point.y)))
            let r = CGFloat(drawnRadius(radius, zoom))
            if look.badges && visible?.hidden[node.id] != nil
                && hypot(tap.x - c.x - r * 0.85, tap.y - c.y - r * 0.85) <= 16 {
                return (node.id, true)
            }
            let distance = hypot(tap.x - c.x, tap.y - c.y)
            // At least a fingertip, whatever the node's drawn size.
            if distance <= max(r + 6, 22) && distance < bestDistance {
                best = node.id
                bestDistance = distance
            }
        }
        return best.map { ($0, false) }
    }

    /// An empty tap clears the focus.
    func tap(_ point: CGPoint) {
        stopMotion()
        guard let found = hit(point) else {
            select(nil)
            return
        }
        if found.badge { expand(found.id) } else { select(found.id) }
    }
}

/// Drag, pinch, tap and double tap over the canvas; UIKit reports the point between two fingers.
struct MapGestures: UIViewRepresentable {
    var scene: MapScene

    func makeCoordinator() -> Coordinator { Coordinator(scene: scene) }

    func makeUIView(context: Context) -> UIView {
        let view = TouchView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        view.onTouch = { [weak scene] in scene?.stopMotion() }
        let target = context.coordinator
        let pan = UIPanGestureRecognizer(target: target, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: target, action: #selector(Coordinator.pinch(_:)))
        let double = UITapGestureRecognizer(target: target, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: target, action: #selector(Coordinator.tap(_:)))
        tap.require(toFail: double)
        for recognizer in [pan, pinch, double, tap] as [UIGestureRecognizer] {
            recognizer.delegate = target
            view.addGestureRecognizer(recognizer)
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}

    private final class TouchView: UIView {
        var onTouch: (() -> Void)?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            onTouch?()
            super.touchesBegan(touches, with: event)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let scene: MapScene
        private var pinched = false

        init(scene: MapScene) { self.scene = scene }

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            switch gesture.state {
            case .began, .changed:
                if gesture.state == .began { pinched = false }
                if gesture.numberOfTouches > 1 { pinched = true }
                let moved = gesture.translation(in: view)
                gesture.setTranslation(.zero, in: view)
                scene.drag(at: .zero, by: CGSize(width: moved.x, height: moved.y), scale: 1)
            case .ended:
                if !pinched { scene.fling(gesture.velocity(in: view)) }
            default:
                break
            }
        }

        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            guard let view = gesture.view, gesture.state == .changed, gesture.numberOfTouches > 1 else { return }
            pinched = true
            scene.drag(at: gesture.location(in: view), by: .zero, scale: gesture.scale)
            gesture.scale = 1
        }

        @objc func tap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            scene.tap(gesture.location(in: view))
        }

        @objc func doubleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            let point = gesture.location(in: view)
            scene.zoom(by: 2, px: Float(point.x), py: Float(point.y))
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            gestureRecognizer is UIPinchGestureRecognizer || other is UIPinchGestureRecognizer
        }
    }
}
