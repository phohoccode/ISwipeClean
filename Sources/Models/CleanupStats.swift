import Foundation

struct DailyCleanupLog: Codable, Sendable, Equatable, Identifiable {
    let dayKey: String
    var reviewedCount: Int
    var deletedCount: Int
    var keptCount: Int
    var bytesFreed: Int64

    var id: String { dayKey }
}

struct DailyChartPoint: Identifiable, Sendable, Equatable {
    let id: String
    let date: Date
    let reviewedCount: Int
}

struct CleanupStats: Codable, Sendable, Equatable {
    var totalBytesFreed: Int64 = 0
    var totalDeletedCount: Int = 0
    var totalKeptCount: Int = 0
    var dailyLogs: [String: DailyCleanupLog] = [:]

    static func dayKey(for date: Date = .now, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    mutating func recordReview(kept: Bool, on date: Date = .now) {
        let key = Self.dayKey(for: date)
        var log = dailyLogs[key] ?? DailyCleanupLog(
            dayKey: key,
            reviewedCount: 0,
            deletedCount: 0,
            keptCount: 0,
            bytesFreed: 0
        )
        log.reviewedCount += 1
        if kept {
            log.keptCount += 1
            totalKeptCount += 1
        }
        dailyLogs[key] = log
    }

    mutating func undoReview(wasKept: Bool, on date: Date = .now) {
        let key = Self.dayKey(for: date)
        if var log = dailyLogs[key] {
            log.reviewedCount = max(0, log.reviewedCount - 1)
            if wasKept {
                log.keptCount = max(0, log.keptCount - 1)
            }
            dailyLogs[key] = log
        }
        if wasKept {
            totalKeptCount = max(0, totalKeptCount - 1)
        }
    }

    /// Only called after iOS confirms actual batch deletion in Photos.
    mutating func recordConfirmedDeletion(count: Int, bytesFreed: Int64, on date: Date = .now) {
        guard count > 0 else { return }
        let safeBytes = max(0, bytesFreed)
        totalDeletedCount += count
        totalBytesFreed += safeBytes

        let key = Self.dayKey(for: date)
        var log = dailyLogs[key] ?? DailyCleanupLog(
            dayKey: key,
            reviewedCount: 0,
            deletedCount: 0,
            keptCount: 0,
            bytesFreed: 0
        )
        log.deletedCount += count
        log.bytesFreed += safeBytes
        dailyLogs[key] = log
    }

    func todayReviewedCount(asOf now: Date = .now) -> Int {
        dailyLogs[Self.dayKey(for: now)]?.reviewedCount ?? 0
    }

    func last7Days(asOf now: Date = .now, calendar: Calendar = .current) -> [DailyChartPoint] {
        let startOfToday = calendar.startOfDay(for: now)
        return (0..<7).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: startOfToday) else {
                return nil
            }
            let key = Self.dayKey(for: date, calendar: calendar)
            let count = dailyLogs[key]?.reviewedCount ?? 0
            return DailyChartPoint(id: key, date: date, reviewedCount: count)
        }
    }

    func currentStreak(asOf now: Date = .now, calendar: Calendar = .current) -> Int {
        let startOfToday = calendar.startOfDay(for: now)
        let todayKey = Self.dayKey(for: startOfToday, calendar: calendar)
        let hasToday = (dailyLogs[todayKey]?.reviewedCount ?? 0) > 0

        var streak = 0
        var offset = hasToday ? 0 : 1
        while offset < 3650 {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: startOfToday) else {
                break
            }
            let key = Self.dayKey(for: date, calendar: calendar)
            if (dailyLogs[key]?.reviewedCount ?? 0) > 0 {
                streak += 1
                offset += 1
            } else {
                break
            }
        }
        return streak
    }

    var totalReviewedCount: Int {
        dailyLogs.values.reduce(0) { $0 + $1.reviewedCount }
    }

    func bestDayReviewedCount() -> Int {
        dailyLogs.values.map(\.reviewedCount).max() ?? 0
    }

    func averageLast7Days(asOf now: Date = .now, calendar: Calendar = .current) -> Double {
        let points = last7Days(asOf: now, calendar: calendar)
        guard !points.isEmpty else { return 0 }
        let total = points.reduce(0) { $0 + $1.reviewedCount }
        return Double(total) / Double(points.count)
    }
}
