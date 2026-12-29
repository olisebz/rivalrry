import Foundation
import SwiftData
import Testing
@testable import rivalrry

/// Phase 4 "Done when" (agreed with the user, CLAUDE.md): you can create a group, add/remove members, rename it,
/// leave it; log a match from S8 with only group members; S7 shows Elo rankings for "All Friends" or a group,
/// per sport and "Singles"/"Team", you highlighted, "Unranked" (under 3 matches) greyed at the bottom, a 30-day
/// trend; "Best Duos" (3+ matches together, by win rate) and "Your Best Partner" are right.
struct PhaseFourDoneTests {

    private struct World {
        let context: ModelContext
        let backend: InMemoryBackend
        let me: Player
        let max: Player
        let tom: Player
        let lukas: Player
        /// A local friend without the app.
        let anna: Player

        var players: [Player] { [me, max, tom, lukas, anna] }
    }

    private let now = Date()

    private func world(matches: [MatchRecord] = [], responses: [MatchResponse] = []) throws -> World {
        let container = try ModelContainer(for: Schema(AppSchema.models),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let me = Player(name: "Alex Morgan", isMe: true, cloudUserID: "me", username: "alex")
        let max = Player(name: "Max Keller", cloudUserID: "max", username: "max_keller")
        let tom = Player(name: "Tom Berger", cloudUserID: "tom", username: "tom_berger")
        let lukas = Player(name: "Lukas Huber", cloudUserID: "lukas", username: "lukas_huber")
        let anna = Player(name: "Anna Lind")
        for player in [me, max, tom, lukas, anna] { context.insert(player) }
        return World(context: context,
                     backend: InMemoryBackend(userID: "me", matches: matches, responses: responses),
                     me: me, max: max, tom: tom, lukas: lukas, anna: anna)
    }

    private func all(_ world: World) throws -> [Match] {
        try world.context.fetch(FetchDescriptor<Match>())
    }

    // MARK: - Groups

    @Test func createAddRemoveRenameAndLeaveAGroup() async throws {
        let world = try world()
        let group = try #require(try await GroupSync.create(
            name: "Padel every Thursday", symbolName: "trophy", friends: [world.max, world.anna],
            me: world.me, context: world.context, backend: world.backend))
        // Shared online with the online members only.
        #expect(Set(try #require(world.backend.groups[group.id]).memberUserIDs) == ["me", "max"])

        try await GroupSync.add([world.tom], to: group, context: world.context, backend: world.backend)
        try await GroupSync.remove(world.max, from: group, context: world.context, backend: world.backend)
        #expect(Set(group.members.map(\.shortName)) == ["Alex", "Tom", "Anna"])
        #expect(Set(try #require(world.backend.groups[group.id]).memberUserIDs) == ["me", "tom"])

        try await GroupSync.rename(group, name: "Padel Club", symbolName: "figure.tennis", me: world.me,
                                   context: world.context, backend: world.backend)
        #expect(world.backend.groups[group.id]?.name == "Padel Club")

        let id = group.id
        try await GroupSync.leave(group, me: world.me, context: world.context, backend: world.backend)
        #expect(try world.context.fetch(FetchDescriptor<PlayerGroup>()).isEmpty)
        #expect(world.backend.groups[id]?.memberUserIDs == ["tom"])
    }

    @Test func aMatchFromS8OnlyHasGroupMembers() throws {
        let world = try world()
        let group = PlayerGroup(name: "Padel", members: [world.me, world.max, world.tom, world.lukas])
        world.context.insert(group)

        // S8 "Add Match" offers only the other members, also as team partners.
        #expect(Set(group.opponents.map(\.shortName)) == ["Max", "Tom", "Lukas"])
        var draft = MatchDraft(sport: Sport(.padel))
        draft.mode = .team
        #expect(draft.availablePlayers(from: group.opponents, friend: world.max).map(\.shortName) == ["Lukas", "Tom"])
        draft.partners = [world.tom]
        draft.opponents = [world.lukas]
        draft.sets = [SetEntry(scoreA: 6, scoreB: 4), SetEntry(scoreA: 6, scoreB: 2)]
        let match = draft.insertMatch(me: world.me, friend: world.max, into: world.context)

        #expect(group.matches(in: try all(world)).map(\.id) == [match.id])
    }

    // MARK: - Rankings

    /// A confirmed 1v1 match between two friends without you, as it comes from the server.
    private func friendsMatch(_ winner: String, beats loser: String, daysAgo: Double,
                              sport: SportType = .badminton) -> (MatchRecord, MatchResponse) {
        let date = now.addingTimeInterval(-daysAgo * 86_400)
        let record = MatchRecord(id: UUID(), creatorUserID: winner, version: 1, sportType: sport, mode: .oneVsOne,
                                 date: date, bestOf: 3,
                                 participants: [.init(userID: winner, side: .a), .init(userID: loser, side: .b)],
                                 sets: [.init(index: 0, scoreA: 21, scoreB: 15), .init(index: 1, scoreA: 21, scoreB: 17)],
                                 createdAt: date, updatedAt: date)
        return (record, MatchResponse(matchID: record.id, matchVersion: 1, userID: loser, kind: .confirm))
    }

    /// A local Badminton 1v1 you played.
    @discardableResult
    private func myMatch(_ winner: Player, beats loser: Player, daysAgo: Double, in world: World) -> Match {
        let match = Match(sportType: .badminton, date: now.addingTimeInterval(-daysAgo * 86_400), bestOf: 3)
        world.context.insert(match)
        match.participants = [MatchParticipant(player: winner, side: .a), MatchParticipant(player: loser, side: .b)]
        match.sets = [SetEntry(scoreA: 21, scoreB: 15), SetEntry(scoreA: 21, scoreB: 17)].enumerated().map {
            SetScore(index: $0.offset, scoreA: $0.element.scoreA, scoreB: $0.element.scoreB)
        }
        return match
    }

    @Test func rankingsForAllFriendsAndAGroup() async throws {
        // Max beats Tom 3 times without you (one of them 40 days ago); Lukas played once.
        let games = [friendsMatch("max", beats: "tom", daysAgo: 40), friendsMatch("max", beats: "tom", daysAgo: 10),
                     friendsMatch("max", beats: "tom", daysAgo: 5), friendsMatch("lukas", beats: "tom", daysAgo: 4)]
        let world = try world(matches: games.map(\.0), responses: games.map(\.1))
        try await MatchSync.sync(me: world.me, context: world.context, backend: world.backend)
        // You: 3 matches against Max and Anna (local friend).
        myMatch(world.me, beats: world.max, daysAgo: 3, in: world)
        myMatch(world.anna, beats: world.me, daysAgo: 2, in: world)
        myMatch(world.me, beats: world.anna, daysAgo: 1, in: world)

        let rows = Rankings.rows(scope: .allFriends, sport: Sport(.badminton), group: .singles,
                                 players: world.players, matches: try all(world), now: now)
        // Ranked by Elo, "Unranked" at the bottom without a place (greyed out in S7).
        let ranked = rows.filter(\.isRanked)
        #expect(ranked.map(\.rating!) == ranked.map(\.rating!).sorted(by: >))
        #expect(Set(ranked.map(\.player.shortName)) == ["Max", "Tom", "Alex"])
        #expect(rows.suffix(2).allSatisfy { !$0.isRanked && $0.place == nil })
        #expect(Set(rows.suffix(2).map(\.player.shortName)) == ["Lukas", "Anna"])
        // You are in the list (highlighted in S7).
        #expect(rows.contains { $0.player.isMe })
        // 30-day trend: Max's 40-day-old win doesn't count in it, Tom's losses do.
        let max = try #require(rows.first { $0.player.id == world.max.id })
        #expect(max.record == Record(wins: 3, losses: 1))
        #expect(try #require(max.trend) < Int(try #require(max.rating)) - 1000)
        #expect(try #require(rows.first { $0.player.id == world.tom.id }?.trend) < 0)

        // Team is separate: nobody played Badminton in teams, so only you are listed.
        let team = Rankings.rows(scope: .allFriends, sport: Sport(.badminton), group: .team,
                                 players: world.players, matches: try all(world), now: now)
        #expect(team.map(\.player.shortName) == ["Alex"])

        // A group only counts its own matches.
        let group = PlayerGroup(name: "Club", members: [world.me, world.anna, world.lukas])
        world.context.insert(group)
        let inGroup = Rankings.rows(scope: .group(group), sport: Sport(.badminton), group: .singles,
                                    players: world.players, matches: try all(world), now: now)
        #expect(Set(inGroup.map(\.player.shortName)) == ["Alex", "Anna"])
        #expect(inGroup.allSatisfy { !$0.isRanked })
    }

    // MARK: - Best Duos

    @Test func bestDuosAndYourBestPartner() throws {
        let world = try world()
        func doubles(_ a: [Player], vs b: [Player], aWins: Bool) {
            let match = Match(sportType: .padel, mode: .team, date: now, bestOf: 3)
            world.context.insert(match)
            match.participants = a.map { MatchParticipant(player: $0, side: .a) }
                + b.map { MatchParticipant(player: $0, side: .b) }
            match.sets = (0..<2).map { SetScore(index: $0, scoreA: aWins ? 6 : 3, scoreB: aWins ? 3 : 6) }
        }
        let (me, max, tom, lukas) = (world.me, world.max, world.tom, world.lukas)
        // You & Max: 3–1. You & Tom: 1–2. Tom & Lukas: 1–3. Max & Lukas: 2–1.
        doubles([me, max], vs: [tom, lukas], aWins: true)
        doubles([me, max], vs: [tom, lukas], aWins: true)
        doubles([me, max], vs: [tom, lukas], aWins: false)
        doubles([me, max], vs: [tom, lukas], aWins: true)
        doubles([me, tom], vs: [max, lukas], aWins: false)
        doubles([me, tom], vs: [max, lukas], aWins: true)
        doubles([me, tom], vs: [max, lukas], aWins: false)
        // Only 1 match together: You & Lukas isn't a duo yet.
        doubles([me, lukas], vs: [max, tom], aWins: true)

        let duos = Rankings.duos(scope: .allFriends, sport: Sport(.padel), players: world.players,
                                 matches: try all(world))
        #expect(duos.map(\.title) == ["You & Max", "Lukas & Max", "You & Tom", "Lukas & Tom"])
        #expect(duos.map(\.summary) == ["75% · 3 – 1", "67% · 2 – 1", "33% · 1 – 2", "25% · 1 – 3"])
        #expect(duos.allSatisfy { $0.record.matches >= Rankings.minimumDuoMatches })
        #expect(Rankings.bestPartner(of: me, in: duos)?.partner(of: me).id == max.id)
    }
}
