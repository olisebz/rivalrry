import SwiftUI
import SwiftData

/// A ranking for one scope (plan.md §4 S7): sport chips, "Singles" / "Team", then the table.
/// Used in S7 and for the group ranking in S8. Shows nothing while the scope has no matches.
struct RankingSection: View {
    let scope: RankingScope
    /// S8 shows a "Ranking" title; S7 has the screen title.
    var title: String? = nil

    @Query private var players: [Player]
    @Query private var matches: [Match]
    @State private var sport: Sport?
    @State private var mode: EloGroup

    init(scope: RankingScope, title: String? = nil, mode: EloGroup = .singles) {
        self.scope = scope
        self.title = title
        _mode = State(initialValue: mode)
    }

    var body: some View {
        let sports = Rankings.sports(for: scope, in: matches)
        if let current = sport.flatMap({ sports.contains($0) ? $0 : nil }) ?? sports.first {
            VStack(alignment: .leading, spacing: Spacing.m) {
                if let title {
                    Text(title)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Color.rvTextPrimary)
                        .padding(.horizontal, Spacing.m)
                }
                if sports.count > 1 {
                    FilterChips(options: sports.map { (value: $0, title: $0.displayName) },
                                selection: Binding(get: { current }, set: { sport = $0 }))
                }
                // Team sports only (plan.md §2.1); races and 1v1 are "Singles".
                if current.teamSizes != nil {
                    Picker("Mode", selection: $mode.animation(.spring(duration: 0.3))) {
                        Text("Singles").tag(EloGroup.singles)
                        Text("Team").tag(EloGroup.team)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, Spacing.m)
                }
                let group = current.teamSizes == nil ? EloGroup.singles : mode
                RankingTable(rows: Rankings.rows(scope: scope, sport: current, group: group,
                                                 players: players, matches: matches))
                    .padding(.horizontal, Spacing.m)
                if group == .team {
                    let duos = Rankings.duos(scope: scope, sport: current, players: players, matches: matches)
                    if let me = players.first(where: \.isMe), let best = Rankings.bestPartner(of: me, in: duos) {
                        BestPartnerCard(duo: best, me: me)
                            .padding(.horizontal, Spacing.m)
                    }
                    if !duos.isEmpty {
                        BestDuosList(duos: Array(duos.prefix(BestDuosList.limit)))
                            .padding(.horizontal, Spacing.m)
                    }
                }
            }
        }
    }
}

/// Place, name, Elo, record, 30-day trend. You are highlighted; "Unranked" players are greyed out at the bottom.
struct RankingTable: View {
    let rows: [RankingRow]

    private let placeWidth: CGFloat = 24
    private let eloWidth: CGFloat = 64
    private let recordWidth: CGFloat = 56
    private let trendWidth: CGFloat = 52

    var body: some View {
        VStack(spacing: 0) {
            header
            ForEach(rows) { row in
                Rectangle().fill(Color.rvSeparator).frame(height: 0.5)
                rowView(row)
            }
        }
        .padding(.horizontal, Spacing.m)
        .background(Color.rvSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: Spacing.s) {
            Text("#").frame(width: placeWidth, alignment: .leading)
            Text("Player").frame(maxWidth: .infinity, alignment: .leading)
            Text("Elo").frame(width: eloWidth, alignment: .trailing)
            Text("Record").frame(width: recordWidth, alignment: .trailing)
            Text("30 days").frame(width: trendWidth, alignment: .trailing)
        }
        .font(.caption.weight(.medium))
        .kerning(0.5)
        .textCase(.uppercase)
        .foregroundStyle(Color.rvTextSecondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.vertical, Spacing.s)
    }

    private func rowView(_ row: RankingRow) -> some View {
        let color = row.isRanked ? Color.rvTextPrimary : Color.rvTextSecondary
        let name = row.player.isMe ? "You" : row.player.shortName

        return HStack(spacing: Spacing.s) {
            Text(row.place.map { "\($0)" } ?? "–")
                .fontWeight(.semibold)
                .foregroundStyle(color)
                .frame(width: placeWidth, alignment: .leading)
            HStack(spacing: Spacing.s) {
                AvatarView(player: row.player, size: 28)
                    .opacity(row.isRanked ? 1 : 0.5)
                Text(name)
                    .fontWeight(row.player.isMe ? .semibold : .regular)
                    .foregroundStyle(color)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Elo.text(row.rating))
                .fontWeight(row.isRanked ? .semibold : .regular)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: eloWidth, alignment: .trailing)
            Text(row.record.text)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: recordWidth, alignment: .trailing)
            trend(row.trend)
                .frame(width: trendWidth, alignment: .trailing)
        }
        .font(.body.monospacedDigit())
        .padding(.vertical, Spacing.s + Spacing.xs)
        .padding(.horizontal, Spacing.s)
        // You are highlighted (plan.md §4 S7), in the soft accent like a selected tile.
        .background {
            if row.player.isMe {
                RoundedRectangle(cornerRadius: Radius.button, style: .continuous).fill(Color.rvAccentSoft)
            }
        }
        .padding(.horizontal, -Spacing.s)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(row, name: name))
    }

    /// ↑ in green for gains, ↓ in grey for losses (no red: decision 5), "–" without a match in 30 days.
    @ViewBuilder
    private func trend(_ change: Int?) -> some View {
        if let change, change != 0 {
            HStack(spacing: 2) {
                Image(systemName: change > 0 ? "arrow.up" : "arrow.down")
                    .font(.caption.weight(.semibold))
                Text("\(abs(change))")
            }
            .foregroundStyle(change > 0 ? Color.rvAccent : Color.rvTextSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        } else {
            Text(Elo.recentText(change))
                .foregroundStyle(Color.rvTextSecondary)
        }
    }

    private func accessibilityText(_ row: RankingRow, name: String) -> String {
        let place = row.place.map { "Place \($0)" } ?? "Unranked"
        let elo = row.rating.map { ", Elo \($0)" } ?? ""
        let trend = row.trend.map { ", last 30 days \(Elo.changeText(Double($0)))" } ?? ""
        return "\(place), \(name)\(elo), record \(row.record.text)\(trend)"
    }
}

/// "Your Best Partner" (plan.md §4 S7): who you win most often with in team matches.
struct BestPartnerCard: View {
    let duo: Duo
    let me: Player

    var body: some View {
        let partner = duo.partner(of: me)
        VStack(alignment: .leading, spacing: Spacing.s) {
            sectionTitle("Your Best Partner")
            HStack(spacing: Spacing.m) {
                AvatarView(player: partner)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(partner.name)
                        .font(.headline)
                        .foregroundStyle(Color.rvTextPrimary)
                    Text("\(duo.record.matches) matches together")
                        .font(.subheadline)
                        .foregroundStyle(Color.rvTextSecondary)
                }
                Spacer(minLength: Spacing.s)
                Text(duo.summary)
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.rvTextPrimary)
            }
            .padding(Spacing.m)
            .background(Color.rvSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }
}

/// "Best Duos" (plan.md §4 S7): partnerships with at least 3 matches together, by win rate.
struct BestDuosList: View {
    static let limit = 5
    let duos: [Duo]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            sectionTitle("Best Duos")
            VStack(spacing: 0) {
                ForEach(Array(duos.enumerated()), id: \.element.id) { index, duo in
                    if index > 0 { Rectangle().fill(Color.rvSeparator).frame(height: 0.5) }
                    HStack(spacing: Spacing.m) {
                        // Two overlapping avatars.
                        HStack(spacing: -Spacing.s) {
                            ForEach([duo.first, duo.second]) { player in
                                // Solid ring, so the see-through avatar backgrounds don't mix.
                                AvatarView(player: player, size: 28)
                                    .background(Circle().fill(Color.rvSurface))
                                    .padding(2)
                                    .background(Circle().fill(Color.rvSurface))
                            }
                        }
                        Text(duo.title)
                            .font(.body)
                            .fontWeight(duo.first.isMe ? .semibold : .regular)
                            .foregroundStyle(Color.rvTextPrimary)
                            .lineLimit(1)
                        Spacer(minLength: Spacing.s)
                        Text(duo.summary)
                            .font(.body.monospacedDigit())
                            .foregroundStyle(Color.rvTextPrimary)
                    }
                    .padding(.vertical, Spacing.s + Spacing.xs)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, Spacing.m)
            .background(Color.rvSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
    }
}

private func sectionTitle(_ text: String) -> some View {
    Text(text)
        .font(.headline)
        .foregroundStyle(Color.rvTextPrimary)
        .padding(.top, Spacing.s)
}

#Preview("Team: Best Duos") {
    ScrollView {
        RankingSection(scope: .allFriends, mode: .team)
    }
    .background(Color.rvBackground)
    .modelContainer(SampleData.container())
}
