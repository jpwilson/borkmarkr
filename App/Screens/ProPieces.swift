import SwiftUI

// The parts of the Pro screen (`ProSheet`).

extension Text {
    /// The screen's one big line.
    func proHeadline() -> some View {
        font(.custom("Bricolage Grotesque", size: 32, relativeTo: .largeTitle).weight(.bold))
            .tracking(-0.8)
            .foregroundStyle(Tokens.ink)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            // Big already: past here "bookmarks" alone fills a small phone.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Clay art from edge to edge, melting into the page at its foot.
struct ProArt: View {
    let name: String
    let height: CGFloat

    var body: some View {
        Color.clear
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .overlay { Image(name).resizable().scaledToFill().offset(y: height * 0.09) }
            .clipped()
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [Tokens.paper.opacity(0), Tokens.paper], startPoint: .top, endPoint: .bottom)
                    .frame(height: 44)
            }
            .accessibilityHidden(true)
    }
}

struct ProBenefit: View {
    let text: String
    let strong: Bool
    @Environment(\.accent) private var accent

    init(_ text: String, strong: Bool = false) {
        self.text = text
        self.strong = strong
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "checkmark")
                .font(.system(.footnote, weight: .bold))
                .foregroundStyle(accent.deep)
                .accessibilityHidden(true)
            Text(text)
                .textRole(strong ? .button : .body, color: Tokens.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The button's look: taller than the app's primary, and a size up, because
/// it is the one thing this screen is for.
struct ProBuyStyle: ButtonStyle {
    @Environment(\.accent) private var accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.custom("Instrument Sans", size: 18, relativeTo: .body).weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(accent.base, in: Capsule())
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - A plan

/// One plan to choose: a radio mark, its name, and the price it is billed at,
/// which is the biggest thing on the card. Chosen, it wears the ink ring of
/// the website's Pro card.
struct ProPlanCard: View {
    let offer: ProOffer
    let saving: Int?
    let isChosen: Bool

    @Environment(\.accent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.cardRadius, style: .continuous)
        HStack(spacing: 14) {
            ProRadio(isOn: isChosen)
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    name
                    price(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                name.frame(maxWidth: .infinity, alignment: .leading)
                price(.trailing)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 72)
        .background(Tokens.surface, in: shape)
        .overlay { shape.strokeBorder(isChosen ? Tokens.ink : Tokens.hairline, lineWidth: isChosen ? 2 : 1) }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { title; badge }
                VStack(alignment: .leading, spacing: 4) { title; badge }
            }
            Text(detail)
                .textRole(.meta)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var title: some View {
        Text(offer.plan.name)
            .font(.custom("Instrument Sans", size: 17, relativeTo: .headline).weight(.semibold))
            .foregroundStyle(Tokens.ink)
    }

    @ViewBuilder
    private var badge: some View {
        if let saving {
            Text("Save \(saving)%")
                .font(.custom("Instrument Sans", size: 13, relativeTo: .footnote).weight(.semibold))
                .foregroundStyle(accent.deep)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(accent.tint, in: Capsule())
        }
    }

    private var detail: String {
        switch offer.plan {
        case .yearly: offer.perMonth.map { "\($0) a month" } ?? "Billed once a year"
        case .monthly: "Stop any time"
        case .lifetime: "Pay once, keep it for good"
        }
    }

    private func price(_ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(offer.displayPrice)
                .font(.custom("Bricolage Grotesque", size: 26, relativeTo: .title2).weight(.bold))
                .tracking(-0.5)
                .monospacedDigit()
                .foregroundStyle(Tokens.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(offer.plan.period)
                .textRole(.meta)
        }
        .layoutPriority(1)
    }

    private var spoken: String {
        [offer.plan.name, "\(offer.displayPrice) \(offer.plan.period)", detail, saving.map { "Save \($0) percent" }]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    /// The card while the price is on its way: the same size, no numbers.
    struct Blank: View {
        let plan: ProPlan

        var body: some View {
            HStack(spacing: 14) {
                ProRadio(isOn: false)
                Text(plan.name)
                    .font(.custom("Instrument Sans", size: 17, relativeTo: .headline).weight(.semibold))
                    .foregroundStyle(Tokens.inkSecondary)
                Spacer()
                Capsule().fill(Tokens.mutedControl).frame(width: 84, height: 22)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 72)
            .cardSurface()
        }
    }
}

private struct ProRadio: View {
    let isOn: Bool
    @Environment(\.accent) private var accent

    var body: some View {
        ZStack {
            Circle().strokeBorder(isOn ? accent.base : Tokens.dashed, lineWidth: 2)
            if isOn {
                Circle().fill(accent.base)
                Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(.white)
            }
        }
        .frame(width: 26, height: 26)
        .accessibilityHidden(true)
    }
}

// MARK: - When there is nothing to sell

/// Every state that isn't the price list: a clay scene, one line, one
/// explanation and what can be done about it.
struct ProNotice: View {
    let mode: ProSheet.Mode
    let plan: Plan?
    let waiting: Int
    let message: String?
    let stillRenewing: Bool
    let isMoving: Bool
    let sceneHeight: CGFloat
    let onManage: () -> Void
    let onMove: () -> Void
    let onClose: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                scene
                VStack(spacing: 8) {
                    Text(title).proHeadline()
                        .accessibilityIdentifier("pro-notice")
                    Text(words)
                        .textRole(.body, color: Tokens.inkSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if let facts { facts.padding(.top, 12) }
                    if let message {
                        Text(message)
                            .textRole(.meta, color: Tokens.destructive)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                    }
                    // As on the pricing page: pinned, they'd cover the words.
                    if typeSize.isAccessibilitySize { buttons.padding(.top, 16) }
                }
                .padding(.horizontal, Tokens.gutter + 4)
                .padding(.top, 8)
                .padding(.bottom, 20)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            if !typeSize.isAccessibilitySize {
                buttons
                    .padding(.horizontal, Tokens.gutter)
                    .padding(.vertical, 8)
                    .background(Tokens.paper)
            }
        }
    }

    @ViewBuilder
    private var scene: some View {
        switch mode {
        case .done: ClayBookmarkScene(height: sceneHeight, drops: true)
        case .early, .unlimited: ClayBookmarkScene(height: sceneHeight, drops: false)
        case .approval: ProArt(name: "questLearn", height: sceneHeight)
        case .held: ProArt(name: "questCompass", height: sceneHeight)
        default: ProArt(name: "questScroll", height: sceneHeight)
        }
    }

    private var title: String {
        switch mode {
        case .done: "You're Pro."
        case .approval: "Waiting for approval"
        case .held: "Pro is on another account"
        case .pro: "You're on Pro."
        case .lifetime: "Pro, for life."
        case .early: "Unlimited, free, because you were early."
        case .unlimited: "Your library is unlimited."
        case .notForSale, .selling: "Pro isn't on sale right now"
        }
    }

    private var words: String {
        switch mode {
        case .done:
            waiting == 0 ? "Save as many bookmarks as you like, on iPhone and the web."
                : "\(Copy.countedBorks(waiting)) just joined your library. Save as many as you like, on iPhone and the web."
        case .approval:
            "We've asked. Once it's approved, Pro turns on by itself. You can close this and keep saving."
        case .held:
            "This Apple Account already has Pro, on a different bookmarker account. It covers one account at a time. Move it here and the other one goes back to the free plan."
        case .pro:
            plan?.autoRenew == false
                ? "Nothing is deleted when it ends. Bookmarks past the free limit wait until you come back."
                : "Save as many bookmarks as you like, on iPhone and the web."
        case .lifetime: "Paid once. Nothing to renew, nothing to cancel."
        case .early: "You were here before Pro was. Your account keeps every feature with no limit, for good. There's nothing to buy."
        case .unlimited: "Save as many bookmarks as you like. There's nothing to buy."
        case .notForSale, .selling: "Your bookmarks are all still here."
        }
    }

    /// Plan and date, or the nudge to stop paying beside Lifetime.
    private var facts: AnyView? {
        switch mode {
        case .pro:
            guard let plan, let kind = plan.plan else { return nil }
            return AnyView(VStack(spacing: 0) {
                row("Plan", kind.name)
                if let date = plan.expiresAt {
                    Tokens.hairline.frame(height: 1).padding(.leading, 16)
                    row(plan.autoRenew == false ? "Ends" : "Renews", RelativeDate.full(date))
                }
            }.cardSurface())
        case .lifetime where stillRenewing:
            return AnyView(Text("You also have a subscription that Apple is still charging for. You don't need it any more, so cancel it.")
                .textRole(.cardTitle, color: Tokens.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface())
        default: return nil
        }
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).textRole(.body, color: Tokens.inkSecondary)
            Spacer(minLength: 12)
            Text(value).textRole(.cardTitle, color: Tokens.ink)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            switch mode {
            case .held:
                Button(action: onMove) {
                    HStack(spacing: 10) {
                        if isMoving { ProgressView().tint(.white) }
                        Text(isMoving ? "Moving…" : "Move Pro to this account")
                    }
                }
                .buttonStyle(.clayPrimary)
                .disabled(isMoving)
                Button("Not now", action: onClose)
                    .buttonStyle(.claySecondary)
                    .disabled(isMoving)
            case .pro:
                Button("Done", action: onClose).buttonStyle(.clayPrimary)
                Button("Manage subscription", action: onManage).buttonStyle(.claySecondary)
            case .lifetime where stillRenewing:
                Button("Cancel the subscription", action: onManage).buttonStyle(.clayPrimary)
                Button("Done", action: onClose).buttonStyle(.claySecondary)
            case .done:
                Button("Back to bookmarker", action: onClose).buttonStyle(.clayPrimary)
            default:
                Button("Done", action: onClose).buttonStyle(.clayPrimary)
            }
        }
    }
}

// MARK: - The clay bookmark

/// The app's own clay bookmark standing on the clay ground. With `drops` it
/// falls in, squashes like clay, hops once and settles: the one moment of fuss
/// this screen makes. Still, with Reduce Motion on.
struct ClayBookmarkScene: View {
    let height: CGFloat
    let drops: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lands = 0

    private struct Pose {
        /// In bookmark heights, up is negative.
        var lift = 0.0
        var squash = 1.0
        var tilt = 0.0
    }

    private var moves: Bool { drops && !reduceMotion }

    var body: some View {
        let tall = height * 0.76
        ZStack(alignment: .bottom) {
            LinearGradient(colors: [Tokens.clayGround, Tokens.clayGround, Tokens.paper], startPoint: .top, endPoint: .bottom)
            KeyframeAnimator(initialValue: Pose(lift: moves ? -1.7 : 0), trigger: lands) { pose in
                ZStack(alignment: .bottom) {
                    // The shadow gathers as it comes down.
                    Ellipse()
                        .fill(Brand.shadow.opacity(0.30 * max(0.15, 1 + pose.lift)))
                        .frame(width: tall * 0.52 * (1 + pose.lift * 0.3) / pose.squash, height: tall * 0.075)
                        .blur(radius: 7)
                        .offset(y: tall * 0.03)
                    Image("clayBookmark")
                        .resizable()
                        .scaledToFit()
                        .frame(height: tall)
                        .scaleEffect(x: 1 / pose.squash, y: pose.squash, anchor: .bottom)
                        .rotationEffect(.degrees(pose.tilt), anchor: .bottom)
                        .offset(y: tall * pose.lift)
                }
            } keyframes: { _ in
                KeyframeTrack(\.lift) {
                    CubicKeyframe(0, duration: 0.40, startVelocity: 0, endVelocity: 7)
                    LinearKeyframe(0, duration: 0.16)
                    CubicKeyframe(-0.16, duration: 0.17, endVelocity: 0)
                    CubicKeyframe(0, duration: 0.17, endVelocity: 1.6)
                }
                KeyframeTrack(\.squash) {
                    LinearKeyframe(1.06, duration: 0.40)
                    CubicKeyframe(0.76, duration: 0.09)
                    CubicKeyframe(1.08, duration: 0.14)
                    CubicKeyframe(1.02, duration: 0.27)
                    CubicKeyframe(0.90, duration: 0.08)
                    SpringKeyframe(1, duration: 0.6, spring: .init(response: 0.32, dampingRatio: 0.42))
                }
                KeyframeTrack(\.tilt) {
                    LinearKeyframe(0, duration: 0.52)
                    CubicKeyframe(-5, duration: 0.18)
                    CubicKeyframe(4, duration: 0.22)
                    SpringKeyframe(0, duration: 0.7, spring: .init(response: 0.4, dampingRatio: 0.4))
                }
            }
            .padding(.bottom, height * 0.10)
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityHidden(true)
        .task {
            guard drops else { return }
            guard moves else { return Haptics.success() }
            lands += 1
            try? await Task.sleep(for: .milliseconds(410))
            Haptics.success()
        }
    }
}
