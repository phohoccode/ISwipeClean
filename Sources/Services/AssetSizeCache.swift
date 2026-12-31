import Foundation
import Photos
import UniformTypeIdentifiers

actor AssetSizeCache {
    static let shared = AssetSizeCache()

    private var memoryCache: [String: AssetFileInfo] = [:]
    private let cacheURL: URL
    private var isDirty = false
    private var pendingPersistTask: Task<Void, Never>?

    init(fileManager: FileManager = .default) {
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let folder = caches.appendingPathComponent("ISwipeClean", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        self.cacheURL = folder.appendingPathComponent("asset_sizes.json", isDirectory: false)
        self.memoryCache = Self.loadFromDisk(url: self.cacheURL)
    }

    private static func loadFromDisk(url: URL) -> [String: AssetFileInfo] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: AssetFileInfo].self, from: data) else {
            return [:]
        }
        return decoded
    }

    func cachedInfo(for assetID: String) -> AssetFileInfo? {
        memoryCache[assetID]
    }

    func cachedSize(for assetID: String) -> Int64? {
        memoryCache[assetID]?.byteSize
    }

    func info(for assetID: String) -> AssetFileInfo {
        if let cached = memoryCache[assetID] {
            return cached
        }
        let computed = Self.computeInfoSync(for: assetID)
        memoryCache[assetID] = computed
        schedulePersist()
        return computed
    }

    func batchSizes(for assetIDs: [String]) async -> [String: Int64] {
        var result: [String: Int64] = [:]
        result.reserveCapacity(assetIDs.count)

        var missing: [String] = []
        for id in assetIDs {
            if let cached = memoryCache[id] {
                result[id] = cached.byteSize
            } else {
                missing.append(id)
            }
        }

        guard !missing.isEmpty else { return result }

        // Process in chunks so we stay cooperative with task cancellation
        let chunkSize = 80
        var start = 0
        while start < missing.count {
            if Task.isCancelled { break }
            let end = min(start + chunkSize, missing.count)
            let chunk = Array(missing[start..<end])
            let computedChunk = Self.computeBatchSync(for: chunk)
            for (id, info) in computedChunk {
                memoryCache[id] = info
                result[id] = info.byteSize
            }
            start = end
            await Task.yield()
        }

        if !missing.isEmpty {
            schedulePersist()
        }
        return result
    }

    func totalBytes(for assetIDs: [String]) async -> Int64 {
        let map = await batchSizes(for: assetIDs)
        return assetIDs.reduce(Int64(0)) { $0 + (map[$1] ?? 0) }
    }

    func markInCloud(for assetID: String, isInCloud: Bool) {
        if let existing = memoryCache[assetID] {
            let locallyAvailable = !isInCloud
            if existing.isLocallyAvailable != locallyAvailable {
                memoryCache[assetID] = AssetFileInfo(
                    byteSize: existing.byteSize,
                    isLocallyAvailable: locallyAvailable,
                    formatLabel: existing.formatLabel
                )
                schedulePersist()
            }
        }
    }

    func prune(validIDs: Set<String>) {
        let before = memoryCache.count
        memoryCache = memoryCache.filter { validIDs.contains($0.key) }
        if memoryCache.count != before {
            schedulePersist()
        }
    }

    private func schedulePersist() {
        isDirty = true
        guard pendingPersistTask == nil else { return }
        pendingPersistTask = Task {
            try? await Task.sleep(for: .seconds(2))
            self.persistNow()
        }
    }

    private func persistNow() {
        pendingPersistTask = nil
        guard isDirty else { return }
        isDirty = false
        guard let data = try? JSONEncoder().encode(memoryCache) else { return }
        try? data.write(to: cacheURL, options: [.atomic])
    }

    private static func computeInfoSync(for assetID: String) -> AssetFileInfo {
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = fetchResult.firstObject else {
            return .unknown
        }
        return extractInfo(from: asset)
    }

    private static func computeBatchSync(for assetIDs: [String]) -> [String: AssetFileInfo] {
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
        var map: [String: AssetFileInfo] = [:]
        map.reserveCapacity(fetchResult.count)
        fetchResult.enumerateObjects { asset, _, _ in
            map[asset.localIdentifier] = extractInfo(from: asset)
        }
        return map
    }

    private static func extractInfo(from asset: PHAsset) -> AssetFileInfo {
        let resources = PHAssetResource.assetResources(for: asset)
        let primaryResource: PHAssetResource?
        if asset.mediaType == .video {
            primaryResource = resources.first(where: { $0.type == .fullSizeVideo })
                ?? resources.first(where: { $0.type == .video })
                ?? resources.first
        } else {
            primaryResource = resources.first(where: { $0.type == .fullSizePhoto })
                ?? resources.first(where: { $0.type == .photo })
                ?? resources.first
        }

        // Sum primary media resources (e.g., photo + paired live video) for realistic storage impact
        var totalSize: Int64 = 0
        for resource in resources {
            if resource.type == .adjustmentData || resource.type == .adjustmentBasePhoto || resource.type == .adjustmentBaseVideo {
                continue
            }
            if let number = resource.value(forKey: "fileSize") as? NSNumber {
                totalSize += number.int64Value
            }
        }
        if totalSize == 0, let primary = primaryResource, let number = primary.value(forKey: "fileSize") as? NSNumber {
            totalSize = number.int64Value
        }

        let format = formatLabel(from: primaryResource, mediaType: asset.mediaType)
        return AssetFileInfo(
            byteSize: totalSize,
            isLocallyAvailable: true,
            formatLabel: format
        )
    }

    private static func formatLabel(from resource: PHAssetResource?, mediaType: PHAssetMediaType) -> String {
        if let uti = resource?.uniformTypeIdentifier {
            if let ext = UTType(uti)?.preferredFilenameExtension?.uppercased() {
                switch ext {
                case "JPG", "JPEG": return "JPEG"
                case "HEIC", "HEIF": return "HEIC"
                case "PNG": return "PNG"
                case "GIF": return "GIF"
                case "DNG", "RAW", "CR2", "NEF", "ARW": return "RAW"
                case "MOV": return "MOV"
                case "MP4", "M4V": return "MP4"
                default: return ext
                }
            }
        }
        return mediaType == .video ? "VIDEO" : "PHOTO"
    }
}
