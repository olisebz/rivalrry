import SwiftUI

/// "Badges" in S9 and S2 Stats (Phase 5): a grid of tiles, unlocked with date, locked greyed with condition.
struct BadgeSection: View {
    let badges: [Badge]

    private let columns = [GridItem(.flexible(), spacing: Spacing.s, alignment: .top),
                           GridItem(.flexible(), spacing: Spacing.s, alignment: .top),
                           GridItem(.flexible(), spacing: Spacing.s, alignment: .top)]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text("Badges")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.rvTextPrimary)
                Spacer()
                Text("\(badges.filter(\.isUnlocked).count) of \(badges.count)")
                    .font(.subheadline)
                    .foregroundStyle(Color.rvTextSecondary)
                    .monospacedDigit()
            }
            LazyVGrid(columns: columns, spacing: Spacing.s) {
                ForEach(badges) { BadgeTile(badge: $0) }
            }
        }
    }
}

/// One badge: SF Symbol in a circle, name, then the date (unlocked) or what to do (locked).
struct BadgeTile: View {
    let badge: Badge

    var body: some View {
        VStack(spacing: Spacing.s) {
            BadgeIcon(badge: badge, size: 48)
            Text(badge.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(badge.isUnlocked ? Color.rvTextPrimary : Color.rvTextSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            Text(badge.unlockedAt.map { MatchDate.text(for: $0) } ?? badge.condition)
                .font(.caption)
                .foregroundStyle(Color.rvTextSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .top)
        .padding(.vertical, Spacing.m)
        .padding(.horizontal, Spacing.s)
        .background(Color.rvSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.isUnlocked
                            ? "\(badge.title), unlocked \(MatchDate.text(for: badge.unlockedAt ?? Date()))"
                            : "\(badge.title), locked. \(badge.condition)")
    }
}

/// Green symbol on a soft green circle when unlocked; grey when locked.
struct BadgeIcon: View {
    let badge: Badge
    let size: CGFloat

    var body: some View {
        Image(systemName: badge.symbolName)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(badge.isUnlocked ? Color.rvAccent : Color.rvTextTertiary)
            .frame(width: size, height: size)
            .background(badge.isUnlocked ? Color.rvAccentSoft : Color.rvSeparator.opacity(0.5), in: Circle())
    }
}

/// Short animation when a badge unlocks (design.md §10, the only exception): scale + fade, no sound,
/// no confetti. Several new badges show one after another; tap to skip.
struct BadgeUnlockOverlay: View {
    @Binding var queue: [Badge]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    static let holdSeconds = 1.8

    var body: some View {
        ZStack {
            if let badge = queue.first, isShown {
                VStack(spacing: Spacing.m) {
                    BadgeIcon(badge: badge, size: 88)
                    VStack(spacing: Spacing.xs) {
                        Text("Badge unlocked")
                            .font(.caption.weight(.medium))
                            .kerning(0.5)
                            .textCase(.uppercase)
                            .foregroundStyle(Color.rvTextSecondary)
                        Text(badge.title)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(Color.rvTextPrimary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(Spacing.l)
                .frame(maxWidth: 280)
                .background(Color.rvSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 20, y: 8)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                .onTapGesture { next() }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isModal)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(isShown)
        .sensoryFeedback(.success, trigger: queue.first?.id) { _, new in new != nil }
        .task(id: queue.first?.id) {
            guard queue.first != nil else { return }
            withAnimation(.spring(duration: 0.4, bounce: 0.3)) { isShown = true }
            try? await Task.sleep(for: .seconds(Self.holdSeconds))
            guard !Task.isCancelled else { return }
            next()
        }
    }

    /// Hides the current badge, then moves on. Tap and timer can both call this: only removes it once.
    private func next() {
        guard let current = queue.first?.id, isShown else { return }
        withAnimation(.easeOut(duration: 0.25)) { isShown = false }
        Task {
            try? await Task.sleep(for: .seconds(0.3))
            if queue.first?.id == current { queue.removeFirst() }
        }
    }
}

#Preview("Badges") {
    let date = Date().addingTimeInterval(-3 * 86_400)
    let badges = [
        Badge(kind: .firstWin, title: "First Win", condition: "Win a match", symbolName: "trophy", unlockedAt: date),
        Badge(kind: .hatTrick, title: "Hat-trick", condition: "Win 3 matches in one day", symbolName: "3.circle",
              unlockedAt: nil),
        Badge(kind: .firstKO, title: "First KO", condition: "Win a fight by KO", symbolName: "figure.boxing",
              unlockedAt: nil),
        Badge(kind: .onFire, title: "On Fire", condition: "Win 5 matches in a row", symbolName: "flame",
              unlockedAt: date),
        Badge(kind: .winsAgainst(friendID: UUID(), count: 10), title: "10 wins vs Max",
              condition: "Win 10 matches against Max", symbolName: "medal", unlockedAt: date),
        Badge(kind: .cleanSweep, title: "Clean Sweep", condition: "Win a Best of 3 or longer without losing a set",
              symbolName: "checkmark.seal", unlockedAt: nil),
    ]
    return ScrollView {
        BadgeSection(badges: badges).padding(Spacing.m)
    }
    .background(Color.rvBackground)
}

#Preview("Unlock") {
    @Previewable @State var queue = [
        Badge(kind: .hatTrick, title: "Hat-trick", condition: "Win 3 matches in one day", symbolName: "3.circle",
              unlockedAt: Date()),
    ]
    BadgeUnlockOverlay(queue: $queue)
        .background(Color.rvBackground)
}
