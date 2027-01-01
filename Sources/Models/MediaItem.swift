import Darwin
import Foundation
import Photos

enum MediaKind: String, Codable, Sendable {
    case image
    case video
    case audio
    case unknown
}

struct AssetFileInfo: Codable, Sendable, Equatable {
    let byteSize: Int64
    let isLocallyAvailable: Bool
    let formatLabel: String

    static let unknown = AssetFileInfo(byteSize: 0, isLocallyAvailable: true, formatLabel: "")
}

struct MediaItem: Identifiable, Hashable, Sendable {
    let id: String
    let creationDate: Date?
    let modificationDate: Date?
    let mediaKind: MediaKind
    let duration: TimeInterval
    let pixelWidth: Int
    let pixelHeight: Int
    var isFavorite: Bool
    let isScreenshot: Bool
    let isLivePhoto: Bool
    let isBurst: Bool
    let year: Int
    let month: Int
    let day: Int
    let yearMonthInt: Int

    init(
        id: String,
        creationDate: Date?,
        modificationDate: Date? = nil,
        mediaKind: MediaKind,
        duration: TimeInterval,
        pixelWidth: Int,
        pixelHeight: Int,
        isFavorite: Bool,
        isScreenshot: Bool,
        isLivePhoto: Bool,
        isBurst: Bool,
        year: Int,
        month: Int,
        day: Int
    ) {
        self.id = id
        self.creationDate = creationDate
        self.modificationDate = modificationDate
        self.mediaKind = mediaKind
        self.duration = duration
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.isFavorite = isFavorite
        self.isScreenshot = isScreenshot
        self.isLivePhoto = isLivePhoto
        self.isBurst = isBurst
        self.year = year
        self.month = month
        self.day = day
        self.yearMonthInt = (year > 0 && month > 0) ? (year * 100 + month) : 0
    }

    var isVideo: Bool { mediaKind == .video }

    var modificationTimestamp: Double {
        modificationDate?.timeIntervalSince1970 ?? 0
    }

    var yearMonthKey: String {
        guard year > 0, month > 0 else { return "0000-00" }
        return String(format: "%04d-%02d", year, month)
    }

    /// Instant heuristic size estimate (used for zero-wait sorting of uncached videos).
    var estimatedVideoBytes: Int64 {
        guard isVideo else { return 0 }
        let pixels = max(1, Int64(pixelWidth) * Int64(pixelHeight))
        // Rough H.265/H.264 average bytes/sec scaled by resolution (4K ~ 5.5 MB/s, 1080p ~ 1.8 MB/s)
        let bytesPerSecond: Double
        if pixels >= 3840 * 2160 {
            bytesPerSecond = 5_500_000
        } else if pixels >= 1920 * 1080 {
            bytesPerSecond = 1_800_000
        } else if pixels >= 1280 * 720 {
            bytesPerSecond = 900_000
        } else {
            bytesPerSecond = 450_000
        }
        return Int64(max(1.0, duration) * bytesPerSecond)
    }

    var formattedDuration: String {
        guard duration > 0 else { return "0:00" }
        let totalSeconds = Int(duration.rounded())
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    var videoResolutionTag: String? {
        guard isVideo else { return nil }
        let maxSide = max(pixelWidth, pixelHeight)
        if maxSide >= 3840 { return "4K" }
        if maxSide >= 1920 { return "1080p" }
        if maxSide >= 1280 { return "720p" }
        return nil
    }

    func daysOld(relativeTo now: Date = .now) -> Int {
        guard let creationDate else { return 0 }
        return max(0, Int(now.timeIntervalSince(creationDate) / 86_400))
    }

    /// ~10x faster than Calendar.dateComponents when extracting 50,000-100,000 photo timestamps.
    static func fastLocalYMD(from date: Date?) -> (year: Int, month: Int, day: Int) {
        guard let date else { return (0, 0, 0) }
        var rawTime = time_t(date.timeIntervalSince1970)
        var tmStruct = tm()
        guard localtime_r(&rawTime, &tmStruct) != nil else {
            return (0, 0, 0)
        }
        return (Int(tmStruct.tm_year) + 1900, Int(tmStruct.tm_mon) + 1, Int(tmStruct.tm_mday))
    }

    static func from(asset: PHAsset) -> MediaItem {
        let kind: MediaKind
        switch asset.mediaType {
        case .image: kind = .image
        case .video: kind = .video
        case .audio: kind = .audio
        default: kind = .unknown
        }

        let ymd = fastLocalYMD(from: asset.creationDate)
        let subtypes = asset.mediaSubtypes
        return MediaItem(
            id: asset.localIdentifier,
            creationDate: asset.creationDate,
            modificationDate: asset.modificationDate,
            mediaKind: kind,
            duration: asset.duration,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            isFavorite: asset.isFavorite,
            isScreenshot: subtypes.contains(.photoScreenshot),
            isLivePhoto: subtypes.contains(.photoLive),
            isBurst: asset.representsBurst,
            year: ymd.year,
            month: ymd.month,
            day: ymd.day
        )
    }
}
