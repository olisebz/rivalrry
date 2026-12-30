import Foundation
import SwiftData
import Testing
@testable import rivalrry

/// Phase 3b step 7: CloudKit on iPhones, test users with their own store in the simulator.
struct AppBackendTests {
    @Test func simulatorUsesTestUsersUnlessAsked() {
        #if targetEnvironment(simulator)
        #expect(AppBackend.usesTestUsers(arguments: ["app"]))
        #expect(!AppBackend.usesTestUsers(arguments: ["app", "-cloudkit"]))
        #expect(AppBackend.shared is InMemoryBackend)
        #else
        #expect(!AppBackend.usesTestUsers(arguments: ["app"]))
        #endif
    }

    @Test func testUsersHaveTheirOwnStore() {
        let test = AppSchema.configuration(testUsers: true)
        #expect(test.url != AppSchema.configuration(testUsers: false).url)
        #expect(test.cloudKitContainerIdentifier == nil)
    }

    private func context() throws -> ModelContext {
        ModelContext(try ModelContainer(
            for: Schema(AppSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)))
    }

    /// A store from before step 7: your matches and friends stay, but only on this phone.
    @Test func oldTestAccountIsRemoved() async throws {
        let context = try context()
        let me = Player(name: "Alex Morgan", isMe: true)
        context.insert(me)
        let online = OnlineFriends(backend: InMemoryBackend.withTestUsers())
        try await ProfileSync.claimUsername("alex", for: me, backend: online.backend)
        for name in ["max_keller", "tom_berger", "lukas_huber"] {
            let profile = try #require(try await online.backend.fetchProfile(username: name))
            try await online.add(profile, me: me, context: context)
        }
        try await online.accept(try #require(online.incoming.first), me: me, context: context)
        let max = try #require(try context.fetch(FetchDescriptor<Player>()).first { $0.username == "max_keller" })
        var draft = MatchDraft(sport: Sport(.badminton))
        draft.bestOf = 3
        draft.sets = [SetEntry(scoreA: 21, scoreB: 17), SetEntry(scoreA: 21, scoreB: 19)]
        let match = draft.insertMatch(me: me, friend: max, into: context)
        try await online.syncAll(me: me, context: context)
        try await GroupSync.create(name: "Padel", symbolName: "trophy", friends: [max], me: me, context: context,
                                   backend: online.backend)
        #expect(try context.fetchCount(FetchDescriptor<Match>()) > 2)

        try TestAccount.remove(in: context)
        #expect(me.cloudUserID == nil && me.username == nil)
        #expect(try context.fetch(FetchDescriptor<Match>()).map(\.id) == [match.id])
        #expect(match.status == .local && match.countsTowardRecord && !match.needsUpload)
        let players = try context.fetch(FetchDescriptor<Player>())
        #expect(players.count == 5 && players.allSatisfy { $0.cloudUserID == nil })
        let group = try #require(try context.fetch(FetchDescriptor<PlayerGroup>()).first)
        #expect(!group.isOnline && group.memberUserIDs.isEmpty && group.members.count == 2)
    }

    @Test func realAccountStays() throws {
        let context = try context()
        let me = Player(name: "Alex", isMe: true, cloudUserID: "_alex", username: "alex")
        let max = Player(name: "Max", cloudUserID: "_max", username: "max_keller")
        context.insert(me)
        context.insert(max)
        try TestAccount.remove(in: context)
        #expect(me.username == "alex" && max.cloudUserID == "_max")
    }
}
