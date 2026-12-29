import CloudKit
import Foundation

/// A record together with the user who created it and when it was last saved. The server sets both, so
/// unlike the fields of a record they can't be forged or depend on a phone's clock.
struct CloudRecord {
    let record: CKRecord
    let creatorUserID: String?
    let savedAt: Date?

    var name: String { record.recordID.recordName }
}

/// The few database calls `CloudKitBackend` needs, so tests can run without iCloud.
/// Every call returns the complete result or throws, never a part of it.
protocol CloudDatabase: AnyObject {
    /// Record name of the iCloud user on this device.
    func currentUserID() async throws -> String
    /// The records with these names; missing ones are left out.
    func records(named names: [String]) async throws -> [CloudRecord]
    /// At most `limit` records, `nil` = all.
    func records(matching query: CKQuery, limit: Int?) async throws -> [CloudRecord]
    /// Throws `CKError.serverRecordChanged` if the record exists already or changed since it was fetched.
    func save(_ record: CKRecord) async throws
    func deleteRecord(named name: String) async throws
}

/// The Public Database of the app's container (plan.md §6.1).
final class PublicCloudDatabase: CloudDatabase {
    static let containerID = "iCloud.online.zenger.Rivalrry"
    /// The server refuses requests with too many records.
    private static let batchSize = 200

    private let container: CKContainer
    private let database: CKDatabase
    private var userID: String?
    private var accountObserver: (any NSObjectProtocol)?

    init(container: CKContainer = CKContainer(identifier: containerID)) {
        self.container = container
        database = container.publicCloudDatabase
        // Someone else may have signed in to iCloud on this phone.
        accountObserver = NotificationCenter.default.addObserver(
            forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.userID = nil }
            }
    }

    func currentUserID() async throws -> String {
        if let userID { return userID }
        let id = try await container.userRecordID().recordName
        userID = id
        return id
    }

    func records(named names: [String]) async throws -> [CloudRecord] {
        let me = try await currentUserID()
        let ids = Set(names).map { CKRecord.ID(recordName: $0) }
        var found: [CloudRecord] = []
        for start in stride(from: 0, to: ids.count, by: Self.batchSize) {
            let batch = Array(ids[start..<min(start + Self.batchSize, ids.count)])
            for result in try await database.records(for: batch).values {
                do {
                    found.append(Self.cloudRecord(try result.get(), me: me))
                } catch let error as CKError where error.code == .unknownItem {
                    // Doesn't exist.
                }
            }
        }
        return found
    }

    func records(matching query: CKQuery, limit: Int?) async throws -> [CloudRecord] {
        let me = try await currentUserID()
        var found: [CloudRecord] = []
        var (results, cursor) = try await database.records(
            matching: query, resultsLimit: limit ?? CKQueryOperation.maximumResults)
        while true {
            found += try results.map { Self.cloudRecord(try $0.1.get(), me: me) }
            guard let next = cursor, found.count < limit ?? .max else { break }
            (results, cursor) = try await database.records(
                continuingMatchFrom: next, resultsLimit: limit.map { $0 - found.count } ?? CKQueryOperation.maximumResults)
        }
        return found
    }

    func save(_ record: CKRecord) async throws {
        _ = try await database.save(record)
    }

    func deleteRecord(named name: String) async throws {
        _ = try await database.deleteRecord(withID: CKRecord.ID(recordName: name))
    }

    private static func cloudRecord(_ record: CKRecord, me: String) -> CloudRecord {
        CloudRecord(record: record, creatorUserID: creatorUserID(record.creatorUserRecordID, me: me),
                    savedAt: record.modificationDate)
    }

    /// CloudKit calls you `__defaultOwner__` on your own records instead of using your ID.
    static func creatorUserID(_ id: CKRecord.ID?, me: String) -> String? {
        id?.recordName == CKCurrentUserDefaultName ? me : id?.recordName
    }
}

extension OnlineError {
    /// Runs a CloudKit call and translates its errors.
    static func translating<T>(_ call: () async throws -> T) async throws -> T {
        do { return try await call() } catch { throw translate(error) }
    }

    /// Temporary problems count as `.offline`, so queued actions are sent later. Errors without a meaning
    /// for the app stay as they are.
    static func translate(_ error: any Error) -> any Error {
        guard let error = error as? CKError else { return error }
        switch error.code {
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy,
             .serverResponseLost:
            return OnlineError.offline
        case .notAuthenticated, .accountTemporarilyUnavailable:
            return OnlineError.noAccount
        case .permissionFailure:
            return OnlineError.notAllowed
        case .unknownItem, .referenceViolation:
            return OnlineError.requestNotFound
        case .operationCancelled:
            return CancellationError()
        default:
            return error
        }
    }
}
