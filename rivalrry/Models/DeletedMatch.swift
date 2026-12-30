import Foundation
import SwiftData

/// One of your own online matches that was deleted on this phone. The sync brings back your matches that are
/// missing here (after reinstalling, on a new phone), but not these: the server can still have them, e.g. for a
/// moment after deleting, or because "Delete Sport" only deletes here.
@Model
final class DeletedMatch {
    var matchID: UUID = UUID()

    init(matchID: UUID) {
        self.matchID = matchID
    }
}
