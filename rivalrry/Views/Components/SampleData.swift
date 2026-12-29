#if DEBUG
import Foundation
import SwiftData

/// Sample data for previews (design.md §9.4).
enum SampleData {

    /// In-memory container, optionally filled with the sample players and matches.
    static func container(filled: Bool = true) -> ModelContainer {
        let schema = Schema(AppSchema.models)
        let container = try! ModelContainer(
            for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        if filled { insert(into: container.mainContext) }
        return container
    }

    /// A sample player by full name, e.g. "Max Keller".
    static func player(_ name: String, in container: ModelContainer) -> Player {
        let players = (try? container.mainContext.fetch(FetchDescriptor<Player>())) ?? []
        return players.first { $0.name == name } ?? Player(name: name)
    }

    static func insert(into context: ModelContext) {
        let me = Player(name: "Alex Morgan", colorHex: "6E6E73", isMe: true)
        let max = Player(name: "Max Keller", colorHex: "4F6BED")
        let tom = Player(name: "Tom Berger", colorHex: "E8590C")
        let lukas = Player(name: "Lukas Huber", colorHex: "7C3AED")
        let jonas = Player(name: "Jonas Weber", colorHex: "D6336C")
        for player in [me, max, tom, lukas, jonas] { context.insert(player) }

        // Newest match first; every series starts at the "last match" date and goes back in time.
        addSeries(in: context, me: me, friend: max, startingDaysAgo: 2, [
            (.badminton, 5, 3), (.pingPong, 4, 2), (.football, 2, 3), (.penaltyShootout, 1, 1),
        ])
        addSeries(in: context, me: me, friend: tom, startingDaysAgo: 1, [(.padel, 5, 7)])
        addSeries(in: context, me: me, friend: lukas, startingDaysAgo: 7, [(.pingPong, 3, 3)])
        addSeries(in: context, me: me, friend: jonas, startingDaysAgo: 22, [(.tennis, 8, 2)])
        addGoKartRace(in: context, players: [me, jonas], daysAgo: 21)

        context.insert(PlayerGroup(name: "Padel every Thursday", symbolName: "figure.handball",
                                   members: [me, max, tom, lukas]))

        // Padel doubles for "Best Duos" and "Your Best Partner": you and Max win most together.
        let doubles: [(a: [Player], b: [Player], aWins: Bool)] = [
            ([me, max], [tom, lukas], true), ([me, max], [tom, lukas], true), ([me, max], [tom, lukas], false),
            ([me, tom], [max, lukas], false), ([me, tom], [max, lukas], true), ([me, tom], [max, lukas], false),
            ([me, lukas], [max, tom], false), ([me, max], [tom, lukas], true),
        ]
        for (index, game) in doubles.enumerated() {
            addDoubles(in: context, sideA: game.a, sideB: game.b, aWins: game.aWins, daysAgo: 3 + index * 3)
        }
    }

    /// A Padel doubles match, Best of 3, won 2–0.
    private static func addDoubles(in context: ModelContext, sideA: [Player], sideB: [Player], aWins: Bool,
                                   daysAgo: Int) {
        let match = Match(sportType: .padel, mode: .team,
                          date: Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!,
                          bestOf: 3, createdBy: sideA.first)
        context.insert(match)
        match.participants = sideA.map { MatchParticipant(player: $0, side: .a) }
            + sideB.map { MatchParticipant(player: $0, side: .b) }
        match.sets = (0..<2).map { SetScore(index: $0, scoreA: aWins ? 6 : 3, scoreB: aWins ? 3 : 6) }
    }

    private static func addSeries(in context: ModelContext, me: Player, friend: Player, startingDaysAgo: Int,
                                  _ series: [(sport: SportType, wins: Int, losses: Int)]) {
        // Per sport, alternate wins and losses; across sports, take turns. The first sport is the newest.
        var queues = series.map { entry in
            let pairs = min(entry.wins, entry.losses)
            let mixed = (0..<pairs).flatMap { _ in [true, false] }
                + Array(repeating: entry.wins > entry.losses, count: abs(entry.wins - entry.losses))
            return (sport: entry.sport, outcomes: mixed)
        }
        var daysAgo = startingDaysAgo
        while queues.contains(where: { !$0.outcomes.isEmpty }) {
            for index in queues.indices where !queues[index].outcomes.isEmpty {
                let won = queues[index].outcomes.removeFirst()
                addMatch(in: context, sport: queues[index].sport, iWin: won, me: me, friend: friend,
                         date: Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!)
                daysAgo += 2
            }
        }
    }

    /// A valid 1v1 match that `me` (side A) wins or loses.
    private static func addMatch(in context: ModelContext, sport: SportType, iWin: Bool,
                                 me: Player, friend: Player, date: Date) {
        let match = Match(sportType: sport, date: date, bestOf: sport.defaultBestOf, createdBy: me)
        context.insert(match)
        match.participants = [MatchParticipant(player: me, side: .a), MatchParticipant(player: friend, side: .b)]

        switch sport.scoringType {
        case .sets:
            let points = sport.setRules?.pointsToWin ?? 21
            let setsToWin = (match.bestOf ?? 3) / 2 + 1
            match.sets = (0..<setsToWin).map {
                SetScore(index: $0, scoreA: iWin ? points : points - 4, scoreB: iWin ? points - 4 : points)
            }
        case .points:
            match.sets = [SetScore(index: 0, scoreA: iWin ? 3 : 1, scoreB: iWin ? 1 : 3)]
        case .penalties:
            match.penalties = (0..<6).map { index in
                let side: Side = index.isMultiple(of: 2) ? .a : .b
                return PenaltyShot(index: index, side: side, scored: (side == .a) == iWin)
            }
        case .fight:
            match.fight = FightDetail(winnerSide: iWin ? .a : .b, method: .points)
        default:
            break
        }
    }

    private static func addGoKartRace(in context: ModelContext, players: [Player], daysAgo: Int) {
        let race = Match(sportType: .goKart, mode: .race,
                         date: Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!,
                         createdBy: players.first)
        context.insert(race)
        race.participants = players.enumerated().map { MatchParticipant(player: $1, place: $0 + 1) }
    }
}
#endif
