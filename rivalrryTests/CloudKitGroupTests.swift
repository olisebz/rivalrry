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

    // MARK: - Things happening during a sync (step 7)

    @Test func syncsAtTheSameTimeAddAMatchOnce() async throws {
        let (alex, max, _) = try await twoPhones()
        _ = logBadminton(alex, with: try alex.friend("_max"))
        try await alex.sync()
        let syncs = [
            Task { try await max.sync() },
            Task { try await max.online.syncMatches(me: max.me, context: max.context) },
            Task { try await max.sync() },
        ]
        for sync in syncs { try await sync.value }
        #expect(try max.matches().count == 1)
    }

    @Test func syncsRunOneAfterAnother() async throws {
        let online = OnlineFriends(backend: InMemoryBackend())
        var steps: [String] = []
        let syncs = ["a", "b"].map { name in
            Task {
                try await online.oneAtATime {
                    steps.append("\(name) starts")
                    for _ in 0..<5 { await Task.yield() }
                    steps.append("\(name) ends")
                }
            }
        }
        for sync in syncs { try await sync.value }
        #expect(steps == ["a starts", "a ends", "b starts", "b ends"])
    }

    @Test func aFailedSyncDoesntBlockTheNext() async throws {
        let (alex, _, _) = try await twoPhones()
        alex.database.failure = CKError(.networkFailure)
        await #expect(throws: OnlineError.offline) { try await alex.sync() }
        alex.database.failure = nil
        try await alex.sync()
    }

    @Test func editDuringTheUploadIsntLost() async throws {
        let (alex, max, _) = try await twoPhones()
        let match = logBadminton(alex, with: try alex.friend("_max"))
        alex.database.beforeSave = { match.location = "Gym"; match.needsUpload = true }
        try await alex.sync()
        try await alex.sync()
        try await max.sync()
        #expect(!match.needsUpload)
        #expect(try max.matches().first?.location == "Gym")
    }

    @Test func matchDeletedDuringASync() async throws {
        let (alex, max, server) = try await twoPhones()
        // While it uploads.
        let first = logBadminton(alex, with: try alex.friend("_max"))
        alex.database.beforeSave = { MatchSync.deleteHere(first, context: alex.context); try alex.context.save() }
        try await alex.sync()
        #expect(!server.stored.keys.contains { $0.hasPrefix("match-") })

        // While the matches download.
        let second = logBadminton(alex, with: try alex.friend("_max"))
        try await alex.sync()
        alex.database.duringQuery = ("Match", {
            try await MatchSync.deleteOnline(matchID: second.id, backend: alex.backend, context: alex.context)
            MatchSync.deleteHere(second, context: alex.context)
            try alex.context.save()
        })
        try await alex.sync()
        try await max.sync()
        #expect(try alex.matches().isEmpty)
        #expect(try max.matches().isEmpty)
    }

    @Test func groupMadeDuringASyncStays() async throws {
        let (alex, _, _) = try await twoPhones()
        alex.database.duringQuery = ("PlayerGroup", {
            try await GroupSync.create(name: "Padel", symbolName: "trophy", friends: [try alex.friend("_max")],
                                       me: alex.me, context: alex.context, backend: alex.backend)
        })
        try await alex.sync()
        #expect(try alex.groups().map(\.name) == ["Padel"])
    }

    @Test func resetDuringASync() async throws {
        let (alex, _, _) = try await twoPhones()
        _ = logBadminton(alex, with: try alex.friend("_max"))
        alex.database.duringQuery = ("Match", { try Rivalry.resetAllData(in: alex.context) })
        try await alex.sync()
        #expect(try alex.matches().isEmpty)
        #expect(try alex.context.fetchCount(FetchDescriptor<Player>()) == 0)
    }

    /// Someone else signs in to iCloud on Alex's phone: nothing is mixed up or lost.
    @Test func otherAccountOnThisPhone() async throws {
        let (alex, _, server) = try await twoPhones()
        let match = logBadminton(alex, with: try alex.friend("_max"))
        let before = server.stored.count
        let other = OnlineFriends(backend: CloudKitBackend(database: FakeCloudDatabase(server, userID: "_eve")))
        await #expect(throws: OnlineError.otherAccount) { try await other.syncAll(me: alex.me, context: alex.context) }
        await #expect(throws: OnlineError.otherAccount) { try await other.syncMatches(me: alex.me, context: alex.context) }
        #expect(server.stored.count == before)
        #expect(match.needsUpload)
        try await alex.sync()
        #expect(!match.needsUpload)
    }

    // MARK: - Reinstalling or a new phone

    private func confirm(_ phone: Phone) async throws {
        try await phone.sync()
        for match in try phone.matches() where match.needsConfirmation(by: phone.me) {
            try await MatchSync.confirm(match, me: phone.me, backend: phone.backend)
        }
    }

    private func changeResult(of match: Match, on phone: Phone, scoreB: Int) throws {
        let friend = try phone.friend("_max")
        var draft = MatchDraft(match: match, friend: friend)
        draft.sets[0].scoreB = scoreB
        MatchSync.saveEdit(draft, to: match, friend: friend, context: phone.context)
    }

    @Test func ownMatchesComeBackOnANewPhone() async throws {
        let (alex, max, server) = try await twoPhones()
        let confirmed = logBadminton(alex, with: try alex.friend("_max"))
        confirmed.location = "Gym"
        try await alex.sync()
        try await confirm(max)
        let pending = logBadminton(alex, with: try alex.friend("_max"))
        try await alex.sync()
        let before = server.stored.count

        let new = try await phone(server, "_alex", "Alex Morgan", username: "alex")
        try await new.sync()
        try await new.sync()
        #expect(try new.matches().count == 2)
        let match = try #require(try new.matches().first { $0.id == confirmed.id })
        #expect(match.status == .confirmed && match.countsTowardRecord)
        #expect(match.createdBy?.id == new.me.id)
        #expect(match.location == "Gym")
        #expect(match.orderedSets.map(\.scoreA) == [21, 21] && match.orderedSets.map(\.scoreB) == [17, 19])
        #expect(try new.matches().first { $0.id == pending.id }?.status == .pending)
        #expect(try new.matches().allSatisfy { !$0.needsUpload })
        #expect(server.stored.count == before)
    }

    @Test func changesComeBackOnANewPhone() async throws {
        let (alex, max, server) = try await twoPhones()
        let match = logBadminton(alex, with: try alex.friend("_max"))
        try await alex.sync()
        try await confirm(max)
        try await alex.sync()
        try changeResult(of: match, on: alex, scoreB: 10)
        try await alex.sync()

        // Still open: the old result counts, the change waits.
        let second = try await phone(server, "_alex", "Alex Morgan", username: "alex")
        try await second.sync()
        let open = try #require(try second.matches().first)
        #expect(open.status == .confirmed && open.orderedSets.first?.scoreB == 17)
        #expect(open.pendingChange?.record.sets.first?.scoreB == 10)

        // Confirmed, but Alex's old phone never saw it: the new one takes it over, here and online.
        try await confirm(max)
        let third = try await phone(server, "_alex", "Alex Morgan", username: "alex")
        try await third.sync()
        let merged = try #require(try third.matches().first)
        #expect(merged.status == .confirmed && merged.orderedSets.first?.scoreB == 10)
        #expect(merged.pendingChange == nil && !merged.needsUpload)
        #expect(try await third.backend.fetchMatches().first?.version == merged.version)
    }

    /// The backup has an older version of the match and doesn't know the newest one.
    @Test func phoneFromAnOlderBackup() async throws {
        let (alex, max, server) = try await twoPhones()
        let match = logBadminton(alex, with: try alex.friend("_max"))
        try await alex.sync()
        let backup = try await phone(server, "_alex", "Alex Morgan", username: "alex")
        try await backup.sync()

        try changeResult(of: match, on: alex, scoreB: 10)
        _ = logBadminton(alex, with: try alex.friend("_max"))
        try await alex.sync()
        try await confirm(max)
        try await backup.sync()
        #expect(try backup.matches().count == 2)
        let updated = try #require(try backup.matches().first { $0.id == match.id })
        #expect(updated.orderedSets.first?.scoreB == 10 && updated.status == .confirmed)
    }

    @Test func deletedMatchesDontComeBack() async throws {
        let (alex, _, server) = try await twoPhones()
        // "Delete Sport" only deletes here, the match stays online.
        let sport = CustomSport(name: "Darts", symbolName: "target", scoringType: .points)
        alex.context.insert(sport)
        let darts = logBadminton(alex, with: try alex.friend("_max"))
        darts.customSport = sport
        try await alex.sync()
        try CustomSports.delete(sport, in: alex.context)
        try await alex.sync()
        #expect(try alex.matches().isEmpty)
        #expect(try alex.context.fetchCount(FetchDescriptor<CustomSport>()) == 0)

        // "Delete Match", but the server still answers with the old state after restarting the app.
        let match = logBadminton(alex, with: try alex.friend("_max"))
        try await alex.sync()
        let old = server.stored
        try await MatchSync.deleteOnline(matchID: match.id, backend: alex.backend, context: alex.context)
        MatchSync.deleteHere(match, context: alex.context)
        server.stored = old
        let restarted = OnlineFriends(backend: CloudKitBackend(database: FakeCloudDatabase(server, userID: "_alex")))
        try await restarted.syncAll(me: alex.me, context: alex.context)
        #expect(try alex.matches().isEmpty)
    }

    @Test func matchesComeBackAfterResetAllData() async throws {
        let (alex, _, _) = try await twoPhones()
        _ = logBadminton(alex, with: try alex.friend("_max"))
        try await alex.sync()
        try Rivalry.resetAllData(in: alex.context)
        let me = Player(name: "Alex Morgan", isMe: true)
        alex.context.insert(me)
        try await alex.online.syncAll(me: me, context: alex.context)
        #expect(try alex.matches().isEmpty)
        #expect(try await ProfileSync.claimUsername("alex", for: me, backend: alex.backend) == nil)
        try await alex.online.syncAll(me: me, context: alex.context)
        #expect(try alex.matches().count == 1)
    }
}
