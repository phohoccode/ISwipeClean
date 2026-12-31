import Foundation

enum SwipeAction: String, Codable, Sendable {
    case trash
    case keep
    case favorite
}

struct SwipeDecision: Identifiable, Sendable {
    let id: UUID
    let item: MediaItem
    let action: SwipeAction
    let previousWasFavorite: Bool
    let previousWasReviewed: Bool
    let previousWasInTrash: Bool
    let timestamp: Date

    init(
        id: UUID = UUID(),
        item: MediaItem,
        action: SwipeAction,
        previousWasFavorite: Bool,
        previousWasReviewed: Bool,
        previousWasInTrash: Bool,
        timestamp: Date = .now
    ) {
        self.id = id
        self.item = item
        self.action = action
        self.previousWasFavorite = previousWasFavorite
        self.previousWasReviewed = previousWasReviewed
        self.previousWasInTrash = previousWasInTrash
        self.timestamp = timestamp
    }
}

struct MonthBucket: Identifiable, Hashable, Sendable {
    let year: Int
    let month: Int
    let totalCount: Int
    let reviewedCount: Int
    let itemIDs: [String]
    var cachedBytes: Int64?

    var id: String {
        String(format: "%04d-%02d", year, month)
    }

    var progress: Double {
        guard totalCount > 0 else { return 0 }
        return min(1, Double(reviewedCount) / Double(totalCount))
    }

    var reviewedPercent: Int {
        Int((progress * 100).rounded())
    }

    var isCompleted: Bool {
        totalCount > 0 && reviewedCount >= totalCount
    }
}
