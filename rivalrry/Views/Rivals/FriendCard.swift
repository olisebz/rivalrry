import SwiftUI

/// One friend on S1 (design.md §6.2).
struct FriendCard: View {
    let summary: FriendSummary

    var body: some View {
        HStack(spacing: Spacing.m) {
            AvatarView(player: summary.friend)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(spacing: Spacing.xs) {
                    Text(summary.friend.shortName)
                        .font(.headline)
                        .foregroundStyle(Color.rvTextPrimary)
                    if summary.hasPending {
                        // Matches waiting for confirmation (plan.md §4 S1, design.md §5 `clock`).
                        Image(systemName: "clock")
                            .font(.footnote)
                            .foregroundStyle(Color.rvTextSecondary)
                            .accessibilityLabel("Waiting for confirmation")
                    }
                }
                if let lastMatch = lastMatchText {
                    // One line if possible: without "Last match:" when space is short (design.md §6.2).
                    ViewThatFits(in: .horizontal) {
                        Text(lastMatch.full).lineLimit(1)
                        Text(lastMatch.short).lineLimit(1)
                        Text(lastMatch.short)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.rvTextSecondary)
                }
                if let streak = summary.streak {
                    // SF Symbols instead of emojis (design.md §5).
                    Label(streak.rowText, systemImage: streak.kind == .wins ? "flame" : "arrow.down.right")
                        .font(.subheadline)
                        .foregroundStyle(streak.kind == .wins ? Color.rvAccent : Color.rvTextSecondary)
                }
            }

            Spacer(minLength: Spacing.s)

            RecordText(record: summary.record, font: .rvScoreLarge)
        }
        .padding(Spacing.m)
        .background(Color.rvSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// "Last match: Badminton · 2 days ago" and the short "Badminton · 2 days ago".
    /// Non-breaking spaces keep each part together, so a long line only wraps after "Last match:" or "·".
    private var lastMatchText: (full: String, short: String)? {
        guard let match = summary.lastMatch else { return nil }
        let sport = match.sport.displayName
        let keepTogether = { (text: String) in text.replacingOccurrences(of: " ", with: "\u{00A0}") }
        let short = "\(keepTogether(sport))\u{00A0}· \(keepTogether(RelativeDay.text(for: match.date)))"
        return ("Last\u{00A0}match: " + short, short)
    }
}
