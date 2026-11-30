import Foundation
import CoreTransferable
import UniformTypeIdentifiers

/// S9 "Export Data" (plan.md §4 S9, Phase 5): every match as one CSV row, newest first, from your point
/// of view (your side first). Pending and rejected matches are included with their status; friends'
/// matches without you (`rankingOnly`) and duplicates of an import are left out.
enum CSVExport {
    nonisolated static let fileName = "rivalrry-matches.csv"
    nonisolated static let header = ["Date", "Sport", "Mode", "Players", "Result", "Winner", "Status", "Note", "Location"]

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    /// The whole file. Starts with a byte order mark, so Excel reads the "–" correctly.
    static func csv(matches: [Match], me: Player, timeZone: TimeZone = .current) -> String {
        let rows = matches
            .filter { !$0.rankingOnly && $0.localOnly != .duplicate && $0.includes(me) }
            .sorted { $0.date > $1.date }
            .map { row(for: $0, me: me, timeZone: timeZone) }
        return "\u{FEFF}" + ([header] + rows).map(line).joined(separator: "\r\n") + "\r\n"
    }

    static func row(for match: Match, me: Player, timeZone: TimeZone = .current) -> [String] {
        dateFormatter.timeZone = timeZone
        return [
            dateFormatter.string(from: match.date),
            match.sport.displayName,
            modeText(match),
            playersText(match, me: me),
            resultText(match, me: me),
            winnerText(match, me: me),
            match.status.rawValue.capitalized,
            match.note ?? "",
            match.location ?? "",
        ]
    }

    // MARK: - Columns

    private static func name(_ participant: MatchParticipant, me: Player) -> String {
        guard let player = participant.player else { return "Deleted Player" }
        return player.id == me.id ? "You" : player.name
    }

    /// You first, then partners by name.
    private static func names(_ participants: [MatchParticipant], me: Player) -> String {
        participants
            .sorted { lhs, rhs in
                if (lhs.player?.id == me.id) != (rhs.player?.id == me.id) { return lhs.player?.id == me.id }
                return name(lhs, me: me) < name(rhs, me: me)
            }
            .map { name($0, me: me) }
            .joined(separator: " & ")
    }

    static func modeText(_ match: Match) -> String {
        switch match.mode {
        case .oneVsOne: "1v1"
        case .team: match.teamFormat
        case .race: "Race"
        }
    }

    /// "You vs Max Keller", "You & Tom Berger vs Max Keller & Lukas Huber"; races in finishing order.
    static func playersText(_ match: Match, me: Player) -> String {
        if match.mode == .race {
            return match.raceOrder.map { name($0, me: me) }.joined(separator: ", ")
        }
        let mySide = match.side(of: me) ?? .a
        return names(match.participants(on: mySide), me: me) + " vs "
            + names(match.participants(on: mySide.opponent), me: me)
    }

    /// Your score first: "21–17, 19–21, 21–15", "3–1", "KO, round 3", "1. You, 2. Max Keller".
    static func resultText(_ match: Match, me: Player) -> String {
        if match.mode == .race { return raceResult(match, me: me) }
        guard let result = match.result else { return "" }
        let flip = match.side(of: me) == .b
        let pair = { (a: Int, b: Int) in flip ? "\(b)–\(a)" : "\(a)–\(b)" }

        switch match.scoringType {
        case .sets:
            let sets = match.orderedSets.map { set -> String in
                var text = pair(set.scoreA, set.scoreB)
                if let a = set.tiebreakA, let b = set.tiebreakB { text += " (\(pair(a, b)))" }
                return text
            }
            return sets.joined(separator: ", ") + (match.retiredSide != nil ? " (retired)" : "")
        case .points, .penalties:
            guard let a = result.scoreA, let b = result.scoreB else { return "" }
            return pair(a, b)
        case .fight:
            guard let fight = match.fight else { return "" }
            if case .draw = result.outcome { return "Draw" }
            if let round = fight.endRound, fight.method != .points { return "\(fight.method.displayName), round \(round)" }
            return fight.method.displayName
        case .time:
            let mySide = match.side(of: me) ?? .a
            let distance = match.distanceMeters.map { TimeText.distance($0) + ": " } ?? ""
            return distance + "\(TimeText.text(for: match.participants(on: mySide).first)) – "
                + "\(TimeText.text(for: match.participants(on: mySide.opponent).first))"
        case .winLoss:
            return match.scoreText(for: me)
        case .placement:
            return ""
        }
    }

    /// "1. Max Keller, 2. You, DNF Tom Berger"; with times for running.
    private static func raceResult(_ match: Match, me: Player) -> String {
        guard match.isValidRace else { return "" }
        return match.raceOrder.map { participant in
            let place = match.racePlace(of: participant).map { "\($0). " } ?? "DNF "
            let time = match.scoringType == .time && !participant.dnf ? " \(TimeText.text(for: participant))" : ""
            return place + name(participant, me: me) + time
        }.joined(separator: ", ")
    }

    /// "You", "Max Keller & Lukas Huber", "Draw"; empty without a valid result.
    static func winnerText(_ match: Match, me: Player) -> String {
        if match.mode == .race {
            guard match.isValidRace else { return "" }
            let firsts = match.raceOrder.filter { match.racePlace(of: $0) == 1 }
            return firsts.count == 1 ? name(firsts[0], me: me) : "Draw"
        }
        guard let result = match.result else { return "" }
        switch result.outcome {
        case .draw: return "Draw"
        case .win(let side): return names(match.participants(on: side), me: me)
        }
    }

    // MARK: - CSV format

    /// Fields with a comma, quote or line break go in quotes; quotes are doubled (RFC 4180).
    nonisolated static func field(_ text: String) -> String {
        guard text.contains(where: { [",", "\"", "\n", "\r"].contains($0) }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    nonisolated private static func line(_ fields: [String]) -> String {
        fields.map(field).joined(separator: ",")
    }
}

/// The CSV for the share sheet, written to a temporary file named `rivalrry-matches.csv`.
struct MatchesCSVFile: Transferable {
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { file in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(CSVExport.fileName)
            try file.text.write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}
