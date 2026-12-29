import CloudKit
import Foundation

/// The real server: CloudKit's Public Database (Phase 3b, schema in `cloudkit/schema.ckdb`).
///
/// Every signed-in user can create records, with any content. So a record only counts if the user it
/// names is the one who created it. The exception are groups: any member may change them, so every signed-in
/// user can write them and the app checks the membership (agreed with the user).
final class CloudKitBackend: OnlineBackend {
    /// Most results a search shows.
    static let searchLimit = 50

    /// How long a record you saved may be missing from queries.
    static let queryDelay: TimeInterval = 15 * 60

    private let database: any CloudDatabase
    private let now: () -> Date
    /// Names of the records you saved lately, by type, see `records(_:where:is:)`.
    private var recentlySaved: [String: [String: Date]] = [:]
    /// Names of the records you deleted lately; queries can still find them for a moment.
    private var recentlyDeleted: [String: Date] = [:]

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

    // MARK: - Matches

    func fetchMatches() async throws -> [MatchRecord] {
        try await OnlineError.translating {
            let me = try await database.currentUserID()
            let predicate = NSPredicate(format: "participantUserIDs CONTAINS %@", me)
            return try await records("Match", matching: predicate) {
                ($0["participantUserIDs"] as? [String])?.contains(me) == true
            }
            .compactMap(Self.match)
            .filter { $0.userIDs.contains(me) }
            .sorted { $0.date > $1.date }
        }
    }

    /// Every participant is a friend, so the creator is one too: that's what the query looks for.
    func fetchMatches(among userIDs: [String]) async throws -> [MatchRecord] {
        try await OnlineError.translating {
            let me = try await database.currentUserID()
            let allowed = Set(userIDs).subtracting([me])
            var found: [MatchRecord] = []
            for batch in Self.batches(allowed.sorted()) {
                let query = CKQuery(recordType: "Match", predicate: NSPredicate(format: "creatorUserID IN %@", batch))
                found += try await database.records(matching: query, limit: nil).compactMap(Self.match)
            }
            return found.filter { Set($0.userIDs).isSubset(of: allowed) }.sorted { $0.date > $1.date }
        }
    }

    func saveMatch(_ match: MatchRecord) async throws {
        try await OnlineError.translating {
            guard match.creatorUserID == (try await database.currentUserID()) else { throw OnlineError.notAllowed }
            let content = try JSONEncoder().encode(match)
            let name = Self.matchName(match.id)
            try await retryingConflict {
                let existing = try await database.records(named: [name]).first
                guard existing == nil || existing?.creatorUserID == match.creatorUserID else { throw OnlineError.notAllowed }
                let record = existing?.record ?? CKRecord(recordType: "Match", recordID: .init(recordName: name))
                record["creatorUserID"] = match.creatorUserID
                record["participantUserIDs"] = match.userIDs
                record["date"] = match.date
                record["version"] = match.version
                record["remindedAt"] = match.remindedAt
                record["contentVersion"] = 1
                record["content"] = content
                try await save(record)
            }
        }
    }

    /// The responses go with it: they refer to the match with "delete self".
    func deleteMatch(id: UUID) async throws {
        try await OnlineError.translating {
            let me = try await database.currentUserID()
            let name = Self.matchName(id)
            guard let existing = try await database.records(named: [name]).first else { return }
            guard existing.creatorUserID == me else { throw OnlineError.notAllowed }
            try await delete(name, type: "Match")
        }
    }

    // MARK: - Responses

    func fetchResponses(matchIDs: [UUID]) async throws -> [MatchResponse] {
        try await OnlineError.translating {
            var found: [MatchResponse] = []
            for batch in Self.batches(Set(matchIDs.map(\.uuidString)).sorted()) {
                let predicate = NSPredicate(format: "matchID IN %@", batch)
                found += try await records("MatchResponse", matching: predicate) {
                    ($0["matchID"] as? String).map(batch.contains) == true
                }
                .compactMap(Self.response)
            }
            return found.sorted { $0.createdAt < $1.createdAt }
        }
    }

    /// One record per user and version (confirm/reject), and one per user for deletion answers: a new answer
    /// replaces the old one. Throws `.requestNotFound` if the match is gone.
    func saveResponse(_ response: MatchResponse) async throws {
        try await OnlineError.translating {
            guard response.userID == (try await database.currentUserID()) else { throw OnlineError.notAllowed }
            let matchName = Self.matchName(response.matchID)
            guard let match = try await database.records(named: [matchName]).compactMap(Self.match).first else {
                throw OnlineError.requestNotFound
            }
            guard match.userIDs.contains(response.userID) else { throw OnlineError.notAllowed }
            let name = Self.responseName(response)
            try await retryingConflict {
                let record = try await database.records(named: [name]).first?.record
                    ?? CKRecord(recordType: "MatchResponse", recordID: .init(recordName: name))
                record["match"] = CKRecord.Reference(recordID: .init(recordName: matchName), action: .deleteSelf)
                record["matchID"] = response.matchID.uuidString
                record["matchVersion"] = response.matchVersion
                // For the push notifications.
                record["matchCreatorUserID"] = match.creatorUserID
                record["participantUserIDs"] = match.userIDs
                record["responseID"] = response.id.uuidString
                record["userID"] = response.userID
                record["kind"] = response.kind.rawValue
                record["reason"] = response.reason
                record["createdAt"] = response.createdAt
                try await save(record)
            }
        }
    }

    // MARK: - Groups

    func fetchGroups(knownIDs: [UUID]) async throws -> [GroupRecord] {
        try await OnlineError.translating {
            let me = try await database.currentUserID()
            let isMember = { (record: CKRecord) in (record["memberUserIDs"] as? [String])?.contains(me) == true }
            var found = Dictionary(
                try await records("PlayerGroup", matching: NSPredicate(format: "memberUserIDs CONTAINS %@", me),
                                  matches: isMember).map { ($0.name, $0) }) { first, _ in first }
            for record in try await database.records(named: knownIDs.map(Self.groupName)) {
                found[record.name] = isMember(record.record) ? record : nil
            }
            return found.values.compactMap(Self.group).sorted { $0.createdAt < $1.createdAt }
        }
    }

    func saveGroup(_ group: GroupRecord) async throws {
        try await OnlineError.translating {
            let me = try await database.currentUserID()
            let name = Self.groupName(group.id)
            try await retryingConflict {
                let record: CKRecord
                if let existing = try await database.records(named: [name]).first {
                    guard Self.group(from: existing)?.memberUserIDs.contains(me) == true else { throw OnlineError.notAllowed }
                    record = existing.record
                } else {
                    guard group.memberUserIDs.contains(me) else { throw OnlineError.notAllowed }
                    record = CKRecord(recordType: "PlayerGroup", recordID: .init(recordName: name))
                    record["memberUserIDs"] = group.memberUserIDs
                    record["createdByUserID"] = me
                    record["createdAt"] = group.createdAt
                }
                record["name"] = group.name
                record["symbolName"] = group.symbolName
                try await save(record)
            }
        }
    }

    func addGroupMembers(groupID: UUID, userIDs: [String]) async throws {
        try await changeMembers(of: groupID) { members in
            for userID in userIDs where !members.contains(userID) { members.append(userID) }
        }
    }

    func removeGroupMember(groupID: UUID, userID: String) async throws {
        try await changeMembers(of: groupID) { members in members.removeAll { $0 == userID } }
    }

    /// Changes the current member list on the server, so changes by several members at once all count.
    private func changeMembers(of groupID: UUID, _ change: (inout [String]) -> Void) async throws {
        try await OnlineError.translating {
            let me = try await database.currentUserID()
            let name = Self.groupName(groupID)
            try await retryingConflict {
                guard let existing = try await database.records(named: [name]).first,
                      let before = Self.group(from: existing)?.memberUserIDs, before.contains(me) else {
                    throw OnlineError.notAllowed
                }
                var members = before
                change(&members)
                guard members != before else { return }
                if members.isEmpty {
                    try await delete(name, type: "PlayerGroup")
                } else {
                    existing.record["memberUserIDs"] = members
                    try await save(existing.record)
                }
            }
        }
    }

    // MARK: - Reading and saving

    /// Queries accept only a limited number of values after `IN`.
    private static func batches(_ values: [String]) -> [[String]] {
        stride(from: 0, to: values.count, by: 100).map { Array(values[$0..<min($0 + 100, values.count)]) }
    }

    /// All records with this value in `field`.
    private func records(_ type: String, where field: String, is value: String) async throws -> [CloudRecord] {
        try await records(type, matching: NSPredicate(format: "%K == %@", field, value)) { $0[field] as? String == value }
    }

    /// All records the server finds with `predicate`. Queries lag behind for a moment, so the records you saved
    /// lately are also fetched by name (always up to date), and deleted ones are left out.
    private func records(_ type: String, matching predicate: NSPredicate,
                         matches: (CKRecord) -> Bool) async throws -> [CloudRecord] {
        let query = CKQuery(recordType: type, predicate: predicate)
        var found = Dictionary(try await database.records(matching: query, limit: nil).map { ($0.name, $0) }) { first, _ in first }

        let oldest = now().addingTimeInterval(-Self.queryDelay)
        let recent = (recentlySaved[type] ?? [:]).filter { $0.value > oldest }
        recentlySaved[type] = recent
        if !recent.isEmpty {
            for name in recent.keys { found[name] = nil }
            for record in try await database.records(named: Array(recent.keys)) where matches(record.record) {
                found[record.name] = record
            }
        }
        recentlyDeleted = recentlyDeleted.filter { $0.value > oldest }
        for name in recentlyDeleted.keys { found[name] = nil }
        return Array(found.values)
    }

    private func save(_ record: CKRecord) async throws {
        try await database.save(record)
        recentlySaved[record.recordType, default: [:]][record.recordID.recordName] = now()
        recentlyDeleted[record.recordID.recordName] = nil
    }

    private func delete(_ name: String, type: String) async throws {
        try await database.deleteRecord(named: name)
        recentlySaved[type]?[name] = nil
        recentlyDeleted[name] = now()
    }

    /// If your other device or another group member saved the same record at the same moment: again on top of
    /// that, up to three times.
    private func retryingConflict<T>(_ write: () async throws -> T) async throws -> T {
        for _ in 0..<2 {
            do {
                return try await write()
            } catch let error as CKError where error.code == .serverRecordChanged {
                continue
            }
        }
        return try await write()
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

    private static func groupName(_ id: UUID) -> String { "group-\(id.uuidString)" }

    private static func group(from cloud: CloudRecord) -> GroupRecord? {
        let record = cloud.record
        guard cloud.name.hasPrefix("group-"), let id = UUID(uuidString: String(cloud.name.dropFirst("group-".count))),
              let name = record["name"] as? String, let symbolName = record["symbolName"] as? String,
              let members = record["memberUserIDs"] as? [String],
              let creator = cloud.creatorUserID, let createdAt = record["createdAt"] as? Date else { return nil }
        return GroupRecord(id: id, name: name, symbolName: symbolName, memberUserIDs: members,
                           createdByUserID: creator, createdAt: createdAt)
    }

    private static func matchName(_ id: UUID) -> String { "match-\(id.uuidString)" }

    private static func responseName(_ response: MatchResponse) -> String {
        response.kind.isDeletion
            ? "deletion-\(response.matchID.uuidString)-\(response.userID)"
            : "response-\(response.matchID.uuidString)-\(response.matchVersion)-\(response.userID)"
    }

    /// A genuine match: created by the user it names, who takes part in it. Matches this version of the app
    /// can't read are left out.
    private static func match(from cloud: CloudRecord) -> MatchRecord? {
        guard let content = cloud.record["content"] as? Data,
              var match = try? JSONDecoder().decode(MatchRecord.self, from: content),
              cloud.name == matchName(match.id), match.creatorUserID == cloud.creatorUserID,
              match.userIDs.contains(match.creatorUserID) else { return nil }
        // A change can't swap players or sides, or the creator could choose who confirms it.
        if let change = match.proposedChange,
           change.id != match.id || change.creatorUserID != match.creatorUserID || change.version <= match.version
            || change.userIDs.sorted() != match.userIDs.sorted()
            || change.opponentUserIDs.sorted() != match.opponentUserIDs.sorted() {
            match.proposedChange = nil
        }
        return match
    }

    /// A genuine response: created by the user it names. It counts from when the server got it, because
    /// deletion answers are compared by time and phone clocks can be wrong.
    private static func response(from cloud: CloudRecord) -> MatchResponse? {
        let record = cloud.record
        guard let userID = record["userID"] as? String, userID == cloud.creatorUserID,
              let matchID = (record["matchID"] as? String).flatMap(UUID.init),
              let version = record["matchVersion"] as? Int,
              let id = (record["responseID"] as? String).flatMap(UUID.init),
              let kind = (record["kind"] as? String).flatMap(MatchResponse.Kind.init),
              let createdAt = cloud.savedAt ?? record["createdAt"] as? Date else { return nil }
        let response = MatchResponse(id: id, matchID: matchID, matchVersion: version, userID: userID, kind: kind,
                                     reason: record["reason"] as? String, createdAt: createdAt)
        return cloud.name == responseName(response) ? response : nil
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
