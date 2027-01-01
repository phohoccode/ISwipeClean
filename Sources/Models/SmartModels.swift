import Foundation

struct AlbumBucket: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let isSmartAlbum: Bool
    let systemImage: String
    let totalCount: Int
    var reviewedCount: Int
    let itemIDs: [String]
    let coverAssetID: String?
    var cachedBytes: Int64?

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

struct MediaQualityScore: Codable, Sendable, Equatable {
    let assetID: String
    let sharpness: Double       // Laplacian edge variance (higher = sharper)
    let brightness: Double      // Mean luminance 0.0...1.0
    let isBlurry: Bool
    let isTooDark: Bool

    var isLowQuality: Bool {
        isBlurry || isTooDark
    }
}

struct SimilarGroup: Identifiable, Hashable, Sendable {
    let id: String
    let itemIDs: [String]
    let bestItemID: String
    let creationDate: Date?
    let sharpnessByID: [String: Double]
    var bytesByID: [String: Int64]

    var count: Int { itemIDs.count }

    var potentialSavingsBytes: Int64 {
        itemIDs.reduce(Int64(0)) { partial, id in
            id == bestItemID ? partial : partial + (bytesByID[id] ?? 0)
        }
    }
}

enum SmartScanKind: String, Codable, Sendable, Equatable {
    case similar
    case blurry
}

enum SmartScanScope: String, CaseIterable, Codable, Sendable, Identifiable {
    case last30Days
    case lastYear
    case allLibrary

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .last30Days: return "smart.scope.30d"
        case .lastYear: return "smart.scope.1y"
        case .allLibrary: return "smart.scope.all"
        }
    }

    func cutoffDate(relativeTo now: Date = .now) -> Date? {
        switch self {
        case .last30Days:
            return now.addingTimeInterval(-30 * 86_400)
        case .lastYear:
            return now.addingTimeInterval(-365 * 86_400)
        case .allLibrary:
            return nil
        }
    }

    func includes(date: Date?, relativeTo now: Date = .now) -> Bool {
        guard let cutoff = cutoffDate(relativeTo: now) else { return true }
        guard let date else { return false }
        return date >= cutoff
    }
}

enum SmartScanPauseReason: String, Codable, Sendable, Equatable {
    case userPaused
    case thermalCritical
}

struct SmartScanProgress: Sendable, Equatable {
    var scanned: Int = 0
    var total: Int = 0
    var isScanning: Bool = false
    var isPaused: Bool = false
    var pauseReason: SmartScanPauseReason? = nil
    var kind: SmartScanKind? = nil
    var scope: SmartScanScope = .lastYear

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, Double(scanned) / Double(total))
    }

    var isActiveOrPaused: Bool {
        isScanning || isPaused
    }
}
