import Foundation

/// O(1)-maintained aggregate counters for BrowseView and StatsView (zero O(N) scans during SwiftUI body evaluation).
struct LibraryCounters: Sendable, Equatable {
    var totalCount: Int = 0
    var reviewedExistingCount: Int = 0
    var videoCount: Int = 0
    var screenshotCount: Int = 0
    var favoriteCount: Int = 0
    var unreviewedAll: Int = 0
    var unreviewedScreenshots: Int = 0
    var unreviewedVideos: Int = 0
    var unreviewedOnThisDay: Int = 0
    var todayYear: Int = 0
    var todayMonth: Int = 0
    var todayDay: Int = 0

    var regularPhotoCount: Int {
        max(0, totalCount - videoCount - screenshotCount)
    }

    func isOnThisDay(_ item: MediaItem) -> Bool {
        item.month == todayMonth && item.day == todayDay && item.year > 0 && item.year < todayYear
    }

    mutating func applyItemStatusChange(
        item: MediaItem,
        wasReviewed: Bool,
        isNowReviewed: Bool,
        wasInTrash: Bool,
        isNowInTrash: Bool
    ) {
        if wasReviewed != isNowReviewed {
            reviewedExistingCount = max(0, reviewedExistingCount + (isNowReviewed ? 1 : -1))
        }

        let wasExcluded = wasReviewed || wasInTrash
        let isNowExcluded = isNowReviewed || isNowInTrash
        guard wasExcluded != isNowExcluded else { return }

        let delta = isNowExcluded ? -1 : 1
        unreviewedAll = max(0, unreviewedAll + delta)
        if item.isScreenshot {
            unreviewedScreenshots = max(0, unreviewedScreenshots + delta)
        }
        if item.isVideo {
            unreviewedVideos = max(0, unreviewedVideos + delta)
        }
        if isOnThisDay(item) {
            unreviewedOnThisDay = max(0, unreviewedOnThisDay + delta)
        }
    }

    mutating func applyFavoriteChange(wasFavorite: Bool, isNowFavorite: Bool) {
        guard wasFavorite != isNowFavorite else { return }
        favoriteCount = max(0, favoriteCount + (isNowFavorite ? 1 : -1))
    }
}

/// Pre-indexed snapshot constructed off the main thread in a single O(N) pass.
struct LibrarySnapshot: Sendable {
    let items: [MediaItem]
    let itemByID: [String: MediaItem]
    let indexByID: [String: Int]
    let monthBuckets: [MonthBucket]
    let monthIndexByInt: [Int: Int]
    let counters: LibraryCounters

    static func build(
        items: [MediaItem],
        reviewedIDs: Set<String>,
        pendingTrashSet: Set<String>,
        monthByteCache: [String: Int64],
        now: Date = .now
    ) -> LibrarySnapshot {
        let count = items.count
        var itemByID: [String: MediaItem] = [:]
        itemByID.reserveCapacity(count)

        var indexByID: [String: Int] = [:]
        indexByID.reserveCapacity(count)

        let today = MediaItem.fastLocalYMD(from: now)
        var counters = LibraryCounters(
            totalCount: count,
            todayYear: today.year,
            todayMonth: today.month,
            todayDay: today.day
        )

        // Group months by packed Int (year * 100 + month) — zero String(format:) allocations in the O(N) loop!
        struct MonthAccum {
            let year: Int
            let month: Int
            var reviewed: Int = 0
            var itemIDs: [String] = []
        }

        var monthGroups: [Int: MonthAccum] = [:]
        monthGroups.reserveCapacity(min(240, max(16, count / 100)))

        for idx in 0..<count {
            let item = items[idx]
            let id = item.id
            itemByID[id] = item
            indexByID[id] = idx

            let isReviewed = reviewedIDs.contains(id)
            let isInTrash = pendingTrashSet.contains(id)
            let isExcluded = isReviewed || isInTrash

            if isReviewed { counters.reviewedExistingCount += 1 }
            if item.isVideo { counters.videoCount += 1 }
            if item.isScreenshot { counters.screenshotCount += 1 }
            if item.isFavorite { counters.favoriteCount += 1 }

            if !isExcluded {
                counters.unreviewedAll += 1
                if item.isScreenshot { counters.unreviewedScreenshots += 1 }
                if item.isVideo { counters.unreviewedVideos += 1 }
                if counters.isOnThisDay(item) { counters.unreviewedOnThisDay += 1 }
            }

            let ym = item.yearMonthInt
            if monthGroups[ym] == nil {
                monthGroups[ym] = MonthAccum(year: item.year, month: item.month, reviewed: 0, itemIDs: [])
            }
            monthGroups[ym]?.itemIDs.append(id)
            if isReviewed {
                monthGroups[ym]?.reviewed += 1
            }
        }

        let sortedKeys = monthGroups.keys.sorted(by: >)
        var buckets: [MonthBucket] = []
        buckets.reserveCapacity(sortedKeys.count)
        var monthIndexByInt: [Int: Int] = [:]
        monthIndexByInt.reserveCapacity(sortedKeys.count)

        for key in sortedKeys {
            guard let acc = monthGroups[key] else { continue }
            var bucket = MonthBucket(
                year: acc.year,
                month: acc.month,
                totalCount: acc.itemIDs.count,
                reviewedCount: acc.reviewed,
                itemIDs: acc.itemIDs,
                cachedBytes: nil
            )
            bucket.cachedBytes = monthByteCache[bucket.id]
            monthIndexByInt[key] = buckets.count
            buckets.append(bucket)
        }

        return LibrarySnapshot(
            items: items,
            itemByID: itemByID,
            indexByID: indexByID,
            monthBuckets: buckets,
            monthIndexByInt: monthIndexByInt,
            counters: counters
        )
    }
}
