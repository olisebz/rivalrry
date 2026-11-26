import Foundation
import SwiftData

enum Side: String, Codable, CaseIterable {
    case a, b

    var opponent: Side { self == .a ? .b : .a }
}

/// Why a local match stays "Local only" after linking (plan.md §6.3).
enum LocalOnlyReason: String, Codable {
    /// The friend rejected the import: still counts for you, not in shared stats.
    case rejectedImport
    /// The friend imported their copy of your matches: kept, but doesn't count (no double counting).
    case duplicate
}

enum MatchStatus: String, Codable, CaseIterable {
    /// Entered locally, counts immediately. From Phase 3 only matches with local players
    /// (friends without the app) stay `local`.
    case local
    /// Online match waiting for the opponents (plan.md §6.1). Doesn't count.
    case pending
    case confirmed
    /// An opponent rejected the current version. Doesn't count.
    case rejected
}

/// One entered game, race or fight.
/// Winner and Elo are never stored; they are computed from this data (plan.md §5).
@Model
final class Match {
    var id: UUID = UUID()
    var sportType: SportType = SportType.badminton
    var customSport: CustomSport?
    var mode: MatchMode = MatchMode.oneVsOne
    var date: Date = Date()
    var bestOf: Int?
    var note: String?
    var location: String?
    @Attribute(.externalStorage) var photo: Data?
    var status: MatchStatus = MatchStatus.local
    var createdBy: Player?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var version: Int = 1
    var isImported: Bool = false

    // MARK: Online (Phase 3)
    /// Created or changed here and not uploaded yet (your own online matches only).
    var needsUpload: Bool = false
    /// Users who confirmed the current version.
    var confirmedUserIDs: [String] = []
    /// The opponent who rejected the current version, with their reason.
    var rejectedByUserID: String?
    var rejectionReason: String?
    /// Last "Remind" (your own matches).
    var remindedAt: Date?
    /// A change to this confirmed match waiting for the opponents (`PendingChange`, JSON).
    var pendingChangeData: Data?
    /// An open "Request deletion" (`DeletionRequest`, JSON).
    var deletionRequestData: Data?
    /// "Local only" after linking (plan.md §6.3).
    var localOnly: LocalOnlyReason?
    /// A confirmed match between friends without you (Phase 4). Only counts in Rankings, not in your
    /// record, stats or lists.
    var rankingOnly: Bool = false

    @Relationship(deleteRule: .cascade, inverse: \MatchParticipant.match)
    var participants: [MatchParticipant] = []
    @Relationship(deleteRule: .cascade, inverse: \SetScore.match)
    var sets: [SetScore] = []
    @Relationship(deleteRule: .cascade, inverse: \PenaltyShot.match)
    var penalties: [PenaltyShot] = []
    @Relationship(deleteRule: .cascade, inverse: \FightDetail.match)
    var fight: FightDetail?

    /// Only for `.penalties`: regular shots per side (3, 5 or 10).
    var penaltyShotsPerSide: Int?
    /// Only for `.time` (Running).
    var distanceMeters: Int?
    /// Side that gave up (`"Match not finished"`), counts as a win for the other side.
    var retiredSide: Side?

    init(sportType: SportType, customSport: CustomSport? = nil, mode: MatchMode = .oneVsOne,
         date: Date = Date(), bestOf: Int? = nil, note: String? = nil,
         status: MatchStatus = .local, createdBy: Player? = nil,
         distanceMeters: Int? = nil, retiredSide: Side? = nil) {
        self.sportType = sportType
        self.customSport = customSport
        self.mode = mode
        self.date = date
        self.bestOf = bestOf
        self.note = note
        self.status = status
        self.createdBy = createdBy
        self.distanceMeters = distanceMeters
        self.retiredSide = retiredSide
    }

    // SwiftData to-many relationships are unordered; these restore the entry order.
    var orderedSets: [SetScore] { sets.sorted { $0.index < $1.index } }
    var orderedPenalties: [PenaltyShot] { penalties.sorted { $0.index < $1.index } }
}
