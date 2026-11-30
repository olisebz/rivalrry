import SwiftUI
import SwiftData
import WidgetKit

/// Onboarding on first launch, then the tab bar: "Rivals", "Requests" (Phase 3), "Rankings" (Phase 4),
/// "Profile" (plan.md §3).
struct RootView: View {
    @AppStorage(SportSettings.onboardedKey) private var isOnboarded = false
    @Query private var players: [Player]
    @Query private var matches: [Match]
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.onlineFriends) private var online
    @Environment(\.connectivity) private var connectivity
    /// Username from an opened invite link (`rivalrry://invite/<username>`).
    @State private var invitation: Invitation?
    @AppStorage(Badges.seenKey) private var seenBadgesRaw = ""
    @AppStorage(Badges.seenStartedKey) private var seenBadgesStarted = false
    /// Newly unlocked badges, shown one after another (Phase 5).
    @State private var badgeQueue: [Badge] = []
    @State private var tab = Tab.rivals
    /// Friend from a widget tap (`rivalrry://friend/<id>`); RivalsView opens S2 and clears it.
    @State private var openFriendID: UUID?

    /// All badges; their unlocked ids trigger the unlock animation.
    private var badges: [Badge] {
        guard let me = players.first(where: \.isMe) else { return [] }
        return Badges.all(of: me, friends: players.filter { !$0.isMe }, matches: matches)
    }

    /// Friend requests plus matches and deletion requests you need to answer.
    private var badgeCount: Int {
        let matchActions = players.first(where: \.isMe).map { MatchRequests(matches: matches, me: $0).actionCount } ?? 0
        return online.incoming.count + matchActions
    }

    var body: some View {
        if isOnboarded {
            TabView(selection: $tab) {
                RivalsView(openFriendID: $openFriendID)
                    .tabItem { Label("Rivals", systemImage: "person.2") }
                    .tag(Tab.rivals)
                RequestsView()
                    .tabItem { Label("Requests", systemImage: "tray") }
                    // Badge = things you need to handle (plan.md §4 S6).
                    .badge(badgeCount)
                    .tag(Tab.requests)
                RankingsView()
                    .tabItem { Label("Rankings", systemImage: "trophy") }
                    .tag(Tab.rankings)
                ProfileView()
                    .tabItem { Label("Profile", systemImage: "person.crop.circle") }
                    .tag(Tab.profile)
            }
            // Active tab and system controls in accent green (design.md §2.2).
            .tint(Color.rvAccent)
            .onOpenURL { url in
                if let friendID = FriendLink.friendID(from: url) {
                    tab = .rivals
                    openFriendID = friendID
                } else {
                    invitation = Invite.username(from: url).map(Invitation.init)
                }
            }
            .sheet(item: $invitation) { InviteSheet(username: $0.username) }
            // Sync when the app becomes active and when the connection comes back (plan.md §6.1 "Offline").
            .task(id: SyncTrigger(isActive: scenePhase == .active, isOnline: connectivity.isOnline)) {
                #if DEBUG
                // The in-memory test backend follows the real connection, so offline can be tried out.
                (online.backend as? InMemoryBackend)?.isOffline = !connectivity.isOnline
                #endif
                guard scenePhase == .active, connectivity.isOnline,
                      let me = players.first(where: \.isMe) else { return }
                try? await online.syncAll(me: me, context: context)
            }
            // Home screen widget (Phase 5): new data only when something it shows changed.
            .task(id: players.first(where: \.isMe).flatMap { RivalSnapshot.make(me: $0, matches: matches) }) {
                let snapshot = players.first(where: \.isMe).flatMap { RivalSnapshot.make(me: $0, matches: matches) }
                guard snapshot != RivalSnapshotStore.read() else { return }
                try? RivalSnapshotStore.write(snapshot)
                WidgetCenter.shared.reloadAllTimelines()
            }
            // A badge unlocks when its match counts: after "Save Match", or when an opponent confirms.
            .overlay { BadgeUnlockOverlay(queue: $badgeQueue) }
            .task(id: Set(badges.filter(\.isUnlocked).map(\.id))) {
                let result = Badges.announce(badges, seen: Badges.decodeSeen(seenBadgesRaw), started: seenBadgesStarted)
                badgeQueue += result.show.filter { new in !badgeQueue.contains { $0.id == new.id } }
                seenBadgesRaw = Badges.encodeSeen(result.seen)
                seenBadgesStarted = true
            }
        } else {
            OnboardingView()
        }
    }
}

#Preview("With data") {
    RootView()
        .modelContainer(SampleData.container())
        .defaultAppStorage(onboardedDefaults)
}

#Preview("Empty") {
    RootView()
        .modelContainer(SampleData.container(filled: false))
        .defaultAppStorage(onboardedDefaults)
}

private enum Tab: Hashable {
    case rivals, requests, rankings, profile
}

private struct SyncTrigger: Equatable {
    let isActive: Bool
    let isOnline: Bool
}

/// The username from an opened invite link, as a sheet item.
private struct Invitation: Identifiable {
    let username: String
    var id: String { username }
}

#if DEBUG
/// Previews skip onboarding.
private let onboardedDefaults: UserDefaults = {
    let defaults = UserDefaults(suiteName: "preview.onboarded")!
    defaults.set(true, forKey: SportSettings.onboardedKey)
    return defaults
}()
#endif
