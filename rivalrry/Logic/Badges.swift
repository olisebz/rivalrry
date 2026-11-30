import Foundation

/// One badge (Phase 5): computed from the matches, never stored. `unlockedAt` = date of the match
/// that unlocked it, `nil` while locked.
struct Badge: Identifiable, Hashable {
    enum Kind: Hashable {
        case firstWin
        /// "10 wins vs Max" (also 25 and 50).
        case winsAgainst(friendID: UUID, count: Int)
        case hatTrick, firstKO, onFire, cleanSweep, allRounder, century, comeback, podium
    }

    let kind: Kind
    let title: String
    /// What to do to unlock it, shown on locked badges.
    let condition: String
    let symbolName: String
    let unlockedAt: Date?

    var isUnlocked: Bool { unlockedAt != nil }

    /// Stable, so "seen" can be stored (e.g. "wins-<uuid>-10").
    var id: String {
        switch kind {
        case .firstWin: "first-win"
        case .winsAgainst(let friendID, let count): "wins-\(friendID.uuidString)-\(count)"
        case .hatTrick: "hat-trick"
        case .firstKO: "first-ko"
        case .onFire: "on-fire"
        case .cleanSweep: "clean-sweep"
        case .allRounder: "all-rounder"
        case .century: "century"
        case .comeback: "comeback"
        case .podium: "podium"
        }
    }

    /// The friend of a "10 wins vs Max" badge.
    var friendID: UUID? {
        if case .winsAgainst(let friendID, _) = kind { return friendID }
        return nil
    }
}

enum Badges {
    /// "10 wins vs Max", "25 wins vs Max", "50 wins vs Max".
    static let winTiers = [10, 25, 50]
    static let hatTrickWins = 3
    static let onFireWins = 5
    static let allRounderSports = 5
    static let centuryMatches = 100
    static let podiumRacers = 3

    /// Your matches that count (plan.md §2.3), oldest first.
    private static func counting(_ matches: [Match], me: Player) -> [Match] {
        matches.filter { $0.countsTowardRecord && $0.includes(me) }.sorted { $0.date < $1.date }
    }

    // MARK: - All badges

    /// The general badges (unlocked and locked), then the friend badges, for S9 "Badges".
    static func all(of me: Player, friends: [Player], matches: [Match], calendar: Calendar = .current) -> [Badge] {
        let mine = counting(matches, me: me)
        return general(mine, me: me, calendar: calendar)
            + friends.flatMap { friendBadges(of: me, against: $0, mine: mine) }
    }

    /// "10 wins vs Max" etc. for one friend (S2 Stats): every unlocked tier plus the next locked one.
    /// Nothing for friends you haven't played with.
    static func forFriend(_ friend: Player, me: Player, matches: [Match]) -> [Badge] {
        friendBadges(of: me, against: friend, mine: counting(matches, me: me))
    }

    // MARK: - General

    private static func general(_ mine: [Match], me: Player, calendar: Calendar) -> [Badge] {
        let wins = mine.filter { $0.outcome(for: me) == .win }

        // Win number 3 on the same day.
        var winsPerDay: [Date: Int] = [:]
        let hatTrick = wins.first { match in
            let day = calendar.startOfDay(for: match.date)
            winsPerDay[day, default: 0] += 1
            return winsPerDay[day] == hatTrickWins
        }

        // Win number 5 in a row; a loss or a draw ends the streak (decision 10).
        var streak = 0
        let onFire = mine.first { match in
            streak = match.outcome(for: me) == .win ? streak + 1 : 0
            return streak == onFireWins
        }

        // The win in the 5th different sport.
        var sports = Set<Sport>()
        let allRounder = wins.first { match in
            sports.insert(match.sport)
            return sports.count == allRounderSports
        }

        let centuryMatch = mine.count >= centuryMatches ? mine[centuryMatches - 1] : nil

        return [
            badge(.firstWin, "First Win", "Win a match", "trophy", wins.first),
            badge(.hatTrick, "Hat-trick", "Win 3 matches in one day", "3.circle", hatTrick),
            badge(.firstKO, "First KO", "Win a fight by KO", "figure.boxing",
                  wins.first { $0.fight?.method == .ko }),
            badge(.onFire, "On Fire", "Win 5 matches in a row", "flame", onFire),
            badge(.cleanSweep, "Clean Sweep", "Win a Best of 3 or longer without losing a set", "checkmark.seal",
                  wins.first { isCleanSweep($0, me: me) }),
            badge(.allRounder, "All-Rounder", "Win in 5 different sports", "square.grid.3x3", allRounder),
            badge(.century, "Century", "Play 100 matches", "star.circle", centuryMatch),
            badge(.comeback, "Comeback", "Win after losing the first set", "arrow.uturn.up",
                  wins.first { isComeback($0, me: me) }),
            badge(.podium, "Podium", "Finish first in a race with 3 or more", "flag.checkered",
                  wins.first { $0.mode == .race && $0.participants.count >= podiumRacers }),
        ]
    }

    private static func badge(_ kind: Badge.Kind, _ title: String, _ condition: String, _ symbol: String,
                              _ match: Match?) -> Badge {
        Badge(kind: kind, title: title, condition: condition, symbolName: symbol, unlockedAt: match?.date)
    }

    /// Your sets per set, own score first. Empty for other scoring types and unfinished matches.
    private static func mySets(_ match: Match, me: Player) -> [(mine: Int, theirs: Int)] {
        guard match.scoringType == .sets, match.retiredSide == nil, let side = match.side(of: me) else { return [] }
        return match.orderedSets.map { side == .a ? ($0.scoreA, $0.scoreB) : ($0.scoreB, $0.scoreA) }
    }

    private static func isCleanSweep(_ match: Match, me: Player) -> Bool {
        let sets = mySets(match, me: me)
        return (match.bestOf ?? 1) >= 3 && !sets.isEmpty && sets.allSatisfy { $0.mine > $0.theirs }
    }

    private static func isComeback(_ match: Match, me: Player) -> Bool {
        guard let first = mySets(match, me: me).first else { return false }
        return first.mine < first.theirs
    }

    // MARK: - Friends

    /// Wins in the default record against the friend (1v1 and races, plan.md §2.3).
    private static func friendBadges(of me: Player, against friend: Player, mine: [Match]) -> [Badge] {
        let duels = Rivalry.duels(of: me, against: friend, in: mine)
        guard !duels.isEmpty else { return [] }
        let wins = duels.filter { $0.outcome == .win }

        var badges: [Badge] = []
        for count in winTiers {
            let unlocking = wins.count >= count ? wins[count - 1].match : nil
            badges.append(Badge(kind: .winsAgainst(friendID: friend.id, count: count),
                                title: "\(count) wins vs \(friend.shortName)",
                                condition: "Win \(count) matches against \(friend.shortName)",
                                symbolName: "medal", unlockedAt: unlocking?.date))
            // Only the next tier is shown while locked.
            if unlocking == nil { break }
        }
        return badges
    }

    // MARK: - Seen (unlock animation)

    static let seenKey = "badges.seen"
    /// Set once the current badges were taken as seen, so the first launch with badges (or after
    /// "Reset All Data") doesn't animate everything you already have.
    static let seenStartedKey = "badges.seenStarted"

    /// What the unlock animation shows and the new "seen" set. Before `started`, nothing is shown.
    static func announce(_ badges: [Badge], seen: Set<String>, started: Bool) -> (show: [Badge], seen: Set<String>) {
        let unlocked = Set(badges.filter(\.isUnlocked).map(\.id))
        return (started ? newlyUnlocked(badges, seen: seen) : [], seen.union(unlocked))
    }

    /// Unlocked badges that weren't seen yet, oldest first.
    static func newlyUnlocked(_ badges: [Badge], seen: Set<String>) -> [Badge] {
        badges
            .filter { $0.isUnlocked && !seen.contains($0.id) }
            .sorted { ($0.unlockedAt ?? .distantPast) < ($1.unlockedAt ?? .distantPast) }
    }

    /// The ids of "seen" badges, stored as one string (like the S9 sport settings).
    static func decodeSeen(_ raw: String) -> Set<String> {
        Set(raw.split(separator: ",").map(String.init))
    }

    static func encodeSeen(_ seen: Set<String>) -> String {
        seen.sorted().joined(separator: ",")
    }
}
