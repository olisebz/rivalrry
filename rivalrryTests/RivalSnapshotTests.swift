import Foundation
import Testing
@testable import rivalrry

/// Phase 5 step 5a: the data for the home screen widget.
struct RivalSnapshotTests {

    @Test func noRivalWithoutMatches() throws {
        let f = try Fixture()
        #expect(RivalSnapshot.make(me: f.me, matches: f.matches) == nil)
        // Pending matches don't count yet.
        f.add(.pingPong, .win, vs: [f.max], status: .pending)
        #expect(RivalSnapshot.make(me: f.me, matches: f.matches) == nil)
    }

    @Test func biggestRivalWithRecordLastMatchAndTopSport() throws {
        let f = try Fixture()
        f.add(.tennis, wins: 1, losses: 0, vs: f.tom)
        f.add(.pingPong, wins: 3, losses: 1, vs: f.max)
        f.add(.badminton, wins: 0, losses: 1, vs: f.max)
        let last = f.add(.football, .draw, vs: [f.max])
        // Not counting yet: not the last match.
        f.add(.badminton, .win, vs: [f.max], status: .pending)

        let snapshot = try #require(RivalSnapshot.make(me: f.me, matches: f.matches))
        #expect(snapshot.friendID == f.max.id)
        #expect(snapshot.name == "Max")
        #expect(snapshot.initials == "MK")
        #expect(snapshot.colorHex == f.max.colorHex)
        #expect(snapshot.recordText == "3 – 2 – 1")
        #expect(snapshot.leader == 1)
        #expect(snapshot.draws == 1)
        #expect(snapshot.lastMatch == .init(sportName: "Football", symbolName: Sport(.football).symbolName,
                                            scoreText: "1 – 1", outcome: "draw", date: last.date))
        #expect(snapshot.topSport == .init(name: "Ping Pong", symbolName: Sport(.pingPong).symbolName,
                                           wins: 3, losses: 1))
    }

    @Test func storeRoundTripAndRemove() throws {
        let f = try Fixture()
        f.add(.pingPong, .win, vs: [f.max])
        let snapshot = try #require(RivalSnapshot.make(me: f.me, matches: f.matches))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-\(UUID().uuidString).json")

        try RivalSnapshotStore.write(snapshot, to: url)
        #expect(RivalSnapshotStore.read(from: url) == snapshot)

        // No rival anymore (e.g. after "Reset All Data"): the file goes away.
        try RivalSnapshotStore.write(nil, to: url)
        #expect(RivalSnapshotStore.read(from: url) == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func withoutAppGroupNothingHappens() throws {
        try RivalSnapshotStore.write(nil, to: nil)
        #expect(RivalSnapshotStore.read(from: nil) == nil)
    }

    @Test func widgetLinkOpensTheFriend() {
        let id = UUID()
        let url = FriendLink.url(for: id)
        #expect(url.absoluteString == "rivalrry://friend/\(id.uuidString)")
        #expect(FriendLink.friendID(from: url) == id)
        // Invite links and others aren't friend links.
        #expect(FriendLink.friendID(from: Invite.url(for: "max_keller")) == nil)
        #expect(FriendLink.friendID(from: URL(string: "rivalrry://friend/nope")!) == nil)
    }
}
