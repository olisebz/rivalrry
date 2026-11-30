import Foundation

/// One bar in "Score Margin": above 0 = you win (plan.md §4 S2c).
struct MarginPoint {
    let match: Match
    /// Sets: point difference over all sets; points and penalties: goal difference.
    let margin: Int
    let outcome: DuelOutcome
}

/// One day in "Activity".
struct ActivityDay: Equatable {
    let date: Date
    let matches: Int
}

/// Both times of one run at a distance (Running chart), `nil` for DNF or not running.
struct RunPoint {
    let date: Date
    let mine: Int?
    let theirs: Int?
}

extension Rivalry {

    /// Each match once, oldest first (team matches have one duel per opponent).
    static func uniqueMatches(_ duels: [Duel]) -> [Match] {
        var seen = Set<UUID>()
        return duels.sorted { $0.date < $1.date }.map(\.match).filter { seen.insert($0.id).inserted }
    }

    // MARK: - Score Margin

    static func margins(_ duels: [Duel], me: Player) -> [MarginPoint] {
        uniqueMatches(duels).compactMap { match in
            guard hasMargin(match.sport), let mySide = match.side(of: me),
                  let outcome = match.outcome(for: me), let result = match.result else { return nil }
            let difference: Int
            if match.scoringType == .sets {
                difference = match.orderedSets.reduce(0) { $0 + $1.scoreA - $1.scoreB }
            } else {
                guard let a = result.scoreA, let b = result.scoreB else { return nil }
                difference = a - b
            }
            return MarginPoint(match: match, margin: mySide == .a ? difference : -difference, outcome: outcome)
        }
    }

    // MARK: - Activity

    /// Start of the "Activity" calendar: the period start, 12 months for "All".
    static func activityStart(for period: StatsPeriod, now: Date = Date(), calendar: Calendar = .current) -> Date {
        period.since(now: now, calendar: calendar)
            ?? calendar.date(byAdding: .year, value: -1, to: now) ?? now
    }

    /// Weeks (columns) of 7 days from the week containing `start` to the week containing `now`.
    /// Days outside `start...now` are `nil`; the count is the number of matches that day.
    static func activityWeeks(_ duels: [Duel], from start: Date, now: Date = Date(),
                              calendar: Calendar = .current) -> [[ActivityDay?]] {
        var counts: [Date: Int] = [:]
        for match in uniqueMatches(duels) {
            counts[calendar.startOfDay(for: match.date), default: 0] += 1
        }

        let first = calendar.startOfDay(for: start)
        let today = calendar.startOfDay(for: now)
        guard let firstWeek = calendar.dateInterval(of: .weekOfYear, for: first)?.start else { return [] }

        var weeks: [[ActivityDay?]] = []
        var weekStart = firstWeek
        while weekStart <= today {
            let week = (0..<7).map { offset -> ActivityDay? in
                guard let day = calendar.date(byAdding: .day, value: offset, to: weekStart),
                      day >= first, day <= today else { return nil }
                return ActivityDay(date: day, matches: counts[day] ?? 0)
            }
            weeks.append(week)
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: weekStart) else { break }
            weekStart = next
        }
        return weeks
    }

    // MARK: - Running

    /// Times of both runners per distance, oldest first. Only runs where at least one finished.
    static func runTimes(_ duels: [Duel], me: Player, friend: Player) -> [Int: [RunPoint]] {
        func time(_ match: Match, _ player: Player) -> Int? {
            match.participants.first { $0.player?.id == player.id }.flatMap { $0.dnf ? nil : $0.timeMs }
        }
        var runs: [Int: [RunPoint]] = [:]
        for match in uniqueMatches(duels) where match.scoringType == .time {
            guard let distance = match.distanceMeters else { continue }
            let point = RunPoint(date: match.date, mine: time(match, me), theirs: time(match, friend))
            if point.mine != nil || point.theirs != nil { runs[distance, default: []].append(point) }
        }
        return runs
    }

    /// Distances by number of runs, most first (default chip = most run).
    static func distancesByRuns(_ runs: [Int: [RunPoint]]) -> [Int] {
        runs.keys.sorted { (runs[$0]?.count ?? 0, $1) > (runs[$1]?.count ?? 0, $0) }
    }
}

// MARK: - Date axis

/// X-axis of the line charts over time: "Oct 5" up to ~3 months, otherwise "Oct". Ticks only on days
/// (or months) with data, at most `count`, so a label never repeats (several matches on one day).
enum DateAxis {
    static func isLong(_ dates: [Date]) -> Bool {
        guard let first = dates.min(), let last = dates.max() else { return false }
        return last.timeIntervalSince(first) > 90 * 86_400
    }

    static func format(for dates: [Date]) -> Date.FormatStyle {
        let english = Date.FormatStyle(locale: Locale(identifier: "en_US"))
        return isLong(dates) ? english.month(.abbreviated) : english.month(.abbreviated).day()
    }

    static func ticks(for dates: [Date], count: Int = 4, calendar: Calendar = .current) -> [Date] {
        let unit: Calendar.Component = isLong(dates) ? .month : .day
        // The first data point of each day (or month): a tick at midnight could lie outside the chart.
        var firsts: [Date: Date] = [:]
        for date in dates {
            guard let start = calendar.dateInterval(of: unit, for: date)?.start else { continue }
            firsts[start] = min(firsts[start] ?? date, date)
        }
        let distinct = firsts.values.sorted()
        guard distinct.count > count, count > 1 else { return distinct }
        // Evenly spread, first and last included.
        let step = Double(distinct.count - 1) / Double(count - 1)
        return (0..<count).map { distinct[Int((Double($0) * step).rounded())] }
    }
}
