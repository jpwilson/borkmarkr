#if DEBUG
import SwiftUI

/// `-wheelLab` (DEBUG builds only): the spinning wheel alone, over a fake
/// list of 52 topics (the real taxonomy's 50 plus two of "your own"), for
/// judging the feel. Under it: the selection, how many times the wheel has
/// settled, and the seven entries on the ring (the UI test reads these).
///
///     -wheelLabSize 262   the diameter (default 300)
///     -wheelLabOnce       triage's `.once` mode (a tap-spin files and folds)
///     -wheelLabUnfiled    no guess: "Not filed yet" leads
struct QuickFileWheelLab: View {
    @State private var wheel = Self.makeWheel()
    @State private var settles = 0
    @State private var mores = 0
    @State private var filed: String?
    @Environment(\.accent) private var accent

    private var diameter: CGFloat { ScreenshotDefaults.wheelLabSize ?? 300 }

    static func makeWheel() -> QuickFileWheel {
        let own = [
            Topic(id: "lab-trail-running", name: "Trail running", hue: 18, subs: []),
            Topic(id: "lab-sourdough", name: "Sourdough", hue: 42, subs: []),
        ]
        Taxonomy.installCustomTopics(own)
        let lead: QuickFileWheelList.Lead = ScreenshotDefaults.wheelLabUnfiled ? .unfiled : .guess("fitness")
        let entries = QuickFileWheelList.make(lead: lead, recents: ["nutrition", "health", "ai", "recipes", "cars"],
                                              topics: Taxonomy.all + own)
        let wheel = QuickFileWheel(entries: entries, mode: ScreenshotDefaults.wheelLabOnce ? .once : .refine)
        wheel.mark(.topic("health"), as: .yours)
        return wheel
    }

    var body: some View {
        VStack(spacing: 18) {
            Text("Wheel lab · \(Int(diameter)) pt")
                .font(Typo.ui(15, .semibold))
                .foregroundStyle(Tokens.inkSecondary)
            Spacer(minLength: 0)
            QuickFileWheelView(wheel: wheel, style: .app(accent), diameter: diameter,
                               actions: wheel.mode == .once ? [QuickFileWheelAction("Undo") { wheel.unfold() }] : [])
                .id(ObjectIdentifier(wheel))
            Text(selectionLine)
                .font(Typo.display(24, .bold))
                .foregroundStyle(Tokens.ink)
                .accessibilityIdentifier("wheel-lab-selection")
            Text("Settles: \(settles) · All topics: \(mores)\(filed.map { " · Filed: \($0)" } ?? "")")
                .font(Typo.ui(14, .semibold))
                .foregroundStyle(Tokens.inkSecondary)
                .monospacedDigit()
                .accessibilityIdentifier("wheel-lab-settles")
            Text(seatsLine)
                .font(Typo.ui(11, .medium))
                .foregroundStyle(Tokens.inkMeta)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .accessibilityIdentifier("wheel-lab-seats")
            Spacer(minLength: 0)
            Button("Reset") {
                wheel = Self.makeWheel()
                settles = 0
                mores = 0
                filed = nil
                hook()
            }
            .buttonStyle(.clayQuiet)
            .accessibilityIdentifier("wheel-lab-reset")
        }
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.paper.ignoresSafeArea())
        .onAppear(perform: hook)
    }

    private func name(_ entry: WheelEntry) -> String {
        entry.item.topicID.map(QuickFileCopy.topicName) ?? QuickFileCopy.notFiled
    }

    /// "Fitness · 1 of 52"
    private var selectionLine: String {
        "\(name(wheel.selection)) · \(wheel.position + 1) of \(wheel.entries.count)"
    }

    private var seatsLine: String {
        "On the ring: " + (0..<QuickFileWheel.slabSeats).map { name(wheel.entry(atSeat: $0)) }.joined(separator: " | ")
    }

    private func hook() {
        wheel.onSettle = { _ in settles += 1 }
        wheel.onMore = { mores += 1 }
        wheel.onConfirm = { item in filed = item.topicID.map(QuickFileCopy.topicName) ?? QuickFileCopy.notFiled }
    }
}
#endif
