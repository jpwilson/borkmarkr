import SwiftUI
import UIKit

/// The wheel's geometry, shapes and depth, shared by `QuickFileWheelView`
/// (the filing screen, triage, the share sheet) and the chips.

// MARK: - Geometry

/// Where everything on a dial of a given diameter sits. Angles are measured
/// clockwise from 12 o'clock.
///
/// Referenced to direction B's 360 pt artboard (B-QuickFile.dc.html), so its
/// numbers copy straight across: B draws each slab to r 159 / r 85 with an
/// 18 pt round-join stroke, so the visible slab runs from 76 to 168 with 9 pt
/// corners and a 7 pt parallel gap. Hit regions follow the same radii
/// (`Tests/QuickFileDialGeometryTests.swift` pins them).
struct QuickFileDialGeometry {
    let size: CGFloat

    /// B's artboard.
    static let reference: CGFloat = 360

    init(diameter: CGFloat) { size = diameter }

    /// 1 at the 360 pt reference size.
    var scale: CGFloat { size / Self.reference }
    var centre: CGPoint { CGPoint(x: size / 2, y: size / 2) }
    /// The slabs' outer edge, leaving room at the rim for the lit one to lift.
    var outer: CGFloat { 168 * scale }
    var inner: CGFloat { 76 * scale }
    /// The raised white hub (B: a 132 pt disc).
    var hub: CGFloat { 66 * scale }
    /// Between neighbouring slabs, parallel-sided.
    var gap: CGFloat { 7 * scale }
    var corner: CGFloat { 9 * scale }
    /// How far a lit or chosen slab lifts off the ring, outward.
    var lift: CGFloat { 5 * scale }
    /// The evidence ring: 2 pt, just outside the hub.
    var ringWidth: CGFloat { 2 }
    var ringRadius: CGFloat { hub + 3 * scale }
    /// The clay object on each slab, and the hub's.
    var slabArt: CGFloat { 36 * scale }
    var hubArt: CGFloat { 84 * scale }
    var badge: CGFloat { 30 * scale }
    var labelWidth: CGFloat { 96 * scale }
    var labelHeight: CGFloat { 84 * scale }
    /// The slab labels' text follows the dial down only so far: on a small
    /// dial (triage, a short sheet) B's 9.5 pt caps would fall under 8.2 pt.
    /// Past that, the label's minimum scale factor fits the box instead.
    var textScale: CGFloat { max(scale, 0.86) }
    /// Closer to the centre than this, a finger's angle is too jumpy to turn by.
    var steadyRadius: CGFloat { size * 0.12 }
    /// Under this, a touch is a tap.
    static let tapTravel: CGFloat = 10

    /// A centre tap: inside the hub and halfway across the gap to the slabs.
    var hubReach: CGFloat { (hub + inner) / 2 }
    /// Taps a little past the rim still count as the slab's.
    var rimReach: CGFloat { outer + 16 * scale }

    /// The label's centre. B sets the 96 × 84 label boxes a little further out
    /// at 12 and 6 o'clock (r 124) than at 3 and 9 (r 117), so the tall stack
    /// sits square in the slab whichever way it runs.
    func labelRadius(seat: Int) -> CGFloat { labelRadius(degrees: Double(seat) * 45) }

    func labelPoint(seat: Int) -> CGPoint { labelPoint(degrees: Double(seat) * 45) }

    /// The lit slab's offset: straight out from the centre.
    func liftOffset(seat: Int) -> CGSize { liftOffset(degrees: Double(seat) * 45) }

    // MARK: Continuous (the spinning wheel)

    /// `labelRadius(seat:)` for any angle: 124.5 at 12 and 6, 117.5 at 3
    /// and 9, 121 on the diagonals (`121 + 3.5·cos 2θ` at 360 pt), so a
    /// label travelling round the ring passes through every seat's point.
    func labelRadius(degrees: Double) -> CGFloat {
        (121 + 3.5 * CGFloat(cos(2 * degrees * .pi / 180))) * scale
    }

    func labelPoint(degrees: Double) -> CGPoint {
        point(degrees: degrees, radius: labelRadius(degrees: degrees))
    }

    /// The lit slab's offset at any angle: straight out from the centre.
    func liftOffset(degrees: Double) -> CGSize {
        let p = point(degrees: degrees, radius: lift)
        return CGSize(width: p.x - centre.x, height: p.y - centre.y)
    }

    /// The fixed "All topics" slab's angle (seat 7, 10:30), where the list
    /// enters and leaves the ring.
    static let fadeCentre: Double = 315
    /// Inside this many degrees of `fadeCentre` a slab is wholly gone...
    static let fadeInner: Double = 8
    /// ...and from this far out it is wholly there, so every resting seat
    /// (45° away or more) is fully drawn.
    static let fadeOuter: Double = 40

    /// How much of a slab at `degrees` shows (0...1): 0 under "All topics",
    /// 1 at every other seat, a smooth ramp between.
    static func visibility(degrees: Double) -> Double {
        var d = (degrees - fadeCentre).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 } else if d < -180 { d += 360 }
        let t = (abs(d) - fadeInner) / (fadeOuter - fadeInner)
        let x = min(1, max(0, t))
        return x * x * (3 - 2 * x)
    }

    /// A slab's scale at `degrees`: 0.9 under "All topics", 1 elsewhere.
    static func fadeScale(degrees: Double) -> CGFloat {
        0.9 + 0.1 * CGFloat(visibility(degrees: degrees))
    }

    /// The seat a point is on once the ring has turned `turned` degrees
    /// clockwise from rest, so a tap on a moving ring hits the slab under
    /// the finger. "All topics" does not turn: seat 7 stays where it is.
    func region(at point: CGPoint, turned: Double) -> QuickFileDialRegion {
        let fixed = region(at: point)
        guard case .seat(let seat) = fixed, seat != 7, turned != 0 else { return fixed }
        let radians = -turned * .pi / 180
        let dx = Double(point.x - centre.x), dy = Double(point.y - centre.y)
        let back = region(at: CGPoint(x: centre.x + CGFloat(dx * cos(radians) - dy * sin(radians)),
                                      y: centre.y + CGFloat(dx * sin(radians) + dy * cos(radians))))
        return back == .seat(7) ? fixed : back
    }

    func distance(_ point: CGPoint) -> CGFloat {
        hypot(point.x - centre.x, point.y - centre.y)
    }

    /// Radians clockwise from 12 o'clock, −π…π.
    func angle(of point: CGPoint) -> Double {
        atan2(Double(point.x - centre.x), Double(centre.y - point.y))
    }

    func point(degrees: Double, radius: CGFloat) -> CGPoint {
        let radians = degrees * .pi / 180
        return CGPoint(x: centre.x + radius * CGFloat(sin(radians)),
                       y: centre.y - radius * CGFloat(cos(radians)))
    }

    func region(at point: CGPoint) -> QuickFileDialRegion {
        let r = distance(point)
        if r <= hubReach { return .hub }
        guard r <= rimReach else { return .outside }
        let degrees = angle(of: point) * 180 / .pi
        let turned = (degrees + 22.5 + 720).truncatingRemainder(dividingBy: 360)
        return .seat(Int(turned / 45) % 8)
    }
}

enum QuickFileDialRegion: Equatable {
    case hub, seat(Int), outside
}

// MARK: - Shapes

/// One slab of the ring: an annular sector with parallel-sided gaps to its
/// neighbours and softly rounded corners, like a keycap of clay.
struct QuickFileSlab: Shape {
    /// The slab's middle, degrees clockwise from 12 o'clock (seat × 45 at rest).
    var degrees: Double
    var inner: CGFloat
    var outer: CGFloat
    var gap: CGFloat
    var corner: CGFloat

    init(seat: Int, geometry g: QuickFileDialGeometry) {
        self.init(degrees: Double(seat) * 45, geometry: g)
    }

    init(degrees: Double, geometry g: QuickFileDialGeometry) {
        self.init(degrees: degrees, inner: g.inner, outer: g.outer, gap: g.gap, corner: g.corner)
    }

    init(seat: Int, inner: CGFloat, outer: CGFloat, gap: CGFloat, corner: CGFloat) {
        self.init(degrees: Double(seat) * 45, inner: inner, outer: outer, gap: gap, corner: corner)
    }

    init(degrees: Double, inner: CGFloat, outer: CGFloat, gap: CGFloat, corner: CGFloat) {
        self.degrees = degrees
        self.inner = inner
        self.outer = outer
        self.gap = gap
        self.corner = corner
    }

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        // SwiftUI angles: 0 at 3 o'clock, increasing clockwise on screen.
        let mid = (degrees - 90) * .pi / 180
        let half = 22.5 * .pi / 180
        let inset = Double(gap / 2)
        let a0o = mid - half + asin(inset / Double(outer)), a1o = mid + half - asin(inset / Double(outer))
        let a0i = mid - half + asin(inset / Double(inner)), a1i = mid + half - asin(inset / Double(inner))

        func at(_ angle: Double, _ radius: CGFloat) -> CGPoint {
            CGPoint(x: c.x + radius * CGFloat(cos(angle)), y: c.y + radius * CGFloat(sin(angle)))
        }
        func unit(_ from: CGPoint, _ to: CGPoint) -> CGPoint {
            let dx = to.x - from.x, dy = to.y - from.y
            let length = max(hypot(dx, dy), 0.0001)
            return CGPoint(x: dx / length, y: dy / length)
        }
        func step(_ p: CGPoint, _ d: CGPoint, _ length: CGFloat) -> CGPoint {
            CGPoint(x: p.x + d.x * length, y: p.y + d.y * length)
        }

        let outerStart = at(a0o, outer), outerEnd = at(a1o, outer)
        let innerEnd = at(a1i, inner), innerStart = at(a0i, inner)
        let reach = corner * 2
        let r = min(corner, (outer - inner) / 3)

        var path = Path()
        path.move(to: CGPoint(x: (innerStart.x + outerStart.x) / 2, y: (innerStart.y + outerStart.y) / 2))
        // Up the leading edge, round onto the rim.
        path.addArc(tangent1End: outerStart,
                    tangent2End: step(outerStart, CGPoint(x: -sin(a0o), y: cos(a0o)), reach), radius: r)
        path.addArc(center: c, radius: outer,
                    startAngle: .radians(a0o + Double(r / outer)), endAngle: .radians(a1o - Double(r / outer)),
                    clockwise: false)
        // Round down the trailing edge.
        path.addArc(tangent1End: outerEnd, tangent2End: step(outerEnd, unit(outerEnd, innerEnd), reach), radius: r)
        path.addArc(tangent1End: innerEnd,
                    tangent2End: step(innerEnd, CGPoint(x: sin(a1i), y: -cos(a1i)), reach), radius: r)
        path.addArc(center: c, radius: inner,
                    startAngle: .radians(a1i - Double(r / inner)), endAngle: .radians(a0i + Double(r / inner)),
                    clockwise: true)
        path.addArc(tangent1End: innerStart, tangent2End: step(innerStart, unit(innerStart, outerStart), reach),
                    radius: r)
        path.closeSubpath()
        return path
    }
}

/// A shape's top edge, `depth` deep: what is left of it once a copy moved
/// down by `depth` is cut away. B's `inset 0 1px 0 rgba(255,255,255,.7)`
/// highlight (its `bInner` filter), drawn as a path rather than a filter.
struct QuickFileTopEdge<Base: Shape>: Shape {
    var base: Base
    var depth: CGFloat

    func path(in rect: CGRect) -> Path {
        let full = base.path(in: rect)
        return full.subtracting(full.offsetBy(dx: 0, dy: depth))
    }
}

/// The confirm tick, drawn by trimming.
struct QuickFileCheck: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.14, y: rect.minY + rect.height * 0.54))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.41, y: rect.minY + rect.height * 0.80))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.88, y: rect.minY + rect.height * 0.22))
        return path
    }
}

/// A topic's clay picture in a circle, or its tint and initial when there is
/// no picture to be had.
struct QuickFileArtDisc: View {
    let topicID: String
    let size: CGFloat
    var style: QuickFileStyle = .system

    var body: some View {
        let palette = QuickFileStyle.palette(for: topicID)
        Group {
            if let image = style.art(topicID) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else {
                ZStack {
                    palette.tint
                    Text(QuickFileCopy.initial(topicID))
                        .font(style.display(size * 0.44))
                        .foregroundStyle(palette.deep)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// B's shadows, in Core so the Share Extension draws the same depth as the
/// app (the app's `Lift` lives in App/, which the extension doesn't compile).
enum QuickFileDepth {
    static let warm = Brand.shadow
    /// The ring of resting slabs: `feDropShadow dy 8, σ 9, .16`.
    static let ringOpacity = 0.16
    /// A lit slab, in its own deep colour: `dy 8, σ 7, .28`.
    static let litOpacity = 0.28
}
