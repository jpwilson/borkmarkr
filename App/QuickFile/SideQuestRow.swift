import SwiftUI

/// "SIDE QUEST", under the note: your side quests as chips in one sideways
/// row (ink with a check = this save is on it, sand = not), then
/// "+ New side quest". Every tap is written at once by the host
/// (`FilingState.toggleQuest`); a new quest is created by the host, which
/// then switches it on.
///
/// Drawn like the Tags rail (same chip height, colours and top edge) so the
/// page reads as one set of sections.
struct SideQuestRow: View {
    let quests: [Mission]
    let selected: Set<String>
    var style: QuickFileStyle
    /// How far the page's gutter is from the screen edge: the row runs out
    /// to the edges, like the rails above it.
    var edge: CGFloat = 20
    let onToggle: (String) -> Void
    let onNew: () -> Void

    @ScaledMetric(relativeTo: .subheadline) private var chipFont: CGFloat = 14.5
    @ScaledMetric(relativeTo: .subheadline) private var chipHeight: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                FilingLabel(text: "SIDE QUEST", style: style)
                // What one is, in one line, where one is offered.
                Text(Copy.sideQuestOneLiner)
                    .font(style.ui(13, .medium))
                    .foregroundStyle(QuickFileStyle.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("Side quest explainer")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quests) { quest in
                        chip(quest)
                    }
                    newChip
                }
                .padding(.horizontal, edge)
                .padding(.vertical, 6)
            }
            .padding(.horizontal, -edge)
            .padding(.vertical, -6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Side quest")
    }

    private func chip(_ quest: Mission) -> some View {
        let on = selected.contains(quest.id)
        return Button { onToggle(quest.id) } label: {
            HStack(spacing: 5) {
                if on {
                    Image(systemName: "checkmark")
                        .font(.system(size: chipFont * 0.8, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.85))
                }
                Text(quest.title)
                    .font(style.ui(chipFont * 0.97, .semibold))
                    .foregroundStyle(on ? Color.white : QuickFileStyle.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(height: chipHeight)
            .background(Capsule().fill(on ? QuickFileStyle.ink : Brand.sand))
            .overlay(QuickFileTopEdge(base: Capsule(), depth: 1.5)
                .fill(Color.white.opacity(on ? 0.18 : 0.7)))
            .shadow(color: on ? QuickFileStyle.ink.opacity(0.18) : QuickFileDepth.warm.opacity(0.10),
                    radius: on ? 6 : 4, y: on ? 6 : 3)
            .contentShape(Capsule())
        }
        .buttonStyle(QuickFilePressStyle())
        .fixedSize()
        .animation(.easeOut(duration: 0.15), value: on)
        .accessibilityLabel(quest.title)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint(on ? "Takes this save off the side quest" : "Puts this save on the side quest")
    }

    private var newChip: some View {
        Button(action: onNew) {
            HStack(spacing: 3) {
                Image(systemName: "plus")
                    .font(.system(size: chipFont * 0.95, weight: .medium))
                Text(Copy.newSideQuest)
                    .font(style.ui(chipFont * 0.97, .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(QuickFileStyle.inkSecondary)
            .padding(.leading, 11)
            .padding(.trailing, 14)
            .frame(height: chipHeight)
            .overlay(Capsule().strokeBorder(Brand.dashed, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
            .contentShape(Capsule())
        }
        .buttonStyle(QuickFilePressStyle())
        .fixedSize()
        .accessibilityLabel(Copy.newSideQuest)
    }
}
