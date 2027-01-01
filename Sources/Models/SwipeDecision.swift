import Foundation

enum CompareResolution: Sendable {
    case keepFirstTrashSecond
    case keepSecondTrashFirst
    case keepBoth
    case trashBoth
}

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
    let id: String
    let yearMonthInt: Int
    let year: Int
    let month: Int
    var totalCount: Int
    var reviewedCount: Int
    var itemIDs: [String]
    var cachedBytes: Int64?

    init(
        year: Int,
        month: Int,
        totalCount: Int,
        reviewedCount: Int,
        itemIDs: [String],
        cachedBytes: Int64?
    ) {
        self.year = year
        self.month = month
        self.yearMonthInt = (year > 0 && month > 0) ? (year * 100 + month) : 0
        self.id = (year > 0 && month > 0)
            ? String(format: "%04d-%02d", year, month)
            : "0000-00"
        self.totalCount = totalCount
        self.reviewedCount = reviewedCount
        self.itemIDs = itemIDs
        self.cachedBytes = cachedBytes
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
