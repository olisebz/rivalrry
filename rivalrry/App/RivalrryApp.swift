import SwiftUI
import SwiftData

@main
struct RivalrryApp: App {
    let container: ModelContainer

    init() {
        do {
            container = try ModelContainer(for: Schema(AppSchema.models), configurations: AppSchema.configuration)
        } catch {
            fatalError("Could not open the database: \(error)")
        }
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
    ]

    /// The store on this phone. With the iCloud entitlement SwiftData would sync it to CloudKit by itself;
    /// the app does its own sync (`OnlineBackend`), so that is turned off.
    static var configuration: ModelConfiguration {
        ModelConfiguration(schema: Schema(models), cloudKitDatabase: .none)
    }
}
