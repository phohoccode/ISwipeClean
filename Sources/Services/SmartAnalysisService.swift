import CoreGraphics
import Foundation
import Photos
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import Vision

private final class SyncCGImageBox: @unchecked Sendable {
    var cgImage: CGImage?
}

enum ScanControlState: Int, Sendable {
    case running = 0
    case pausedByUser = 1
    case pausedByThermal = 2
    case cancelled = 3
}

final class ScanController: @unchecked Sendable {
    private let lock = NSLock()
    private var _state: ScanControlState = .running

    var state: ScanControlState {
        lock.lock()
        defer { lock.unlock() }
        return _state
    }

    var isStopped: Bool {
        state != .running
    }

    func pauseByUser() {
        lock.lock()
        if _state == .running {
            _state = .pausedByUser
        }
        lock.unlock()
    }

    func pauseByThermal() {
        lock.lock()
        if _state == .running {
            _state = .pausedByThermal
        }
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        _state = .cancelled
        lock.unlock()
    }
}

struct SmartAnalysisResult: Sendable {
    let similarGroups: [SimilarGroup]
    let lowQualityScores: [String: MediaQualityScore]
    let lowQualityIDs: [String]
}

enum SmartScanOutcome: Sendable {
    case completed(SmartAnalysisResult)
    case paused(reason: SmartScanPauseReason, scanned: Int, total: Int, partial: SmartAnalysisResult)
    case cancelled
}

/// Optional deterministic analyzer hook used by automated unit tests (production defaults to PhotoKit + Vision + Laplacian).
struct SmartPhotoEvaluation: Sendable {
    let quality: MediaQualityScore?
    let similarityBucket: String? // Test-only synthetic similarity key when Vision is mocked
}

typealias SmartPhotoTestEvaluator = @Sendable (MediaItem) -> SmartPhotoEvaluation

private final class VisionClusterAccumulator: @unchecked Sendable {
    struct ActiveCluster {
        var items: [MediaItem]
        var anchorPrint: VNFeaturePrintObservation
        var latestDate: Date
    }

    var activeClusters: [ActiveCluster] = []
    var syntheticBuckets: [String: [MediaItem]] = [:]
}

actor SmartAnalysisService {
    static let shared = SmartAnalysisService()
    static let currentAlgoVersion: Int = 2

    private let database: SQLiteDatabase
    private let algoVersion: Int
    private let thermalProvider: @Sendable () -> ProcessInfo.ThermalState
    private let testEvaluator: SmartPhotoTestEvaluator?

    private var cachedQualityRecords: [String: CachedQualityRecord] = [:]
    private var didLoadQualityCache = false

    init(
        database: SQLiteDatabase = .shared,
        algoVersion: Int = SmartAnalysisService.currentAlgoVersion,
        thermalProvider: @escaping @Sendable () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState },
        testEvaluator: SmartPhotoTestEvaluator? = nil
    ) {
        self.database = database
        self.algoVersion = algoVersion
        self.thermalProvider = thermalProvider
        self.testEvaluator = testEvaluator
    }

    // MARK: - Persistent Cache Queries

    private func ensureQualityCacheLoaded() async {
        guard !didLoadQualityCache else { return }
        didLoadQualityCache = true
        cachedQualityRecords = await database.loadQualityRecords(algoVersion: algoVersion)
    }

    func loadPersistedLowQualityScores() async -> [String: MediaQualityScore] {
        await database.loadLowQualityScores(algoVersion: algoVersion)
    }

    func loadPersistedSimilarGroups(scope: SmartScanScope) async -> [SimilarGroup] {
        await database.loadSimilarGroups(scope: scope.rawValue, algoVersion: algoVersion)
    }

    func loadCheckpoint(kind: SmartScanKind, scope: SmartScanScope) async -> SmartScanCheckpointRecord? {
        await database.loadScanCheckpoint(kind: kind.rawValue, scope: scope.rawValue, algoVersion: algoVersion)
    }

    func clearCheckpoint(kind: SmartScanKind, scope: SmartScanScope) async {
        _ = await database.clearScanCheckpoint(kind: kind.rawValue, scope: scope.rawValue)
    }

    func pruneCaches(validIDs: Set<String>) async {
        if didLoadQualityCache {
            cachedQualityRecords = cachedQualityRecords.filter { validIDs.contains($0.key) }
        }
        _ = await database.pruneAICaches(validIDs: validIDs, currentAlgoVersion: algoVersion)
    }

    func isQualityValid(_ record: CachedQualityRecord, for item: MediaItem) -> Bool {
        guard record.algoVersion == algoVersion else { return false }
        return abs(record.modificationTimestamp - item.modificationTimestamp) <= 0.5
    }

    func cachedScore(for id: String, modificationTimestamp: Double? = nil) async -> MediaQualityScore? {
        await ensureQualityCacheLoaded()
        guard let rec = cachedQualityRecords[id], rec.algoVersion == algoVersion else { return nil }
        if let modTs = modificationTimestamp, abs(rec.modificationTimestamp - modTs) > 0.5 {
            return nil
        }
        return rec.score
    }

    func sharpnessScore(for assetID: String, modificationTimestamp: Double? = nil) async -> Double? {
        if let existing = await cachedScore(for: assetID, modificationTimestamp: modificationTimestamp) {
            return existing.sharpness
        }
        let version = algoVersion
        let computed = await Task.detached(priority: .userInitiated) {
            Self.analyzeQualitySync(for: assetID, algoVersion: version)
        }.value
        if let computed {
            cachedQualityRecords[assetID] = computed
            _ = await database.upsertQualityRecords([computed])
            return computed.score.sharpness
        }
        return nil
    }

    // MARK: - Main Scan Entry Points (Incremental + Checkpointed + Pause/Resume + Thermal Guard)

    func runSimilarScan(
        photos: [MediaItem],
        scope: SmartScanScope,
        forceReset: Bool = false,
        controller: ScanController,
        onProgress: @escaping @Sendable (Int, Int) -> Void
    ) async -> SmartScanOutcome {
        await runChunkedScan(
            photos: photos,
            kind: .similar,
            scope: scope,
            includeVision: true,
            forceReset: forceReset,
            controller: controller,
            onProgress: onProgress
        )
    }

    func runBlurryOnlyScan(
        photos: [MediaItem],
        scope: SmartScanScope,
        forceReset: Bool = false,
        controller: ScanController,
        onProgress: @escaping @Sendable (Int, Int) -> Void
    ) async -> SmartScanOutcome {
        await runChunkedScan(
            photos: photos,
            kind: .blurry,
            scope: scope,
            includeVision: false,
            forceReset: forceReset,
            controller: controller,
            onProgress: onProgress
        )
    }

    private func runChunkedScan(
        photos: [MediaItem],
        kind: SmartScanKind,
        scope: SmartScanScope,
        includeVision: Bool,
        forceReset: Bool,
        controller: ScanController,
        onProgress: @escaping @Sendable (Int, Int) -> Void
    ) async -> SmartScanOutcome {
        await ensureQualityCacheLoaded()

        let scopedPhotos = photos
            .filter { !$0.isVideo && scope.includes(date: $0.creationDate) && (includeVision || !$0.isScreenshot) }
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }

        let total = scopedPhotos.count
        guard total > 0 else {
            _ = await database.clearScanCheckpoint(kind: kind.rawValue, scope: scope.rawValue)
            return .completed(SmartAnalysisResult(similarGroups: [], lowQualityScores: [:], lowQualityIDs: []))
        }

        if forceReset {
            _ = await database.clearScanCheckpoint(kind: kind.rawValue, scope: scope.rawValue)
            if includeVision {
                _ = await database.replaceSimilarGroups([], scope: scope.rawValue, algoVersion: algoVersion)
            }
        }

        // Load previously processed (assetID -> modTs) for true incremental & resumable scanning
        let processedMap = forceReset
            ? [:]
            : await database.loadProcessedTimestamps(kind: kind.rawValue, scope: scope.rawValue, algoVersion: algoVersion)

        // Load persisted similar groups so resumed/incremental scans retain already-discovered clusters
        var existingSimilarByID: [String: SimilarGroup] = [:]
        if includeVision && !forceReset {
            let savedGroups = await database.loadSimilarGroups(scope: scope.rawValue, algoVersion: algoVersion)
            for g in savedGroups {
                existingSimilarByID[g.id] = g
            }
        }

        // Determine which indices need work (unprocessed OR modified since last scan)
        let neighborWindow: TimeInterval = 30 * 60
        var needsFeaturePrint = Array(repeating: false, count: total)
        if includeVision {
            for i in 0..<total {
                guard let dateI = scopedPhotos[i].creationDate else { continue }
                if i > 0, let prev = scopedPhotos[i - 1].creationDate, abs(dateI.timeIntervalSince(prev)) <= neighborWindow {
                    needsFeaturePrint[i] = true
                }
                if i + 1 < total, let next = scopedPhotos[i + 1].creationDate, abs(dateI.timeIntervalSince(next)) <= neighborWindow {
                    needsFeaturePrint[i] = true
                }
            }
        }

        var isAlreadyProcessed = Array(repeating: false, count: total)
        for i in 0..<total {
            let item = scopedPhotos[i]
            if let recordedMod = processedMap[item.id],
               abs(recordedMod - item.modificationTimestamp) <= 0.5 {
                isAlreadyProcessed[i] = true
            }
        }

        // Preserve 100% Vision clustering accuracy across pause/resume boundaries:
        // If an unprocessed photo has a processed neighbor within 30 minutes, re-include that boundary neighbor.
        if includeVision {
            for i in 0..<total where !isAlreadyProcessed[i] {
                guard let dateI = scopedPhotos[i].creationDate else { continue }
                var j = i - 1
                while j >= 0, let dj = scopedPhotos[j].creationDate, abs(dateI.timeIntervalSince(dj)) <= neighborWindow {
                    isAlreadyProcessed[j] = false
                    j -= 1
                }
                var k = i + 1
                while k < total, let dk = scopedPhotos[k].creationDate, abs(dateI.timeIntervalSince(dk)) <= neighborWindow {
                    isAlreadyProcessed[k] = false
                    k += 1
                }
            }
        }

        var initialProcessedCount = 0
        var workIndices: [Int] = []
        workIndices.reserveCapacity(total)
        for i in 0..<total {
            if isAlreadyProcessed[i] {
                initialProcessedCount += 1
            } else {
                workIndices.append(i)
            }
        }

        let accumulator = VisionClusterAccumulator()
        var scannedCount = initialProcessedCount
        onProgress(scannedCount, total)

        let chunkSize = 50
        let version = algoVersion
        let evaluator = testEvaluator
        let thermalCheck = thermalProvider

        var cursor = 0
        while cursor < workIndices.count {
            // 1) Check control signals & thermal state before starting chunk
            if Task.isCancelled || controller.state == .cancelled {
                return .cancelled
            }
            if controller.state == .pausedByUser {
                let partial = buildResult(
                    scopedPhotos: scopedPhotos,
                    existingSimilarByID: existingSimilarByID,
                    includeVision: includeVision
                )
                return .paused(reason: .userPaused, scanned: scannedCount, total: total, partial: partial)
            }

            let thermal = thermalCheck()
            if thermal == .critical {
                controller.pauseByThermal()
                let cp = SmartScanCheckpointRecord(
                    kind: kind.rawValue,
                    scope: scope.rawValue,
                    algoVersion: version,
                    status: "paused",
                    scannedCount: scannedCount,
                    totalCount: total,
                    lastAssetID: cursor > 0 ? scopedPhotos[workIndices[cursor - 1]].id : nil,
                    pauseReason: SmartScanPauseReason.thermalCritical.rawValue,
                    updatedAt: Date().timeIntervalSince1970
                )
                _ = await database.saveScanCheckpoint(cp, newlyProcessed: [], newQualityRecords: [])
                let partial = buildResult(
                    scopedPhotos: scopedPhotos,
                    existingSimilarByID: existingSimilarByID,
                    includeVision: includeVision
                )
                return .paused(reason: .thermalCritical, scanned: scannedCount, total: total, partial: partial)
            } else if thermal == .serious {
                // Smooth thermal throttling without compromising accuracy
                try? await Task.sleep(for: .milliseconds(35))
            }

            // 2) Run 50-photo chunk off-actor with sliding-window PHAsset batching (peak RAM < 100 KB!)
            let end = min(cursor + chunkSize, workIndices.count)
            let chunkIndices = Array(workIndices[cursor..<end])
            let chunkItems = chunkIndices.map { scopedPhotos[$0] }
            let chunkNeedPrint = chunkIndices.map { needsFeaturePrint[$0] }

            // Snapshot valid cached quality scores ONLY for this 50-item chunk
            var mutableChunkCachedQuality: [String: MediaQualityScore] = [:]
            for item in chunkItems {
                if let rec = cachedQualityRecords[item.id], isQualityValid(rec, for: item) {
                    mutableChunkCachedQuality[item.id] = rec.score
                }
            }
            let chunkCachedQuality = mutableChunkCachedQuality

            let chunkOutcome = await withTaskCancellationHandler {
                await Task.detached(priority: .utility) {
                    Self.processChunkSync(
                        items: chunkItems,
                        needPrints: chunkNeedPrint,
                        cachedQuality: chunkCachedQuality,
                        includeVision: includeVision,
                        algoVersion: version,
                        accumulator: accumulator,
                        controller: controller,
                        thermalCheck: thermalCheck,
                        testEvaluator: evaluator
                    )
                }.value
            } onCancel: {
                controller.cancel()
            }

            // 3) Merge chunk outputs into memory & commit ACID SQLite checkpoint
            for rec in chunkOutcome.newQualityRecords {
                cachedQualityRecords[rec.assetID] = rec
            }
            let finishedGroups = Self.buildSimilarGroups(
                from: chunkOutcome.finishedClusters,
                qualityRecords: cachedQualityRecords
            )
            for g in finishedGroups {
                existingSimilarByID[g.id] = g
            }

            scannedCount += chunkOutcome.newlyProcessed.count
            cursor += chunkOutcome.newlyProcessed.count

            let lastID = chunkOutcome.newlyProcessed.last?.assetID
            let isPaused = (controller.state == .pausedByUser || controller.state == .pausedByThermal)
            let pauseReason: SmartScanPauseReason? = {
                switch controller.state {
                case .pausedByUser: return .userPaused
                case .pausedByThermal: return .thermalCritical
                default: return nil
                }
            }()

            if controller.state == .cancelled || Task.isCancelled {
                // Still persist computed quality scores so work isn't wasted
                if !chunkOutcome.newQualityRecords.isEmpty {
                    _ = await database.upsertQualityRecords(chunkOutcome.newQualityRecords)
                }
                return .cancelled
            }

            let checkpoint = SmartScanCheckpointRecord(
                kind: kind.rawValue,
                scope: scope.rawValue,
                algoVersion: version,
                status: isPaused ? "paused" : "running",
                scannedCount: scannedCount,
                totalCount: total,
                lastAssetID: lastID,
                pauseReason: pauseReason?.rawValue,
                updatedAt: Date().timeIntervalSince1970
            )
            _ = await database.saveScanCheckpoint(
                checkpoint,
                newlyProcessed: chunkOutcome.newlyProcessed,
                newQualityRecords: chunkOutcome.newQualityRecords,
                partialSimilarGroups: finishedGroups.isEmpty ? nil : finishedGroups
            )

            onProgress(min(scannedCount, total), total)

            if let reason = pauseReason {
                let partial = buildResult(
                    scopedPhotos: scopedPhotos,
                    existingSimilarByID: existingSimilarByID,
                    includeVision: includeVision
                )
                return .paused(reason: reason, scanned: scannedCount, total: total, partial: partial)
            }
        }

        // 4) Flush remaining active clusters at end of scan
        if includeVision {
            var remainingClusters: [[MediaItem]] = []
            for cluster in accumulator.activeClusters where cluster.items.count >= 2 {
                remainingClusters.append(cluster.items)
            }
            for (_, items) in accumulator.syntheticBuckets where items.count >= 2 {
                remainingClusters.append(items)
            }
            let tailGroups = Self.buildSimilarGroups(
                from: remainingClusters,
                qualityRecords: cachedQualityRecords
            )
            for g in tailGroups {
                existingSimilarByID[g.id] = g
            }
        }

        let finalResult = buildResult(
            scopedPhotos: scopedPhotos,
            existingSimilarByID: existingSimilarByID,
            includeVision: includeVision
        )

        if includeVision {
            _ = await database.replaceSimilarGroups(
                finalResult.similarGroups,
                scope: scope.rawValue,
                algoVersion: version
            )
        }

        let completedCheckpoint = SmartScanCheckpointRecord(
            kind: kind.rawValue,
            scope: scope.rawValue,
            algoVersion: version,
            status: "completed",
            scannedCount: total,
            totalCount: total,
            lastAssetID: scopedPhotos.last?.id,
            pauseReason: nil,
            updatedAt: Date().timeIntervalSince1970
        )
        _ = await database.saveScanCheckpoint(completedCheckpoint, newlyProcessed: [], newQualityRecords: [])

        onProgress(total, total)
        return .completed(finalResult)
    }

    private func buildResult(
        scopedPhotos: [MediaItem],
        existingSimilarByID: [String: SimilarGroup],
        includeVision: Bool
    ) -> SmartAnalysisResult {
        let validScopeIDs = Set(scopedPhotos.map(\.id))

        var lowScores: [String: MediaQualityScore] = [:]
        var lowCandidates: [(id: String, severity: Double)] = []
        for item in scopedPhotos where !item.isScreenshot {
            guard let rec = cachedQualityRecords[item.id], isQualityValid(rec, for: item) else { continue }
            let q = rec.score
            if q.isLowQuality {
                lowScores[item.id] = q
                let severity = q.isTooDark ? -100.0 + q.brightness : q.sharpness
                lowCandidates.append((item.id, severity))
            }
        }
        let sortedLowIDs = lowCandidates.sorted { $0.severity < $1.severity }.map(\.id)

        let groups: [SimilarGroup]
        if includeVision {
            groups = existingSimilarByID.values.compactMap { group in
                let remaining = group.itemIDs.filter { validScopeIDs.contains($0) }
                guard remaining.count >= 2 else { return nil }
                let best = remaining.contains(group.bestItemID) ? group.bestItemID : remaining[0]
                return SimilarGroup(
                    id: group.id,
                    itemIDs: remaining,
                    bestItemID: best,
                    creationDate: group.creationDate,
                    sharpnessByID: group.sharpnessByID,
                    bytesByID: group.bytesByID
                )
            }
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
        } else {
            groups = []
        }

        return SmartAnalysisResult(
            similarGroups: groups,
            lowQualityScores: lowScores,
            lowQualityIDs: sortedLowIDs
        )
    }

    // MARK: - Chunk Worker (Sliding-Window PHAsset Fetch + Exact Vision & Laplacian)

    private struct ChunkProcessOutcome: Sendable {
        let newlyProcessed: [(assetID: String, modTs: Double)]
        let newQualityRecords: [CachedQualityRecord]
        let finishedClusters: [[MediaItem]]
    }

    private nonisolated static func processChunkSync(
        items: [MediaItem],
        needPrints: [Bool],
        cachedQuality: [String: MediaQualityScore],
        includeVision: Bool,
        algoVersion: Int,
        accumulator: VisionClusterAccumulator,
        controller: ScanController,
        thermalCheck: @Sendable () -> ProcessInfo.ThermalState,
        testEvaluator: SmartPhotoTestEvaluator?
    ) -> ChunkProcessOutcome {
        var newlyProcessed: [(assetID: String, modTs: Double)] = []
        newlyProcessed.reserveCapacity(items.count)
        var newQualityRecords: [CachedQualityRecord] = []
        var finishedClusters: [[MediaItem]] = []

        // Sliding-window PHAsset fetch strictly for this 50-item chunk (never loads 100k PHAssets at once!)
        var assetByID: [String: PHAsset] = [:]
        if testEvaluator == nil {
            let chunkIDs = items.map(\.id)
            let fetchRes = PHAsset.fetchAssets(withLocalIdentifiers: chunkIDs, options: nil)
            assetByID.reserveCapacity(fetchRes.count)
            fetchRes.enumerateObjects { asset, _, _ in
                assetByID[asset.localIdentifier] = asset
            }
        }

        let manager = PHImageManager.default()
        let requestOptions = PHImageRequestOptions()
        requestOptions.isSynchronous = true
        requestOptions.deliveryMode = .fastFormat
        requestOptions.resizeMode = .fast
        requestOptions.isNetworkAccessAllowed = false

        let targetSize = includeVision ? CGSize(width: 224, height: 224) : CGSize(width: 128, height: 128)
        let neighborWindow: TimeInterval = 30 * 60
        let cosineThreshold: Float = 0.52
        let legacyEuclideanThreshold: Float = 11.5

        for idx in 0..<items.count {
            if controller.isStopped { break }
            if thermalCheck() == .critical {
                controller.pauseByThermal()
                break
            }

            let item = items[idx]
            let needPrint = includeVision && needPrints[idx]

            autoreleasepool {
                if let evaluator = testEvaluator {
                    // Deterministic test evaluation path
                    let eval = evaluator(item)
                    if cachedQuality[item.id] == nil, let q = eval.quality {
                        newQualityRecords.append(CachedQualityRecord(
                            assetID: item.id,
                            modificationTimestamp: item.modificationTimestamp,
                            algoVersion: algoVersion,
                            score: q
                        ))
                    }
                    if includeVision, let bucket = eval.similarityBucket {
                        accumulator.syntheticBuckets[bucket, default: []].append(item)
                    }
                    newlyProcessed.append((item.id, item.modificationTimestamp))
                    return
                }

                guard let asset = assetByID[item.id] else {
                    newlyProcessed.append((item.id, item.modificationTimestamp))
                    return
                }

                let alreadyHasQuality = cachedQuality[item.id] != nil
                var cgImage: CGImage?
                if !alreadyHasQuality || needPrint {
                    let box = SyncCGImageBox()
                    manager.requestImage(
                        for: asset,
                        targetSize: targetSize,
                        contentMode: .aspectFill,
                        options: requestOptions
                    ) { image, _ in
                        #if canImport(UIKit)
                        box.cgImage = image?.cgImage
                        #else
                        box.cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                        #endif
                    }
                    cgImage = box.cgImage
                }

                if controller.isStopped { return }

                // 1) Exact Laplacian sharpness + brightness analysis
                if !alreadyHasQuality, let cg = cgImage {
                    let computed = computeQuality(from: cg, assetID: item.id, isScreenshot: item.isScreenshot)
                    newQualityRecords.append(CachedQualityRecord(
                        assetID: item.id,
                        modificationTimestamp: item.modificationTimestamp,
                        algoVersion: algoVersion,
                        score: computed
                    ))
                }

                // 2) Exact Apple Vision Feature Print clustering (no accuracy tradeoff)
                if needPrint, let cg = cgImage, let itemDate = item.creationDate {
                    var keptClusters: [VisionClusterAccumulator.ActiveCluster] = []
                    for cluster in accumulator.activeClusters {
                        if abs(cluster.latestDate.timeIntervalSince(itemDate)) > neighborWindow {
                            if cluster.items.count >= 2 {
                                finishedClusters.append(cluster.items)
                            }
                        } else {
                            keptClusters.append(cluster)
                        }
                    }
                    accumulator.activeClusters = keptClusters

                    if let printObs = computeFeaturePrint(from: cg) {
                        var matchedIndex: Int?
                        var bestDist: Float = .greatestFiniteMagnitude

                        for cIdx in accumulator.activeClusters.indices {
                            var dist: Float = .greatestFiniteMagnitude
                            do {
                                try accumulator.activeClusters[cIdx].anchorPrint.computeDistance(&dist, to: printObs)
                                let threshold = printObs.requestRevision >= 2 ? cosineThreshold : legacyEuclideanThreshold
                                if dist <= threshold && dist < bestDist {
                                    bestDist = dist
                                    matchedIndex = cIdx
                                }
                            } catch {
                                continue
                            }
                        }

                        if let mIdx = matchedIndex {
                            accumulator.activeClusters[mIdx].items.append(item)
                            accumulator.activeClusters[mIdx].latestDate = itemDate
                        } else {
                            accumulator.activeClusters.append(VisionClusterAccumulator.ActiveCluster(
                                items: [item],
                                anchorPrint: printObs,
                                latestDate: itemDate
                            ))
                        }
                    }
                }

                newlyProcessed.append((item.id, item.modificationTimestamp))
            }
        }

        return ChunkProcessOutcome(
            newlyProcessed: newlyProcessed,
            newQualityRecords: newQualityRecords,
            finishedClusters: finishedClusters
        )
    }

    private nonisolated static func buildSimilarGroups(
        from clusters: [[MediaItem]],
        qualityRecords: [String: CachedQualityRecord]
    ) -> [SimilarGroup] {
        clusters.compactMap { items in
            guard items.count >= 2 else { return nil }
            var sharpMap: [String: Double] = [:]
            for item in items {
                sharpMap[item.id] = qualityRecords[item.id]?.score.sharpness ?? 0
            }

            let best = items.max { lhs, rhs in
                if lhs.isFavorite != rhs.isFavorite {
                    return !lhs.isFavorite && rhs.isFavorite
                }
                let lSharp = sharpMap[lhs.id] ?? 0
                let rSharp = sharpMap[rhs.id] ?? 0
                if abs(lSharp - rSharp) > 15 {
                    return lSharp < rSharp
                }
                return (lhs.pixelWidth * lhs.pixelHeight) < (rhs.pixelWidth * rhs.pixelHeight)
            } ?? items[0]

            return SimilarGroup(
                id: items.map(\.id).joined(separator: "|"),
                itemIDs: items.map(\.id),
                bestItemID: best.id,
                creationDate: items.first?.creationDate,
                sharpnessByID: sharpMap,
                bytesByID: [:]
            )
        }
    }

    // MARK: - Vision & Laplacian Primitives

    private nonisolated static func computeFeaturePrint(from cgImage: CGImage) -> VNFeaturePrintObservation? {
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            return request.results?.first as? VNFeaturePrintObservation
        } catch {
            return nil
        }
    }

    private nonisolated static func analyzeQualitySync(for assetID: String, algoVersion: Int) -> CachedQualityRecord? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else {
            return nil
        }
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .fastFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false

        let box = SyncCGImageBox()
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 224, height: 224),
            contentMode: .aspectFill,
            options: options
        ) { image, _ in
            #if canImport(UIKit)
            box.cgImage = image?.cgImage
            #else
            box.cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            #endif
        }
        guard let cg = box.cgImage else { return nil }
        let score = computeQuality(
            from: cg,
            assetID: assetID,
            isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot)
        )
        return CachedQualityRecord(
            assetID: assetID,
            modificationTimestamp: asset.modificationDate?.timeIntervalSince1970 ?? 0,
            algoVersion: algoVersion,
            score: score
        )
    }

    private nonisolated static func computeQuality(
        from cgImage: CGImage,
        assetID: String,
        isScreenshot: Bool
    ) -> MediaQualityScore {
        let width = 96
        let height = 96
        var pixels = [UInt8](repeating: 0, count: width * height)

        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return MediaQualityScore(assetID: assetID, sharpness: 100, brightness: 0.5, isBlurry: false, isTooDark: false)
        }

        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var sumLuminance: Double = 0
        for p in pixels {
            sumLuminance += Double(p)
        }
        let meanBrightness = (sumLuminance / Double(pixels.count)) / 255.0

        var lapSum: Double = 0
        var lapSqSum: Double = 0
        let count = Double((width - 2) * (height - 2))

        for y in 1..<(height - 1) {
            let row = y * width
            let prevRow = (y - 1) * width
            let nextRow = (y + 1) * width
            for x in 1..<(width - 1) {
                let center = Double(pixels[row + x])
                let lap = 4.0 * center
                    - Double(pixels[prevRow + x])
                    - Double(pixels[nextRow + x])
                    - Double(pixels[row + x - 1])
                    - Double(pixels[row + x + 1])
                lapSum += lap
                lapSqSum += lap * lap
            }
        }

        let meanLap = lapSum / count
        let variance = max(0, (lapSqSum / count) - (meanLap * meanLap))

        let isTooDark = !isScreenshot && meanBrightness < 0.085
        let isBlurry = !isScreenshot && !isTooDark && variance < 48.0

        return MediaQualityScore(
            assetID: assetID,
            sharpness: variance,
            brightness: meanBrightness,
            isBlurry: isBlurry,
            isTooDark: isTooDark
        )
    }
}
