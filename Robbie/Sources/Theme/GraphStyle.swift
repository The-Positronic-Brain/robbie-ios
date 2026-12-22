import RobbieKit
import SwiftUI

/**
 The colours of what is stored, from the shared design language. Hue says kind only as a second
 cue: every kind has its own shape and icon, and every state its own outline or badge.

     Claim    rounded square  quote
     Note     hexagon         file-text
     Mission  diamond         flag
     Entity   circle          user, ...
 */
enum GraphColors {
    static let claim = Color.dynamic(0x0072B2, 0x3D9BE0)
    static let evidence = Color.dynamic(0x2F7A2F, 0x4FB35A)
    static let entity = Color.dynamic(0xC06A99, 0xD474A8)
    static let mission = Color.dynamic(0xB8860B, 0xC99412)
    static let onNode = Color.dynamic(0xFFFFFF, 0x070E20)
    static let danger = Color.dynamic(0xC62828, 0xFF7B80)
    /// In doubt: the orange ring with a warning triangle.
    static let doubt = Color.dynamic(0xC2410C, 0xFB923C)
    /// A warning that is not a claim's standing (a blocked mission, say).
    static let warning = Color.dynamic(0xC2410C, 0xFB923C)
    /// Text in the mission's colour on the app's surfaces: the darker shade, for contrast.
    static let missionText = Color.dynamic(0x8A6508, 0xE0B040)

    static func kind(_ kind: String) -> Color {
        switch kind {
        case "claim": return claim
        case "evidence": return evidence
        case "entity": return entity
        default: return mission
        }
    }
}

/// The colour a space is drawn in. Never the only cue: the name is always written too.
func spaceTint(_ spaces: [Space], _ spaceId: String) -> Color {
    let pair = spaceColour(spaces, spaceId)
    return Color.dynamic(pair.light, pair.dark)
}

extension GraphIcon {
    var lucide: Lucide {
        switch self {
        case .claim: return .quote
        case .evidence: return .fileText
        case .mission: return .flag
        case .person: return .user
        case .organization: return .building2
        case .project: return .folderKanban
        case .place: return .mapPin
        case .tag: return .tag
        case .unknown: return .circleDot
        }
    }
}

// MARK: - Silhouettes

/// The silhouette of a node, centred on `c`, with `r` the radius of the circle that holds it.
func nodePath(_ shape: NodeShape, center c: CGPoint, radius r: CGFloat) -> Path {
    switch shape {
    case .circle:
        return Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    case .roundedSquare:
        let h = r * 0.9
        return Path(
            roundedRect: CGRect(x: c.x - h, y: c.y - h, width: 2 * h, height: 2 * h),
            cornerSize: CGSize(width: r * 0.38, height: r * 0.38)
        )
    case .hexagon:
        return polygon(c, r * 1.08, sides: 6)
    case .diamond:
        return polygon(c, r * 1.22, sides: 4)
    }
}

private func polygon(_ c: CGPoint, _ r: CGFloat, sides: Int) -> Path {
    var path = Path()
    for i in 0..<sides {
        let a = -CGFloat.pi / 2 + 2 * CGFloat.pi * CGFloat(i) / CGFloat(sides)
        let point = CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    path.closeSubpath()
    return path
}

/// A node silhouette as a SwiftUI shape, filling the smaller side of its frame.
struct NodeSilhouette: Shape {
    var shape: NodeShape

    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2
        return nodePath(shape, center: CGPoint(x: rect.midX, y: rect.midY), radius: r * 0.92)
    }
}

// MARK: - Strokes

/// The stroke pattern of an outline, in points.
func outlineDash(_ outline: Outline) -> [CGFloat] {
    switch outline {
    case .solid: return []
    case .dashed: return [6, 4]
    case .dotted: return [1.5, 4]
    }
}

func edgeDash(_ dash: Dash) -> [CGFloat] {
    switch dash {
    case .solid: return []
    case .dashed: return [10, 6]
    case .dotted: return [1.5, 5]
    case .longDash: return [18, 7]
    case .dashDot: return [10, 4, 1.5, 4]
    }
}

func nodeStroke(_ width: CGFloat, _ outline: Outline = .solid) -> StrokeStyle {
    StrokeStyle(lineWidth: width, lineCap: .round, dash: outlineDash(outline))
}

// MARK: - Drawing

/// An icon of `size` points centred on `c`.
func drawIcon(
    _ context: GraphicsContext, _ icon: Lucide, center c: CGPoint, size: CGFloat, tint: Color, alpha: Double = 1
) {
    let box = CGRect(x: c.x - size / 2, y: c.y - size / 2, width: size, height: size)
    // The icon is the mask and the tint is what is painted: shading the resolved template image
    // leaves it white in a Canvas, invisible on a pale fill.
    var painted = context
    painted.clipToLayer { mask in mask.draw(mask.resolve(icon.image), in: box) }
    painted.opacity = alpha
    painted.fill(Path(box), with: .color(tint))
}

/// A line between two nodes, trimmed back to their edges, with the kind's dash and end mark.
func drawGraphEdge(
    _ context: GraphicsContext, from a: CGPoint, to b: CGPoint, ra: CGFloat, rb: CGFloat,
    style: EdgeStyle, color: Color, widthScale: CGFloat = 1, arrows: Bool = true
) {
    let dx = b.x - a.x, dy = b.y - a.y
    let length = (dx * dx + dy * dy).squareRoot()
    if length < ra + rb + 2 { return }
    let ux = dx / length, uy = dy / length
    let width = CGFloat(style.width) * widthScale
    let head = (6 + CGFloat(style.width) * 1.6) * (widthScale > 1 ? 1.2 : 1)
    let start = CGPoint(x: a.x + ux * ra, y: a.y + uy * ra)
    let end = CGPoint(x: b.x - ux * rb, y: b.y - uy * rb)
    let mark = arrows ? style.end : LineEnd.none
    // The line stops at the base of a filled arrowhead so a dashed stroke does not poke through.
    let lineEnd = mark == .arrow ? CGPoint(x: end.x - ux * head * 0.7, y: end.y - uy * head * 0.7) : end
    var line = Path()
    line.move(to: start)
    line.addLine(to: lineEnd)
    context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, dash: edgeDash(style.dash)))
    let angle = atan2(uy, ux)
    switch mark {
    case .arrow:
        context.fill(arrowHead(end, angle, head, closed: true), with: .color(color))
    case .openArrow:
        context.stroke(
            arrowHead(end, angle, head, closed: false), with: .color(color),
            style: StrokeStyle(lineWidth: max(width, 1.5), lineCap: .round, lineJoin: .round)
        )
    case .bar:
        let half = head * 0.6
        var bar = Path()
        bar.move(to: CGPoint(x: end.x + uy * half, y: end.y - ux * half))
        bar.addLine(to: CGPoint(x: end.x - uy * half, y: end.y + ux * half))
        context.stroke(bar, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    case .dot:
        let r = max(width * 1.6, 3)
        context.fill(Path(ellipseIn: CGRect(x: end.x - r, y: end.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
    case .none:
        break
    }
}

private func arrowHead(_ tip: CGPoint, _ angle: CGFloat, _ size: CGFloat, closed: Bool) -> Path {
    let spread: CGFloat = 0.45
    var path = Path()
    path.move(to: CGPoint(x: tip.x - size * cos(angle - spread), y: tip.y - size * sin(angle - spread)))
    path.addLine(to: tip)
    path.addLine(to: CGPoint(x: tip.x - size * cos(angle + spread), y: tip.y - size * sin(angle + spread)))
    if closed { path.closeSubpath() }
    return path
}

/// An outline ring around a node's silhouette, `gap` points outside it.
func drawRing(
    _ context: GraphicsContext, _ shape: NodeShape, center c: CGPoint, radius r: CGFloat, gap: CGFloat,
    color: Color, width: CGFloat, outline: Outline = .solid
) {
    context.stroke(nodePath(shape, center: c, radius: r + gap), with: .color(color), style: nodeStroke(width, outline))
}

/**
 A claim's standing drawn around its silhouette: nothing for held, a dashed outline for
 proposed, an orange ring for in doubt, a double red ring for contested, a strike for withdrawn.
 */
func drawClaimStanding(
    _ context: GraphicsContext, _ standing: ClaimStanding, _ shape: NodeShape, center c: CGPoint,
    radius r: CGFloat, kindColor: Color, scale: CGFloat = 1, alpha: Double = 1
) {
    switch standing {
    case .held:
        break
    case .proposed:
        drawRing(context, shape, center: c, radius: r, gap: 3 * scale, color: kindColor.opacity(alpha), width: 1.75, outline: .dashed)
    case .inDoubt:
        drawRing(context, shape, center: c, radius: r, gap: 4 * scale, color: GraphColors.doubt.opacity(alpha), width: 3 * scale)
    case .contested:
        drawRing(context, shape, center: c, radius: r, gap: 3.5 * scale, color: GraphColors.danger.opacity(alpha), width: 2 * scale)
        drawRing(context, shape, center: c, radius: r, gap: 7.5 * scale, color: GraphColors.danger.opacity(alpha), width: 2 * scale)
    case .withdrawn:
        var strike = Path()
        strike.move(to: CGPoint(x: c.x - r * 1.1, y: c.y + r * 0.6))
        strike.addLine(to: CGPoint(x: c.x + r * 1.1, y: c.y - r * 0.6))
        context.stroke(strike, with: .color(kindColor.opacity(alpha)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }
}

/// The badge of a standing, top right of the node.
func drawStandingBadge(
    _ context: GraphicsContext, _ standing: ClaimStanding, center c: CGPoint, radius r: CGFloat,
    badgeRadius: CGFloat, alpha: Double = 1
) {
    let fill: Color
    let icon: Lucide
    switch standing {
    case .inDoubt: (fill, icon) = (GraphColors.doubt, .triangleAlert)
    case .contested: (fill, icon) = (GraphColors.danger, .swords)
    default: return
    }
    let b = CGPoint(x: c.x + r * 0.85, y: c.y - r * 0.85)
    let circle = CGRect(x: b.x - badgeRadius, y: b.y - badgeRadius, width: 2 * badgeRadius, height: 2 * badgeRadius)
    context.fill(Path(ellipseIn: circle), with: .color(fill.opacity(alpha)))
    drawIcon(context, icon, center: b, size: badgeRadius * 1.25, tint: .white, alpha: alpha)
}
