import Foundation
import SwiftData
import Testing
@testable import rivalrry

/// Phase 5 "Done when" (agreed with the user, CLAUDE.md): a match with location and photo shows both in S3;
/// the location reaches the opponent, the photo doesn't; 3 wins in one day unlock "Hat-trick" with the
/// animation; "10 wins vs Max" shows in S9 and in Max's Stats; the CSV contains every counting match with the
/// right result; the widget shows the right record against your biggest rival.
struct PhaseFiveDoneTests {

    private struct Device {
        let context: ModelContext
        let backend: InMemoryBackend
        let me: Player
        /// The other one: Max on your device, you on Max's.
        let friend: Player

        var matches: [Match] { (try? context.fetch(FetchDescriptor<Match>())) ?? [] }
    }

    /// Your device (you = "me", Max confirms everything) or Max's device (Max = "max").
    private func device(isMax: Bool = false, matches: [MatchRecord] = []) throws -> Device {
        let container = try ModelContainer(for: Schema(AppSchema.models),
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let you = Player(name: "Alex Morgan", isMe: !isMax, cloudUserID: "me", username: "alex")
        let max = Player(name: "Max Keller", isMe: isMax, cloudUserID: "max", username: "max_keller")
        context.insert(you)
        context.insert(max)
        let backend = InMemoryBackend(userID: isMax ? "max" : "me", matches: matches,
                                      autoResponses: isMax ? [:] : ["max": (.confirm, nil)])
        return Device(context: context, backend: backend, me: isMax ? max : you, friend: isMax ? you : max)
    }

    private func sync(_ device: Device) async throws {
        try await MatchSync.sync(me: device.me, context: device.context, backend: device.backend)
    }

    /// Ping Pong (Best of 5) against Max: a straight win or loss, saved through the S2b form.
    @discardableResult
    private func pingPong(_ device: Device, win: Bool, date: Date, location: String = "",
                          photo: Data? = nil) -> Match {
        var draft = MatchDraft(sport: Sport(.pingPong))
        draft.bestOf = 5
        draft.sets = (0..<3).map { _ in win ? SetEntry(scoreA: 11, scoreB: 7) : SetEntry(scoreA: 7, scoreB: 11) }
        draft.date = date
        draft.location = location
        draft.photo = photo
        return draft.insertMatch(me: device.me, friend: device.friend, into: device.context)
    }

    // MARK: - Photos & locations

    @Test func locationAndPhotoShowInS3LocationReachesTheOpponentPhotoDoesNot() async throws {
        let mine = try device()
        let photo = Data([0xFF, 0xD8, 0xFF, 0x42])
        let match = pingPong(mine, win: true, date: Date().addingTimeInterval(-3_600),
                             location: "Sports hall Nord", photo: photo)
        // S3 shows what the match holds.
        #expect(match.location == "Sports hall Nord")
        #expect(match.photo == photo)

        try await sync(mine)
        #expect(match.status == .confirmed)
        let record = try #require(mine.backend.matches[match.id])
        #expect(record.location == "Sports hall Nord")

        // Max's device downloads it: the location is there, the photo isn't.
        let maxDevice = try device(isMax: true, matches: [record])
        try await sync(maxDevice)
        let theirs = try #require(maxDevice.matches.first { $0.id == match.id })
        #expect(theirs.location == "Sports hall Nord")
        #expect(theirs.photo == nil)
        #expect(match.photo == photo)
    }

    // MARK: - Badges

    @Test func threeWinsInOneDayUnlockHatTrickWithTheAnimation() async throws {
        let mine = try device()
        let day = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-2 * 86_400 + 10 * 3_600)
        pingPong(mine, win: true, date: day.addingTimeInterval(-86_400))
        try await sync(mine)

        // What the app had already seen: no animation for old badges.
        let before = Badges.all(of: mine.me, friends: [mine.friend], matches: mine.matches)
        var seen = Badges.announce(before, seen: [], started: false).seen
        #expect(before.first { $0.id == "hat-trick" }?.isUnlocked == false)

        for hour in 0..<3 { pingPong(mine, win: true, date: day.addingTimeInterval(Double(hour) * 3_600)) }
        // They count once Max confirmed them.
        #expect(Badges.all(of: mine.me, friends: [mine.friend], matches: mine.matches)
                .first { $0.id == "hat-trick" }?.isUnlocked == false)
        try await sync(mine)
        let after = Badges.all(of: mine.me, friends: [mine.friend], matches: mine.matches)
        let announced = Badges.announce(after, seen: seen, started: true)
        #expect(announced.show.map(\.title).contains("Hat-trick"))
        seen = announced.seen
        // Shown once.
        #expect(Badges.announce(after, seen: seen, started: true).show.isEmpty)
    }

    @Test func tenWinsAgainstMaxShowInS9AndInMaxsStats() async throws {
        let mine = try device()
        let start = Date().addingTimeInterval(-30 * 86_400)
        for index in 0..<9 { pingPong(mine, win: true, date: start.addingTimeInterval(Double(index) * 86_400)) }
        pingPong(mine, win: false, date: start.addingTimeInterval(9 * 86_400))
        try await sync(mine)
        #expect(Badges.forFriend(mine.friend, me: mine.me, matches: mine.matches).first?.isUnlocked == false)

        pingPong(mine, win: true, date: start.addingTimeInterval(10 * 86_400))
        try await sync(mine)
        let s9 = Badges.all(of: mine.me, friends: [mine.friend], matches: mine.matches)
        let stats = Badges.forFriend(mine.friend, me: mine.me, matches: mine.matches)
        #expect(s9.first { $0.title == "10 wins vs Max" }?.isUnlocked == true)
        #expect(stats.first { $0.title == "10 wins vs Max" }?.isUnlocked == true)
        // The next tier waits, locked.
        #expect(stats.map(\.title) == ["10 wins vs Max", "25 wins vs Max"])
        #expect(stats[1].isUnlocked == false)
    }

    // MARK: - CSV

    @Test func csvHasEveryCountingMatchWithTheRightResult() async throws {
        let mine = try device()
        let start = Date(timeIntervalSince1970: 1_795_348_800)
        pingPong(mine, win: true, date: start, location: "Sports hall Nord")
        pingPong(mine, win: false, date: start.addingTimeInterval(86_400))
        try await sync(mine)
        // Logged after the sync: still waiting for Max, included with its status.
        pingPong(mine, win: true, date: start.addingTimeInterval(2 * 86_400))

        let csv = CSVExport.csv(matches: mine.matches, me: mine.me, timeZone: TimeZone(identifier: "UTC")!)
        let lines = csv.dropFirst().components(separatedBy: "\r\n").filter { !$0.isEmpty }
        #expect(lines.count == 4)
        #expect(lines[1] == "2026-11-24 12:00,Ping Pong,1v1,You vs Max Keller,\"11–7, 11–7, 11–7\",You,Pending,,")
        #expect(lines[2] == "2026-11-23 12:00,Ping Pong,1v1,You vs Max Keller,\"7–11, 7–11, 7–11\",Max Keller,Confirmed,,")
        #expect(lines[3] == "2026-11-22 12:00,Ping Pong,1v1,You vs Max Keller,\"11–7, 11–7, 11–7\",You,Confirmed,,"
                + "Sports hall Nord")
    }

    // MARK: - Widget

    @Test func widgetShowsTheRecordAgainstYourBiggestRival() async throws {
        let mine = try device()
        let start = Date().addingTimeInterval(-10 * 86_400)
        for index in 0..<3 { pingPong(mine, win: true, date: start.addingTimeInterval(Double(index) * 86_400)) }
        pingPong(mine, win: false, date: start.addingTimeInterval(3 * 86_400))
        // Pending until Max confirms: the widget doesn't count it yet.
        #expect(RivalSnapshot.make(me: mine.me, matches: mine.matches) == nil)

        try await sync(mine)
        let snapshot = try #require(RivalSnapshot.make(me: mine.me, matches: mine.matches))
        #expect(snapshot.name == "Max")
        #expect(snapshot.recordText == "3 – 1")
        #expect(snapshot.lastMatch?.outcome == "loss")
        #expect(snapshot.topSport?.name == "Ping Pong")

        // What the widget reads is what the app wrote; a tap opens S2 of Max.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("done-\(UUID().uuidString).json")
        try RivalSnapshotStore.write(snapshot, to: url)
        let read = try #require(RivalSnapshotStore.read(from: url))
        #expect(read == snapshot)
        #expect(FriendLink.friendID(from: FriendLink.url(for: read.friendID)) == mine.friend.id)
    }
}
