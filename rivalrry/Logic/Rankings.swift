import Foundation

/// S7 filter: "All Friends" or one group (plan.md §4 S7).
enum RankingScope: Hashable {
    case allFriends
    case group(PlayerGroup)
}

/// One line in a ranking (plan.md §4 S7): place, name, Elo, record, 30-day trend.
struct RankingRow: Identifiable, Equatable {
    let player: Player
    /// `nil` while "Unranked" (fewer than 3 matches).
    let place: Int?
    let rating: Int?
    /// Duels in this sport and mode (plan.md §2.3).
    let record: Record
    let matches: Int
    /// Elo change over the last 30 days, `nil` without a match in that time.
    let trend: Int?

    var id: UUID { player.id }
    var isRanked: Bool { rating != nil }

    static func == (lhs: RankingRow, rhs: RankingRow) -> Bool {
        lhs.player.id == rhs.player.id && lhs.place == rhs.place && lhs.rating == rhs.rating
            && lhs.record == rhs.record && lhs.matches == rhs.matches && lhs.trend == rhs.trend
    }
}

/// Rankings by Elo among friends or in a group (Phase 4, agreed with the user):
/// - "All Friends" uses every match that counts in rankings, including matches between friends without you.
/// - A group is its own league: only the group's matches count.
/// - Local friends count too (rankings are computed on your phone).
/// - Listed: everyone with at least one match in the sport and mode, and you always.
enum Rankings {
    static let trendDays = EloTable.recentDays

    /// The matches a scope's Elo is computed from.
    static func matches(for scope: RankingScope, in all: [Match]) -> [Match] {
        switch scope {
        case .allFriends: all.filter(\.countsInRankings)
        case .group(let group): group.rankingMatches(in: all).filter(\.countsInRankings)
        }
    }

    /// Who can appear: you and your friends who aren't archived, or the group's members.
    static func candidates(for scope: RankingScope, players: [Player]) -> [Player] {
        switch scope {
        case .allFriends: players.filter { $0.isMe || !$0.isArchived }
        case .group(let group): group.members
        }
    }

    /// Ranked players by Elo (highest first, same Elo = same place), then "Unranked" ones by matches.
    static func rows(scope: RankingScope, sport: Sport, group: EloGroup, players: [Player], matches all: [Match],
                     now: Date = Date(), calendar: Calendar = .current) -> [RankingRow] {
        let matches = matches(for: scope, in: all).filter { $0.sport == sport && EloGroup($0.mode) == group }
        let table = Elo.table(for: matches, counting: \.countsInRankings)
        let cutoff = calendar.date(byAdding: .day, value: -trendDays, to: now) ?? now

        let unplaced = candidates(for: scope, players: players).compactMap { player -> RankingRow? in
            let history = table.history(of: player, sport: sport, group: group)
            guard !history.isEmpty || player.isMe else { return nil }
            var record = Record()
            for duel in matches.flatMap({ $0.duels(for: player) }) { record.add(duel.outcome) }
            var trend: Int?
            if let last = history.last, history.contains(where: { $0.date >= cutoff }) {
                let before = history.last { $0.date < cutoff }?.rating ?? Elo.start
                trend = Int((last.rating - before).rounded())
            }
            return RankingRow(player: player, place: nil, rating: table.rating(of: player, sport: sport, group: group),
                              record: record, matches: history.count, trend: trend)
        }

        let sorted = unplaced.sorted { lhs, rhs in
            switch (lhs.rating, rhs.rating) {
            case let (l?, r?) where l != r: return l > r
            case (.some, nil): return true
            case (nil, .some): return false
            default:
                if lhs.matches != rhs.matches { return lhs.matches > rhs.matches }
                return lhs.player.name.localizedStandardCompare(rhs.player.name) == .orderedAscending
            }
        }

        // Same Elo, same place: 1, 2, 2, 4.
        var rows: [RankingRow] = []
        for (index, row) in sorted.enumerated() {
            var place: Int?
            if let rating = row.rating {
                if let previous = rows.last, previous.rating == rating { place = previous.place } else { place = index + 1 }
            }
            rows.append(RankingRow(player: row.player, place: place, rating: row.rating, record: row.record,
                                   matches: row.matches, trend: row.trend))
        }
        return rows
    }

    /// Sport + mode combinations with at least one match in this scope, most played first (S7 filters).
    static func sports(for scope: RankingScope, in all: [Match]) -> [Sport] {
        Sport.byCount(in: matches(for: scope, in: all))
    }
}
