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

    var isVideo: Bool { mediaKind == .video }

    var yearMonthKey: String {
        guard year > 0, month > 0 else { return "0000-00" }
        return String(format: "%04d-%02d", year, month)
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
        return max(0, Calendar.current.dateComponents([.day], from: creationDate, to: now).day ?? 0)
    }

    static func from(asset: PHAsset, calendar: Calendar = .current) -> MediaItem {
        let kind: MediaKind
        switch asset.mediaType {
        case .image: kind = .image
        case .video: kind = .video
        case .audio: kind = .audio
        default: kind = .unknown
        }

        let comps: DateComponents
        if let date = asset.creationDate {
            comps = calendar.dateComponents([.year, .month, .day], from: date)
        } else {
            comps = DateComponents(year: 0, month: 0, day: 0)
        }

        let subtypes = asset.mediaSubtypes
        return MediaItem(
            id: asset.localIdentifier,
            creationDate: asset.creationDate,
            mediaKind: kind,
            duration: asset.duration,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            isFavorite: asset.isFavorite,
            isScreenshot: subtypes.contains(.photoScreenshot),
            isLivePhoto: subtypes.contains(.photoLive),
            isBurst: asset.representsBurst,
            year: comps.year ?? 0,
            month: comps.month ?? 0,
            day: comps.day ?? 0
        )
    }
}
