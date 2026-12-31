import CoreGraphics
import Foundation
import Photos
import UIKit
import Vision

private final class SyncCGImageBox: @unchecked Sendable {
    var cgImage: CGImage?
}

struct SmartAnalysisResult: Sendable {
    let similarGroups: [SimilarGroup]
    let qualityScores: [String: MediaQualityScore]
    let lowQualityIDs: [String]
}

actor SmartAnalysisService {
    static let shared = SmartAnalysisService()

    private var cachedQualityScores: [String: MediaQualityScore] = [:]

    func cachedScore(for id: String) -> MediaQualityScore? {
        cachedQualityScores[id]
    }

    func sharpnessScore(for assetID: String) async -> Double? {
        if let existing = cachedQualityScores[assetID] {
            return existing.sharpness
        }
        let computed = await Task.detached(priority: .userInitiated) {
            Self.analyzeQualitySync(for: assetID)
        }.value
        if let computed {
            cachedQualityScores[assetID] = computed
            return computed.sharpness
        }
        return nil
    }

    /// Runs a single fast offline pass using Apple Vision (feature print) + Laplacian sharpness/brightness analysis.
    /// Processes thumbnails in autoreleasepool so peak memory remains low even on 5,000+ photo libraries.
    func runFullScan(
        photos: [MediaItem],
        onProgress: @escaping @Sendable (Int, Int) -> Void
    ) async -> SmartAnalysisResult {
        // Sort newest -> oldest for chronological similarity window
        let sorted = photos
            .filter { !$0.isVideo }
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }

        let total = sorted.count
        guard total > 0 else {
            return SmartAnalysisResult(similarGroups: [], qualityScores: [:], lowQualityIDs: [])
        }

        let existingScores = cachedQualityScores

        let result = await Task.detached(priority: .utility) {
            Self.performScanSync(
                sortedPhotos: sorted,
                existingScores: existingScores,
                onProgress: onProgress
            )
        }.value

        // Merge quality scores into cache
        for (id, score) in result.qualityScores {
            cachedQualityScores[id] = score
        }

        // Enrich similar groups with cached file sizes
        var enrichedGroups = result.similarGroups
        let allGroupIDs = enrichedGroups.flatMap(\.itemIDs)
        if !allGroupIDs.isEmpty {
            let sizes = await AssetSizeCache.shared.batchSizes(for: allGroupIDs, priority: .userInitiated)
            for idx in enrichedGroups.indices {
                var map: [String: Int64] = [:]
                for id in enrichedGroups[idx].itemIDs {
                    map[id] = sizes[id] ?? 0
                }
                enrichedGroups[idx].bytesByID = map
            }
            enrichedGroups.sort { $0.potentialSavingsBytes > $1.potentialSavingsBytes }
        }

        return SmartAnalysisResult(
            similarGroups: enrichedGroups,
            qualityScores: result.qualityScores,
            lowQualityIDs: result.lowQualityIDs
        )
    }

    // MARK: - Nonisolated Offline Vision & Sharpness Engine

    private nonisolated static func performScanSync(
        sortedPhotos: [MediaItem],
        existingScores: [String: MediaQualityScore],
        onProgress: @Sendable (Int, Int) -> Void
    ) -> SmartAnalysisResult {
        let total = sortedPhotos.count
        let manager = PHImageManager.default()
        let requestOptions = PHImageRequestOptions()
        requestOptions.isSynchronous = true
        requestOptions.deliveryMode = .fastFormat
        requestOptions.resizeMode = .fast
        requestOptions.isNetworkAccessAllowed = false

        let targetSize = CGSize(width: 224, height: 224)

        // Identify which items have a chronological neighbor within 30 minutes (candidates for Vision feature print)
        var needsFeaturePrint = Array(repeating: false, count: total)
        let neighborWindow: TimeInterval = 30 * 60
        for i in 0..<total {
            guard let dateI = sortedPhotos[i].creationDate else { continue }
            if i > 0, let prev = sortedPhotos[i - 1].creationDate, abs(dateI.timeIntervalSince(prev)) <= neighborWindow {
                needsFeaturePrint[i] = true
            }
            if i + 1 < total, let next = sortedPhotos[i + 1].creationDate, abs(dateI.timeIntervalSince(next)) <= neighborWindow {
                needsFeaturePrint[i] = true
            }
        }

        // Batch fetch PHAssets in chunks to minimize PhotoKit overhead
        var assetByID: [String: PHAsset] = [:]
        assetByID.reserveCapacity(total)
        let allIDs = sortedPhotos.map(\.id)
        let fetchChunk = 250
        var fStart = 0
        while fStart < allIDs.count {
            if Task.isCancelled { break }
            let fEnd = min(fStart + fetchChunk, allIDs.count)
            let res = PHAsset.fetchAssets(withLocalIdentifiers: Array(allIDs[fStart..<fEnd]), options: nil)
            res.enumerateObjects { asset, _, _ in
                assetByID[asset.localIdentifier] = asset
            }
            fStart = fEnd
        }

        var qualityScores = existingScores
        var lowQualityCandidates: [(id: String, score: Double)] = []

        // Rolling window for Vision similarity clustering (compares against active recent group representatives)
        struct ActiveCluster {
            var items: [MediaItem]
            var anchorPrint: VNFeaturePrintObservation
            var latestDate: Date
        }

        var activeClusters: [ActiveCluster] = []
        var finishedClusters: [[MediaItem]] = []

        // Distance threshold: VNGenerateImageFeaturePrintRequest rev 2 cosine distance (0..2); ~0.52 matches burst/similar shots
        let cosineThreshold: Float = 0.52
        let legacyEuclideanThreshold: Float = 11.5

        for idx in 0..<total {
            if Task.isCancelled { break }

            let item = sortedPhotos[idx]
            autoreleasepool {
                guard let asset = assetByID[item.id] else { return }

                let alreadyHasQuality = qualityScores[item.id] != nil
                let needPrint = needsFeaturePrint[idx]

                var cgImage: CGImage?
                if !alreadyHasQuality || needPrint {
                    let box = SyncCGImageBox()
                    manager.requestImage(
                        for: asset,
                        targetSize: targetSize,
                        contentMode: .aspectFill,
                        options: requestOptions
                    ) { image, _ in
                        box.cgImage = image?.cgImage
                    }
                    cgImage = box.cgImage
                }

                // 1) Quality analysis (sharpness + brightness)
                let qScore: MediaQualityScore?
                if let existing = qualityScores[item.id] {
                    qScore = existing
                } else if let cg = cgImage {
                    let computed = computeQuality(from: cg, assetID: item.id, isScreenshot: item.isScreenshot)
                    qualityScores[item.id] = computed
                    qScore = computed
                } else {
                    qScore = nil
                }

                if let qScore, qScore.isLowQuality && !item.isScreenshot {
                    // Sort worst quality first (darkest or blurriest)
                    let severity = qScore.isTooDark ? -100.0 + qScore.brightness : qScore.sharpness
                    lowQualityCandidates.append((item.id, severity))
                }

                // 2) Vision Feature Print similarity clustering
                if needPrint, let cg = cgImage, let itemDate = item.creationDate {
                    // Retire clusters older than 30 minutes from current itemDate
                    var keptClusters: [ActiveCluster] = []
                    for cluster in activeClusters {
                        if abs(cluster.latestDate.timeIntervalSince(itemDate)) > neighborWindow {
                            if cluster.items.count >= 2 {
                                finishedClusters.append(cluster.items)
                            }
                        } else {
                            keptClusters.append(cluster)
                        }
                    }
                    activeClusters = keptClusters

                    if let printObs = computeFeaturePrint(from: cg) {
                        var matchedIndex: Int?
                        var bestDist: Float = .greatestFiniteMagnitude

                        for cIdx in activeClusters.indices {
                            var dist: Float = .greatestFiniteMagnitude
                            do {
                                try activeClusters[cIdx].anchorPrint.computeDistance(&dist, to: printObs)
                                // Revision 2 cosine distances are in [0, 2]; Rev 1 Euclidean distances are ~[0, 35]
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
                            activeClusters[mIdx].items.append(item)
                            activeClusters[mIdx].latestDate = itemDate
                        } else {
                            activeClusters.append(ActiveCluster(
                                items: [item],
                                anchorPrint: printObs,
                                latestDate: itemDate
                            ))
                        }
                    }
                }
            }

            if idx % 20 == 0 || idx == total - 1 {
                onProgress(idx + 1, total)
            }
        }

        // Flush remaining active clusters
        for cluster in activeClusters where cluster.items.count >= 2 {
            finishedClusters.append(cluster.items)
        }

        // Build SimilarGroup structs with Best-Shot recommendation
        let groups: [SimilarGroup] = finishedClusters.compactMap { items in
            guard items.count >= 2 else { return nil }
            var sharpMap: [String: Double] = [:]
            for item in items {
                sharpMap[item.id] = qualityScores[item.id]?.sharpness ?? 0
            }

            // Pick best photo: prefer favorited, then highest sharpness + resolution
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

        let sortedLowQuality = lowQualityCandidates
            .sorted { $0.score < $1.score }
            .map(\.id)

        return SmartAnalysisResult(
            similarGroups: groups,
            qualityScores: qualityScores,
            lowQualityIDs: sortedLowQuality
        )
    }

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

    private nonisolated static func analyzeQualitySync(for assetID: String) -> MediaQualityScore? {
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
            box.cgImage = image?.cgImage
        }
        guard let cg = box.cgImage else { return nil }
        return computeQuality(from: cg, assetID: assetID, isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot))
    }

    /// Computes grayscale Laplacian edge variance (sharpness) and mean luminance (brightness) on a 96x96 buffer (<0.15ms).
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

        // 3x3 Laplacian variance on interior pixels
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
