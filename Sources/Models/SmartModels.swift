import Foundation

struct AlbumBucket: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let isSmartAlbum: Bool
    let systemImage: String
    let totalCount: Int
    let reviewedCount: Int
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

enum SmartScanKind: String, Sendable, Equatable {
    case similar
    case blurry
}

struct SmartScanProgress: Sendable, Equatable {
    var scanned: Int = 0
    var total: Int = 0
    var isScanning: Bool = false
    var kind: SmartScanKind? = nil

    var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, Double(scanned) / Double(total))
    }
}
