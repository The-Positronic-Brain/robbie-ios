import RobbieKit
import SwiftUI

/*
 The shared vocabulary of every screen: a kind is a shape, an icon and a colour, a state is an
 outline or a badge. The home, missions, review, search and the map draw the same things the
 same way.
 */

/// A node as the map draws it. Decorative: the row that uses it says the same in words.
struct NodeGlyph: View {
    var shape: NodeShape
    var outline: Outline = .solid
    var color: Color
    var icon: Lucide
    var size: CGFloat = 40
    var filled = false
    var onFilled: Color = GraphColors.onNode
    var faded = false
    var struck = false

    var body: some View {
        Canvas { context, canvas in draw(context, canvas) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ canvas: CGSize) {
        let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
        let r = min(canvas.width, canvas.height) * 0.40
        let a: Double = faded ? 0.45 : 1
        let path = nodePath(shape, center: c, radius: r)
        context.fill(path, with: .color(color.opacity(filled ? a : 0.14 * a)))
        context.stroke(path, with: .color(color.opacity(a)), style: nodeStroke(1.6, outline))
        drawIcon(context, icon, center: c, size: r, tint: filled ? onFilled : color, alpha: a)
        if struck {
            var strike = Path()
            strike.move(to: CGPoint(x: c.x - r * 1.05, y: c.y + r * 0.55))
            strike.addLine(to: CGPoint(x: c.x + r * 1.05, y: c.y - r * 0.55))
            context.stroke(strike, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }
}

/**
 A mission as every client draws it: the amber diamond with a flag. A draft is hollow and
 dashed, active solid, blocked wears a pause, in review a ring in the action colour, done a
 check, abandoned is faded and struck through.
 */
struct MissionGlyph: View {
    var state: String
    var size: CGFloat = 40

    var body: some View {
        Canvas { context, canvas in draw(context, canvas) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private var icon: Lucide {
        switch state {
        case MissionStates.blocked: return .circlePause
        case MissionStates.done: return .circleCheck
        default: return .flag
        }
    }

    private func draw(_ context: GraphicsContext, _ canvas: CGSize) {
        let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
        let r = min(canvas.width, canvas.height) * 0.34
        let path = nodePath(.diamond, center: c, radius: r)
        let mission = GraphColors.mission
        switch state {
        case MissionStates.draft:
            context.fill(path, with: .color(mission.opacity(0.14)))
            context.stroke(path, with: .color(mission), style: nodeStroke(1.6, .dashed))
            drawIcon(context, icon, center: c, size: r * 0.95, tint: mission)
        case MissionStates.abandoned:
            context.fill(path, with: .color(mission.opacity(0.35)))
            drawIcon(context, icon, center: c, size: r * 0.95, tint: GraphColors.onNode, alpha: 0.6)
            var strike = Path()
            strike.move(to: CGPoint(x: c.x - r * 1.1, y: c.y + r * 0.6))
            strike.addLine(to: CGPoint(x: c.x + r * 1.1, y: c.y - r * 0.6))
            context.stroke(strike, with: .color(mission), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        default:
            if state == MissionStates.review {
                drawRing(context, .diamond, center: c, radius: r, gap: 3.5, color: Theme.primary, width: 2)
            }
            if state == MissionStates.blocked {
                drawRing(context, .diamond, center: c, radius: r, gap: 3.5, color: GraphColors.doubt, width: 2)
            }
            context.fill(path, with: .color(mission.opacity(state == MissionStates.done ? 0.75 : 1)))
            drawIcon(context, icon, center: c, size: r * 0.95, tint: GraphColors.onNode)
        }
    }
}

/// A claim with its standing, as the map draws it.
struct ClaimGlyph: View {
    var standing: ClaimStanding
    var size: CGFloat = 32

    var body: some View {
        Canvas { context, canvas in draw(context, canvas) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ canvas: CGSize) {
        let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
        let r = min(canvas.width, canvas.height) * 0.28
        let proposed = standing == .proposed
        let faded = standing == .withdrawn
        let path = nodePath(.roundedSquare, center: c, radius: r)
        if proposed {
            context.fill(path, with: .color(GraphColors.claim.opacity(0.14)))
            context.stroke(path, with: .color(GraphColors.claim), style: nodeStroke(1.75, .dashed))
        } else {
            context.fill(path, with: .color(GraphColors.claim.opacity(faded ? 0.45 : 1)))
        }
        drawClaimStanding(context, standing, .roundedSquare, center: c, radius: r, kindColor: GraphColors.claim)
        drawIcon(
            context, .quote, center: c, size: r * 1.1, tint: proposed ? GraphColors.claim : GraphColors.onNode,
            alpha: faded ? 0.6 : 1
        )
        drawStandingBadge(context, standing, center: c, radius: r, badgeRadius: r * 0.55)
    }
}

/// The product's mark: a note supporting a claim about someone.
struct BrandMark: View {
    var size: CGFloat = 30

    var body: some View {
        Canvas { context, canvas in
            let w = canvas.width
            let r = w * 0.17
            let a = CGPoint(x: w * 0.22, y: w * 0.74)
            let b = CGPoint(x: w * 0.52, y: w * 0.26)
            let c = CGPoint(x: w * 0.82, y: w * 0.70)
            var line = Path()
            line.move(to: a)
            line.addLine(to: b)
            line.addLine(to: c)
            context.stroke(line, with: .color(Theme.outline), style: StrokeStyle(lineWidth: w * 0.05, lineCap: .round))
            context.fill(nodePath(.hexagon, center: a, radius: r), with: .color(GraphColors.evidence))
            context.fill(nodePath(.roundedSquare, center: b, radius: r), with: .color(GraphColors.claim))
            context.fill(nodePath(.circle, center: c, radius: r), with: .color(GraphColors.entity))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
