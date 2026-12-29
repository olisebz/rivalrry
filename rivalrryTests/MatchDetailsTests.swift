import Foundation
import SwiftData
import Testing
@testable import rivalrry

/// Phase 5 step 1: location and photo of a match.
struct MatchDetailsTests {

    private struct World {
        let context: ModelContext
        let backend: InMemoryBackend
        let me: Player
        let max: Player
        let local: Player
    }

    /// You and Max online (Max confirms everything), Lukas as a local friend.
    private func world(matches: [MatchRecord] = []) throws -> World {
        let container = try ModelContainer(for: Schema(AppSchema.models),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let me = Player(name: "Alex Morgan", isMe: true, cloudUserID: "me", username: "alex")
        let max = Player(name: "Max Keller", cloudUserID: "max", username: "max_keller")
        let local = Player(name: "Lukas Huber")
        for player in [me, max, local] { context.insert(player) }
        let backend = InMemoryBackend(userID: "me", matches: matches, autoResponses: ["max": (.confirm, nil)])
        return World(context: context, backend: backend, me: me, max: max, local: local)
    }

    private let photo = Data([0xFF, 0xD8, 0xFF, 0x01])

    /// Badminton 1v1, you win 21–17, 21–19.
    private func badminton(location: String = "", photo: Data? = nil) -> MatchDraft {
        var draft = MatchDraft(sport: Sport(.badminton))
        draft.bestOf = 3
        draft.sets = [SetEntry(scoreA: 21, scoreB: 17), SetEntry(scoreA: 21, scoreB: 19)]
        draft.location = location
        draft.photo = photo
        return draft
    }

    private func sync(_ world: World) async throws {
        try await MatchSync.sync(me: world.me, context: world.context, backend: world.backend)
    }

    // MARK: - Saving

    @Test func locationAndPhotoAreSaved() throws {
        let world = try world()
        let match = badminton(location: "  Sports hall Nord ", photo: photo)
            .insertMatch(me: world.me, friend: world.local, into: world.context)
        #expect(match.location == "Sports hall Nord")
        #expect(match.photo == photo)

        let empty = badminton(location: "   ").insertMatch(me: world.me, friend: world.local, into: world.context)
        #expect(empty.location == nil)
        #expect(empty.photo == nil)

        let long = badminton(location: String(repeating: "a", count: 80))
            .insertMatch(me: world.me, friend: world.local, into: world.context)
        #expect(long.location?.count == MatchDraft.locationLimit)
    }

    @Test func raceKeepsLocationAndPhoto() throws {
        let world = try world()
        var draft = MatchDraft(sport: Sport(.goKart))
        draft.racers = [world.me, world.local].map { RaceEntry(player: $0, lapText: "", dnf: false) }
        draft.location = "Kartbahn"
        draft.photo = photo
        let race = draft.insertMatch(me: world.me, friend: world.local, into: world.context)
        #expect(race.location == "Kartbahn")
        #expect(race.photo == photo)
    }

    @Test func editLoadsLocationAndPhoto() throws {
        let world = try world()
        let match = badminton(location: "Sports hall Nord", photo: photo)
            .insertMatch(me: world.me, friend: world.local, into: world.context)
        let draft = MatchDraft(match: match, friend: world.local)
        #expect(draft.location == "Sports hall Nord")
        #expect(draft.photo == photo)
    }

    @Test func onlyLocationOrPhotoChanged() throws {
        let world = try world()
        let match = badminton(location: "Sports hall Nord")
            .insertMatch(me: world.me, friend: world.local, into: world.context)
        var draft = MatchDraft(match: match, friend: world.local)
        #expect(!draft.changesOnlyLocationOrPhoto(of: match, friend: world.local))

        draft.location = "Tennis club"
        #expect(draft.changesOnlyLocationOrPhoto(of: match, friend: world.local))
        draft.photo = photo
        #expect(draft.changesOnlyLocationOrPhoto(of: match, friend: world.local))

        // A different result is more than that.
        draft.sets[1] = SetEntry(scoreA: 21, scoreB: 15)
        #expect(!draft.changesOnlyLocationOrPhoto(of: match, friend: world.local))
    }

    // MARK: - Suggestions

    @Test func suggestionsAreEarlierLocationsMostRecentFirst() throws {
        let world = try world()
        let now = Date()
        for (place, daysAgo) in [("Sports hall Nord", 1.0), ("Tennis club", 2), ("sports hall nord", 3),
                                 ("Hallenbad Süd", 4), ("Nordring", 5)] {
            var draft = badminton(location: place)
            draft.date = now.addingTimeInterval(-daysAgo * 86_400)
            draft.insertMatch(me: world.me, friend: world.local, into: world.context)
        }
        let friendsOnly = badminton(location: "Secret court")
            .insertMatch(me: world.me, friend: world.local, into: world.context)
        friendsOnly.rankingOnly = true
        let matches = try world.context.fetch(FetchDescriptor<Match>())

        // Without input: the most recent ones, each once (case doesn't matter).
        #expect(MatchDraft.locationSuggestions(for: "", in: matches)
                == ["Sports hall Nord", "Tennis club", "Hallenbad Süd"])
        // Starting with the input first, then containing it.
        #expect(MatchDraft.locationSuggestions(for: "nord", in: matches) == ["Nordring", "Sports hall Nord"])
        // What's already typed isn't suggested again.
        #expect(MatchDraft.locationSuggestions(for: "Tennis club", in: matches).isEmpty)
        // Places of friends' matches without you stay hidden.
        #expect(MatchDraft.locationSuggestions(for: "Secret", in: matches).isEmpty)
    }

    // MARK: - Editing a confirmed match

    @Test func locationOnlyChangeAppliesWithoutNewConfirmation() async throws {
        let world = try world()
        let match = badminton().insertMatch(me: world.me, friend: world.max, into: world.context)
        try await sync(world)
        #expect(match.status == .confirmed)

        var draft = MatchDraft(match: match, friend: world.max)
        draft.location = "Sports hall Nord"
        draft.photo = photo
        MatchSync.saveEdit(draft, to: match, friend: world.max, context: world.context)

        #expect(match.location == "Sports hall Nord")
        #expect(match.photo == photo)
        #expect(match.version == 1)
        #expect(match.status == .confirmed)
        #expect(match.pendingChange == nil)
        #expect(match.needsUpload)

        try await sync(world)
        // Online in place: same version, still confirmed, the location is there, the photo isn't.
        let online = try #require(world.backend.matches[match.id])
        #expect(online.version == 1)
        #expect(online.location == "Sports hall Nord")
        #expect(match.status == .confirmed)
        #expect(match.photo == photo)
    }

    @Test func photoOnlyChangeStaysLocal() async throws {
        let world = try world()
        let match = badminton().insertMatch(me: world.me, friend: world.max, into: world.context)
        try await sync(world)

        var draft = MatchDraft(match: match, friend: world.max)
        draft.photo = photo
        MatchSync.saveEdit(draft, to: match, friend: world.max, context: world.context)
        #expect(match.photo == photo)
        #expect(!match.needsUpload)
    }

    @Test func resultChangeIsStillARequest() async throws {
        let world = try world()
        let match = badminton().insertMatch(me: world.me, friend: world.max, into: world.context)
        try await sync(world)

        var draft = MatchDraft(match: match, friend: world.max)
        draft.sets[1] = SetEntry(scoreA: 21, scoreB: 15)
        draft.location = "Sports hall Nord"
        draft.photo = photo
        MatchSync.saveEdit(draft, to: match, friend: world.max, context: world.context)

        // The old result and location count until confirmed; the photo is local and applies right away.
        #expect(match.orderedSets.map(\.scoreB) == [17, 19])
        #expect(match.location == nil)
        #expect(match.pendingChange?.record.location == "Sports hall Nord")
        #expect(match.photo == photo)
    }

    @Test func localMatchIsOverwritten() throws {
        let world = try world()
        let match = badminton().insertMatch(me: world.me, friend: world.local, into: world.context)
        var draft = MatchDraft(match: match, friend: world.local)
        draft.location = "Tennis club"
        MatchSync.saveEdit(draft, to: match, friend: world.local, context: world.context)
        #expect(match.location == "Tennis club")
        #expect(match.status == .local)
        #expect(!match.needsUpload)
    }

    // MARK: - Opponent's side

    @Test func opponentGetsTheLocationButNotThePhoto() async throws {
        var theirs = MatchRecord(
            id: UUID(), creatorUserID: "max", version: 1, sportType: .badminton, mode: .oneVsOne,
            date: Date(), bestOf: 3, location: "Sports hall Nord",
            participants: [.init(userID: "max", side: .a), .init(userID: "me", side: .b)],
            sets: [.init(index: 0, scoreA: 21, scoreB: 15), .init(index: 1, scoreA: 21, scoreB: 18)],
            createdAt: Date(), updatedAt: Date())
        let world = try world(matches: [theirs])
        try await sync(world)
        let match = try #require(try world.context.fetch(FetchDescriptor<Match>()).first)
        #expect(match.location == "Sports hall Nord")
        #expect(match.photo == nil)

        // Max changes only the location: same version, it still arrives.
        theirs.location = "Tennis club"
        world.backend.receive(theirs)
        try await sync(world)
        #expect(match.location == "Tennis club")
        #expect(match.version == 1)
    }
}
