import CloudKit
import Foundation

/// The real server: CloudKit's Public Database (Phase 3b, schema in `cloudkit/schema.ckdb`).
///
/// Built step by step: profile, username and search so far. It becomes an `OnlineBackend` once friend
/// requests, matches and groups are there; until then the app uses `InMemoryBackend`.
///
/// Every signed-in user can create records, with any content. So a record only counts if the user it
/// names is the one who created it.
final class CloudKitBackend {
    /// Most results a search shows.
    static let searchLimit = 50

    private let database: any CloudDatabase

    init(database: any CloudDatabase) {
        self.database = database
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

            let oldUsername: String?
            do {
                oldUsername = try await write(profile)
            } catch let error as CKError where error.code == .serverRecordChanged {
                // Your other device saved at the same moment: once more on top of that.
                oldUsername = try await write(profile)
            }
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
