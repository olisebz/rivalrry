import CloudKit
import Foundation
import Testing
@testable import rivalrry

/// Phase 3b step 4: friend requests, answers and account links on CloudKit.
struct CloudKitFriendTests {
    private let server = FakeCloudDatabase.Server()

    private func user(_ id: String) -> (backend: CloudKitBackend, database: FakeCloudDatabase) {
        let database = FakeCloudDatabase(server, userID: id)
        return (CloudKitBackend(database: database), database)
    }

    private func forge(_ type: String, name: String, by userID: String, _ fields: [String: any CKRecordValueProtocol]) async throws {
        let record = CKRecord(recordType: type, recordID: .init(recordName: name))
        for (key, value) in fields { record[key] = value }
        try await user(userID).database.save(record)
    }

    // MARK: - Requests

    @Test func requestIsAccepted() async throws {
        let alex = user("_alex").backend, max = user("_max").backend
        let request = try await alex.sendFriendRequest(to: "_max")
        #expect(request.status == .pending)

        let incoming = try await max.friendRequests()
        #expect(incoming.map(\.id) == [request.id])
        #expect(OnlineFriends.relation(to: "_alex", me: "_max", requests: incoming) == .incoming(request.id))
        #expect(OnlineFriends.relation(to: "_max", me: "_alex", requests: try await alex.friendRequests()) == .requested)

        try await max.respond(to: request.id, accept: true)
        #expect(OnlineFriends.friendUserIDs(me: "_alex", requests: try await alex.friendRequests()) == ["_max"])
        #expect(OnlineFriends.friendUserIDs(me: "_max", requests: try await max.friendRequests()) == ["_alex"])
        // Nobody else sees it.
        #expect(try await user("_tom").backend.friendRequests().isEmpty)
    }

    @Test func declinedRequestCanBeSentAgain() async throws {
        let alex = user("_alex").backend, max = user("_max").backend
        let first = try await alex.sendFriendRequest(to: "_max")
        try await max.respond(to: first.id, accept: false)
        #expect(try await alex.friendRequests().map(\.status) == [.declined])

        let second = try await alex.sendFriendRequest(to: "_max")
        try await max.respond(to: second.id, accept: true)
        #expect(OnlineFriends.friendUserIDs(me: "_alex", requests: try await alex.friendRequests()) == ["_max"])
    }

    @Test func onlyTheRecipientAnswersOnce() async throws {
        let alex = user("_alex").backend, max = user("_max").backend
        let request = try await alex.sendFriendRequest(to: "_max")
        await #expect(throws: OnlineError.requestNotFound) { try await alex.respond(to: request.id, accept: true) }
        await #expect(throws: OnlineError.requestNotFound) {
            try await user("_tom").backend.respond(to: request.id, accept: true)
        }
        await #expect(throws: OnlineError.requestNotFound) { try await max.respond(to: UUID(), accept: true) }
        try await max.respond(to: request.id, accept: true)
        await #expect(throws: OnlineError.requestNotFound) { try await max.respond(to: request.id, accept: false) }
        #expect(try await max.friendRequests().map(\.status) == [.accepted])
        await #expect(throws: OnlineError.notAllowed) { _ = try await alex.sendFriendRequest(to: "_alex") }
    }

    /// Queries find a new record only after a moment; your own request must not disappear meanwhile.
    @Test func newRequestShowsRightAway() async throws {
        var time = Date()
        let alex = CloudKitBackend(database: FakeCloudDatabase(server, userID: "_alex"), now: { time })
        let request = try await alex.sendFriendRequest(to: "_max")
        server.notInQueries = Set(server.stored.keys)
        #expect(try await alex.friendRequests().map(\.id) == [request.id])
        #expect(try await user("_max").backend.friendRequests().isEmpty)

        // Later only the queries count.
        time.addTimeInterval(CloudKitBackend.queryDelay + 1)
        #expect(try await alex.friendRequests().isEmpty)
        server.notInQueries = []
        #expect(try await alex.friendRequests().count == 1)
    }

    @Test func forgedRequestsAndAnswersAreIgnored() async throws {
        // Eve sends a request in Max's name.
        try await forge("FriendRequest", name: "request-\(UUID().uuidString)", by: "_eve",
                        ["fromUserID": "_max", "toUserID": "_alex", "createdAt": Date()])
        let alex = user("_alex").backend
        #expect(try await alex.friendRequests().isEmpty)

        // Eve accepts Alex's request in Max's name.
        let request = try await alex.sendFriendRequest(to: "_max")
        try await forge("FriendAnswer", name: "answer-\(request.id.uuidString)", by: "_eve",
                        ["requestID": request.id.uuidString, "fromUserID": "_alex", "toUserID": "_max", "accepted": 1])
        #expect(try await alex.friendRequests().map(\.status) == [.pending])
    }

    // MARK: - Profiles of friends

    @Test func severalProfilesAtOnce() async throws {
        for (id, name) in [("_max", "max_keller"), ("_tom", "tom_berger")] {
            try await user(id).backend.saveProfile(
                OnlineProfile(userID: id, username: name, name: name, colorHex: "4F6BED"))
        }
        let alex = user("_alex").backend
        #expect(try await Set(alex.fetchProfiles(userIDs: ["_max", "_tom", "_nobody"]).map(\.userID)) == ["_max", "_tom"])
        #expect(try await alex.fetchProfiles(userIDs: []).isEmpty)
    }

    // MARK: - Account links

    @Test func linkReachesTheFriendAndIsReplaced() async throws {
        let alex = user("_alex").backend, max = user("_max").backend
        var link = LinkRecord(userID: "_alex", friendUserID: "_max", localMatchCount: 3, importerUserID: "_alex",
                              linkedAt: Date(timeIntervalSince1970: 1_000))
        try await alex.saveLink(link)
        #expect(try await alex.fetchLinks() == [link])
        #expect(try await max.fetchLinks() == [link])
        #expect(try await user("_tom").backend.fetchLinks().isEmpty)

        link.importerUserID = nil
        link.localMatchCount = 5
        try await alex.saveLink(link)
        #expect(try await max.fetchLinks() == [link])

        // Max links back: both links exist side by side.
        let back = LinkRecord(userID: "_max", friendUserID: "_alex", localMatchCount: 0, importerUserID: "_alex",
                              linkedAt: Date(timeIntervalSince1970: 2_000))
        try await max.saveLink(back)
        #expect(try await alex.fetchLinks() == [link, back])
    }

    @Test func otherDeviceLinksAtTheSameTime() async throws {
        let phone = user("_alex"), tablet = user("_alex").backend
        phone.database.beforeSave = {
            try await tablet.saveLink(LinkRecord(userID: "_alex", friendUserID: "_max", localMatchCount: 1))
        }
        try await phone.backend.saveLink(LinkRecord(userID: "_alex", friendUserID: "_max", localMatchCount: 2))
        #expect(try await phone.backend.fetchLinks().map(\.localMatchCount) == [2])
    }

    @Test func onlyYourOwnLinks() async throws {
        let link = LinkRecord(userID: "_max", friendUserID: "_alex", localMatchCount: 3, importerUserID: "_max")
        await #expect(throws: OnlineError.notAllowed) { try await user("_eve").backend.saveLink(link) }
        try await forge("AccountLink", name: "link-_max-_alex", by: "_eve",
                        ["userID": "_max", "friendUserID": "_alex", "localMatchCount": 3, "linkedAt": Date()])
        #expect(try await user("_alex").backend.fetchLinks().isEmpty)
    }

    @Test func callsReportOffline() async throws {
        let alex = user("_alex")
        alex.database.failure = CKError(.networkFailure)
        await #expect(throws: OnlineError.offline) { _ = try await alex.backend.friendRequests() }
        await #expect(throws: OnlineError.offline) { _ = try await alex.backend.sendFriendRequest(to: "_max") }
        await #expect(throws: OnlineError.offline) { try await alex.backend.respond(to: UUID(), accept: true) }
        await #expect(throws: OnlineError.offline) { _ = try await alex.backend.fetchLinks() }
    }
}
