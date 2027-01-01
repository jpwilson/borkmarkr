import SwiftUI

/// The first run, in the order the app is used: what it is, how to save, how
/// to find it again, then a first save of your own.
///
/// 1.5.1: the last page used to ask for a colour and interests, and "Get
/// started" then dropped people into an empty Library without having saved
/// anything. The colour is in You; the first save is now what the tour ends on.
struct OnboardingView: View {
    let accent: AccentRamp
    /// Asked for again from You.
    var replay = false
    let onFinish: () -> Void
    /// "Paste a link", the last page's button: leaves the tour for the Add sheet.
    let onFirstSave: () -> Void
    /// Someone who already has an account: leaves the tour for Sign in.
    let onSignIn: () -> Void

    private static let lastStep = 3
    @State private var step = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                progressDots
                Spacer()
                if step < Self.lastStep {
                    Button("Skip") { leave(.skip, onFinish) }
                        .font(.custom("Instrument Sans", size: 15, relativeTo: .subheadline).weight(.semibold))
                        .foregroundStyle(Tokens.inkSecondary)
                        .frame(minWidth: Tokens.minTapTarget, minHeight: Tokens.minTapTarget)
                        .contentShape(Rectangle())
                }
            }
            .frame(minHeight: Tokens.minTapTarget)
            .padding(.horizontal, Tokens.gutter)
            .padding(.top, 8)

            TabView(selection: $step) {
                page { whatItIs }.tag(0)
                page { howToSave }.tag(1)
                page { howToFind }.tag(2)
                page { firstSave }.tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            footer
        }
        .background(Tokens.paper.ignoresSafeArea())
        // The shared buttons and chips read the accent from the environment;
        // the tour is shown before RootView sets it.
        .environment(\.accent, accent)
        .recordsOnce(.tourStarted(replay: replay))
        .onAppear {
            #if DEBUG
            // `-onboardingPage 2` opens on the second page (pages count from 1).
            if let page = ScreenshotDefaults.onboardingPage { step = min(max(page - 1, 0), Self.lastStep) }
            #endif
        }
    }

    private func leave(_ how: UsageEvent.TourEnd, _ then: () -> Void) {
        Usage.shared.record(.tourFinished(how: how, page: step + 1, replay: replay))
        then()
    }

    private var progressDots: some View {
        HStack(spacing: 5) {
            ForEach(0...Self.lastStep, id: \.self) { index in
                Capsule()
                    .fill(index == step ? accent.base : Tokens.grabber)
                    .frame(width: index == step ? 20 : 6, height: 6)
                    .animation(.spring(response: 0.28, dampingFraction: 0.8), value: step)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(step + 1) of \(Self.lastStep + 1)")
    }

    /// Centred when it fits; scrolls on a small phone or with large text.
    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let content = VStack(spacing: 24, content: content).padding(.vertical, 16)
        return GeometryReader { geometry in
            ScrollView(showsIndicators: false) {
                content.frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    // MARK: 1. What it is

    @ViewBuilder
    private var whatItIs: some View {
        art("brandMark")
        headline("Stop losing the\nthings you save.",
                 "Reels, threads, videos and articles from every app, in one place you can search.")
        // One row, always: the marks shrink to fit rather than wrap
        // (1.3 left two of them alone on a second line).
        ViewThatFits(in: .horizontal) {
            platformRow(size: 34, spacing: 8)
            platformRow(size: 30, spacing: 6)
            platformRow(size: 26, spacing: 5)
        }
        .padding(.horizontal, Tokens.gutter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Works with " + Platform.ordered.map(\.name).joined(separator: ", "))
    }

    private func platformRow(size: CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(Platform.ordered, id: \.self) { platform in
                PlatformBadge(platform: platform, size: size)
            }
        }
        .fixedSize()
    }

    // MARK: 2. How to save

    @ViewBuilder
    private var howToSave: some View {
        headline("See something good?\nShare it here.", "You never have to leave the app you're in.")
        VStack(alignment: .leading, spacing: 14) {
            numbered(1, "Tap Share on the post")
            numbered(2, "Tap bookmarker")
            // The share sheet as it looks once bookmarker is pinned first,
            // the same picture as the You tab's guide.
            ShareSheetMock(accent: accent)
            numbered(3, "Done. It's saved and sorted for you")
        }
        .padding(.horizontal, 28)
        ShareGuideLink(accent: accent)
    }

    private func numbered(_ number: Int, _ text: String) -> some View {
        HStack(spacing: 12) {
            Text("\(number)")
                .font(.custom("Instrument Sans", size: 15, relativeTo: .subheadline).weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(accent.base, in: Circle())
            Text(text)
                .textRole(.cardTitle, color: Tokens.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: 3. How to find it again

    @ViewBuilder
    private var howToFind: some View {
        headline("Find it again\nmonths later.", "Type whatever you remember: the topic, a tag, a word, or when you saved it.")
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                Text("recipes december").textRole(.body, color: Tokens.ink)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Tokens.ink)
            .searchFieldSurface()
            found("Lemon orzo in one pan", topic: "recipes", filing: "Recipes › One-pan", platform: .instagram, when: "Dec 12")
            found("Sunday sourdough, step by step", topic: "recipes", filing: "Recipes › Baking", platform: .youtube, when: "Dec 3")
        }
        .padding(.horizontal, 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Example: searching for recipes december finds two recipes saved in December")
    }

    /// A result as the search shows it.
    private func found(_ title: String, topic: String, filing: String, platform: Platform, when: String) -> some View {
        HStack(spacing: 12) {
            ClayCover(topicID: topic)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: Tokens.thumbRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).textRole(.cardTitle, color: Tokens.ink).lineLimit(1)
                Text(filing).textRole(.meta).lineLimit(1)
                HStack(spacing: 5) {
                    PlatformBadge(platform: platform, size: 16)
                    Text("\(platform.name) · \(when)").textRole(.meta)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .cardSurface()
    }

    // MARK: 4. The first one

    @ViewBuilder
    private var firstSave: some View {
        art("welcomeHero")
        headline("Save your\nfirst one now.",
                 "Think of a post you'd hate to lose. Copy its link, come back, and paste it here.")
    }

    // MARK: Shared

    private func art(_ name: String) -> some View {
        ClayArtImage(source: .asset(name))
            .frame(width: 160, height: 160)
            .background(Tokens.clayGround)
            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            .accessibilityHidden(true)
    }

    /// Every page's title (Bricolage, the screen size) and its one sentence.
    private func headline(_ title: String, _ body: String) -> some View {
        VStack(spacing: 10) {
            Text(title)
                .textRole(.screenTitle, color: Tokens.ink)
                .accessibilityAddTraits(.isHeader)
            Text(body)
                .textRole(.body, color: Tokens.inkSecondary)
                .padding(.horizontal, 28)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Tokens.gutter)
    }

    private var footer: some View {
        VStack(spacing: 4) {
            Button(step < Self.lastStep ? "Continue" : "Paste a link") {
                if step < Self.lastStep {
                    withAnimation(.easeOut(duration: 0.22)) { step += 1 }
                } else {
                    leave(.first_save, onFirstSave)
                }
            }
            .buttonStyle(.clayPrimary)
            if step == 0 {
                Button("Already have an account? Sign in") { leave(.sign_in, onSignIn) }
                    .buttonStyle(.clayQuiet)
            } else if step == Self.lastStep {
                Button("I'll do it later") { leave(.later, onFinish) }
                    .buttonStyle(.clayQuiet)
            }
        }
        .padding(.horizontal, Tokens.gutter)
        .padding(.bottom, 16)
    }
}
