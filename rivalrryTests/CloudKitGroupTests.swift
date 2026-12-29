import CloudKit
import Foundation
import SwiftData
import Testing
@testable import rivalrry

/// Phase 3b step 6: groups on CloudKit.
struct CloudKitGroupTests {
    private let server = FakeCloudDatabase.Server()

    private func user(_ id: String) -> (backend: CloudKitBackend, database: FakeCloudDatabase) {
        let database = FakeCloudDatabase(server, userID: id)
        return (CloudKitBackend(database: database), database)
    }

    private func group(_ members: [String] = ["_alex", "_max"], name: String = "Padel") -> GroupRecord {
        GroupRecord(id: UUID(), name: name, symbolName: "trophy", memberUserIDs: members, createdByUserID: members[0],
                    createdAt: Date(timeIntervalSince1970: 1_000))
    }

    @Test func groupReachesItsMembers() async throws {
        let group = group()
        try await user("_alex").backend.saveGroup(group)
        #expect(try await user("_alex").backend.fetchGroups(knownIDs: []) == [group])
        #expect(try await user("_max").backend.fetchGroups(knownIDs: []) == [group])
        #expect(try await user("_tom").backend.fetchGroups(knownIDs: [group.id]).isEmpty)
    }

    @Test func anyMemberRenamesAndChangesMembers() async throws {
        var group = group()
        let alex = user("_alex").backend, max = user("_max").backend
        try await alex.saveGroup(group)

        group.name = "Padel Thursday"
        group.symbolName = "star"
        // Members don't change by saving.
        var renamed = group
        renamed.memberUserIDs = ["_max"]
        try await max.saveGroup(renamed)
        #expect(try await alex.fetchGroups(knownIDs: []) == [group])

        try await max.addGroupMembers(groupID: group.id, userIDs: ["_tom", "_alex"])
        #expect(try await user("_tom").backend.fetchGroups(knownIDs: []).first?.memberUserIDs == ["_alex", "_max", "_tom"])
        try await max.removeGroupMember(groupID: group.id, userID: "_alex")
        #expect(try await alex.fetchGroups(knownIDs: [group.id]).isEmpty)
    }

    @Test func othersCantChangeIt() async throws {
        let group = group()
        try await user("_alex").backend.saveGroup(group)
        let eve = user("_eve").backend
        await #expect(throws: OnlineError.notAllowed) { try await eve.saveGroup(group) }
        await #expect(throws: OnlineError.notAllowed) { try await eve.addGroupMembers(groupID: group.id, userIDs: ["_eve"]) }
        await #expect(throws: OnlineError.notAllowed) { try await eve.removeGroupMember(groupID: group.id, userID: "_max") }
        await #expect(throws: OnlineError.notAllowed) { try await eve.saveGroup(self.group()) }
        await #expect(throws: OnlineError.notAllowed) { try await eve.removeGroupMember(groupID: UUID(), userID: "_eve") }
        #expect(try await user("_max").backend.fetchGroups(knownIDs: []) == [group])
    }

    @Test func groupIsDeletedWithTheLastMember() async throws {
        let group = group()
        let alex = user("_alex").backend, max = user("_max").backend
        try await alex.saveGroup(group)
        try await alex.removeGroupMember(groupID: group.id, userID: "_alex")
        #expect(try await max.fetchGroups(knownIDs: []).first?.memberUserIDs == ["_max"])
        // Max didn't create it, but he is the last one.
        try await max.removeGroupMember(groupID: group.id, userID: "_max")
        #expect(server.stored.isEmpty)
    }

    /// Alex adds Tom while Max adds Lukas and Tom's friend: nobody gets lost.
    @Test func membersChangeAtTheSameTime() async throws {
        let group = group()
        let alex = user("_alex"), max = user("_max")
        try await alex.backend.saveGroup(group)
        alex.database.beforeSave = {
            try await max.backend.addGroupMembers(groupID: group.id, userIDs: ["_lukas"])
            // And once more before the second attempt.
            alex.database.beforeSave = { try await max.backend.addGroupMembers(groupID: group.id, userIDs: ["_jonas"]) }
        }
        try await alex.backend.addGroupMembers(groupID: group.id, userIDs: ["_tom"])
        #expect(try await Set(max.backend.fetchGroups(knownIDs: [])[0].memberUserIDs)
            == ["_alex", "_max", "_lukas", "_jonas", "_tom"])
    }

    /// Queries lag behind. Known groups are looked up directly, even after restarting the app.
    @Test func newGroupIsntMissing() async throws {
        let group = group()
        try await user("_alex").backend.saveGroup(group)
        server.notInQueries = Set(server.stored.keys)
        let restarted = user("_alex").backend
        #expect(try await restarted.fetchGroups(knownIDs: []).isEmpty)
        #expect(try await restarted.fetchGroups(knownIDs: [group.id]) == [group])
    }

    @Test func callsReportOffline() async throws {
        let alex = user("_alex")
        alex.database.failure = CKError(.zoneBusy)
        await #expect(throws: OnlineError.offline) { _ = try await alex.backend.fetchGroups(knownIDs: []) }
        await #expect(throws: OnlineError.offline) { try await alex.backend.saveGroup(group()) }
        await #expect(throws: OnlineError.offline) {
            try await alex.backend.addGroupMembers(groupID: UUID(), userIDs: ["_tom"])
        }
    }
}

/// The app's own sync on `CloudKitBackend`, with two phones and one server.
struct CloudKitSyncTests {
    private struct Phone {
        let context: ModelContext
        let me: Player
        let online: OnlineFriends
        let database: FakeCloudDatabase

        var backend: any OnlineBackend { online.backend }
        func sync() async throws { try await online.syncAll(me: me, context: context) }
        func matches() throws -> [Match] { try context.fetch(FetchDescriptor<Match>()) }
        func groups() throws -> [PlayerGroup] { try context.fetch(FetchDescriptor<PlayerGroup>()) }
        func friend(_ userID: String) throws -> Player {
            try #require(try context.fetch(FetchDescriptor<Player>()).first { $0.cloudUserID == userID && !$0.isMe })
        }
    }

    private func phone(_ server: FakeCloudDatabase.Server, _ userID: String, _ name: String, username: String) async throws -> Phone {
        let container = try ModelContainer(
            for: Schema(AppSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let me = Player(name: name, isMe: true)
        context.insert(me)
        let database = FakeCloudDatabase(server, userID: userID)
        let online = OnlineFriends(backend: CloudKitBackend(database: database))
        #expect(try await ProfileSync.claimUsername(username, for: me, backend: online.backend) == nil)
        return Phone(context: context, me: me, online: online, database: database)
    }

    /// Alex and Max, already friends.
    private func twoPhones() async throws -> (alex: Phone, max: Phone, server: FakeCloudDatabase.Server) {
        let server = FakeCloudDatabase.Server()
        let alex = try await phone(server, "_alex", "Alex Morgan", username: "alex")
        let max = try await phone(server, "_max", "Max Keller", username: "max_keller")
        let found = try #require(try await alex.backend.searchProfiles(prefix: "max").first)
        try await alex.online.add(found, me: alex.me, context: alex.context)
        #expect(alex.online.relation(to: "_max") == .requested)
        try await max.sync()
        try await max.online.accept(try #require(max.online.incoming.first), me: max.me, context: max.context)
        try await alex.sync()
        return (alex, max, server)
    }

    private func logBadminton(_ phone: Phone, with friend: Player) -> Match {
        var draft = MatchDraft(sport: Sport(.badminton))
        draft.bestOf = 3
        draft.sets = [SetEntry(scoreA: 21, scoreB: 17), SetEntry(scoreA: 21, scoreB: 19)]
        return draft.insertMatch(me: phone.me, friend: friend, into: phone.context)
    }

    /// The "Done when" of Phase 3b, without the push notification.
    @Test func matchIsConfirmedOnBothPhones() async throws {
        let (alex, max, _) = try await twoPhones()
        let match = logBadminton(alex, with: try alex.friend("_max"))
        try await alex.sync()
        try await max.sync()
        let received = try #require(try max.matches().first)
        #expect(received.status == .pending)

        try await MatchSync.confirm(received, me: max.me, backend: max.backend)
        try await max.sync()
        try await alex.sync()
        #expect(match.status == .confirmed)
        #expect(received.status == .confirmed)
        #expect(match.countsTowardRecord && received.countsTowardRecord)
    }

    @Test func matchIsDeletedOnBothPhones() async throws {
        let (alex, max, server) = try await twoPhones()
        let match = logBadminton(alex, with: try alex.friend("_max"))
        try await alex.sync()
        try await max.sync()
        let received = try #require(try max.matches().first)
        try await MatchSync.confirm(received, me: max.me, backend: max.backend)
        try await alex.sync()

        try await MatchSync.requestDeletion(match, me: alex.me, backend: alex.backend)
        try await max.sync()
        try await MatchSync.answerDeletion(received, approve: true, me: max.me, backend: max.backend)
        try await alex.sync()
        try await max.sync()
        #expect(try alex.matches().isEmpty)
        #expect(try max.matches().isEmpty)
        #expect(!server.stored.keys.contains { $0.hasPrefix("match-") || $0.hasPrefix("response-") || $0.hasPrefix("deletion-") })
    }

    @Test func offlineAnswerIsSentLater() async throws {
        let (alex, max, _) = try await twoPhones()
        let match = logBadminton(alex, with: try alex.friend("_max"))
        try await alex.sync()
        try await max.sync()
        max.database.failure = CKError(.networkUnavailable)
        try await MatchSync.confirm(try #require(try max.matches().first), me: max.me, backend: max.backend)
        #expect(try Outbox.waiting(in: max.context).count == 1)
        max.database.failure = nil
        try await max.sync()
        try await alex.sync()
        #expect(match.status == .confirmed)
    }

    @Test func groupIsSharedAndLeft() async throws {
        let (alex, max, server) = try await twoPhones()
        try await GroupSync.create(name: "Padel", symbolName: "trophy", friends: [try alex.friend("_max")], me: alex.me,
                                   context: alex.context, backend: alex.backend)
        // The server's search doesn't know the group yet: it stays on Alex's phone.
        server.notInQueries = server.stored.keys.filter { $0.hasPrefix("group-") }.reduce(into: []) { $0.insert($1) }
        try await alex.sync()
        #expect(try alex.groups().map(\.name) == ["Padel"])

        server.notInQueries = []
        try await max.sync()
        let shared = try #require(try max.groups().first)
        #expect(Set(shared.members.compactMap(\.cloudUserID)) == ["_alex", "_max"])
        try await GroupSync.rename(shared, name: "Padel Club", symbolName: "star", me: max.me,
                                   context: max.context, backend: max.backend)
        try await GroupSync.leave(shared, me: max.me, context: max.context, backend: max.backend)
        try await max.sync()
        try await alex.sync()
        #expect(try max.groups().isEmpty)
        #expect(try alex.groups().map(\.name) == ["Padel Club"])
        #expect(try alex.groups().first?.memberUserIDs == ["_alex"])
    }
}
