import Foundation
import Photos
import UniformTypeIdentifiers

/// SQLite + WAL backed file-size & format cache with:
/// - Cache invalidation keyed by (assetID, modificationDate, schemaVersion)
/// - Bounded in-memory LRU cache (flat RAM even at 100k+ assets)
/// - Serialized XPC concurrency limiter (max 2 concurrent PhotoKit batch fetches)
/// - Safe one-time migration from legacy asset_sizes.json
actor AssetSizeCache {
    static let shared = AssetSizeCache()
    static let currentSchemaVersion: Int = 2

    private let database: SQLiteDatabase
    private let legacyJSONURL: URL
    private let fileManager: FileManager

    private var memoryCache: [String: CachedAssetSizeRecord] = [:]
    private var memoryAccessOrder: [String] = []
    private let maxMemoryEntries: Int = 15_000

    private var didBootstrap = false
    private var activeBatchWorkers: Int = 0
    private let maxConcurrentBatchWorkers: Int = 2
    private var batchWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        database: SQLiteDatabase = .shared,
        legacyJSONURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.database = database
        self.fileManager = fileManager
        if let legacyJSONURL {
            self.legacyJSONURL = legacyJSONURL
        } else {
            let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            let folder = caches.appendingPathComponent("ISwipeClean", isDirectory: true)
            try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            self.legacyJSONURL = folder.appendingPathComponent("asset_sizes.json", isDirectory: false)
        }
    }

    // MARK: - Bootstrap & Safe Legacy Migration

    func ensureMigratedIfNeeded() async {
        guard !didBootstrap else { return }
        didBootstrap = true

        guard fileManager.fileExists(atPath: legacyJSONURL.path),
              let data = try? Data(contentsOf: legacyJSONURL),
              let decoded = try? JSONDecoder().decode([String: AssetFileInfo].self, from: data),
              !decoded.isEmpty else {
            return
        }

        // Migrate legacy entries with modificationTimestamp = 0 (will seamlessly validate or re-fetch if edited)
        let records = decoded.map { (id, info) in
            CachedAssetSizeRecord(
                assetID: id,
                modificationTimestamp: 0,
                schemaVersion: Self.currentSchemaVersion,
                info: info
            )
        }
        let ok = await database.upsertAssetSizes(records)
        if ok {
            let backupURL = legacyJSONURL.appendingPathExtension("migrated.bak")
            if fileManager.fileExists(atPath: backupURL.path) {
                try? fileManager.removeItem(at: backupURL)
            }
            try? fileManager.moveItem(atPath: legacyJSONURL.path, toPath: backupURL.path)
        }
    }

    // MARK: - Cache Validation Helpers

    private func isRecordValid(
        _ record: CachedAssetSizeRecord,
        expectedModTimestamp: Double?
    ) -> Bool {
        guard record.schemaVersion == Self.currentSchemaVersion else { return false }
        if let expected = expectedModTimestamp, expected > 0 {
            // Legacy migrated records (modTs == 0) stay usable until edited, or invalidate if exact modTs differs
            if record.modificationTimestamp > 0 && abs(record.modificationTimestamp - expected) > 0.5 {
                return false
            }
        }
        return true
    }

    private func storeInMemory(_ record: CachedAssetSizeRecord) {
        if memoryCache[record.assetID] == nil {
            memoryAccessOrder.append(record.assetID)
        }
        memoryCache[record.assetID] = record
        if memoryCache.count > maxMemoryEntries {
            let overflow = memoryCache.count - (maxMemoryEntries * 4 / 5)
            let removeCount = min(overflow, memoryAccessOrder.count)
            for i in 0..<removeCount {
                memoryCache.removeValue(forKey: memoryAccessOrder[i])
            }
            memoryAccessOrder.removeFirst(removeCount)
        }
    }

    // MARK: - Public API

    func cachedInfo(for assetID: String, modificationTimestamp: Double? = nil) -> AssetFileInfo? {
        guard let record = memoryCache[assetID],
              isRecordValid(record, expectedModTimestamp: modificationTimestamp) else {
            return nil
        }
        return record.info
    }

    /// Direct cache insertion (used by unit tests & external pre-population).
    func putCachedRecord(_ record: CachedAssetSizeRecord) async {
        storeInMemory(record)
        _ = await database.upsertAssetSizes([record])
    }

    /// Lookup purely from cache (memory -> SQLite) without hitting PhotoKit. Useful for instant sorting & testing.
    func lookupCachedRecords(
        for assetIDs: [String],
        modTimestamps: [String: Double] = [:]
    ) async -> [String: AssetFileInfo] {
        await ensureMigratedIfNeeded()
        var result: [String: AssetFileInfo] = [:]
        var missingFromMemory: [String] = []

        for id in assetIDs {
            let expectedMod = modTimestamps[id]
            if let mem = memoryCache[id], isRecordValid(mem, expectedModTimestamp: expectedMod) {
                result[id] = mem.info
            } else {
                missingFromMemory.append(id)
            }
        }

        if !missingFromMemory.isEmpty {
            let diskMap = await database.fetchAssetSizes(
                for: missingFromMemory,
                schemaVersion: Self.currentSchemaVersion
            )
            for (id, record) in diskMap {
                if isRecordValid(record, expectedModTimestamp: modTimestamps[id]) {
                    storeInMemory(record)
                    result[id] = record.info
                }
            }
        }

        return result
    }

    func info(for assetID: String, modificationTimestamp: Double? = nil) async -> AssetFileInfo {
        await ensureMigratedIfNeeded()

        if let mem = memoryCache[assetID], isRecordValid(mem, expectedModTimestamp: modificationTimestamp) {
            return mem.info
        }

        let disk = await database.fetchAssetSizes(for: [assetID], schemaVersion: Self.currentSchemaVersion)
        if let rec = disk[assetID], isRecordValid(rec, expectedModTimestamp: modificationTimestamp) {
            storeInMemory(rec)
            return rec.info
        }

        let computed = await Task.detached(priority: .userInitiated) {
            Self.computeRecordSync(for: assetID)
        }.value

        storeInMemory(computed)
        _ = await database.upsertAssetSizes([computed])
        return computed.info
    }

    func batchInfo(
        for assetIDs: [String],
        modTimestamps: [String: Double] = [:],
        priority: TaskPriority = .utility
    ) async -> [String: AssetFileInfo] {
        await ensureMigratedIfNeeded()

        var result = await lookupCachedRecords(for: assetIDs, modTimestamps: modTimestamps)
        let missing = assetIDs.filter { result[$0] == nil }
        guard !missing.isEmpty else { return result }

        await acquireBatchSlot()
        defer { releaseBatchSlot() }

        let chunkSize = 80
        var start = 0
        var newlyComputed: [CachedAssetSizeRecord] = []

        while start < missing.count {
            if Task.isCancelled { break }
            let end = min(start + chunkSize, missing.count)
            let chunk = Array(missing[start..<end])
            let computedChunk = await Task.detached(priority: priority) {
                Self.computeBatchRecordsSync(for: chunk)
            }.value

            for rec in computedChunk {
                storeInMemory(rec)
                result[rec.assetID] = rec.info
                newlyComputed.append(rec)
            }

            if newlyComputed.count >= 240 {
                _ = await database.upsertAssetSizes(newlyComputed)
                newlyComputed.removeAll(keepingCapacity: true)
            }
            start = end
        }

        if !newlyComputed.isEmpty {
            _ = await database.upsertAssetSizes(newlyComputed)
        }
        return result
    }

    func batchSizes(
        for assetIDs: [String],
        modTimestamps: [String: Double] = [:],
        priority: TaskPriority = .utility
    ) async -> [String: Int64] {
        let infos = await batchInfo(for: assetIDs, modTimestamps: modTimestamps, priority: priority)
        var map: [String: Int64] = [:]
        map.reserveCapacity(infos.count)
        for (id, info) in infos {
            map[id] = info.byteSize
        }
        return map
    }

    func totalBytes(for assetIDs: [String], modTimestamps: [String: Double] = [:]) async -> Int64 {
        let map = await batchSizes(for: assetIDs, modTimestamps: modTimestamps, priority: .background)
        return assetIDs.reduce(Int64(0)) { $0 + (map[$1] ?? 0) }
    }

    func markInCloud(for assetID: String, isInCloud: Bool) async {
        await ensureMigratedIfNeeded()
        let locallyAvailable = !isInCloud

        var target = memoryCache[assetID]
        if target == nil {
            let disk = await database.fetchAssetSizes(for: [assetID], schemaVersion: Self.currentSchemaVersion)
            target = disk[assetID]
        }

        if let existing = target, existing.info.isLocallyAvailable != locallyAvailable {
            let updated = CachedAssetSizeRecord(
                assetID: existing.assetID,
                modificationTimestamp: existing.modificationTimestamp,
                schemaVersion: existing.schemaVersion,
                info: AssetFileInfo(
                    byteSize: existing.info.byteSize,
                    isLocallyAvailable: locallyAvailable,
                    formatLabel: existing.info.formatLabel
                )
            )
            storeInMemory(updated)
            _ = await database.upsertAssetSizes([updated])
        }
    }

    func invalidate(assetIDs: [String]) {
        for id in assetIDs {
            memoryCache.removeValue(forKey: id)
        }
    }

    func prune(validIDs: Set<String>) async {
        memoryCache = memoryCache.filter { validIDs.contains($0.key) }
        memoryAccessOrder = memoryAccessOrder.filter { memoryCache[$0] != nil }
        _ = await database.pruneAssetSizes(validIDs: validIDs)
    }

    // MARK: - Concurrency Limiter (Prevent XPC Saturation)

    private func acquireBatchSlot() async {
        if activeBatchWorkers < maxConcurrentBatchWorkers {
            activeBatchWorkers += 1
            return
        }
        await withCheckedContinuation { continuation in
            batchWaiters.append(continuation)
        }
    }

    private func releaseBatchSlot() {
        if !batchWaiters.isEmpty {
            let next = batchWaiters.removeFirst()
            next.resume()
        } else {
            activeBatchWorkers = max(0, activeBatchWorkers - 1)
        }
    }

    // MARK: - Nonisolated PhotoKit Resource Extraction

    private nonisolated static func computeRecordSync(for assetID: String) -> CachedAssetSizeRecord {
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
        guard let asset = fetchResult.firstObject else {
            return CachedAssetSizeRecord(
                assetID: assetID,
                modificationTimestamp: 0,
                schemaVersion: currentSchemaVersion,
                info: .unknown
            )
        }
        return extractRecord(from: asset)
    }

    private nonisolated static func computeBatchRecordsSync(for assetIDs: [String]) -> [CachedAssetSizeRecord] {
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
        var records: [CachedAssetSizeRecord] = []
        records.reserveCapacity(fetchResult.count)
        fetchResult.enumerateObjects { asset, _, _ in
            records.append(extractRecord(from: asset))
        }
        return records
    }

    private nonisolated static func extractRecord(from asset: PHAsset) -> CachedAssetSizeRecord {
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
        let modTs = asset.modificationDate?.timeIntervalSince1970 ?? 0
        return CachedAssetSizeRecord(
            assetID: asset.localIdentifier,
            modificationTimestamp: modTs,
            schemaVersion: currentSchemaVersion,
            info: AssetFileInfo(
                byteSize: totalSize,
                isLocallyAvailable: true,
                formatLabel: format
            )
        )
    }

    private nonisolated static func formatLabel(from resource: PHAssetResource?, mediaType: PHAssetMediaType) -> String {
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
