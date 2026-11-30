import Foundation
import Testing
@testable import rivalrry

/// Phase 5 step 2: badges, computed from the matches.
struct BadgeTests {

    private func general(_ f: Fixture, calendar: Calendar = .current) -> [String: Badge] {
        let badges = Badges.all(of: f.me, friends: [], matches: f.matches, calendar: calendar)
        return Dictionary(uniqueKeysWithValues: badges.map { ($0.id, $0) })
    }

    private func isUnlocked(_ id: String, _ f: Fixture) -> Bool {
        general(f)[id]?.isUnlocked == true
    }

    /// A Badminton match with these sets (own score first), you on side A.
    @discardableResult
    private func badminton(_ f: Fixture, sets: [(Int, Int)], bestOf: Int = 3) -> Match {
        let match = f.add(.badminton, .win, vs: [f.max])
        match.bestOf = bestOf
        match.sets = sets.enumerated().map { SetScore(index: $0.offset, scoreA: $0.element.0, scoreB: $0.element.1) }
        return match
    }

    private func race(_ f: Fixture, order: [Player]) {
        var draft = MatchDraft(sport: .goKart)
        draft.racers = order.map { RaceEntry(player: $0, lapText: "", dnf: false) }
        draft.insertMatch(me: f.me, friend: f.max, into: f.context)
    }

    // MARK: - General

    @Test func withoutMatchesEverythingIsLocked() throws {
        let f = try Fixture()
        let badges = Badges.all(of: f.me, friends: [f.max], matches: f.matches)
        #expect(badges.map(\.title) == ["First Win", "Hat-trick", "First KO", "On Fire", "Clean Sweep",
                                        "All-Rounder", "Century", "Comeback", "Podium"])
        #expect(badges.allSatisfy { !$0.isUnlocked })
        #expect(badges[1].condition == "Win 3 matches in one day")
    }

    @Test func firstWinIsDatedByTheMatch() throws {
        let f = try Fixture()
        f.add(.pingPong, .loss, vs: [f.max])
        #expect(!isUnlocked("first-win", f))
        let win = f.add(.pingPong, .win, vs: [f.max])
        #expect(general(f)["first-win"]?.unlockedAt == win.date)
    }

    @Test func onlyCountingMatches() throws {
        let f = try Fixture()
        f.add(.pingPong, .win, vs: [f.max], status: .pending)
        f.add(.pingPong, .win, vs: [f.max], status: .rejected)
        #expect(!isUnlocked("first-win", f))
    }

    @Test func hatTrickNeedsThreeWinsOnOneDay() throws {
        let f = try Fixture()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 9))!
        let nextDay = day.addingTimeInterval(86_400)
        // Two wins one day, one the next: no hat-trick.
        f.add(.pingPong, .win, vs: [f.max], date: day)
        f.add(.pingPong, .win, vs: [f.max], date: day.addingTimeInterval(3_600))
        f.add(.pingPong, .win, vs: [f.max], date: nextDay)
        #expect(general(f, calendar: calendar)["hat-trick"]?.isUnlocked == false)

        // A loss in between doesn't matter: three wins on the next day.
        f.add(.pingPong, .loss, vs: [f.max], date: nextDay.addingTimeInterval(1_800))
        f.add(.pingPong, .win, vs: [f.tom], date: nextDay.addingTimeInterval(3_600))
        let third = f.add(.badminton, .win, vs: [f.max], date: nextDay.addingTimeInterval(7_200))
        #expect(general(f, calendar: calendar)["hat-trick"]?.unlockedAt == third.date)
    }

    @Test func onFireIsFiveWinsInARowDrawEndsIt() throws {
        let f = try Fixture()
        for _ in 0..<4 { f.add(.football, .win, vs: [f.max]) }
        f.add(.football, .draw, vs: [f.max])
        for _ in 0..<4 { f.add(.football, .win, vs: [f.max]) }
        #expect(!isUnlocked("on-fire", f))
        let fifth = f.add(.football, .win, vs: [f.max])
        #expect(general(f)["on-fire"]?.unlockedAt == fifth.date)
    }

    @Test func firstKOIsAWinByKO() throws {
        let f = try Fixture()
        f.add(.boxing, .win, vs: [f.max])
        let lostByKO = f.add(.boxing, .loss, vs: [f.max])
        lostByKO.fight?.method = .ko
        lostByKO.fight?.endRound = 2
        #expect(!isUnlocked("first-ko", f))
        let ko = f.add(.boxing, .win, vs: [f.max])
        ko.fight?.method = .ko
        ko.fight?.endRound = 2
        #expect(general(f)["first-ko"]?.unlockedAt == ko.date)
    }

    @Test func cleanSweepAndComeback() throws {
        let f = try Fixture()
        // Best of 1 is no sweep; a match not finished (retirement) neither.
        badminton(f, sets: [(21, 10)], bestOf: 1)
        let retired = badminton(f, sets: [(21, 10), (11, 3)])
        retired.retiredSide = .b
        #expect(!isUnlocked("clean-sweep", f))
        #expect(!isUnlocked("comeback", f))

        let sweep = badminton(f, sets: [(21, 10), (21, 12)])
        #expect(general(f)["clean-sweep"]?.unlockedAt == sweep.date)
        #expect(!isUnlocked("comeback", f))

        let comeback = badminton(f, sets: [(15, 21), (21, 19), (21, 18)])
        #expect(general(f)["comeback"]?.unlockedAt == comeback.date)
        // Losing the first set and the match is no comeback.
        let f2 = try Fixture()
        let lost = f2.add(.badminton, .loss, vs: [f2.max])
        #expect(lost.orderedSets.first.map { $0.scoreA < $0.scoreB } == true)
        #expect(!isUnlocked("comeback", f2))
    }

    @Test func allRounderNeedsWinsInFiveSports() throws {
        let f = try Fixture()
        for sport in [SportType.badminton, .pingPong, .tennis, .football] { f.add(sport, .win, vs: [f.max]) }
        f.add(.basketball, .loss, vs: [f.max])
        #expect(!isUnlocked("all-rounder", f))
        let fifth = f.add(.basketball, .win, vs: [f.max])
        #expect(general(f)["all-rounder"]?.unlockedAt == fifth.date)
    }

    @Test func centuryIsTheHundredthMatch() throws {
        let f = try Fixture()
        for _ in 0..<99 { f.add(.pingPong, .loss, vs: [f.max]) }
        #expect(!isUnlocked("century", f))
        let hundredth = f.add(.pingPong, .loss, vs: [f.max])
        f.add(.pingPong, .loss, vs: [f.max])
        #expect(general(f)["century"]?.unlockedAt == hundredth.date)
    }

    @Test func podiumIsWinningARaceWithThreeOrMore() throws {
        let f = try Fixture()
        race(f, order: [f.me, f.max])
        race(f, order: [f.max, f.me, f.tom])
        #expect(!isUnlocked("podium", f))
        race(f, order: [f.me, f.tom, f.max])
        #expect(isUnlocked("podium", f))
    }

    // MARK: - Friends

    @Test func winsAgainstAFriendShowTheNextTier() throws {
        let f = try Fixture()
        #expect(Badges.forFriend(f.max, me: f.me, matches: f.matches).isEmpty)

        f.add(.pingPong, wins: 9, losses: 3, vs: f.max)
        var badges = Badges.forFriend(f.max, me: f.me, matches: f.matches)
        #expect(badges.map(\.title) == ["10 wins vs Max"])
        #expect(!badges[0].isUnlocked)
        #expect(badges[0].condition == "Win 10 matches against Max")

        let tenth = f.add(.pingPong, .win, vs: [f.max])
        badges = Badges.forFriend(f.max, me: f.me, matches: f.matches)
        #expect(badges.map(\.title) == ["10 wins vs Max", "25 wins vs Max"])
        #expect(badges[0].unlockedAt == tenth.date)
        #expect(!badges[1].isUnlocked)
        #expect(badges[0].friendID == f.max.id)
        #expect(badges[0].id == "wins-\(f.max.id.uuidString)-10")
    }

    @Test func teamAndPendingWinsDontCountForFriendBadges() throws {
        let f = try Fixture()
        f.add(.pingPong, wins: 9, losses: 0, vs: f.max)
        f.add(.padel, .win, vs: [f.max, f.lukas], partners: [f.tom])
        f.add(.pingPong, .win, vs: [f.max], status: .pending)
        #expect(Badges.forFriend(f.max, me: f.me, matches: f.matches).first?.isUnlocked == false)

        // In S9 every friend you played with gets their badges, after the general ones.
        let all = Badges.all(of: f.me, friends: [f.max, f.tom, f.lukas], matches: f.matches)
        #expect(all.dropFirst(9).map(\.title) == ["10 wins vs Max"])
    }

    // MARK: - Seen

    @Test func newlyUnlockedAreTheUnseenOnesOldestFirst() throws {
        let f = try Fixture()
        // Football: no sets, so no "Clean Sweep" on the side.
        for _ in 0..<5 { f.add(.football, .win, vs: [f.max]) }
        let badges = Badges.all(of: f.me, friends: [f.max], matches: f.matches)
        #expect(Badges.newlyUnlocked(badges, seen: []).map(\.title) == ["First Win", "On Fire"])
        #expect(Badges.newlyUnlocked(badges, seen: ["first-win"]).map(\.title) == ["On Fire"])

        let seen: Set = ["first-win", "wins-\(f.max.id.uuidString)-10"]
        #expect(Badges.decodeSeen(Badges.encodeSeen(seen)) == seen)
        #expect(Badges.decodeSeen("").isEmpty)
    }

    @Test func firstTimeEverythingCountsAsSeenWithoutAnimation() throws {
        let f = try Fixture()
        for _ in 0..<5 { f.add(.football, .win, vs: [f.max]) }
        let badges = Badges.all(of: f.me, friends: [f.max], matches: f.matches)

        // After the update (or "Reset All Data"): badges you already have don't animate.
        let first = Badges.announce(badges, seen: [], started: false)
        #expect(first.show.isEmpty)
        #expect(first.seen == ["first-win", "on-fire"])

        // A new one later does, once.
        let hatTrickDay = f.advanceDate()
        for offset in 0..<3 { f.add(.football, .win, vs: [f.max], date: hatTrickDay.addingTimeInterval(Double(offset) * 60)) }
        let later = Badges.all(of: f.me, friends: [f.max], matches: f.matches)
        let second = Badges.announce(later, seen: first.seen, started: true)
        #expect(second.show.map(\.title) == ["Hat-trick"])
        #expect(Badges.announce(later, seen: second.seen, started: true).show.isEmpty)
    }
}
