import Foundation
import SwiftData
import Testing
@testable import rivalrry

/// Phase 4 step 5: matches between friends without you, and the ranking logic (plan.md §4 S7).
struct RankingsTests {

    private struct World {
        let context: ModelContext
        let me: Player
        let max: Player
        let tom: Player
        let lukas: Player
        /// A local friend without the app.
        let anna: Player
    }

    private func world() throws -> World {
        let container = try ModelContainer(for: Schema(AppSchema.models),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let me = Player(name: "Alex Morgan", isMe: true, cloudUserID: "me", username: "alex")
        let max = Player(name: "Max Keller", cloudUserID: "max", username: "max_keller")
        let tom = Player(name: "Tom Berger", cloudUserID: "tom", username: "tom_berger")
        let lukas = Player(name: "Lukas Huber", cloudUserID: "lukas", username: "lukas_huber")
        let anna = Player(name: "Anna Lind")
        for player in [me, max, tom, lukas, anna] { context.insert(player) }
        return World(context: context, me: me, max: max, tom: tom, lukas: lukas, anna: anna)
    }

    private let now = Date()

    /// A Badminton 1v1 `winner` won 2–0.
    @discardableResult
    private func badminton(_ winner: Player, beats loser: Player, daysAgo: Double = 1, rankingOnly: Bool = false,
                           sport: SportType = .badminton, in context: ModelContext) -> Match {
        let match = Match(sportType: sport, date: now.addingTimeInterval(-daysAgo * 86_400), bestOf: 3,
                          status: rankingOnly ? .confirmed : .local)
        match.rankingOnly = rankingOnly
        context.insert(match)
        match.participants = [MatchParticipant(player: winner, side: .a), MatchParticipant(player: loser, side: .b)]
        match.sets = [SetScore(index: 0, scoreA: 21, scoreB: 15), SetScore(index: 1, scoreA: 21, scoreB: 17)]
        return match
    }

    private func all(_ world: World) throws -> [Match] {
        try world.context.fetch(FetchDescriptor<Match>())
    }

    private func names(_ rows: [RankingRow]) -> [String] {
        rows.map(\.player.shortName)
    }

    // MARK: - Counting

    @Test func friendsMatchesOnlyCountInRankings() throws {
        let world = try world()
        badminton(world.me, beats: world.max, in: world.context)
        let theirs = badminton(world.max, beats: world.tom, rankingOnly: true, in: world.context)

        #expect(!theirs.countsTowardRecord)
        #expect(theirs.countsInRankings)
        // Your Elo (S2, S9) ignores it: the default table only uses your counting matches.
        #expect(Elo.table(for: try all(world)).history(of: world.max, sport: Sport(.badminton), group: .singles).count == 1)
        #expect(Elo.table(for: try all(world), counting: \.countsInRankings)
                    .history(of: world.max, sport: Sport(.badminton), group: .singles).count == 2)
        // Not in lists either.
        let group = PlayerGroup(name: "Club", members: [world.me, world.max, world.tom])
        world.context.insert(group)
        #expect(group.matches(in: try all(world)).count == 1)
        #expect(group.rankingMatches(in: try all(world)).count == 2)
    }

    // MARK: - Rows

    @Test func rankedByEloUnrankedAtTheBottom() throws {
        let world = try world()
        // Max 3–0, Tom 1–2, you 1–2 (ranked); Lukas 1 match (unranked).
        badminton(world.max, beats: world.me, daysAgo: 5, in: world.context)
        badminton(world.max, beats: world.tom, daysAgo: 4, rankingOnly: true, in: world.context)
        badminton(world.max, beats: world.tom, daysAgo: 3, rankingOnly: true, in: world.context)
        badminton(world.me, beats: world.tom, daysAgo: 2, in: world.context)
        badminton(world.tom, beats: world.me, daysAgo: 1.5, in: world.context)
        badminton(world.tom, beats: world.lukas, daysAgo: 1, rankingOnly: true, in: world.context)

        let rows = Rankings.rows(scope: .allFriends, sport: Sport(.badminton), group: .singles,
                                 players: [world.me, world.max, world.tom, world.lukas, world.anna],
                                 matches: try all(world), now: now)
        #expect(names(rows) == ["Max", "Tom", "Alex", "Lukas"])
        #expect(rows.map(\.place) == [1, 2, 3, nil])
        #expect(rows[0].record == Record(wins: 3, losses: 0))
        #expect(rows[1].record == Record(wins: 2, losses: 3))
        #expect(rows[3].rating == nil)
        #expect(!rows[3].isRanked)
        // Anna (no match in this sport) isn't listed.
        #expect(!names(rows).contains("Anna"))
    }

    @Test func youAreAlwaysListed() throws {
        let world = try world()
        badminton(world.max, beats: world.tom, rankingOnly: true, in: world.context)
        let rows = Rankings.rows(scope: .allFriends, sport: Sport(.badminton), group: .singles,
                                 players: [world.me, world.max, world.tom], matches: try all(world), now: now)
        let me = try #require(rows.first { $0.player.isMe })
        #expect(me.rating == nil)
        #expect(me.matches == 0)
        #expect(me.trend == nil)
        #expect(names(rows).last == "Alex")
    }

    @Test func sameEloSharesThePlace() throws {
        let world = try world()
        // Two separate pairs with identical histories: Max and Tom end with the same Elo.
        for _ in 0..<3 { badminton(world.max, beats: world.lukas, rankingOnly: true, in: world.context) }
        for _ in 0..<3 { badminton(world.tom, beats: world.anna, rankingOnly: true, in: world.context) }
        let rows = Rankings.rows(scope: .allFriends, sport: Sport(.badminton), group: .singles,
                                 players: [world.me, world.max, world.tom, world.lukas, world.anna],
                                 matches: try all(world), now: now)
        #expect(rows.prefix(2).map(\.place) == [1, 1])
        #expect(rows[2].place == 3)
    }

    @Test func trendCoversThirtyDays() throws {
        let world = try world()
        badminton(world.me, beats: world.max, daysAgo: 60, in: world.context)
        badminton(world.me, beats: world.max, daysAgo: 50, in: world.context)
        badminton(world.max, beats: world.me, daysAgo: 5, in: world.context)
        badminton(world.tom, beats: world.lukas, daysAgo: 45, rankingOnly: true, in: world.context)
        let rows = Rankings.rows(scope: .allFriends, sport: Sport(.badminton), group: .singles,
                                 players: [world.me, world.max, world.tom, world.lukas],
                                 matches: try all(world), now: now)
        let table = Elo.table(for: try all(world), counting: \.countsInRankings)
        let history = table.history(of: world.me, sport: Sport(.badminton), group: .singles)
        let expected = Int((history[2].rating - history[1].rating).rounded())
        #expect(rows.first { $0.player.isMe }?.trend == expected)
        #expect(expected < 0)
        // No match in the last 30 days: no trend.
        #expect(rows.first { $0.player.id == world.tom.id }?.trend == nil)
    }

    @Test func aGroupIsItsOwnLeague() throws {
        let world = try world()
        // Outside the group Tom beats Max three times; inside, Max beats you three times.
        for _ in 0..<3 { badminton(world.tom, beats: world.max, rankingOnly: true, in: world.context) }
        for _ in 0..<3 { badminton(world.max, beats: world.me, in: world.context) }
        let group = PlayerGroup(name: "Club", members: [world.me, world.max, world.anna])
        world.context.insert(group)

        let rows = Rankings.rows(scope: .group(group), sport: Sport(.badminton), group: .singles,
                                 players: [world.me, world.max, world.tom, world.anna], matches: try all(world), now: now)
        #expect(names(rows) == ["Max", "Alex"])
        #expect(rows[0].record == Record(wins: 3, losses: 0))
        let overall = Rankings.rows(scope: .allFriends, sport: Sport(.badminton), group: .singles,
                                    players: [world.me, world.max, world.tom, world.anna],
                                    matches: try all(world), now: now)
        #expect(overall.first { $0.player.id == world.max.id }?.record == Record(wins: 3, losses: 3))
        #expect(try #require(rows[0].rating) > overall.first { $0.player.id == world.max.id }?.rating ?? 0)
    }

    @Test func localFriendsCountArchivedFriendsDont() throws {
        let world = try world()
        for _ in 0..<3 { badminton(world.anna, beats: world.me, in: world.context) }
        badminton(world.max, beats: world.me, in: world.context)
        world.max.isArchived = true
        let rows = Rankings.rows(scope: .allFriends, sport: Sport(.badminton), group: .singles,
                                 players: [world.me, world.max, world.anna], matches: try all(world), now: now)
        #expect(names(rows) == ["Anna", "Alex"])
    }

    @Test func sportsAndModesAreSeparate() throws {
        let world = try world()
        badminton(world.me, beats: world.max, in: world.context)
        badminton(world.me, beats: world.max, sport: .pingPong, in: world.context)
        badminton(world.me, beats: world.max, sport: .pingPong, in: world.context)
        #expect(Rankings.sports(for: .allFriends, in: try all(world)) == [Sport(.pingPong), Sport(.badminton)])
        let team = Rankings.rows(scope: .allFriends, sport: Sport(.badminton), group: .team,
                                 players: [world.me, world.max], matches: try all(world), now: now)
        #expect(names(team) == ["Alex"])
        #expect(team[0].matches == 0)
    }

    // MARK: - Sync

    private func record(_ a: String, beats b: String, sport: SportType = .badminton) -> MatchRecord {
        MatchRecord(id: UUID(), creatorUserID: a, version: 1, sportType: sport, mode: .oneVsOne,
                    date: now.addingTimeInterval(-86_400), bestOf: 3,
                    participants: [.init(userID: a, side: .a), .init(userID: b, side: .b)],
                    sets: [.init(index: 0, scoreA: 21, scoreB: 15), .init(index: 1, scoreA: 21, scoreB: 17)],
                    createdAt: now, updatedAt: now)
    }

    private func confirm(_ record: MatchRecord, by userID: String, version: Int = 1) -> MatchResponse {
        MatchResponse(matchID: record.id, matchVersion: version, userID: userID, kind: .confirm)
    }

    @Test func onlyConfirmedMatchesAmongFriendsAreDownloaded() async throws {
        let world = try world()
        let confirmed = record("max", beats: "tom")
        let pending = record("tom", beats: "lukas")
        var rejected = record("lukas", beats: "max")
        rejected.creatorUserID = "lukas"
        let withStranger = record("max", beats: "stranger")
        let backend = InMemoryBackend(
            userID: "me", matches: [confirmed, pending, rejected, withStranger],
            responses: [confirm(confirmed, by: "tom"), confirm(withStranger, by: "stranger"),
                        MatchResponse(matchID: rejected.id, matchVersion: 1, userID: "max", kind: .reject, reason: "No")])

        try await MatchSync.sync(me: world.me, context: world.context, backend: backend)
        let matches = try all(world)
        #expect(matches.map(\.id) == [confirmed.id])
        let match = try #require(matches.first)
        #expect(match.rankingOnly)
        #expect(match.status == .confirmed)
        #expect(Set(match.participants.compactMap(\.player?.shortName)) == ["Max", "Tom"])
        #expect(!match.countsTowardRecord)

        // A second sync doesn't duplicate or delete it.
        try await MatchSync.sync(me: world.me, context: world.context, backend: backend)
        #expect(try all(world).count == 1)
    }

    @Test func aConfirmedChangeReplacesTheResultAndDeletedMatchesDisappear() async throws {
        let world = try world()
        var original = record("max", beats: "tom")
        let backend = InMemoryBackend(userID: "me", matches: [original], responses: [confirm(original, by: "tom")])
        try await MatchSync.sync(me: world.me, context: world.context, backend: backend)

        var change = original
        change.version = 2
        change.sets = [.init(index: 0, scoreA: 15, scoreB: 21), .init(index: 1, scoreA: 17, scoreB: 21)]
        original.proposedChange = change
        backend.receive(original)
        backend.receive(confirm(change, by: "tom", version: 2))
        try await MatchSync.sync(me: world.me, context: world.context, backend: backend)
        let match = try #require(try all(world).first)
        #expect(match.version == 2)
        #expect(match.result?.outcome == .win(.b))

        // No longer confirmed online (both versions rejected): gone here.
        backend.receive(MatchResponse(matchID: original.id, matchVersion: 2, userID: "tom", kind: .reject, reason: "x"))
        let rejectedLater = MatchResponse(matchID: original.id, matchVersion: 1, userID: "tom", kind: .reject,
                                          reason: "x", createdAt: now.addingTimeInterval(60))
        backend.receive(rejectedLater)
        try await MatchSync.sync(me: world.me, context: world.context, backend: backend)
        #expect(try all(world).isEmpty)
    }

    @Test func debugTestUsersHaveMatchesWithEachOther() {
        let (records, responses) = InMemoryBackend.testUsersMatches(now: now)
        #expect(records.count == 8)
        #expect(records.allSatisfy { MatchSync.confirmedVersion(of: $0, responses: responses) != nil })
        #expect(records.allSatisfy { !$0.userIDs.contains("local-user") })
    }

    // MARK: - S7 (step 6)

    @Test func recordText() {
        #expect(Record(wins: 3, losses: 1).text == "3 – 1")
        #expect(Record(wins: 3, losses: 1, draws: 2).text == "3 – 1 – 2")
    }

    // MARK: - Best Duos (step 7)

    /// A Padel doubles (or bigger team) match, side A wins unless `aWins` is false.
    @discardableResult
    private func doubles(_ a: [Player], vs b: [Player], aWins: Bool = true, sport: SportType = .padel,
                         in context: ModelContext) -> Match {
        let match = Match(sportType: sport, mode: .team, date: now, bestOf: 3)
        context.insert(match)
        match.participants = a.map { MatchParticipant(player: $0, side: .a) } + b.map { MatchParticipant(player: $0, side: .b) }
        match.sets = (0..<2).map { SetScore(index: $0, scoreA: aWins ? 6 : 3, scoreB: aWins ? 3 : 6) }
        return match
    }

    @Test func duosNeedThreeMatchesAndAreSortedByWinRate() throws {
        let world = try world()
        let (me, max, tom, lukas) = (world.me, world.max, world.tom, world.lukas)
        // You & Max: 2–1. Tom & Lukas: 1–2 (same matches, other side). You & Tom: 3–0. Max & Lukas: 0–3.
        doubles([me, max], vs: [tom, lukas], in: world.context)
        doubles([me, max], vs: [tom, lukas], in: world.context)
        doubles([me, max], vs: [tom, lukas], aWins: false, in: world.context)
        for _ in 0..<3 { doubles([me, tom], vs: [max, lukas], in: world.context) }
        // Only 2 matches together: not listed.
        for _ in 0..<2 { doubles([max, tom], vs: [me, world.anna], in: world.context) }
        // Singles and other sports don't count.
        badminton(me, beats: max, sport: .padel, in: world.context)
        doubles([me, lukas], vs: [max, tom], sport: .football, in: world.context)

        let duos = Rankings.duos(scope: .allFriends, sport: Sport(.padel), players: [me, max, tom, lukas, world.anna],
                                 matches: try all(world))
        #expect(duos.map(\.title) == ["You & Tom", "You & Max", "Lukas & Tom", "Lukas & Max"])
        #expect(duos[0].record == Record(wins: 3, losses: 0))
        #expect(duos[0].summary == "100% · 3 – 0")
        #expect(duos[1].summary == "67% · 2 – 1")
        #expect(duos[3].record == Record(wins: 0, losses: 3))

        let best = try #require(Rankings.bestPartner(of: me, in: duos))
        #expect(best.partner(of: me).id == tom.id)
    }

    @Test func tiesGoToMoreMatchesTogether() throws {
        let world = try world()
        let (me, max, tom, lukas) = (world.me, world.max, world.tom, world.lukas)
        for _ in 0..<3 { doubles([me, max], vs: [tom, lukas], in: world.context) }
        for _ in 0..<4 { doubles([me, lukas], vs: [tom, max], in: world.context) }
        let duos = Rankings.duos(scope: .allFriends, sport: Sport(.padel), players: [me, max, tom, lukas],
                                 matches: try all(world))
        #expect(Rankings.bestPartner(of: me, in: duos)?.partner(of: me).id == lukas.id)
    }

    @Test func biggerTeamsMakeEveryPairADuo() throws {
        let world = try world()
        let (me, max, tom, lukas) = (world.me, world.max, world.tom, world.lukas)
        let jonas = Player(name: "Jonas Weber")
        let sara = Player(name: "Sara Lind")
        for player in [jonas, sara] { world.context.insert(player) }
        for _ in 0..<3 { doubles([me, max, tom], vs: [lukas, jonas, sara], sport: .football, in: world.context) }
        let duos = Rankings.duos(scope: .allFriends, sport: Sport(.football),
                                 players: [me, max, tom, lukas, jonas, sara], matches: try all(world))
        #expect(duos.count == 6)
        #expect(duos.prefix(3).allSatisfy { $0.record == Record(wins: 3, losses: 0) })
    }

    @Test func noBestPartnerWithoutThreeMatchesTogether() throws {
        let world = try world()
        for _ in 0..<3 { doubles([world.max, world.tom], vs: [world.me, world.lukas], in: world.context) }
        doubles([world.me, world.anna], vs: [world.max, world.tom], in: world.context)
        let duos = Rankings.duos(scope: .allFriends, sport: Sport(.padel),
                                 players: [world.me, world.max, world.tom, world.lukas, world.anna],
                                 matches: try all(world))
        // You & Lukas lost 3 times together: still your best (and only) partner.
        #expect(Rankings.bestPartner(of: world.me, in: duos)?.partner(of: world.me).id == world.lukas.id)

        let group = PlayerGroup(name: "Club", members: [world.me, world.max, world.tom, world.anna])
        world.context.insert(group)
        let inGroup = Rankings.duos(scope: .group(group), sport: Sport(.padel),
                                    players: [world.me, world.max, world.tom, world.lukas, world.anna],
                                    matches: try all(world))
        // Lukas isn't in the group, so those matches aren't group matches.
        #expect(inGroup.isEmpty)
        #expect(Rankings.bestPartner(of: world.me, in: inGroup) == nil)
    }

    @Test func friendsDuosWithoutYouCount() throws {
        let world = try world()
        for _ in 0..<3 {
            let match = doubles([world.max, world.tom], vs: [world.lukas, world.anna], in: world.context)
            match.rankingOnly = true
            match.status = .confirmed
        }
        let duos = Rankings.duos(scope: .allFriends, sport: Sport(.padel),
                                 players: [world.me, world.max, world.tom, world.lukas, world.anna],
                                 matches: try all(world))
        #expect(duos.map(\.title) == ["Max & Tom", "Anna & Lukas"])
    }
}
