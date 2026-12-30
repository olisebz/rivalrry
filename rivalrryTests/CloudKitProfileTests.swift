import CloudKit
import Foundation
import Testing
@testable import rivalrry

/// Stands in for the Public Database: one shared server, one instance per signed-in user.
final class FakeCloudDatabase: CloudDatabase {
    final class Server {
        struct Stored {
            var record: CKRecord
            var creator: String
            var tag: Int
            var savedAt: Date
        }
        var stored: [String: Stored] = [:]
        var lastTag = 0
        /// The server's clock; goes on by one second with every save.
        var time = Date(timeIntervalSince1970: 1_000_000)
        /// Records queries don't find yet, like shortly after saving.
        var notInQueries: Set<String> = []
    }

    let server: Server
    let userID: String
    /// Every call throws this error.
    var failure: (any Error)?
    /// Runs once right before the next save, to simulate another device being faster.
    var beforeSave: (() async throws -> Void)?
    /// Runs once during the next search for this record type, to simulate something happening meanwhile.
    var duringQuery: (type: String, action: () async throws -> Void)?
    private(set) var uploadedPhotos = 0

    init(_ server: Server, userID: String) {
        self.server = server
        self.userID = userID
    }

    func currentUserID() async throws -> String {
        if let failure { throw failure }
        return userID
    }

    func records(named names: [String]) async throws -> [CloudRecord] {
        if let failure { throw failure }
        return Set(names).compactMap { server.stored[$0].map(fetched) }
    }

    func records(matching query: CKQuery, limit: Int?) async throws -> [CloudRecord] {
        if let failure { throw failure }
        // A real server takes a moment, so other tasks get their turn.
        await Task.yield()
        // CKQuery locks its predicate, because normally only the server evaluates it.
        let predicate = query.predicate
        predicate.allowEvaluation()
        let found = server.stored.values.filter { stored in
            guard stored.record.recordType == query.recordType,
                  !server.notInQueries.contains(stored.record.recordID.recordName) else { return false }
            let fields = Dictionary(uniqueKeysWithValues: stored.record.allKeys().map { ($0, stored.record[$0] as Any) })
            return predicate.evaluate(with: fields)
        }
        let result = Array(found.map(fetched).prefix(limit ?? .max))
        if let hook = duringQuery, hook.type == query.recordType {
            duringQuery = nil
            try await hook.action()
        }
        return result
    }

    func save(_ record: CKRecord) async throws {
        if let failure { throw failure }
        if let hook = beforeSave {
            beforeSave = nil
            try await hook()
        }
        let name = record.recordID.recordName
        let existing = server.stored[name]
        guard existing?.tag == record["fakeTag"] as? Int else { throw CKError(.serverRecordChanged) }
        // Groups can be written by everyone (cloudkit/schema.ckdb).
        guard existing == nil || existing?.creator == userID || record.recordType == "PlayerGroup" else { throw CKError(.permissionFailure) }
        let copy = record.copy() as! CKRecord
        // The server keeps its own copy of a file.
        if let url = (record["photo"] as? CKAsset)?.fileURL, url.lastPathComponent.hasPrefix("photo-") {
            let kept = FileManager.default.temporaryDirectory.appendingPathComponent("server-\(UUID().uuidString)")
            try FileManager.default.copyItem(at: url, to: kept)
            copy["photo"] = CKAsset(fileURL: kept)
            uploadedPhotos += 1
        }
        server.lastTag += 1
        server.stored[name] = .init(record: copy, creator: existing?.creator ?? userID, tag: server.lastTag,
                                    savedAt: server.time)
        server.time.addTimeInterval(1)
    }

    func deleteRecord(named name: String) async throws {
        if let failure { throw failure }
        guard let existing = server.stored[name] else { return }
        guard existing.creator == userID || existing.record.recordType == "PlayerGroup" else { throw CKError(.permissionFailure) }
        server.stored[name] = nil
        // References with "delete self" go with it.
        let owned = server.stored.filter { _, stored in
            stored.record.allKeys().contains {
                guard let reference = stored.record[$0] as? CKRecord.Reference else { return false }
                return reference.action == .deleteSelf && reference.recordID.recordName == name
            }
        }
        for name in owned.keys { server.stored[name] = nil }
    }

    private func fetched(_ stored: Server.Stored) -> CloudRecord {
        let copy = stored.record.copy() as! CKRecord
        copy["fakeTag"] = stored.tag
        return CloudRecord(record: copy, creatorUserID: stored.creator, savedAt: stored.savedAt)
    }
}

/// Phase 3b step 3: profile, username and search on CloudKit.
struct CloudKitProfileTests {
    private let server = FakeCloudDatabase.Server()

    private func user(_ id: String) -> (backend: CloudKitBackend, database: FakeCloudDatabase) {
        let database = FakeCloudDatabase(server, userID: id)
        return (CloudKitBackend(database: database), database)
    }

    private func profile(_ id: String, _ username: String, photo: Data? = nil) -> OnlineProfile {
        OnlineProfile(userID: id, username: username, name: "Name of \(id)", colorHex: "4F6BED", photo: photo)
    }

    // MARK: - Profile

    @Test func profileReachesOthers() async throws {
        let saved = profile("_max", "max_keller", photo: Data([1, 2, 3]))
        try await user("_max").backend.saveProfile(saved)
        let alex = user("_alex").backend
        #expect(try await alex.fetchProfile(userID: "_max") == saved)
        #expect(try await alex.fetchProfile(username: "max_keller") == saved)
        #expect(try await alex.fetchProfile(userID: "_tom") == nil)
        #expect(try await alex.fetchProfile(username: "nobody") == nil)
        // From an invite link anything can come in.
        #expect(try await alex.fetchProfile(username: "not a näme/") == nil)
    }

    @Test func profileUpdates() async throws {
        let max = user("_max")
        try await max.backend.saveProfile(profile("_max", "max_keller", photo: Data([1])))
        var changed = profile("_max", "max_keller", photo: Data([1]))
        changed.name = "Max K."
        try await max.backend.saveProfile(changed)
        #expect(try await max.backend.fetchProfile(userID: "_max") == changed)
        // The same photo isn't uploaded again.
        #expect(max.database.uploadedPhotos == 1)

        changed.photo = Data([2])
        try await max.backend.saveProfile(changed)
        #expect(try await max.backend.fetchProfile(userID: "_max")?.photo == Data([2]))
        changed.photo = nil
        try await max.backend.saveProfile(changed)
        #expect(try await max.backend.fetchProfile(userID: "_max") == changed)
    }

    @Test func otherDeviceSavesAtTheSameTime() async throws {
        let phone = user("_max"), tablet = user("_max")
        try await phone.backend.saveProfile(profile("_max", "max_keller"))
        var fromTablet = profile("_max", "max_keller")
        fromTablet.name = "Tablet"
        phone.database.beforeSave = { try await tablet.backend.saveProfile(fromTablet) }
        try await phone.backend.saveProfile(profile("_max", "max_keller"))
        #expect(try await phone.backend.fetchProfile(userID: "_max")?.name == "Name of _max")
    }

    @Test func onlyYourOwnProfile() async throws {
        await #expect(throws: OnlineError.notAllowed) {
            try await user("_alex").backend.saveProfile(profile("_max", "max_keller"))
        }
        #expect(server.stored.isEmpty)
    }

    // MARK: - Username

    @Test func usernameIsUnique() async throws {
        try await user("_max").backend.saveProfile(profile("_max", "champ"))
        let tom = user("_tom").backend
        #expect(try await !tom.isUsernameAvailable("champ", for: "_tom"))
        #expect(try await tom.isUsernameAvailable("champ", for: "_max"))
        #expect(try await tom.isUsernameAvailable("champ2", for: "_tom"))
        await #expect(throws: OnlineError.usernameTaken) { try await tom.saveProfile(profile("_tom", "champ")) }
        #expect(try await tom.fetchProfile(userID: "_tom") == nil)
    }

    /// Both see the username as free; the server lets only the first one create it.
    @Test func someoneElseIsFaster() async throws {
        let tom = user("_tom"), max = user("_max").backend
        tom.database.beforeSave = { try await max.saveProfile(self.profile("_max", "champ")) }
        await #expect(throws: OnlineError.usernameTaken) {
            try await tom.backend.saveProfile(profile("_tom", "champ"))
        }
        #expect(try await tom.backend.fetchProfile(username: "champ")?.userID == "_max")
    }

    @Test func oldUsernameIsFreeAgain() async throws {
        let max = user("_max").backend, tom = user("_tom").backend
        try await max.saveProfile(profile("_max", "champ"))
        try await max.saveProfile(profile("_max", "max_keller"))
        #expect(try await tom.fetchProfile(username: "champ") == nil)
        try await tom.saveProfile(profile("_tom", "champ"))
        #expect(try await max.fetchProfile(username: "champ")?.userID == "_tom")
        #expect(try await tom.fetchProfile(username: "max_keller")?.userID == "_max")
    }

    // MARK: - Search

    @Test func searchFindsByPrefixWithoutYou() async throws {
        for (id, name) in [("_max", "max_keller"), ("_maxi", "maxi"), ("_tom", "tom_max"), ("_me", "max_me")] {
            try await user(id).backend.saveProfile(profile(id, name))
        }
        let me = user("_me").backend
        #expect(try await me.searchProfiles(prefix: "max").map(\.username) == ["max_keller", "maxi"])
        #expect(try await me.searchProfiles(prefix: "zoe").isEmpty)
        #expect(try await me.searchProfiles(prefix: "").isEmpty)
        #expect(try await me.searchProfiles(prefix: "mäx").isEmpty)
    }

    @Test func forgedProfilesAreIgnored() async throws {
        try await user("_max").backend.saveProfile(profile("_max", "max_keller"))
        let eve = user("_eve").database
        func forge(name: String, userID: String, username: String) async throws {
            let record = CKRecord(recordType: "Profile", recordID: .init(recordName: name))
            record["userID"] = userID
            record["username"] = username
            record["name"] = "Fake"
            record["colorHex"] = "000000"
            try await eve.save(record)
        }
        // Eve pretends to be Tom, and uses Max's username for herself.
        try await forge(name: "profile-_tom", userID: "_tom", username: "tom_berger")
        try await forge(name: "profile-_eve", userID: "_eve", username: "max_keller")

        let me = user("_me").backend
        #expect(try await me.fetchProfile(userID: "_tom") == nil)
        #expect(try await me.fetchProfile(userID: "_eve") == nil)
        #expect(try await me.searchProfiles(prefix: "tom").isEmpty)
        #expect(try await me.searchProfiles(prefix: "max").map(\.userID) == ["_max"])
    }

    // MARK: - Errors

    @Test func errorsAreTranslated() {
        func translated(_ code: CKError.Code) -> OnlineError? { OnlineError.translate(CKError(code)) as? OnlineError }
        for code in [CKError.Code.networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited,
                     .zoneBusy, .serverResponseLost] {
            #expect(translated(code) == .offline)
        }
        #expect(translated(.notAuthenticated) == .noAccount)
        #expect(translated(.accountTemporarilyUnavailable) == .noAccount)
        #expect(translated(.permissionFailure) == .notAllowed)
        #expect(translated(.unknownItem) == .requestNotFound)
        #expect(OnlineError.translate(CKError(.operationCancelled)) is CancellationError)
        // Unknown problems stay visible and keep the Outbox waiting.
        #expect((OnlineError.translate(CKError(.internalError)) as? CKError)?.code == .internalError)
    }

    @Test func callsReportOffline() async throws {
        let max = user("_max")
        max.database.failure = CKError(.networkUnavailable)
        await #expect(throws: OnlineError.offline) { try await max.backend.saveProfile(profile("_max", "champ")) }
        await #expect(throws: OnlineError.offline) { _ = try await max.backend.searchProfiles(prefix: "max") }
        await #expect(throws: OnlineError.offline) { _ = try await max.backend.fetchProfile(username: "champ") }
        max.database.failure = CKError(.notAuthenticated)
        await #expect(throws: OnlineError.noAccount) { _ = try await max.backend.currentUserID() }
    }

    @Test func ownRecordsHaveYourID() {
        let own = CKRecord.ID(recordName: CKCurrentUserDefaultName)
        #expect(PublicCloudDatabase.creatorUserID(own, me: "_me") == "_me")
        #expect(PublicCloudDatabase.creatorUserID(CKRecord.ID(recordName: "_max"), me: "_me") == "_max")
        #expect(PublicCloudDatabase.creatorUserID(nil, me: "_me") == nil)
    }
}
