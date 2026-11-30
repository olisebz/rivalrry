import Foundation

/// What the home screen widget shows (Phase 5): you against your biggest rival. The app writes it into
/// the App Group after every change; the widget only reads it (no SwiftData in the widget).
/// Foundation only, so the widget extension can compile this file too.
nonisolated struct RivalSnapshot: Codable, Equatable, Sendable {
    struct LastMatch: Codable, Equatable, Sendable {
        let sportName: String
        let symbolName: String
        /// From your point of view: "2 – 1", "KO", "2nd of 4".
        let scoreText: String
        /// "win", "loss", "draw".
        let outcome: String
        let date: Date
    }

    struct TopSport: Codable, Equatable, Sendable {
        let name: String
        let symbolName: String
        let wins: Int
        let losses: Int
    }

    let friendID: UUID
    /// "Max"
    let name: String
    /// "MK"
    let initials: String
    let colorHex: String
    /// Default record (1v1 & Race), like the S1 card.
    let wins: Int
    let losses: Int
    let draws: Int
    let lastMatch: LastMatch?
    /// The sport you played most against them.
    let topSport: TopSport?

    /// "12 – 8"; draws only when there are any: "12 – 8 – 1" (like the S1 card).
    var recordText: String { draws > 0 ? "\(wins) – \(losses) – \(draws)" : "\(wins) – \(losses)" }

    /// You lead, they lead or tied: decides the record colors (design.md §2.3).
    var leader: Int { wins > losses ? 1 : wins < losses ? -1 : 0 }
}

/// Reads and writes the snapshot in the App Group container. Without the App Group (device builds
/// before Phase 3b) there is no container: writing does nothing, reading returns `nil`.
nonisolated enum RivalSnapshotStore {
    static let appGroup = "group.com.oliverzengerpersonalteam.rivalrry"
    static let fileName = "rival-snapshot.json"

    static var defaultURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent(fileName)
    }

    /// `nil` = no rival yet (the file is removed).
    static func write(_ snapshot: RivalSnapshot?, to url: URL? = defaultURL) throws {
        guard let url else { return }
        guard let snapshot else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(snapshot).write(to: url, options: .atomic)
    }

    static func read(from url: URL? = defaultURL) -> RivalSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(RivalSnapshot.self, from: data)
    }
}

/// Tapping the widget opens S2 of that friend: `rivalrry://friend/<id>`.
nonisolated enum FriendLink {
    static func url(for friendID: UUID) -> URL {
        URL(string: "rivalrry://friend/\(friendID.uuidString)")!
    }

    static func friendID(from url: URL) -> UUID? {
        guard url.scheme?.lowercased() == "rivalrry", url.host?.lowercased() == "friend" else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }
}
