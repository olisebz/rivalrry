import Foundation
import SwiftData
import SwiftUI

/// Which server the app talks to: CloudKit, or the test users (Max, Tom, Lukas, Jonas) in debug builds in
/// the simulator. The launch argument `-cloudkit` uses CloudKit in the simulator too.
enum AppBackend {
    static let usesTestUsers = usesTestUsers(arguments: ProcessInfo.processInfo.arguments)

    static func usesTestUsers(arguments: [String]) -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        !arguments.contains("-cloudkit")
        #else
        false
        #endif
    }

    /// App-wide instance.
    static let shared: any OnlineBackend = usesTestUsers
        ? InMemoryBackend.withTestUsers()
        : CloudKitBackend(database: PublicCloudDatabase())
}

extension EnvironmentValues {
    /// The backend for all online features (Phase 3).
    @Entry var onlineBackend: any OnlineBackend = AppBackend.shared
}

extension PersistentModel {
    /// `false` once it was deleted, e.g. by you while a sync was waiting for the server.
    var isAlive: Bool { !isDeleted && modelContext != nil }
}

/// Before Phase 3b the app on the iPhone used the test backend. Its account and users don't exist on the
/// real server, so everything goes back to "only on this phone".
enum TestAccount {
    static let userID = "local-user"

    static func remove(in context: ModelContext) throws {
        let players = try context.fetch(FetchDescriptor<Player>())
        guard let me = players.first(where: \.isMe), me.cloudUserID == userID else { return }

        for match in try context.fetch(FetchDescriptor<Match>()) {
            let isYours = match.createdBy == nil || match.createdBy?.isMe == true
            // Matches of the test users that you never confirmed, and those without you.
            if match.rankingOnly || (!isYours && match.status != .confirmed && match.status != .local) {
                context.delete(match)
                continue
            }
            match.status = .local
            match.createdBy = me
            match.needsUpload = false
            match.isImported = false
            match.confirmedUserIDs = []
            match.rejectedByUserID = nil
            match.rejectionReason = nil
            match.remindedAt = nil
            match.pendingChangeData = nil
            match.deletionRequestData = nil
            match.localOnly = nil
        }
        for group in try context.fetch(FetchDescriptor<PlayerGroup>()) {
            group.isOnline = false
            group.memberUserIDs = []
        }
        for action in try context.fetch(FetchDescriptor<PendingAction>()) { context.delete(action) }
        for player in players {
            player.cloudUserID = nil
            player.username = nil
            player.importsMatches = nil
        }
        try context.save()
    }
}
