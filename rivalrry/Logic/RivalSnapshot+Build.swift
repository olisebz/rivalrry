import Foundation

extension RivalSnapshot {
    /// The widget's data: your biggest rival (most matches, like S9), the default record against them
    /// (like the S1 card), the last counting match and the sport you played most. `nil` without a rival.
    static func make(me: Player, matches: [Match]) -> RivalSnapshot? {
        guard let rival = Rivalry.profileStats(of: me, in: matches).biggestRival else { return nil }
        let counting = matches.filter(\.countsTowardRecord)
        let record = Rivalry.record(of: me, against: rival, in: counting)
        let top = Rivalry.recordsBySport(of: me, against: rival, in: counting).first

        let last = Rivalry.matches(of: me, with: rival, in: counting).first.map { match in
            LastMatch(sportName: match.sport.displayName, symbolName: match.sport.symbolName,
                      scoreText: match.scoreText(for: me), outcome: outcomeText(match.outcome(for: me)),
                      date: match.date)
        }

        return RivalSnapshot(
            friendID: rival.id, name: rival.shortName, initials: Player.initials(for: rival.name),
            colorHex: rival.colorHex, wins: record.wins, losses: record.losses, draws: record.draws,
            lastMatch: last,
            topSport: top.map { TopSport(name: $0.sport.displayName, symbolName: $0.sport.symbolName,
                                         wins: $0.record.wins, losses: $0.record.losses) })
    }

    private static func outcomeText(_ outcome: DuelOutcome?) -> String {
        switch outcome {
        case .win: "win"
        case .loss: "loss"
        case .draw, nil: "draw"
        }
    }
}
