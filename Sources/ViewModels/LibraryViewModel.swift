import Foundation
import Observation
import Photos

@MainActor
@Observable
final class LibraryViewModel {
    let photoService = PhotoLibraryService()
    let mediaLoader = MediaLoaderService.shared

    var authorizationStatus: PHAuthorizationStatus = .notDetermined
    var allItems: [MediaItem] = []
    private(set) var itemByID: [String: MediaItem] = [:]

    var reviewedIDs: Set<String> = []
    var pendingTrashIDs: [String] = []
    var stats: CleanupStats = CleanupStats()

    var dailyGoal: Int = 20 {
        didSet { scheduleSave() }
    }
    var autoPlayVideos: Bool = true {
        didSet { scheduleSave() }
    }
    var hapticsEnabled: Bool = true {
        didSet { scheduleSave() }
    }
    var soundEffectsEnabled: Bool = true {
        didSet { scheduleSave() }
    }

    var monthBuckets: [MonthBucket] = []
    var albumBuckets: [AlbumBucket] = []
    var assetInfoCache: [String: AssetFileInfo] = [:]
    var monthByteCache: [String: Int64] = [:]
    var albumByteCache: [String: Int64] = [:]
    var filterByteCache: [String: Int64] = [:]
    var trashTotalBytes: Int64 = 0

    // v2 Smart AI Offline Analysis (Vision Similar Photos + Blurry/Dark Detection)
    var similarGroups: [SimilarGroup] = []
    var lowQualityIDs: [String] = []
    var qualityScoreByID: [String: MediaQualityScore] = [:]
    var smartScanProgress = SmartScanProgress()
    var hasCompletedSimilarScan = false
    var hasCompletedBlurryScan = false

    var isBootstrapped = false
    var isLoadingLibrary = false
    var isDeletingTrash = false
    var deleteErrorMessage: String?
    var deleteSuccessMessage: String?

    private var rawAlbums: [RawAlbumCollection] = []
    private var albumItemIDsByID: [String: [String]] = [:]
    private var saveTask: Task<Void, Never>?
    private var reloadDebounceTask: Task<Void, Never>?
    private var smartScanTask: Task<Void, Never>?
    private var activeScanToken: UUID?
    private var activeMonthSizeTasks: Set<String> = []
    private var activeAlbumSizeTasks: Set<String> = []
    private var activeFilterSizeTasks: Set<String> = []

    var hasPhotoAccess: Bool {
        authorizationStatus == .authorized || authorizationStatus == .limited
    }

    var isLimitedAccess: Bool {
        authorizationStatus == .limited
    }

    var trashCount: Int {
        pendingTrashIDs.count
    }

    var pendingTrashSet: Set<String> {
        Set(pendingTrashIDs)
    }

    var trashItems: [MediaItem] {
        pendingTrashIDs.compactMap { itemByID[$0] }
    }

    var totalLibraryCount: Int {
        allItems.count
    }

    var reviewedExistingCount: Int {
        allItems.reduce(0) { partial, item in
            partial + (reviewedIDs.contains(item.id) ? 1 : 0)
        }
    }

    var overallProgress: Double {
        guard totalLibraryCount > 0 else { return 0 }
        return min(1, Double(reviewedExistingCount) / Double(totalLibraryCount))
    }

    func bootstrap() async {
        guard !isBootstrapped else { return }
        isBootstrapped = true

        let saved = await LocalStore.shared.load()
        reviewedIDs = saved.reviewedIDs
        pendingTrashIDs = saved.pendingTrashIDs
        stats = saved.stats
        dailyGoal = saved.dailyGoal
        autoPlayVideos = saved.autoPlayVideos
        hapticsEnabled = saved.hapticsEnabled
        soundEffectsEnabled = saved.soundEffectsEnabled

        authorizationStatus = photoService.authorizationStatus
        if hasPhotoAccess {
            startObservingLibrary()
            await reloadLibrary()
        }
    }

    func requestPermission() async {
        let status = await photoService.requestAuthorization()
        authorizationStatus = status
        if hasPhotoAccess {
            startObservingLibrary()
            await reloadLibrary()
        }
    }

    func refreshAuthorizationStatus() async {
        let newStatus = photoService.authorizationStatus
        let gainedAccess = !hasPhotoAccess && (newStatus == .authorized || newStatus == .limited)
        authorizationStatus = newStatus
        if gainedAccess {
            startObservingLibrary()
            await reloadLibrary()
        } else if hasPhotoAccess && allItems.isEmpty {
            await reloadLibrary()
        }
    }

    private func startObservingLibrary() {
        photoService.startObservingChanges { [weak self] in
            guard let self else { return }
            self.reloadDebounceTask?.cancel()
            self.reloadDebounceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, let self else { return }
                await self.reloadLibrary()
            }
        }
    }

    func reloadLibrary() async {
        guard hasPhotoAccess, !isLoadingLibrary else { return }
        isLoadingLibrary = true
        defer { isLoadingLibrary = false }

        let fetched = await photoService.fetchAllMediaItemsAsync()
        allItems = fetched

        var map: [String: MediaItem] = [:]
        map.reserveCapacity(fetched.count)
        for item in fetched {
            map[item.id] = item
        }
        itemByID = map

        // Reconcile pendingTrashIDs against existing PHAssets (auto-clean externally deleted items)
        let validIDs = Set(map.keys)
        let reconciledTrash = pendingTrashIDs.filter { validIDs.contains($0) }
        if reconciledTrash.count != pendingTrashIDs.count {
            pendingTrashIDs = reconciledTrash
            scheduleSave()
        }

        rebuildMonthBuckets()
        pruneSmartResults()

        Task { [weak self] in
            guard let self else { return }
            let albums = await self.photoService.fetchAlbumsAsync()
            self.rawAlbums = albums
            var albumLookup: [String: [String]] = [:]
            for a in albums {
                albumLookup[a.id] = a.itemIDs
            }
            self.albumItemIDsByID = albumLookup
            self.rebuildAlbumBuckets()
            await self.refreshTrashTotalBytes()
        }

        Task.detached(priority: .utility) {
            await AssetSizeCache.shared.prune(validIDs: validIDs)
        }
    }

    func rebuildMonthBuckets() {
        var grouped: [String: [MediaItem]] = [:]
        for item in allItems {
            grouped[item.yearMonthKey, default: []].append(item)
        }

        let buckets: [MonthBucket] = grouped.compactMap { key, items in
            guard let first = items.first else { return nil }
            let reviewed = items.reduce(0) { $0 + (reviewedIDs.contains($1.id) ? 1 : 0) }
            return MonthBucket(
                year: first.year,
                month: first.month,
                totalCount: items.count,
                reviewedCount: reviewed,
                itemIDs: items.map(\.id),
                cachedBytes: monthByteCache[key]
            )
        }
        .sorted { lhs, rhs in
            if lhs.year != rhs.year { return lhs.year > rhs.year }
            return lhs.month > rhs.month
        }

        monthBuckets = buckets
        rebuildAlbumBuckets()
    }

    func rebuildAlbumBuckets() {
        let validIDs = Set(itemByID.keys)
        albumBuckets = rawAlbums.compactMap { raw in
            let existing = raw.itemIDs.filter { validIDs.contains($0) }
            guard !existing.isEmpty else { return nil }
            let reviewed = existing.reduce(0) { $0 + (reviewedIDs.contains($1) ? 1 : 0) }
            return AlbumBucket(
                id: raw.id,
                title: raw.title,
                isSmartAlbum: raw.isSmartAlbum,
                systemImage: raw.systemImage,
                totalCount: existing.count,
                reviewedCount: reviewed,
                itemIDs: existing,
                coverAssetID: existing.first,
                cachedBytes: albumByteCache[raw.id]
            )
        }
    }

    func unreviewedCount(for filter: DeckFilter) -> Int {
        let excluded = reviewedIDs.union(pendingTrashSet)
        switch filter {
        case .allUnreviewed:
            return allItems.reduce(0) { $0 + (excluded.contains($1.id) ? 0 : 1) }
        case .quick20:
            let available = allItems.reduce(0) { $0 + (excluded.contains($1.id) ? 0 : 1) }
            return min(20, available)
        case .screenshots:
            return allItems.reduce(0) { partial, item in
                partial + ((item.isScreenshot && !excluded.contains(item.id)) ? 1 : 0)
            }
        case .heavyVideos:
            return allItems.reduce(0) { partial, item in
                partial + ((item.isVideo && !excluded.contains(item.id)) ? 1 : 0)
            }
        case .onThisDay:
            let comps = Calendar.current.dateComponents([.year, .month, .day], from: .now)
            let curYear = comps.year ?? 0
            let curMonth = comps.month ?? 0
            let curDay = comps.day ?? 0
            return allItems.reduce(0) { partial, item in
                let match = item.month == curMonth && item.day == curDay && item.year > 0 && item.year < curYear
                return partial + ((match && !excluded.contains(item.id)) ? 1 : 0)
            }
        case .blurryOrDark:
            return lowQualityIDs.reduce(0) { partial, id in
                partial + ((itemByID[id] != nil && !excluded.contains(id)) ? 1 : 0)
            }
        case let .month(year, month):
            return allItems.reduce(0) { partial, item in
                let match = item.year == year && item.month == month
                return partial + ((match && !excluded.contains(item.id)) ? 1 : 0)
            }
        case let .album(id, _):
            let ids = albumItemIDsByID[id] ?? []
            return ids.reduce(0) { partial, itemID in
                partial + ((itemByID[itemID] != nil && !excluded.contains(itemID)) ? 1 : 0)
            }
        }
    }

    func unreviewedItemIDs(for filter: DeckFilter) -> [String] {
        let excluded = reviewedIDs.union(pendingTrashSet)
        switch filter {
        case .allUnreviewed:
            return allItems.compactMap { excluded.contains($0.id) ? nil : $0.id }
        case .quick20:
            return Array(allItems.compactMap { excluded.contains($0.id) ? nil : $0.id }.prefix(20))
        case .screenshots:
            return allItems.compactMap { ($0.isScreenshot && !excluded.contains($0.id)) ? $0.id : nil }
        case .heavyVideos:
            return allItems.compactMap { ($0.isVideo && !excluded.contains($0.id)) ? $0.id : nil }
        case .onThisDay:
            let comps = Calendar.current.dateComponents([.year, .month, .day], from: .now)
            let curYear = comps.year ?? 0
            let curMonth = comps.month ?? 0
            let curDay = comps.day ?? 0
            return allItems.compactMap {
                ($0.month == curMonth && $0.day == curDay && $0.year > 0 && $0.year < curYear && !excluded.contains($0.id)) ? $0.id : nil
            }
        case .blurryOrDark:
            return lowQualityIDs.filter { itemByID[$0] != nil && !excluded.contains($0) }
        case let .month(year, month):
            return allItems.compactMap { ($0.year == year && $0.month == month && !excluded.contains($0.id)) ? $0.id : nil }
        case let .album(id, _):
            let ids = albumItemIDsByID[id] ?? []
            return ids.filter { itemByID[$0] != nil && !excluded.contains($0) }
        }
    }

    func items(for filter: DeckFilter, sortOrder: DeckSortOrder) async -> [MediaItem] {
        let excluded = reviewedIDs.union(pendingTrashSet)
        var filtered: [MediaItem]

        switch filter {
        case .allUnreviewed:
            filtered = allItems.filter { !excluded.contains($0.id) }
        case .quick20:
            let pool = allItems.filter { !excluded.contains($0.id) }
            filtered = Array(pool.shuffled().prefix(20))
        case .screenshots:
            filtered = allItems.filter { $0.isScreenshot && !excluded.contains($0.id) }
        case .heavyVideos:
            filtered = allItems.filter { $0.isVideo && !excluded.contains($0.id) }
        case .onThisDay:
            let comps = Calendar.current.dateComponents([.year, .month, .day], from: .now)
            let curYear = comps.year ?? 0
            let curMonth = comps.month ?? 0
            let curDay = comps.day ?? 0
            filtered = allItems.filter {
                $0.month == curMonth && $0.day == curDay && $0.year > 0 && $0.year < curYear && !excluded.contains($0.id)
            }
        case .blurryOrDark:
            filtered = lowQualityIDs.compactMap { id in
                guard !excluded.contains(id) else { return nil }
                return itemByID[id]
            }
        case let .month(year, month):
            filtered = allItems.filter { $0.year == year && $0.month == month && !excluded.contains($0.id) }
        case let .album(id, _):
            let ids = albumItemIDsByID[id] ?? []
            filtered = ids.compactMap { itemID in
                guard !excluded.contains(itemID) else { return nil }
                return itemByID[itemID]
            }
        }

        if case .blurryOrDark = filter {
            // Preserve worst-quality-first ordering from SmartAnalysisService
            return filtered
        }

        switch sortOrder {
        case .newestFirst:
            filtered.sort { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
        case .oldestFirst:
            filtered.sort { ($0.creationDate ?? .distantFuture) < ($1.creationDate ?? .distantFuture) }
        case .largestFirst:
            let ids = filtered.map(\.id)
            let sizes = await AssetSizeCache.shared.batchSizes(for: ids)
            for (id, bytes) in sizes {
                if let existing = assetInfoCache[id] {
                    if existing.byteSize != bytes {
                        assetInfoCache[id] = AssetFileInfo(
                            byteSize: bytes,
                            isLocallyAvailable: existing.isLocallyAvailable,
                            formatLabel: existing.formatLabel
                        )
                    }
                } else {
                    assetInfoCache[id] = AssetFileInfo(byteSize: bytes, isLocallyAvailable: true, formatLabel: "VIDEO")
                }
            }
            filtered.sort { lhs, rhs in
                let lSize = sizes[lhs.id] ?? 0
                let rSize = sizes[rhs.id] ?? 0
                if lSize != rSize { return lSize > rSize }
                return (lhs.creationDate ?? .distantPast) > (rhs.creationDate ?? .distantPast)
            }
        }

        return filtered
    }

    // MARK: - Info & Size Caching

    func info(for assetID: String) -> AssetFileInfo? {
        assetInfoCache[assetID]
    }

    func loadInfoIfNeeded(for assetID: String) {
        if assetInfoCache[assetID] != nil { return }
        Task { [weak self] in
            let info = await AssetSizeCache.shared.info(for: assetID)
            await MainActor.run {
                self?.assetInfoCache[assetID] = info
            }
        }
    }

    func markAssetInCloud(_ isInCloud: Bool, for assetID: String) {
        guard isInCloud else { return }
        if let existing = assetInfoCache[assetID], existing.isLocallyAvailable {
            assetInfoCache[assetID] = AssetFileInfo(
                byteSize: existing.byteSize,
                isLocallyAvailable: false,
                formatLabel: existing.formatLabel
            )
        } else if assetInfoCache[assetID] == nil {
            assetInfoCache[assetID] = AssetFileInfo(byteSize: 0, isLocallyAvailable: false, formatLabel: "")
        }
        Task.detached(priority: .utility) {
            await AssetSizeCache.shared.markInCloud(for: assetID, isInCloud: true)
        }
    }

    func loadMonthSizeIfNeeded(for bucket: MonthBucket) {
        guard monthByteCache[bucket.id] == nil, !activeMonthSizeTasks.contains(bucket.id) else {
            return
        }
        activeMonthSizeTasks.insert(bucket.id)
        let ids = bucket.itemIDs
        let bucketID = bucket.id
        Task { [weak self] in
            let total = await AssetSizeCache.shared.totalBytes(for: ids)
            await MainActor.run {
                guard let self else { return }
                self.activeMonthSizeTasks.remove(bucketID)
                self.monthByteCache[bucketID] = total
                if let idx = self.monthBuckets.firstIndex(where: { $0.id == bucketID }) {
                    self.monthBuckets[idx].cachedBytes = total
                }
            }
        }
    }

    func loadAlbumSizeIfNeeded(for bucket: AlbumBucket) {
        guard albumByteCache[bucket.id] == nil, !activeAlbumSizeTasks.contains(bucket.id) else {
            return
        }
        activeAlbumSizeTasks.insert(bucket.id)
        let ids = bucket.itemIDs
        let bucketID = bucket.id
        Task { [weak self] in
            let total = await AssetSizeCache.shared.totalBytes(for: ids)
            await MainActor.run {
                guard let self else { return }
                self.activeAlbumSizeTasks.remove(bucketID)
                self.albumByteCache[bucketID] = total
                if let idx = self.albumBuckets.firstIndex(where: { $0.id == bucketID }) {
                    self.albumBuckets[idx].cachedBytes = total
                }
            }
        }
    }

    func loadFilterSizeIfNeeded(for filter: DeckFilter) {
        // Avoid saturating PhotoKit with a full 5,000+ asset resource scan for .allUnreviewed
        guard filter != .quick20,
              filter != .allUnreviewed,
              !activeFilterSizeTasks.contains(filter.id) else {
            return
        }
        let ids = unreviewedItemIDs(for: filter)
        guard !ids.isEmpty else {
            filterByteCache[filter.id] = 0
            return
        }
        activeFilterSizeTasks.insert(filter.id)
        let filterID = filter.id
        Task { [weak self] in
            let total = await AssetSizeCache.shared.totalBytes(for: ids)
            await MainActor.run {
                guard let self else { return }
                self.activeFilterSizeTasks.remove(filterID)
                self.filterByteCache[filterID] = total
            }
        }
    }

    // MARK: - v2 Offline Smart Analysis (Vision Similar Photos + Blurry/Dark)

    var totalSimilarPotentialSavingsBytes: Int64 {
        similarGroups.reduce(Int64(0)) { $0 + $1.potentialSavingsBytes }
    }

    var totalSimilarRedundantCount: Int {
        similarGroups.reduce(0) { $0 + max(0, $1.count - 1) }
    }

    func runSimilarScan(force: Bool = false) {
        if smartScanProgress.isScanning && smartScanProgress.kind == .similar { return }
        if hasCompletedSimilarScan && !force { return }

        cancelSmartScan()

        let excluded = pendingTrashSet
        let photosToScan = allItems.filter { !$0.isVideo && !excluded.contains($0.id) }
        guard !photosToScan.isEmpty else {
            hasCompletedSimilarScan = true
            hasCompletedBlurryScan = true
            similarGroups = []
            lowQualityIDs = []
            return
        }

        let token = UUID()
        activeScanToken = token
        smartScanProgress = SmartScanProgress(scanned: 0, total: photosToScan.count, isScanning: true, kind: .similar)

        smartScanTask = Task { [weak self] in
            guard let self else { return }
            let result = await SmartAnalysisService.shared.runSimilarScan(photos: photosToScan) { scanned, total in
                Task { @MainActor [weak self] in
                    guard let self, self.activeScanToken == token, self.smartScanProgress.isScanning else { return }
                    self.smartScanProgress = SmartScanProgress(scanned: scanned, total: total, isScanning: true, kind: .similar)
                }
            }
            guard self.activeScanToken == token, !Task.isCancelled, let result else { return }

            self.activeScanToken = nil
            self.smartScanTask = nil
            self.similarGroups = result.similarGroups
            self.qualityScoreByID = result.qualityScores
            self.lowQualityIDs = result.lowQualityIDs
            self.hasCompletedSimilarScan = true
            self.hasCompletedBlurryScan = true
            self.smartScanProgress = SmartScanProgress(scanned: photosToScan.count, total: photosToScan.count, isScanning: false, kind: nil)
            self.pruneSmartResults()

            // Enrich MB savings asynchronously right after results appear immediately
            Task { [weak self] in
                await self?.enrichSimilarGroupSizes()
            }
        }
    }

    func runBlurryScan(force: Bool = false) {
        if smartScanProgress.isScanning && smartScanProgress.kind == .blurry { return }
        if hasCompletedBlurryScan && !force { return }

        cancelSmartScan()

        let excluded = pendingTrashSet
        let photosToScan = allItems.filter { !$0.isVideo && !$0.isScreenshot && !excluded.contains($0.id) }
        guard !photosToScan.isEmpty else {
            hasCompletedBlurryScan = true
            lowQualityIDs = []
            return
        }

        let token = UUID()
        activeScanToken = token
        smartScanProgress = SmartScanProgress(scanned: 0, total: photosToScan.count, isScanning: true, kind: .blurry)

        smartScanTask = Task { [weak self] in
            guard let self else { return }
            let result = await SmartAnalysisService.shared.runBlurryOnlyScan(photos: photosToScan) { scanned, total in
                Task { @MainActor [weak self] in
                    guard let self, self.activeScanToken == token, self.smartScanProgress.isScanning else { return }
                    self.smartScanProgress = SmartScanProgress(scanned: scanned, total: total, isScanning: true, kind: .blurry)
                }
            }
            guard self.activeScanToken == token, !Task.isCancelled, let result else { return }

            self.activeScanToken = nil
            self.smartScanTask = nil
            for (id, score) in result.qualityScores {
                self.qualityScoreByID[id] = score
            }
            self.lowQualityIDs = result.lowQualityIDs
            self.hasCompletedBlurryScan = true
            self.smartScanProgress = SmartScanProgress(scanned: photosToScan.count, total: photosToScan.count, isScanning: false, kind: nil)
            self.pruneSmartResults()
        }
    }

    func cancelSmartScan() {
        activeScanToken = nil
        smartScanTask?.cancel()
        smartScanTask = nil
        smartScanProgress = SmartScanProgress()
    }

    private func enrichSimilarGroupSizes() async {
        let allIDs = similarGroups.flatMap(\.itemIDs)
        guard !allIDs.isEmpty else { return }
        let sizes = await AssetSizeCache.shared.batchSizes(for: allIDs, priority: .userInitiated)
        for idx in similarGroups.indices {
            var map: [String: Int64] = [:]
            for id in similarGroups[idx].itemIDs {
                map[id] = sizes[id] ?? 0
            }
            similarGroups[idx].bytesByID = map
        }
        similarGroups.sort { $0.potentialSavingsBytes > $1.potentialSavingsBytes }
    }

    func pruneSmartResults() {
        let validIDs = Set(itemByID.keys)
        let trashSet = pendingTrashSet
        similarGroups = similarGroups.compactMap { group in
            let remaining = group.itemIDs.filter { validIDs.contains($0) && !trashSet.contains($0) }
            guard remaining.count >= 2 else { return nil }
            let newBest = remaining.contains(group.bestItemID) ? group.bestItemID : remaining[0]
            return SimilarGroup(
                id: group.id,
                itemIDs: remaining,
                bestItemID: newBest,
                creationDate: group.creationDate,
                sharpnessByID: group.sharpnessByID,
                bytesByID: group.bytesByID
            )
        }
        lowQualityIDs = lowQualityIDs.filter { validIDs.contains($0) && !trashSet.contains($0) }
    }

    func stageMultipleForTrash(_ trashIDs: [String], markKeptIDs: [String] = []) {
        for id in trashIDs where itemByID[id] != nil {
            if !pendingTrashIDs.contains(id) {
                pendingTrashIDs.insert(id, at: 0)
            }
            stats.recordReview(kept: false)
        }
        for id in markKeptIDs where itemByID[id] != nil {
            reviewedIDs.insert(id)
            pendingTrashIDs.removeAll { $0 == id }
            stats.recordReview(kept: true)
        }
        rebuildMonthBuckets()
        pruneSmartResults()
        scheduleSave()
        Task { await refreshTrashTotalBytes() }
    }

    func refreshTrashTotalBytes() async {
        let ids = pendingTrashIDs
        guard !ids.isEmpty else {
            trashTotalBytes = 0
            return
        }
        let sizes = await AssetSizeCache.shared.batchSizes(for: ids, priority: .userInitiated)
        var total: Int64 = 0
        for id in ids {
            let bytes = sizes[id] ?? 0
            total += bytes
            if assetInfoCache[id] == nil {
                let fullInfo = await AssetSizeCache.shared.info(for: id)
                assetInfoCache[id] = fullInfo
            }
        }
        trashTotalBytes = total
    }

    // MARK: - Swipe Mutations

    func stageForTrash(_ item: MediaItem) {
        if !pendingTrashIDs.contains(item.id) {
            pendingTrashIDs.insert(item.id, at: 0)
        }
        stats.recordReview(kept: false)
        rebuildMonthBuckets()
        scheduleSave()
        Task { await refreshTrashTotalBytes() }
    }

    func markKept(_ item: MediaItem) {
        reviewedIDs.insert(item.id)
        pendingTrashIDs.removeAll { $0 == item.id }
        stats.recordReview(kept: true)
        rebuildMonthBuckets()
        scheduleSave()
    }

    func markFavoritedAndKept(_ item: MediaItem) {
        reviewedIDs.insert(item.id)
        pendingTrashIDs.removeAll { $0 == item.id }
        stats.recordReview(kept: true)
        updateLocalFavoriteFlag(true, for: item.id)
        rebuildMonthBuckets()
        scheduleSave()

        if !item.isFavorite {
            Task { [weak self] in
                try? await self?.photoService.setFavorite(true, for: item.id)
            }
        }
    }

    func undoDecision(_ decision: SwipeDecision) {
        let id = decision.item.id
        if decision.previousWasReviewed {
            reviewedIDs.insert(id)
        } else {
            reviewedIDs.remove(id)
        }

        if decision.previousWasInTrash {
            if !pendingTrashIDs.contains(id) {
                pendingTrashIDs.insert(id, at: 0)
            }
        } else {
            pendingTrashIDs.removeAll { $0 == id }
        }

        switch decision.action {
        case .trash:
            stats.undoReview(wasKept: false, on: decision.timestamp)
        case .keep:
            stats.undoReview(wasKept: true, on: decision.timestamp)
        case .favorite:
            stats.undoReview(wasKept: true, on: decision.timestamp)
            updateLocalFavoriteFlag(decision.previousWasFavorite, for: id)
            if !decision.previousWasFavorite {
                Task { [weak self] in
                    try? await self?.photoService.setFavorite(false, for: id)
                }
            }
        }

        rebuildMonthBuckets()
        scheduleSave()
        Task { await refreshTrashTotalBytes() }
    }

    private func updateLocalFavoriteFlag(_ isFavorite: Bool, for id: String) {
        if var item = itemByID[id] {
            item.isFavorite = isFavorite
            itemByID[id] = item
        }
        if let idx = allItems.firstIndex(where: { $0.id == id }) {
            allItems[idx].isFavorite = isFavorite
        }
    }

    // MARK: - Trash Basket Actions

    func restoreFromTrash(id: String) {
        pendingTrashIDs.removeAll { $0 == id }
        reviewedIDs.remove(id)
        rebuildMonthBuckets()
        scheduleSave()
        Task { await refreshTrashTotalBytes() }
    }

    func restoreAllTrash() {
        let ids = pendingTrashIDs
        pendingTrashIDs.removeAll()
        for id in ids {
            reviewedIDs.remove(id)
        }
        trashTotalBytes = 0
        rebuildMonthBuckets()
        scheduleSave()
    }

    func deleteAllPendingTrash(l10n: AppLocalization) async {
        let idsToDelete = pendingTrashIDs
        guard !idsToDelete.isEmpty, !isDeletingTrash else { return }

        isDeletingTrash = true
        deleteErrorMessage = nil
        deleteSuccessMessage = nil
        defer { isDeletingTrash = false }

        let bytesMap = await AssetSizeCache.shared.batchSizes(for: idsToDelete)
        let bytesToFree = idsToDelete.reduce(Int64(0)) { $0 + (bytesMap[$1] ?? 0) }

        do {
            try await photoService.deleteAssets(withIDs: idsToDelete)
            // Confirmed deleted by iOS! Now credit freed storage & clean up state.
            let deletedSet = Set(idsToDelete)
            pendingTrashIDs.removeAll { deletedSet.contains($0) }
            for id in idsToDelete {
                reviewedIDs.remove(id)
            }
            stats.recordConfirmedDeletion(count: idsToDelete.count, bytesFreed: bytesToFree)
            trashTotalBytes = 0
            deleteSuccessMessage = l10n.t(
                "trash.delete.success",
                idsToDelete.count,
                SizeFormatter.compactString(fromBytes: bytesToFree)
            )
            if soundEffectsEnabled {
                SoundEffectService.shared.playTrashCleanChill()
            }
            scheduleSave()
            await reloadLibrary()
        } catch let nsError as NSError {
            // PHPhotosError.userCancelled (code 3072)
            if nsError.domain == PHPhotosErrorDomain && nsError.code == PHPhotosError.userCancelled.rawValue {
                deleteErrorMessage = l10n.t("trash.delete.error.cancelled")
            } else {
                deleteErrorMessage = nsError.localizedDescription
            }
        }
    }

    func resetReviewedHistory() {
        reviewedIDs.removeAll()
        rebuildMonthBuckets()
        scheduleSave()
    }

    // MARK: - Persistence

    private func scheduleSave() {
        saveTask?.cancel()
        let snapshot = PersistedAppState(
            reviewedIDs: reviewedIDs,
            pendingTrashIDs: pendingTrashIDs,
            stats: stats,
            dailyGoal: dailyGoal,
            autoPlayVideos: autoPlayVideos,
            hapticsEnabled: hapticsEnabled,
            soundEffectsEnabled: soundEffectsEnabled
        )
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await LocalStore.shared.save(snapshot)
        }
    }
}
