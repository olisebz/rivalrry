import SwiftUI
import SwiftData

/// S7 – Rankings: who is the best among friends or in a group (plan.md §4 S7).
/// Filters: "All Friends" or a group, sport, "Singles" / "Team".
struct RankingsView: View {
    @Query private var groups: [PlayerGroup]
    @Query private var matches: [Match]
    @State private var scope: RankingScope = .allFriends

    var body: some View {
        // A group you left falls back to "All Friends".
        let sortedGroups = PlayerGroup.sorted(groups)
        let current: RankingScope = if case .group(let group) = scope, !sortedGroups.contains(group) {
            .allFriends
        } else {
            scope
        }

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    if !sortedGroups.isEmpty {
                        FilterChips(options: [(value: RankingScope.allFriends, title: "All Friends")]
                                        + sortedGroups.map { (value: RankingScope.group($0), title: $0.name) },
                                    selection: Binding(get: { current }, set: { scope = $0 }))
                    }
                    if Rankings.sports(for: current, in: matches).isEmpty {
                        EmptyStateView(symbol: "trophy", message: "No rankings yet. Play a few matches first.")
                    } else {
                        RankingSection(scope: current)
                    }
                }
                .padding(.vertical, Spacing.s)
            }
            .background(Color.rvBackground)
            .navigationTitle("Rankings")
        }
    }
}

#Preview("Rankings") {
    RankingsView()
        .modelContainer(SampleData.container())
}

#Preview("Empty") {
    RankingsView()
        .modelContainer(SampleData.container(filled: false))
}
