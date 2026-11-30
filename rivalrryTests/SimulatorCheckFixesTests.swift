import Foundation
import Testing
@testable import rivalrry

/// Fixes from the simulator check before Phase 5.
struct SimulatorCheckFixesTests {

    /// The Profile "Elo" table redraws only if a changed row is no longer equal to the old one.
    @Test func eloEntryChangesWithItsValues() throws {
        let f = try Fixture()
        f.add(.badminton, .win, vs: [f.max])
        let before = try #require(Elo.table(for: f.matches).entries(of: f.me).first)
        f.add(.badminton, .win, vs: [f.max])
        let after = try #require(Elo.table(for: f.matches).entries(of: f.me).first)

        #expect(before.id == after.id)
        #expect(after.matches == 2)
        #expect(before != after)
    }

    /// A 2v2 counts once in the Rankings record, not once per opponent.
    @Test func teamMatchCountsOnceInRankings() throws {
        let f = try Fixture()
        f.add(.padel, .win, vs: [f.max, f.lukas], partners: [f.tom])
        f.add(.padel, .loss, vs: [f.max, f.lukas], partners: [f.tom])
        f.add(.padel, .win, vs: [f.max, f.tom], partners: [f.lukas])

        let rows = Rankings.rows(scope: .allFriends, sport: Sport(.padel), group: .team,
                                 players: [f.me, f.max, f.tom, f.lukas], matches: f.matches)
        let record = { (player: Player) in rows.first { $0.player.id == player.id }?.record }
        #expect(record(f.me) == Record(wins: 2, losses: 1))
        #expect(record(f.max) == Record(wins: 1, losses: 2))
        #expect(record(f.tom) == Record(wins: 1, losses: 2))
        #expect(rows.allSatisfy { $0.record.matches == $0.matches })
    }

    /// Races still count as duels in Rankings (plan.md 2.3).
    @Test func raceStillCountsAsDuels() throws {
        let f = try Fixture()
        var draft = MatchDraft(sport: .goKart)
        draft.racers = [f.me, f.max, f.tom].map { RaceEntry(player: $0, lapText: "", dnf: false) }
        draft.insertMatch(me: f.me, friend: f.max, into: f.context)

        let rows = Rankings.rows(scope: .allFriends, sport: Sport(.goKart), group: .singles,
                                 players: [f.me, f.max, f.tom], matches: f.matches)
        #expect(rows.first { $0.player.isMe }?.record == Record(wins: 2, losses: 0))
    }

    /// S2 Stats chips: a sport with only a `Pending` match isn't offered; the match list still shows it.
    @Test func statsChipsLeaveOutSportsThatDontCountYet() throws {
        let f = try Fixture()
        f.add(.badminton, .win, vs: [f.max])
        f.add(.pingPong, .win, vs: [f.max])
        f.add(.padel, .win, vs: [f.max, f.lukas], partners: [f.tom], status: .pending)

        #expect(Rivalry.sportsPlayed(of: f.me, with: f.max, in: f.matches, countingOnly: true)
                == [.badminton, .pingPong])
        #expect(Rivalry.sportsPlayed(of: f.me, with: f.max, in: f.matches).contains(.padel))
    }

    // MARK: - Date axis

    private let calendar = Calendar(identifier: .gregorian)
    private let start = Date(timeIntervalSince1970: 1_795_348_800)

    private func day(_ offset: Int, hour: Int = 12) -> Date {
        calendar.date(byAdding: .hour, value: offset * 24 + hour, to: calendar.startOfDay(for: start))!
    }

    @Test func oneTickPerDay() {
        let dates = [day(0, hour: 9), day(0, hour: 18), day(1, hour: 10), day(1, hour: 20)]
        let ticks = DateAxis.ticks(for: dates, calendar: calendar)
        // The first match of each day, never midnight (it could lie outside the chart).
        #expect(ticks == [day(0, hour: 9), day(1, hour: 10)])
    }

    @Test func atMostFourTicksFirstAndLastIncluded() {
        let dates = (0..<10).map { day($0) }
        let ticks = DateAxis.ticks(for: dates, calendar: calendar)
        #expect(ticks.count == 4)
        #expect(ticks.first == day(0))
        #expect(ticks.last == day(9))
        #expect(Set(ticks).count == 4)
    }

    @Test func longSpansGetOneTickPerMonth() {
        let dates = (0..<5).map { day($0 * 30) }
        #expect(DateAxis.isLong(dates))
        let ticks = DateAxis.ticks(for: dates, calendar: calendar)
        let months = ticks.map { calendar.component(.month, from: $0) }
        #expect(Set(months).count == ticks.count)
        #expect(!DateAxis.isLong([day(0), day(60)]))
    }
}
