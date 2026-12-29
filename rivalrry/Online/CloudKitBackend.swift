import CloudKit
import Foundation

/// The real server: CloudKit's Public Database (Phase 3b, schema in `cloudkit/schema.ckdb`).
///
/// Built step by step: profiles, usernames, friend requests and account links so far. It becomes an
/// `OnlineBackend` once matches and groups are there; until then the app uses `InMemoryBackend`.
///
/// Every signed-in user can create records, with any content. So a record only counts if the user it
/// names is the one who created it.
final class CloudKitBackend {
    /// Most results a search shows.
    static let searchLimit = 50

    /// How long a record you saved may be missing from queries.
    static let queryDelay: TimeInterval = 15 * 60

    private let database: any CloudDatabase
    private let now: () -> Date
    /// Names of the records you saved lately, by type, see `records(_:where:is:)`.
    private var recentlySaved: [String: [String: Date]] = [:]

    init(database: any CloudDatabase, now: @escaping () -> Date = Date.init) {
        self.database = database
        self.now = now
    }

    func currentUserID() async throws -> String {
        try await OnlineError.translating { try await database.currentUserID() }
    }

    // MARK: - Profile

    func isUsernameAvailable(_ username: String, for userID: String) async throws -> Bool {
        guard Username.validate(username) == nil else { return false }
        return try await OnlineError.translating {
            let owner = try await usernameOwners([username])[username]
            return owner == nil || owner == userID
        }
    }

    /// Claims the username first, then writes the profile, then gives up your earlier usernames.
    func saveProfile(_ profile: OnlineProfile) async throws {
        try await OnlineError.translating {
            guard profile.userID == (try await database.currentUserID()), Username.validate(profile.username) == nil
            else { throw OnlineError.notAllowed }
            try await claim(profile.username, for: profile.userID)

            let oldUsername = try await retryingConflict { try await write(profile) }
            if oldUsername != profile.username {
                // Not worth failing for: the profile is saved, and the next change tries again.
                try? await releaseUsernames(of: profile.userID, except: profile.username)
            }
        }
    }

    func fetchProfile(userID: String) async throws -> OnlineProfile? {
        try await OnlineError.translating {
            try await profiles(from: database.records(named: [Self.profileName(userID)])).first
        }
    }

    /// Several profiles at once, e.g. all friends; missing ones are left out.
    func fetchProfiles(userIDs: [String]) async throws -> [OnlineProfile] {
        guard !userIDs.isEmpty else { return [] }
        return try await OnlineError.translating {
            try await profiles(from: database.records(named: userIDs.map(Self.profileName)))
        }
    }

    /// Looks up who owns the username, so it finds a new user right away (searches can lag behind).
    func fetchProfile(username: String) async throws -> OnlineProfile? {
        guard Username.validate(username) == nil,
              let owner = try await OnlineError.translating({ try await usernameOwners([username])[username] }),
              let profile = try await fetchProfile(userID: owner), profile.username == username else { return nil }
        return profile
    }

    func searchProfiles(prefix: String) async throws -> [OnlineProfile] {
        guard !prefix.isEmpty, prefix.count <= Username.maxLength, prefix.allSatisfy(Username.isAllowed) else { return [] }
        return try await OnlineError.translating {
            let me = try await database.currentUserID()
            let query = CKQuery(recordType: "Profile", predicate: NSPredicate(format: "username BEGINSWITH %@", prefix))
            query.sortDescriptors = [NSSortDescriptor(key: "username", ascending: true)]
            return try await profiles(from: database.records(matching: query, limit: Self.searchLimit))
                .filter { $0.userID != me }
                .sorted { $0.username < $1.username }
        }
    }

    // MARK: - Friend requests

    /// The request belongs to the sender, the answer is a record of the recipient.
    func friendRequests() async throws -> [FriendRequest] {
        try await OnlineError.translating {
            let me = try await database.currentUserID()
            let records = try await records("FriendRequest", where: "fromUserID", is: me)
                + records("FriendRequest", where: "toUserID", is: me)
            var requests = Dictionary(records.compactMap(Self.request).map { ($0.id, $0) }) { first, _ in first }
            for answer in try await database.records(named: requests.keys.map(Self.answerName)) {
                guard let (id, accepted) = Self.answer(from: answer), let request = requests[id],
                      answer.creatorUserID == request.toUserID else { continue }
                requests[id]?.status = accepted ? .accepted : .declined
            }
            return requests.values.sorted { $0.createdAt < $1.createdAt }
        }
    }

    func sendFriendRequest(to userID: String) async throws -> FriendRequest {
        try await OnlineError.translating {
            let me = try await database.currentUserID()
            guard userID != me else { throw OnlineError.notAllowed }
            let request = FriendRequest(fromUserID: me, toUserID: userID, createdAt: now())
            let record = CKRecord(recordType: "FriendRequest", recordID: .init(recordName: Self.requestName(request.id)))
            record["fromUserID"] = me
            record["toUserID"] = userID
            record["createdAt"] = request.createdAt
            try await save(record)
            return request
        }
    }

    /// Only the recipient can answer, and only once.
    func respond(to requestID: UUID, accept: Bool) async throws {
        try await OnlineError.translating {
            let me = try await database.currentUserID()
            let found = try await database.records(named: [Self.requestName(requestID)])
            guard let request = found.compactMap(Self.request).first, request.toUserID == me else {
                throw OnlineError.requestNotFound
            }
            let record = CKRecord(recordType: "FriendAnswer", recordID: .init(recordName: Self.answerName(requestID)))
            record["requestID"] = requestID.uuidString
            record["fromUserID"] = request.fromUserID
            record["toUserID"] = me
            record["accepted"] = accept ? 1 : 0
            do {
                try await save(record)
            } catch let error as CKError where error.code == .serverRecordChanged {
                // Already answered, maybe on your other device.
                throw OnlineError.requestNotFound
            }
        }
    }

    // MARK: - Account links

    func fetchLinks() async throws -> [LinkRecord] {
        try await OnlineError.translating {
            let me = try await database.currentUserID()
            let records = try await records("AccountLink", where: "userID", is: me)
                + records("AccountLink", where: "friendUserID", is: me)
            return records.compactMap(Self.link).sorted { $0.linkedAt < $1.linkedAt }
        }
    }

    func saveLink(_ link: LinkRecord) async throws {
        try await OnlineError.translating {
            guard link.userID == (try await database.currentUserID()), link.friendUserID != link.userID else {
                throw OnlineError.notAllowed
            }
            let name = Self.linkName(link.userID, link.friendUserID)
            try await retryingConflict {
                let record = try await database.records(named: [name]).first?.record
                    ?? CKRecord(recordType: "AccountLink", recordID: .init(recordName: name))
                record["userID"] = link.userID
                record["friendUserID"] = link.friendUserID
                record["localMatchCount"] = link.localMatchCount
                record["importerUserID"] = link.importerUserID
                record["linkedAt"] = link.linkedAt
                try await save(record)
            }
        }
    }

    // MARK: - Reading and saving

    /// All records with this value in `field`. A record can be missing from queries for a moment after it
    /// was saved, so the ones you saved lately are also fetched by name, which is always up to date.
    private func records(_ type: String, where field: String, is value: String) async throws -> [CloudRecord] {
        let query = CKQuery(recordType: type, predicate: NSPredicate(format: "%K == %@", field, value))
        var found = Dictionary(try await database.records(matching: query, limit: nil).map { ($0.name, $0) }) { first, _ in first }

        let oldest = now().addingTimeInterval(-Self.queryDelay)
        let recent = (recentlySaved[type] ?? [:]).filter { $0.value > oldest }
        recentlySaved[type] = recent
        if !recent.isEmpty {
            for record in try await database.records(named: Array(recent.keys))
            where record.record[field] as? String == value {
                found[record.name] = record
            }
        }
        return Array(found.values)
    }

    private func save(_ record: CKRecord) async throws {
        try await database.save(record)
        recentlySaved[record.recordType, default: [:]][record.recordID.recordName] = now()
    }

    /// If your other device saved the same record at the same moment: once more on top of that.
    private func retryingConflict<T>(_ write: () async throws -> T) async throws -> T {
        do {
            return try await write()
        } catch let error as CKError where error.code == .serverRecordChanged {
            return try await write()
        }
    }

    // MARK: - Usernames

    /// The username is the record name, so the server lets only one user create it.
    private func claim(_ username: String, for userID: String) async throws {
        switch try await usernameOwners([username])[username] {
        case userID: return
        case .some: throw OnlineError.usernameTaken
        case nil: break
        }
        let record = CKRecord(recordType: "Username", recordID: .init(recordName: Self.usernameName(username)))
        record["userID"] = userID
        do {
            try await database.save(record)
        } catch let error as CKError where error.code == .serverRecordChanged {
            // Someone was faster, maybe your other device.
            guard try await usernameOwners([username])[username] == userID else { throw OnlineError.usernameTaken }
        }
    }

    private func releaseUsernames(of userID: String, except username: String) async throws {
        let query = CKQuery(recordType: "Username", predicate: NSPredicate(format: "userID == %@", userID))
        for claimed in try await database.records(matching: query, limit: nil)
        where claimed.creatorUserID == userID && claimed.name != Self.usernameName(username) {
            try await database.deleteRecord(named: claimed.name)
        }
    }

    /// Who owns these usernames; free ones are missing.
    private func usernameOwners(_ usernames: [String]) async throws -> [String: String] {
        let owners = Dictionary(try await database.records(named: usernames.map(Self.usernameName))
            .map { ($0.name, $0.creatorUserID ?? "") }) { first, _ in first }
        return Dictionary(usernames.compactMap { username in
            owners[Self.usernameName(username)].map { (username, $0) }
        }) { first, _ in first }
    }

    // MARK: - Converting

    private static func profileName(_ userID: String) -> String { "profile-\(userID)" }
    private static func usernameName(_ username: String) -> String { "username-\(username)" }

    private static func requestName(_ id: UUID) -> String { "request-\(id.uuidString)" }
    private static func answerName(_ id: UUID) -> String { "answer-\(id.uuidString)" }
    private static func linkName(_ userID: String, _ friendUserID: String) -> String { "link-\(userID)-\(friendUserID)" }

    /// A genuine request: created by its sender.
    private static func request(from cloud: CloudRecord) -> FriendRequest? {
        guard let from = cloud.record["fromUserID"] as? String, from == cloud.creatorUserID,
              let to = cloud.record["toUserID"] as? String, to != from,
              let createdAt = cloud.record["createdAt"] as? Date,
              cloud.name.hasPrefix("request-"), let id = UUID(uuidString: String(cloud.name.dropFirst("request-".count)))
        else { return nil }
        return FriendRequest(id: id, fromUserID: from, toUserID: to, createdAt: createdAt)
    }

    /// The caller checks that the recipient created it.
    private static func answer(from cloud: CloudRecord) -> (requestID: UUID, accepted: Bool)? {
        guard cloud.name.hasPrefix("answer-"), let id = UUID(uuidString: String(cloud.name.dropFirst("answer-".count))),
              let accepted = cloud.record["accepted"] as? Int else { return nil }
        return (id, accepted == 1)
    }

    /// A genuine link: created by the user who linked.
    private static func link(from cloud: CloudRecord) -> LinkRecord? {
        guard let userID = cloud.record["userID"] as? String, userID == cloud.creatorUserID,
              let friendUserID = cloud.record["friendUserID"] as? String,
              cloud.name == linkName(userID, friendUserID),
              let count = cloud.record["localMatchCount"] as? Int,
              let linkedAt = cloud.record["linkedAt"] as? Date else { return nil }
        return LinkRecord(userID: userID, friendUserID: friendUserID, localMatchCount: count,
                          importerUserID: cloud.record["importerUserID"] as? String, linkedAt: linkedAt)
    }

    /// Creates or updates your profile record and returns the username it had before.
    private func write(_ profile: OnlineProfile) async throws -> String? {
        let name = Self.profileName(profile.userID)
        let record = try await database.records(named: [name]).first?.record
            ?? CKRecord(recordType: "Profile", recordID: .init(recordName: name))
        let oldUsername = record["username"] as? String
        record["userID"] = profile.userID
        record["username"] = profile.username
        record["name"] = profile.name
        record["colorHex"] = profile.colorHex

        // Photos travel as files; only a new one is uploaded.
        var file: URL?
        defer { if let file { try? FileManager.default.removeItem(at: file) } }
        if let photo = profile.photo {
            if try Self.photo(in: record) != photo {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("photo-\(UUID().uuidString)")
                try photo.write(to: url)
                file = url
                record["photo"] = CKAsset(fileURL: url)
            }
        } else {
            record["photo"] = nil
        }
        try await database.save(record)
        return oldUsername
    }

    /// The genuine profiles: created by the user they name, with a username that user owns.
    private func profiles(from records: [CloudRecord]) async throws -> [OnlineProfile] {
        let profiles = try records.compactMap(Self.profile)
        guard !profiles.isEmpty else { return [] }
        let owners = try await usernameOwners(profiles.map(\.username))
        return profiles.filter { owners[$0.username] == $0.userID }
    }

    private static func profile(from cloud: CloudRecord) throws -> OnlineProfile? {
        let record = cloud.record
        guard let userID = record["userID"] as? String, userID == cloud.creatorUserID,
              cloud.name == profileName(userID),
              let username = record["username"] as? String, Username.validate(username) == nil,
              username == Username.cleaned(username),
              let name = record["name"] as? String, let colorHex = record["colorHex"] as? String else { return nil }
        return OnlineProfile(userID: userID, username: username, name: name, colorHex: colorHex,
                             photo: try photo(in: record))
    }

    private static func photo(in record: CKRecord) throws -> Data? {
        guard let url = (record["photo"] as? CKAsset)?.fileURL else { return nil }
        return try Data(contentsOf: url)
    }
}
