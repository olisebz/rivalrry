import SwiftUI
import SwiftData

@main
struct RivalrryApp: App {
    let container: ModelContainer

    init() {
        do {
            container = try ModelContainer(for: Schema(AppSchema.models),
                                           configurations: AppSchema.configuration(testUsers: AppBackend.usesTestUsers))
        } catch {
            fatalError("Could not open the database: \(error)")
        }
        if !AppBackend.usesTestUsers { try? TestAccount.remove(in: container.mainContext) }
        // Make sure "me" always exists; onboarding (S0) gives it a name.
        Player.ensureMe(in: container.mainContext)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(container)
    }
}

enum AppSchema {
    /// All SwiftData models. Related models would be found automatically,
    /// but listing them keeps the schema explicit.
    static let models: [any PersistentModel.Type] = [
        Player.self, CustomSport.self, Match.self, MatchParticipant.self,
        SetScore.self, PenaltyShot.self, FightDetail.self, PendingAction.self, PlayerGroup.self,
        DeletedMatch.self,
    ]

    /// The store on this phone. With the iCloud entitlement SwiftData would sync it to CloudKit by itself;
    /// the app does its own sync (`OnlineBackend`), so that is turned off.
    ///
    /// The test users have their own store, so they never mix with real friends.
    static func configuration(testUsers: Bool) -> ModelConfiguration {
        testUsers
            ? ModelConfiguration("TestUsers", schema: Schema(models), cloudKitDatabase: .none)
            : ModelConfiguration(schema: Schema(models), cloudKitDatabase: .none)
    }
}
