import SwiftUI
import UIKit

// MARK: - The wheel

/// The ring that turns: `QuickFileWheel` drawn, and spun by a finger.
///
/// Seven slabs are a window onto the wheel's list. Slab `k` (an unwrapped
/// list number) sits at `(k − wheel.unwrapped) × 45° + turned`, where
/// `turned` is how far the finger has carried the ring past its resting
/// detent. Seat 7 (10:30) is the fixed "All topics" slab, drawn on top:
/// slabs fade and shrink as they pass under it, which is where the list
/// enters and leaves the ring.
///
/// **Turning.** Dragging round the hub turns the ring with the finger. Each
/// half-detent crossed (22.5° plus 8° of slack, so a resting thumb never
/// chatters) turns the model one detent (`turn`) and ticks; `turned` steps
/// back 45° in the same frame, so nothing jumps. On release the ring springs
/// to the nearest detent, a flick carrying it up to six more, and the model
/// settles once. A movement under 10 pt is a tap: a slab spins to the top
/// (and in `.once` files on landing), "All topics" calls `onMore`, the hub
/// calls `confirm()`.
///
/// **Look.** The dial's Quiet clay: tints from `QuickFileStyle.palette`, a
/// top-edge highlight, one warm shadow for the ring. The slab at the top is
/// lit (deep colour, white text, lifted). Slabs show art and the topic name
/// only; the guess wears ✨, a filing of yours a small check. The hub shows
/// the selection's art inside the evidence ring: dashed for a guess, solid
/// when it is yours; "Not filed yet" is an empty dashed disc.
///
/// **Access.** At accessibility text sizes the ring becomes a ranked list
/// (the top seven entries and "All topics"). Under VoiceOver it is one
/// adjustable element, "Topic". With Reduce Motion nothing rotates: each
/// detent is a quick cross-fade.
struct QuickFileWheelView: View {
    let wheel: QuickFileWheel
    var style: QuickFileStyle
    var diameter: CGFloat
    /// Extra VoiceOver actions from the host (Undo, Done…).
    var actions: [QuickFileWheelAction]

    @Environment(\.dynamicTypeSize) private var typeSize

    init(wheel: QuickFileWheel, style: QuickFileStyle = .system, diameter: CGFloat = 300,
         actions: [QuickFileWheelAction] = []) {
        self.wheel = wheel
        self.style = style
        self.diameter = diameter
        self.actions = actions
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            QuickFileWheelRankedList(wheel: wheel, style: style)
        } else {
            QuickFileWheelRing(wheel: wheel, style: style, diameter: diameter, actions: actions)
                // Fixed geometry: the slabs can't grow with the text.
                .dynamicTypeSize(...DynamicTypeSize.large)
        }
    }

    /// A flick's extra detents: `round(v × 0.15 s ÷ 45°)`, at most 6 either way.
    nonisolated static func flickDetents(_ degreesPerSecond: Double) -> Int {
        let raw = (degreesPerSecond * 0.15 / 45).rounded()
        return Int(max(-6, min(6, raw)))
    }
}

/// A VoiceOver action the host adds to the wheel.
struct QuickFileWheelAction: Identifiable {
    let name: String
    let perform: () -> Void
    var id: String { name }

    init(_ name: String, perform: @escaping () -> Void) {
        self.name = name
        self.perform = perform
    }
}

// MARK: - The driver

/// What turns the ring between detents: the finger's angle past the resting
/// detent (`turned`), the spring that carries it home, and the ticks.
///
/// `turned` is the only thing a frame of motion changes, so following a
/// finger re-renders the ring but never rebuilds the model's list. Whenever
/// `turned` passes a half-detent (plus `slack` for a finger), the model
/// turns one detent and `turned` steps back 45°.
@MainActor @Observable
final class QuickFileWheelDriver {
    /// Degrees clockwise past the resting detent, about ±30.
    private(set) var turned: Double = 0

    /// The model's `unwrapped` after the driver's own last change, so the
    /// view can tell a turn of its own from one made elsewhere (`jump`).
    @ObservationIgnored private(set) var own = 0
    @ObservationIgnored private weak var wheel: QuickFileWheel?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var proxy: QuickFileDisplayLinkProxy?
    @ObservationIgnored private var motion: Motion?
    @ObservationIgnored private var lastTick: CFTimeInterval = 0
    @ObservationIgnored private let haptic = UISelectionFeedbackGenerator()

    static let detent = QuickFileWheel.detent
    static let half = QuickFileWheel.detent / 2
    /// A finger has to go this far past a half-detent to cross it.
    static let slack: Double = 8
    /// Ticks never closer than this.
    static let tickGap: CFTimeInterval = 0.045

    private struct Motion {
        let start: CFTimeInterval
        let travel: Double
        var applied: Double
        let response: Double
        let damping: Double
        let completion: () -> Void
    }

    var isMoving: Bool { motion != nil }

    func attach(_ wheel: QuickFileWheel) {
        guard self.wheel !== wheel else { return }
        self.wheel = wheel
        own = wheel.unwrapped
        turned = 0
    }

    /// Records a model change the view made itself (a step, a tap-spin
    /// under Reduce Motion).
    func adopt() {
        if let wheel { own = wheel.unwrapped }
    }

    /// Turns the ring `delta` degrees (clockwise positive), turning the
    /// model one detent per half-detent crossed.
    func advance(_ delta: Double, slack: Double) {
        guard let wheel, !wheel.isFolded else { return }
        var next = turned + delta
        while next > Self.half + slack {
            wheel.turn(1)
            next -= Self.detent
            tick()
        }
        while next < -(Self.half + slack) {
            wheel.turn(-1)
            next += Self.detent
            tick()
        }
        turned = next
        own = wheel.unwrapped
    }

    /// Springs the ring `travel` degrees, crossing detents (and ticking) on
    /// the way, then calls `completion`. A new touch stops it (`stop`).
    func animate(by travel: Double, response: Double, damping: Double, then completion: @escaping () -> Void) {
        stop()
        guard abs(travel) > 0.01 else {
            land()
            completion()
            return
        }
        haptic.prepare()
        motion = Motion(start: CACurrentMediaTime(), travel: travel, applied: 0,
                        response: response, damping: damping, completion: completion)
        let proxy = QuickFileDisplayLinkProxy { [weak self] in self?.frame() }
        let link = CADisplayLink(target: proxy, selector: #selector(QuickFileDisplayLinkProxy.fire))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.proxy = proxy
        self.link = link
    }

    /// Stops any motion where it is, without its completion.
    func stop() {
        link?.invalidate()
        link = nil
        proxy = nil
        motion = nil
    }

    /// Rests exactly on the detent (Reduce Motion, or the end of a spring).
    func land() {
        if abs(turned) < Self.half { turned = 0 }
    }

    func tick() {
        let now = CACurrentMediaTime()
        guard now - lastTick >= Self.tickGap else { return }
        lastTick = now
        haptic.selectionChanged()
    }

    private func frame() {
        guard var motion else { return stop() }
        let t = CACurrentMediaTime() - motion.start
        let (progress, envelope) = Self.spring(t, response: motion.response, damping: motion.damping)
        let done = abs(motion.travel) * envelope < 0.3 && t > 0.05
        let value = done ? motion.travel : motion.travel * progress
        let delta = value - motion.applied
        motion.applied = value
        self.motion = motion
        advance(delta, slack: 0)
        guard done else { return }
        let completion = motion.completion
        stop()
        land()
        completion()
    }

    /// A spring from 0 to 1: its position and how far it still has to go.
    static func spring(_ t: Double, response: Double, damping: Double) -> (Double, Double) {
        let omega = 2 * Double.pi / max(response, 0.01)
        if damping >= 1 {
            let envelope = exp(-omega * t) * (1 + omega * t)
            return (1 - envelope, envelope)
        }
        let decay = damping * omega
        let wd = omega * (1 - damping * damping).squareRoot()
        let e = exp(-decay * t)
        let x = 1 - e * (cos(wd * t) + decay / wd * sin(wd * t))
        return (x, e * (1 + decay / wd))
    }
}

/// CADisplayLink needs an Objective-C target.
private final class QuickFileDisplayLinkProxy: NSObject {
    let action: @MainActor () -> Void
    init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    @MainActor @objc func fire() { action() }
}

// MARK: - The ring

private struct QuickFileWheelRing: View {
    let wheel: QuickFileWheel
    let style: QuickFileStyle
    let diameter: CGFloat
    let actions: [QuickFileWheelAction]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var driver = QuickFileWheelDriver()
    @State private var finger = Finger()
    @State private var hubOrder = HubOrder()

    /// Each new hub picture is stacked under the ones before it, so the
    /// outgoing picture fades out on top of the incoming one.
    @MainActor private final class HubOrder {
        private var last: String?
        private var current: Double = 0

        /// Lower each time the picture changes (a topic come back to included).
        func zIndex(for key: String) -> Double {
            if key != last {
                last = key
                current -= 1
            }
            return current
        }
    }
    @State private var held: QuickFileDialRegion?
    @State private var bump: CGFloat = 1
    @State private var appeared = false

    /// The finger, in a reference type so following it doesn't re-render.
    @MainActor private final class Finger {
        var active = false
        var turning = false
        var region: QuickFileDialRegion = .outside
        var lastAngle: Double?
        /// Degrees turned before the touch became a drag.
        var pending: Double = 0

        func reset() {
            active = false
            turning = false
            region = .outside
            lastAngle = nil
            pending = 0
        }
    }

    /// One slab on show: which list entry, at what angle.
    private struct Placed: Identifiable {
        let k: Int
        let degrees: Double
        let entry: WheelEntry
        let lit: Bool
        let id: String
    }

    var body: some View {
        let g = QuickFileDialGeometry(diameter: diameter)
        let placed = placedSlabs()
        // A turn the driver didn't make (a jump, a redeal), or any turn under
        // Reduce Motion: the slabs cross-fade rather than slide.
        let crossfade = reduceMotion || driver.own != wheel.unwrapped
        ZStack {
            // One shadow for the whole ring.
            ZStack {
                ForEach(placed) { slab($0, g) }
                allTopicsSlab(g)
            }
            .frame(width: g.size, height: g.size)
            .compositingGroup()
            .shadow(color: QuickFileDepth.warm.opacity(QuickFileDepth.ringOpacity), radius: 9, y: 8)
            ForEach(placed) { label($0, g) }
            allTopicsLabel(g)
            ForEach(placed) { mark($0, g) }
            hub(g)
        }
        .frame(width: g.size, height: g.size)
        .animation(crossfade ? .easeOut(duration: reduceMotion ? 0.12 : 0.18) : nil, value: wheel.unwrapped)
        .animation(.easeInOut(duration: 0.16), value: wheel.revision)
        .scaleEffect(reduceMotion ? 1 : (wheel.isFolded ? 0.82 : (appeared ? 1 : 0.92)))
        .opacity(wheel.isFolded ? 0 : (appeared ? 1 : 0))
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.32, dampingFraction: 0.78),
                   value: appeared)
        .animation(.easeIn(duration: reduceMotion ? 0.12 : 0.16), value: wheel.isFolded)
        .contentShape(Rectangle())
        .gesture(drag(g))
        .onAppear {
            driver.attach(wheel)
            appeared = true
        }
        .onDisappear { driver.stop() }
        .onChange(of: wheel.unwrapped) { _, _ in
            // Elsewhere moved the model: rest on the new detent.
            if !driver.isMoving, !finger.active, driver.own != wheel.unwrapped {
                driver.stop()
                driver.land()
                driver.adopt()
            }
        }
        .sensoryFeedback(trigger: wheel.isFolded) { _, folded in folded ? .impact(weight: .medium) : nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(QuickFileCopy.dialLabel)
        .accessibilityValue(wheel.spokenValue)
        .accessibilityIdentifier("quickfile-wheel")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: wheel.step(1)
            case .decrement: wheel.step(-1)
            @unknown default: break
            }
            driver.adopt()
        }
        .accessibilityAction {
            if wheel.mode == .once { wheel.confirm() }
        }
        .accessibilityActions {
            Button(QuickFileCopy.allTopics) { wheel.more() }
            ForEach(actions) { action in
                Button(action.name) { action.perform() }
            }
        }
    }

    // MARK: Placing

    private func placedSlabs() -> [Placed] {
        let u = wheel.unwrapped
        let turned = reduceMotion ? 0 : driver.turned
        var out: [Placed] = []
        for k in (u - 2)...(u + 8) {
            let degrees = Double(k - u) * QuickFileWheel.detent + turned
            // Only the stretch between "All topics" and itself, the long way.
            guard degrees >= -45, degrees <= 315,
                  QuickFileDialGeometry.visibility(degrees: degrees) > 0.001 else { continue }
            // Keyed by entry and seat: a turn of the model replaces every
            // slab in the same frame (invisible while sliding, a cross-fade
            // otherwise).
            out.append(Placed(k: k, degrees: degrees, entry: wheel.entry(unwrapped: k), lit: k == u,
                              id: "\(k)@\(k - u)#\(wheel.revision)"))
        }
        return out
    }

    private func palette(_ entry: WheelEntry) -> CategoryPalette {
        entry.item.topicID.map { QuickFileStyle.palette(for: $0) } ?? NeutralPalette.value
    }

    /// The lit slab lifts as it nears 12 o'clock.
    private func lift(_ p: Placed, _ g: QuickFileDialGeometry) -> CGSize {
        guard p.lit else { return .zero }
        let near = max(0, 1 - abs(p.degrees) / 45)
        let offset = g.liftOffset(degrees: p.degrees)
        return CGSize(width: offset.width * near, height: offset.height * near)
    }

    private func anchor(_ degrees: Double, _ g: QuickFileDialGeometry) -> UnitPoint {
        let point = g.labelPoint(degrees: degrees)
        return UnitPoint(x: point.x / g.size, y: point.y / g.size)
    }

    // MARK: Slabs

    private func slab(_ p: Placed, _ g: QuickFileDialGeometry) -> some View {
        let palette = palette(p.entry)
        let shape = QuickFileSlab(degrees: p.degrees, geometry: g)
        let unfiled = p.entry.item == .unfiled
        let rest = unfiled ? Brand.paper : palette.tint
        let deep = unfiled ? Brand.sandInk : palette.deep
        return ZStack {
            shape.fill(rest)
            if unfiled {
                shape.stroke(Brand.dashed, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            }
            shape.fill(deep).opacity(p.lit ? 1 : 0)
            QuickFileTopEdge(base: shape, depth: 1.5 * g.scale)
                .fill(Color.white.opacity(p.lit ? 0.32 : 0.7))
        }
        .frame(width: g.size, height: g.size)
        .shadow(color: deep.opacity(p.lit ? QuickFileDepth.litOpacity : 0), radius: p.lit ? 7 : 0, y: p.lit ? 8 : 0)
        .offset(lift(p, g))
        .scaleEffect(QuickFileDialGeometry.fadeScale(degrees: p.degrees), anchor: anchor(p.degrees, g))
        .scaleEffect(held == .seat(Int(((p.degrees / 45).rounded()))) && !reduceMotion ? 0.97 : 1,
                     anchor: anchor(p.degrees, g))
        .opacity(QuickFileDialGeometry.visibility(degrees: p.degrees))
        .zIndex(p.lit ? 1 : 0)
        .transition(.opacity)
    }

    private func label(_ p: Placed, _ g: QuickFileDialGeometry) -> some View {
        let k = g.scale
        let palette = palette(p.entry)
        let colour = p.lit ? Color.white : (p.entry.item == .unfiled ? Brand.sandInk : palette.deep)
        return VStack(spacing: 0) {
            switch p.entry.item {
            case .topic(let id):
                QuickFileArtDisc(topicID: id, size: smallArt(g), style: style)
                    .background(Circle().fill(Color.white).padding(-2 * k))
                    .shadow(color: QuickFileDepth.warm.opacity(0.20), radius: 5 * k, y: 4 * k)
                Color.clear.frame(height: (g.size < 262 ? 4 : 6) * k)
                name(QuickFileCopy.topicName(id), g)
            case .unfiled:
                ZStack {
                    Circle().fill(Color.white.opacity(p.lit ? 0.2 : 0.6))
                    Circle().strokeBorder(p.lit ? Color.white.opacity(0.7) : Brand.dashed,
                                          style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                }
                .frame(width: g.slabArt, height: g.slabArt)
                Color.clear.frame(height: 6 * k)
                name("Not filed", g)
            }
        }
        .foregroundStyle(colour)
        .multilineTextAlignment(.center)
        .frame(width: g.labelWidth, height: g.labelHeight)
        .position(g.labelPoint(degrees: p.degrees))
        .frame(width: g.size, height: g.size)
        .offset(lift(p, g))
        .scaleEffect(QuickFileDialGeometry.fadeScale(degrees: p.degrees), anchor: anchor(p.degrees, g))
        .opacity(QuickFileDialGeometry.visibility(degrees: p.degrees))
        .zIndex(p.lit ? 1 : 0)
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    /// Under 262 pt the slab art gives up a little height, so a two-line
    /// name has room and never meets the next slab's picture.
    private func smallArt(_ g: QuickFileDialGeometry) -> CGFloat {
        g.size < 262 ? g.slabArt * 0.84 : g.slabArt
    }

    /// The topic's name: one or two lines, scaled down rather than clipped.
    /// Under 262 pt a name that needs two lines is set a little smaller
    /// (12 rather than 13.5), so its second line clears the art of the slab
    /// below ("Anime & comics" over "Cars & motors" at 232 pt).
    @ViewBuilder
    private func name(_ text: String, _ g: QuickFileDialGeometry) -> some View {
        if g.size < 262 {
            ViewThatFits(in: .horizontal) {
                nameText(text, size: 13.5 * g.textScale, lines: 1)
                nameText(text, size: 12 * g.textScale, lines: 2)
            }
        } else {
            nameText(text, size: 13.5 * g.textScale, lines: 2)
        }
    }

    private func nameText(_ text: String, size: CGFloat, lines: Int) -> some View {
        Text(text)
            .font(style.ui(size, .bold))
            .lineLimit(lines)
            // Shrinks to fit the label box rather than clipping.
            .minimumScaleFactor(lines == 1 ? 1 : 0.6)
            .fixedSize(horizontal: lines == 1, vertical: false)
    }

    /// ✨ for the guess, a small check for a filing of yours.
    @ViewBuilder
    private func mark(_ p: Placed, _ g: QuickFileDialGeometry) -> some View {
        let at = g.point(degrees: p.degrees + 13, radius: g.outer - 14 * g.scale)
        let lift = lift(p, g)
        Group {
            switch p.entry.mark {
            case .guess:
                Text("✨")
                    .font(.system(size: 11 * g.scale))
                    .frame(width: 20 * g.scale, height: 20 * g.scale)
                    .background(Circle().fill(Color.white))
                    .shadow(color: QuickFileDepth.warm.opacity(0.2), radius: 3, y: 1)
            case .yours:
                let palette = palette(p.entry)
                ZStack {
                    Circle().fill(palette.deep)
                    Circle().strokeBorder(Color.white, lineWidth: 2 * g.scale)
                    QuickFileCheck()
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2 * g.scale, lineCap: .round, lineJoin: .round))
                        .frame(width: 9 * g.scale, height: 9 * g.scale)
                }
                .frame(width: 22 * g.scale, height: 22 * g.scale)
                .shadow(color: palette.deep.opacity(0.25), radius: 3, y: 2)
            case .none:
                EmptyView()
            }
        }
        .position(x: at.x + lift.width, y: at.y + lift.height)
        .frame(width: g.size, height: g.size)
        .opacity(QuickFileDialGeometry.visibility(degrees: p.degrees))
        .zIndex(2)
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    // MARK: All topics

    private func allTopicsSlab(_ g: QuickFileDialGeometry) -> some View {
        let shape = QuickFileSlab(seat: QuickFileWheel.allTopicsSeat, geometry: g)
        return ZStack {
            shape.fill(Brand.offWhite)
            QuickFileTopEdge(base: shape, depth: 1.5 * g.scale).fill(Color.white.opacity(0.7))
        }
        .frame(width: g.size, height: g.size)
        .scaleEffect(held == .seat(QuickFileWheel.allTopicsSeat) && !reduceMotion ? 0.97 : 1,
                     anchor: anchor(QuickFileDialGeometry.fadeCentre, g))
        .animation(.easeOut(duration: 0.1), value: held)
        .zIndex(5)
    }

    private func allTopicsLabel(_ g: QuickFileDialGeometry) -> some View {
        let k = g.scale
        return VStack(spacing: 0) {
            ZStack {
                Circle().fill(Color.white)
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16 * k, weight: .medium))
                    .foregroundStyle(Brand.sandInk)
            }
            .frame(width: g.slabArt, height: g.slabArt)
            .shadow(color: QuickFileDepth.warm.opacity(0.16), radius: 5 * k, y: 4 * k)
            Color.clear.frame(height: 6 * k)
            name(QuickFileCopy.allTopics, g)
        }
        .foregroundStyle(Brand.sandInk)
        .multilineTextAlignment(.center)
        .frame(width: g.labelWidth, height: g.labelHeight)
        .position(g.labelPoint(seat: QuickFileWheel.allTopicsSeat))
        .frame(width: g.size, height: g.size)
        .scaleEffect(held == .seat(QuickFileWheel.allTopicsSeat) && !reduceMotion ? 0.97 : 1,
                     anchor: anchor(QuickFileDialGeometry.fadeCentre, g))
        .zIndex(5)
        .allowsHitTesting(false)
    }

    // MARK: Hub

    private var hubKey: String {
        "\(wheel.selection.item.topicID ?? "-")|\(wheel.revision)"
    }

    /// The hub's art cross-dissolves: the new topic is drawn at once, under
    /// the old one, which fades out on top of it. Never through an empty
    /// disc, however fast the ring turns.
    private func hub(_ g: QuickFileDialGeometry) -> some View {
        let selection = wheel.selection
        let key = hubKey
        return ZStack {
            hubDisc(g)
            evidenceRing(g, selection)
            // Its own layer, so the pictures' order is among themselves and
            // always above the disc.
            ZStack {
                hubContent(g, selection)
                    .id(key)
                    .zIndex(hubOrder.zIndex(for: key))
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .frame(width: g.hub * 2, height: g.hub * 2)
        .animation(.easeOut(duration: reduceMotion ? 0.12 : 0.14), value: hubKey)
        .scaleEffect(held == .hub && !reduceMotion ? 0.95 : bump)
        .animation(.easeOut(duration: 0.1), value: held == .hub)
        .zIndex(6)
        .allowsHitTesting(false)
    }

    /// The raised white disc (B: two warm drops, a soft shade inside its
    /// lower edge).
    private func hubDisc(_ g: QuickFileDialGeometry) -> some View {
        let k = g.scale
        return Circle()
            .fill(Color.white)
            .overlay {
                Circle()
                    .stroke(QuickFileDepth.warm.opacity(0.10), lineWidth: 8 * k)
                    .padding(-4 * k)
                    .offset(y: -3 * k)
                    .blur(radius: 3 * k)
                    .mask(Circle())
            }
            .shadow(color: QuickFileDepth.warm.opacity(0.10), radius: 2 * k, y: 2 * k)
            .shadow(color: QuickFileDepth.warm.opacity(0.20), radius: 14 * k, y: 14 * k)
    }

    /// Dashed for a guess, solid when the filing is the person's (theirs
    /// before, or one they spun to); faint for "Not filed yet".
    private func evidenceRing(_ g: QuickFileDialGeometry, _ selection: WheelEntry) -> some View {
        let diameter = g.ringRadius * 2
        return ZStack {
            switch selection.item {
            case .unfiled:
                Circle().stroke(QuickFileStyle.inkFaint.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
            case .topic(let id):
                let colour = QuickFileStyle.palette(for: id).mid
                if selection.mark == .guess {
                    Circle().stroke(colour, style: StrokeStyle(lineWidth: g.ringWidth, dash: [5 * g.scale, 4 * g.scale]))
                } else {
                    Circle().stroke(colour, lineWidth: g.ringWidth)
                }
            }
        }
        .frame(width: diameter, height: diameter)
    }

    @ViewBuilder
    private func hubContent(_ g: QuickFileDialGeometry, _ selection: WheelEntry) -> some View {
        let k = g.scale
        switch selection.item {
        case .topic(let id):
            QuickFileArtDisc(topicID: id, size: g.hubArt, style: style)
        case .unfiled:
            VStack(spacing: 6 * k) {
                Circle()
                    .strokeBorder(QuickFileStyle.inkFaint, style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                    .background(Circle().fill(QuickFileStyle.paper))
                    .frame(width: 56 * k, height: 56 * k)
                Text("Not filed")
                    .font(style.ui(12.5 * k, .semibold))
                    .foregroundStyle(QuickFileStyle.inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: g.hub * 1.6)
        }
    }

    private func pressBump() {
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.08)) {
            bump = 0.95
        } completion: {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { bump = 1 }
        }
    }

    // MARK: Gesture

    private func drag(_ g: QuickFileDialGeometry) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                guard !wheel.isFolded else { return }
                let finger = self.finger
                if !finger.active {
                    finger.active = true
                    driver.stop()
                    finger.region = g.region(at: value.startLocation, turned: reduceMotion ? 0 : driver.turned)
                    finger.lastAngle = g.distance(value.startLocation) > g.steadyRadius
                        ? g.angle(of: value.startLocation) : nil
                    wheel.touch()
                    if finger.region != .outside { held = finger.region }
                }
                let delta = follow(value.location, g)
                if !finger.turning {
                    finger.pending += delta
                    if hypot(value.translation.width, value.translation.height) >= QuickFileDialGeometry.tapTravel {
                        finger.turning = true
                        if held != nil { held = nil }
                        turn(by: finger.pending)
                    }
                } else {
                    turn(by: delta)
                }
            }
            .onEnded { value in
                let finger = self.finger
                guard finger.active else { return }
                let region = finger.region
                let tapped = !finger.turning
                finger.reset()
                if held != nil { held = nil }
                if tapped {
                    tap(region)
                } else {
                    release(flick: angularVelocity(value, g))
                }
            }
    }

    /// The finger's angle change since the last event, in degrees
    /// (clockwise positive); nothing close to the centre, where it's jumpy.
    private func follow(_ point: CGPoint, _ g: QuickFileDialGeometry) -> Double {
        guard g.distance(point) > g.steadyRadius else {
            finger.lastAngle = nil
            return 0
        }
        let angle = g.angle(of: point)
        defer { finger.lastAngle = angle }
        guard let last = finger.lastAngle else { return 0 }
        var delta = angle - last
        if delta > .pi { delta -= 2 * .pi } else if delta < -.pi { delta += 2 * .pi }
        return delta * 180 / .pi
    }

    private func turn(by degrees: Double) {
        guard degrees != 0 else { return }
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.12)) {
                driver.advance(degrees, slack: QuickFileWheelDriver.slack)
            }
        } else {
            driver.advance(degrees, slack: QuickFileWheelDriver.slack)
        }
    }

    /// Degrees a second, clockwise positive, from the lift-off velocity.
    private func angularVelocity(_ value: DragGesture.Value, _ g: QuickFileDialGeometry) -> Double {
        let dx = Double(value.location.x - g.centre.x), dy = Double(value.location.y - g.centre.y)
        let r2 = dx * dx + dy * dy
        guard r2 > Double(g.steadyRadius * g.steadyRadius) else { return 0 }
        let v = value.velocity
        return (dx * Double(v.height) - dy * Double(v.width)) / r2 * 180 / .pi
    }

    /// Lift-off: spring to the nearest detent, a flick adding up to six,
    /// then settle once.
    private func release(flick velocity: Double) {
        if reduceMotion {
            driver.stop()
            let nearest = (driver.turned / QuickFileWheel.detent).rounded() * QuickFileWheel.detent
            withAnimation(.easeOut(duration: 0.12)) {
                driver.advance(nearest - driver.turned, slack: 0)
                driver.land()
            }
            wheel.settle()
            return
        }
        let extra = QuickFileWheelView.flickDetents(velocity)
        let target = ((driver.turned / QuickFileWheel.detent).rounded() + Double(extra)) * QuickFileWheel.detent
        let travel = target - driver.turned
        let response = extra == 0 ? 0.28 : 0.32 + 0.06 * Double(abs(extra))
        driver.animate(by: travel, response: response, damping: extra == 0 ? 0.82 : 1) {
            wheel.settle()
        }
    }

    private func tap(_ region: QuickFileDialRegion) {
        switch region {
        case .outside:
            rest { wheel.settle() }
        case .hub:
            rest {
                if !wheel.confirm() { pressBump() }
            }
        case .seat(let seat) where seat == QuickFileWheel.allTopicsSeat:
            rest {
                wheel.settle()
                wheel.more()
            }
        case .seat(let seat):
            spin(toSeat: seat)
        }
    }

    /// Brings a ring caught mid-turn back to rest first, then `action`.
    private func rest(then action: @escaping () -> Void) {
        guard abs(driver.turned) > 0.5, !reduceMotion else {
            driver.land()
            action()
            return
        }
        let travel = (driver.turned / QuickFileWheel.detent).rounded() * QuickFileWheel.detent - driver.turned
        driver.animate(by: travel, response: 0.24, damping: 0.86, then: action)
    }

    /// A tapped slab spins to the top, one tick per detent, then settles
    /// (and in `.once` files) on landing.
    private func spin(toSeat seat: Int) {
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.12)) { wheel.spin(toSeat: seat) }
            driver.adopt()
            return
        }
        let travel = -(Double(seat) * QuickFileWheel.detent + driver.turned)
        guard abs(travel) > 0.5 else {
            driver.land()
            wheel.spin(toSeat: 0)
            if wheel.mode == .refine { pressBump() }
            return
        }
        let seats = max(1, abs(Int((travel / QuickFileWheel.detent).rounded())))
        driver.animate(by: travel, response: 0.25 + 0.05 * Double(seats), damping: 0.9) {
            wheel.spin(toSeat: 0)
        }
    }
}

// MARK: - Ranked list (accessibility text sizes)

/// The wheel as a list, for text too large for a ring: the seven entries on
/// the ring, top first, each a tap to spin to (and in `.once` to file), then
/// "All topics". Each row is a clay slab in its topic's tint; the top one is
/// lit in the deep colour, as on the ring.
struct QuickFileWheelRankedList: View {
    let wheel: QuickFileWheel
    let style: QuickFileStyle

    @ScaledMetric(relativeTo: .headline) private var art: CGFloat = 36
    @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 17

    var body: some View {
        VStack(spacing: 8) {
            ForEach(0..<min(QuickFileWheel.slabSeats, wheel.entries.count), id: \.self) { seat in
                let entry = wheel.entry(atSeat: seat)
                Button { wheel.spin(toSeat: seat) } label: { row(entry, lit: seat == 0) }
                    .buttonStyle(QuickFilePressStyle())
                    .disabled(wheel.isFolded)
                    .accessibilityAddTraits(seat == 0 ? .isSelected : [])
            }
            Button { wheel.more() } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(Color.white)
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: art * 0.45, weight: .medium))
                            .foregroundStyle(Brand.sandInk)
                    }
                    .frame(width: art, height: art)
                    Text(QuickFileCopy.allTopics)
                        .font(style.ui(titleSize, .bold))
                        .foregroundStyle(Brand.sandInk)
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(Brand.offWhite, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(QuickFileStyle.hairline, lineWidth: 1))
            }
            .buttonStyle(QuickFilePressStyle())
            .disabled(wheel.isFolded)
        }
    }

    private func row(_ entry: WheelEntry, lit: Bool) -> some View {
        let palette = entry.item.topicID.map { QuickFileStyle.palette(for: $0) } ?? NeutralPalette.value
        let text = lit ? Color.white : (entry.item == .unfiled ? Brand.sandInk : palette.deep)
        return HStack(spacing: 12) {
            if let id = entry.item.topicID {
                QuickFileArtDisc(topicID: id, size: art, style: style)
                    .background(Circle().fill(Color.white).padding(-2))
            } else {
                Circle()
                    .strokeBorder(Brand.dashed, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    .frame(width: art, height: art)
            }
            Text(entry.item.topicID.map(QuickFileCopy.topicName) ?? QuickFileCopy.notFiled)
                .font(style.ui(titleSize, .bold))
                .foregroundStyle(text)
            Spacer(minLength: 0)
            switch entry.mark {
            case .guess: Text("✨").accessibilityLabel("our guess")
            case .yours:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(lit ? Color.white : palette.deep)
                    .accessibilityLabel("filed by you")
            case .none: EmptyView()
            }
        }
        .padding(12)
        .background(lit ? (entry.item == .unfiled ? Brand.sandInk : palette.deep) : (entry.item == .unfiled ? Brand.paper : palette.tint),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
