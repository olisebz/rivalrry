import Foundation
import Testing
@testable import rivalrry

/// Phase 5 step 4: S9 "Export Data" as CSV.
struct CSVExportTests {

    private let utc = TimeZone(identifier: "UTC")!

    private func lines(_ f: Fixture) -> [String] {
        let csv = CSVExport.csv(matches: f.matches, me: f.me, timeZone: utc)
        #expect(csv.hasPrefix("\u{FEFF}"))
        return csv.dropFirst().components(separatedBy: "\r\n").filter { !$0.isEmpty }
    }

    private func row(_ match: Match, _ f: Fixture) -> [String] {
        CSVExport.row(for: match, me: f.me, timeZone: utc)
    }

    @Test func headerAndOneRowPerMatchNewestFirst() throws {
        let f = try Fixture()
        let older = f.add(.pingPong, .win, vs: [f.max])
        let newer = f.add(.football, .loss, vs: [f.tom])
        let lines = lines(f)
        #expect(lines.first == "Date,Sport,Mode,Players,Result,Winner,Status,Note,Location")
        #expect(lines.count == 3)
        #expect(lines[1].hasPrefix(row(newer, f)[0] + ",Football"))
        #expect(lines[2].hasPrefix(row(older, f)[0] + ",Ping Pong"))
    }

    @Test func setsFromYourSideWithTiebreak() throws {
        let f = try Fixture()
        let match = f.add(.tennis, .win, vs: [f.max])
        match.date = Date(timeIntervalSince1970: 1_795_348_800)
        match.bestOf = 3
        match.sets = [SetScore(index: 0, scoreA: 6, scoreB: 4),
                      SetScore(index: 1, scoreA: 6, scoreB: 7, tiebreakA: 5, tiebreakB: 7),
                      SetScore(index: 2, scoreA: 6, scoreB: 3)]
        match.note = "Windy, \"tough\" day"
        match.location = "Tennis club"

        #expect(row(match, f) == ["2026-11-22 12:00", "Tennis", "1v1", "You vs Max Keller",
                                  "6–4, 6–7 (5–7), 6–3", "You", "Local", "Windy, \"tough\" day", "Tennis club"])
        // Commas and quotes are escaped.
        #expect(lines(f)[1].hasSuffix(",\"Windy, \"\"tough\"\" day\",Tennis club"))
    }

    @Test func downloadedMatchIsShownFromYourSide() throws {
        let f = try Fixture()
        let match = f.add(.badminton, .win, vs: [f.max])
        // Max logged it: he is side A and won 21–15, 21–18.
        for participant in match.participants { participant.side = participant.side?.opponent }
        match.sets = [SetScore(index: 0, scoreA: 21, scoreB: 15), SetScore(index: 1, scoreA: 21, scoreB: 18)]
        match.status = .confirmed
        let fields = row(match, f)
        #expect(fields[3] == "You vs Max Keller")
        #expect(fields[4] == "15–21, 18–21")
        #expect(fields[5] == "Max Keller")
        #expect(fields[6] == "Confirmed")
    }

    @Test func teamsRacesFightsAndOtherScoring() throws {
        let f = try Fixture()
        let team = f.add(.padel, .loss, vs: [f.max, f.lukas], partners: [f.tom])
        #expect(row(team, f)[2] == "2v2")
        #expect(row(team, f)[3] == "You & Tom Berger vs Lukas Huber & Max Keller")
        #expect(row(team, f)[5] == "Lukas Huber & Max Keller")

        let football = f.add(.football, .draw, vs: [f.max])
        #expect(row(football, f)[4] == "1–1")
        #expect(row(football, f)[5] == "Draw")

        let fight = f.add(.boxing, .win, vs: [f.max])
        fight.fight?.method = .ko
        fight.fight?.endRound = 3
        #expect(row(fight, f)[4] == "KO, round 3")

        var draft = MatchDraft(sport: .goKart)
        draft.racers = [f.max, f.me, f.tom].map { RaceEntry(player: $0, lapText: "", dnf: false) }
        let race = draft.insertMatch(me: f.me, friend: f.max, into: f.context)
        #expect(row(race, f)[2] == "Race")
        #expect(row(race, f)[3] == "Max Keller, You, Tom Berger")
        #expect(row(race, f)[4] == "1. Max Keller, 2. You, 3. Tom Berger")
        #expect(row(race, f)[5] == "Max Keller")
    }

    @Test func pendingIsIncludedFriendsMatchesAndDuplicatesAreNot() throws {
        let f = try Fixture()
        f.add(.pingPong, .win, vs: [f.max], status: .pending)
        f.add(.pingPong, .win, vs: [f.max], status: .rejected)
        let duplicate = f.add(.pingPong, .win, vs: [f.max])
        duplicate.localOnly = .duplicate
        let theirs = f.add(.pingPong, .win, vs: [f.max])
        theirs.rankingOnly = true

        let csv = CSVExport.csv(matches: f.matches, me: f.me, timeZone: utc)
        #expect(lines(f).count == 3)
        #expect(csv.contains(",Pending,"))
        #expect(csv.contains(",Rejected,"))
        #expect(!csv.contains(",Local,"))
    }

    @Test func emptyExportHasTheHeader() throws {
        let f = try Fixture()
        #expect(lines(f) == ["Date,Sport,Mode,Players,Result,Winner,Status,Note,Location"])
        #expect(CSVExport.fileName == "rivalrry-matches.csv")
    }
}
