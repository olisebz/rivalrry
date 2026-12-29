import CloudKit
import Foundation
import Testing
@testable import rivalrry

/// Phase 3b step 5: matches, responses, deletion and friends' matches on CloudKit.
struct CloudKitMatchTests {
    private let server = FakeCloudDatabase.Server()

    private func user(_ id: String) -> (backend: CloudKitBackend, database: FakeCloudDatabase) {
        let database = FakeCloudDatabase(server, userID: id)
        return (CloudKitBackend(database: database), database)
    }

    private func match(_ a: [String] = ["_alex"], _ b: [String] = ["_max"], daysAgo: Double = 0) -> MatchRecord {
        let date = Date(timeIntervalSince1970: 2_000_000 - daysAgo * 86_400)
        return MatchRecord(id: UUID(), creatorUserID: a[0], version: 1, sportType: .badminton,
                           mode: a.count > 1 ? .team : .oneVsOne, date: date, bestOf: 3, note: "Close one",
                           location: "Gym",
                           participants: a.map { .init(userID: $0, side: .a) } + b.map { .init(userID: $0, side: .b) },
                           sets: [.init(index: 0, scoreA: 21, scoreB: 17), .init(index: 1, scoreA: 21, scoreB: 19)],
                           createdAt: date, updatedAt: date)
    }

    private func answer(_ match: MatchRecord, by userID: String, _ kind: MatchResponse.Kind, version: Int = 1,
                        reason: String? = nil, createdAt: Date = Date()) -> MatchResponse {
        MatchResponse(matchID: match.id, matchVersion: version, userID: userID, kind: kind, reason: reason,
                      createdAt: createdAt)
    }

    private func status(_ match: MatchRecord, for userID: String) async throws -> MatchStatus {
        let responses = try await user(userID).backend.fetchResponses(matchIDs: [match.id])
        return MatchConfirmation(record: match, responses: responses).status
    }

    // MARK: - Matches

    @Test func matchReachesTheParticipants() async throws {
        let older = match(daysAgo: 2), newer = match()
        let alex = user("_alex").backend
        try await alex.saveMatch(older)
        try await alex.saveMatch(newer)
        #expect(try await alex.fetchMatches() == [newer, older])
        #expect(try await user("_max").backend.fetchMatches() == [newer, older])
        #expect(try await user("_tom").backend.fetchMatches().isEmpty)
    }

    @Test func editedMatchReplacesTheOldOne() async throws {
        var match = match()
        let alex = user("_alex").backend
        try await alex.saveMatch(match)
        var change = match
        change.version = 2
        change.sets[1].scoreB = 10
        match.proposedChange = change
        match.location = nil
        match.remindedAt = Date(timeIntervalSince1970: 5)
        try await alex.saveMatch(match)
        #expect(try await user("_max").backend.fetchMatches() == [match])
    }

    @Test func onlyTheCreatorChangesAndDeletes() async throws {
        let match = match()
        try await user("_alex").backend.saveMatch(match)
        let max = user("_max").backend
        await #expect(throws: OnlineError.notAllowed) { try await max.saveMatch(match) }
        await #expect(throws: OnlineError.notAllowed) { try await max.deleteMatch(id: match.id) }
        // Taking over the match in his own name doesn't work either.
        var stolen = match
        stolen.creatorUserID = "_max"
        await #expect(throws: OnlineError.notAllowed) { try await max.saveMatch(stolen) }
        #expect(try await max.fetchMatches() == [match])
    }

    @Test func deletingTakesTheResponsesAlong() async throws {
        let match = match()
        let alex = user("_alex").backend, max = user("_max").backend
        try await alex.saveMatch(match)
        try await max.saveResponse(answer(match, by: "_max", .confirm))
        try await alex.deleteMatch(id: match.id)
        #expect(server.stored.isEmpty)
        #expect(try await max.fetchMatches().isEmpty)
        // Deleting twice is fine; answering a deleted match is refused for good.
        try await alex.deleteMatch(id: match.id)
        await #expect(throws: OnlineError.requestNotFound) {
            try await max.saveResponse(answer(match, by: "_max", .confirm))
        }
    }

    /// Queries lag behind: your new match and answer are there right away, your deleted match isn't.
    @Test func ownChangesShowRightAway() async throws {
        let match = match()
        let alex = user("_alex").backend, max = user("_max").backend
        try await alex.saveMatch(match)
        try await max.saveResponse(answer(match, by: "_max", .confirm))
        server.notInQueries = Set(server.stored.keys)
        #expect(try await alex.fetchMatches() == [match])
        #expect(try await max.fetchResponses(matchIDs: [match.id]).map(\.kind) == [.confirm])

        let old = server.stored
        try await alex.deleteMatch(id: match.id)
        server.stored = old
        server.notInQueries = []
        #expect(try await alex.fetchMatches().isEmpty)
    }

    // MARK: - Responses

    @Test func confirmAndReject() async throws {
        let match = match(["_alex", "_tom"], ["_max", "_lukas"])
        try await user("_alex").backend.saveMatch(match)
        #expect(try await status(match, for: "_alex") == .pending)
        try await user("_max").backend.saveResponse(answer(match, by: "_max", .confirm))
        #expect(try await status(match, for: "_alex") == .pending)
        try await user("_lukas").backend.saveResponse(answer(match, by: "_lukas", .confirm))
        #expect(try await status(match, for: "_alex") == .confirmed)

        // A new answer to the same version replaces the old one.
        try await user("_lukas").backend.saveResponse(answer(match, by: "_lukas", .reject, reason: "Wrong score"))
        let responses = try await user("_alex").backend.fetchResponses(matchIDs: [match.id])
        #expect(responses.count == 2)
        #expect(MatchConfirmation(record: match, responses: responses).rejectionReason == "Wrong score")
    }

    @Test func answersArePerVersion() async throws {
        var match = match()
        let max = user("_max").backend
        try await user("_alex").backend.saveMatch(match)
        try await max.saveResponse(answer(match, by: "_max", .confirm))
        try await max.saveResponse(answer(match, by: "_max", .reject, version: 2, reason: "No"))
        #expect(try await status(match, for: "_alex") == .confirmed)
        match.version = 2
        #expect(try await status(match, for: "_alex") == .rejected)
    }

    @Test func onlyParticipantsAnswerForThemselves() async throws {
        let match = match()
        try await user("_alex").backend.saveMatch(match)
        let tom = user("_tom").backend
        await #expect(throws: OnlineError.notAllowed) { try await tom.saveResponse(answer(match, by: "_max", .confirm)) }
        await #expect(throws: OnlineError.notAllowed) { try await tom.saveResponse(answer(match, by: "_tom", .confirm)) }
        #expect(try await user("_alex").backend.fetchResponses(matchIDs: []).isEmpty)
    }

    /// Max's phone is an hour slow. By phone time he approved before Alex asked; the server's time counts.
    @Test func deletionUsesTheServersTime() async throws {
        let match = match()
        let alex = user("_alex").backend, max = user("_max").backend
        try await alex.saveMatch(match)
        try await alex.saveResponse(answer(match, by: "_alex", .requestDelete))
        try await max.saveResponse(answer(match, by: "_max", .approveDelete, createdAt: Date().addingTimeInterval(-3_600)))
        let responses = try await alex.fetchResponses(matchIDs: [match.id])
        #expect(DeletionRequest(record: match, responses: responses)?.isApproved == true)
    }

    @Test func declinedDeletionCanBeRequestedAgain() async throws {
        let match = match()
        let alex = user("_alex").backend, max = user("_max").backend
        func request() async throws -> DeletionRequest? {
            DeletionRequest(record: match, responses: try await alex.fetchResponses(matchIDs: [match.id]))
        }
        try await alex.saveMatch(match)
        try await alex.saveResponse(answer(match, by: "_alex", .requestDelete))
        try await max.saveResponse(answer(match, by: "_max", .declineDelete))
        #expect(try await request() == nil)
        try await alex.saveResponse(answer(match, by: "_alex", .requestDelete))
        #expect(try await request()?.isApproved == false)
    }

    // MARK: - Friends' matches

    @Test func matchesAmongFriends() async throws {
        let friends = match(["_max"], ["_tom"])
        try await user("_max").backend.saveMatch(friends)
        try await user("_max").backend.saveMatch(match(["_max"], ["_stranger"]))
        try await user("_max").backend.saveMatch(match(["_max"], ["_alex"]))
        let alex = user("_alex").backend
        #expect(try await alex.fetchMatches(among: ["_max", "_tom"]) == [friends])
        #expect(try await alex.fetchMatches(among: ["_max", "_tom", "_alex"]) == [friends])
        #expect(try await alex.fetchMatches(among: []).isEmpty)
        // More friends than fit into one query.
        let many = (0..<250).map { "_friend\($0)" } + ["_max", "_tom"]
        #expect(try await alex.fetchMatches(among: many) == [friends])
    }

    // MARK: - Forgery

    @Test func forgedMatchesAndAnswersAreIgnored() async throws {
        let real = match()
        try await user("_alex").backend.saveMatch(real)
        let eve = user("_eve").database

        // A match in Max's name, one without its creator, and one nobody can read.
        for (forged, content) in [(match(["_max"], ["_alex"]), nil), (match(), Data("?".utf8))] as [(MatchRecord, Data?)] {
            let record = CKRecord(recordType: "Match", recordID: .init(recordName: "match-\(forged.id.uuidString)"))
            record["creatorUserID"] = forged.creatorUserID
            record["participantUserIDs"] = forged.userIDs
            record["content"] = try content ?? JSONEncoder().encode(forged)
            try await eve.save(record)
        }
        var without = match(["_max"], ["_alex"])
        without.creatorUserID = "_eve"
        try await user("_eve").backend.saveMatch(without)
        #expect(try await user("_alex").backend.fetchMatches() == [real])

        // Eve confirms in Max's name.
        let name = "response-\(real.id.uuidString)-1-_max"
        let record = CKRecord(recordType: "MatchResponse", recordID: .init(recordName: name))
        for (key, value) in ["matchID": real.id.uuidString, "userID": "_max", "kind": "confirm",
                             "responseID": UUID().uuidString] { record[key] = value }
        record["matchVersion"] = 1
        try await eve.save(record)
        #expect(try await status(real, for: "_alex") == .pending)
    }

    /// The creator can't choose who confirms a change by swapping players, sides or the creator.
    @Test func changeWithOtherPlayersIsIgnored() async throws {
        var base = match(["_eve", "_tom"], ["_max", "_lukas"])
        base.proposedChanges = []
        var otherCreator = base, otherPlayer = base, otherSides = base
        otherCreator.creatorUserID = "_max"
        otherPlayer.participants[2].userID = "_friendOfEve"
        otherSides.participants[1].side = .b
        otherSides.participants[2].side = .a
        for var change in [otherCreator, otherPlayer, otherSides] {
            change.version = 2
            var record = base
            record.proposedChange = change
            try await user("_eve").backend.saveMatch(record)
            #expect(try await user("_max").backend.fetchMatches() == [base])
        }
    }

    @Test func callsReportOffline() async throws {
        let alex = user("_alex")
        let match = match()
        alex.database.failure = CKError(.serviceUnavailable)
        await #expect(throws: OnlineError.offline) { _ = try await alex.backend.fetchMatches() }
        await #expect(throws: OnlineError.offline) { try await alex.backend.saveMatch(match) }
        await #expect(throws: OnlineError.offline) { try await alex.backend.deleteMatch(id: match.id) }
        await #expect(throws: OnlineError.offline) { _ = try await alex.backend.fetchResponses(matchIDs: [match.id]) }
        await #expect(throws: OnlineError.offline) {
            try await alex.backend.saveResponse(answer(match, by: "_alex", .requestDelete))
        }
        #expect(OnlineError.translate(CKError(.referenceViolation)) as? OnlineError == .requestNotFound)
    }
}
