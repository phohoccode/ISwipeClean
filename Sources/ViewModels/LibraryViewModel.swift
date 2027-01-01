import Foundation
import Observation
import Photos

@MainActor
@Observable
final class LibraryViewModel {
    let photoService = PhotoLibraryService()
    let mediaLoader = MediaLoaderService.shared
    private let localStore: LocalStore
    private let sizeCache: AssetSizeCache
    private let smartService: SmartAnalysisService

    var authorizationStatus: PHAuthorizationStatus = .notDetermined
    var allItems: [MediaItem] = []
    private(set) var itemByID: [String: MediaItem] = [:]
    private var indexByID: [String: Int] = [:]
    private var monthIndexByInt: [Int: Int] = [:]
    private var albumIndicesByItemID: [String: [Int]] = [:]

    /// O(1)-maintained library counters so BrowseView & StatsView NEVER scan `allItems` inside `body`.
    private(set) var counters = LibraryCounters()

    var reviewedIDs: Set<String> = []
    var pendingTrashIDs: [String] = []
    private(set) var pendingTrashSet: Set<String> = []
    private(set) var trashItems: [MediaItem] = []
    var stats: CleanupStats = CleanupStats()

    var dailyGoal: Int = 20 {
        didSet { if isBootstrapped && oldValue != dailyGoal { schedulePrefsDeltaSave() } }
    }
    var autoPlayVideos: Bool = true {
        didSet { if isBootstrapped && oldValue != autoPlayVideos { schedulePrefsDeltaSave() } }
    }
    var hapticsEnabled: Bool = true {
        didSet { if isBootstrapped && oldValue != hapticsEnabled { schedulePrefsDeltaSave() } }
    }
    var soundEffectsEnabled: Bool = true {
        didSet { if isBootstrapped && oldValue != soundEffectsEnabled { schedulePrefsDeltaSave() } }
    }
    var smartScanScope: SmartScanScope = .lastYear {
        didSet {
            if isBootstrapped && oldValue != smartScanScope {
                schedulePrefsDeltaSave()
                Task { await handleScopeChanged() }
            }
        }
    }

    var monthBuckets: [MonthBucket] = []
    var albumBuckets: [AlbumBucket] = []
    var assetInfoCache: [String: AssetFileInfo] = [:]
    var monthByteCache: [String: Int64] = [:]
    var albumByteCache: [String: Int64] = [:]
    var filterByteCache: [String: Int64] = [:]
    var trashTotalBytes: Int64 = 0

    // v2.1 Offline Smart AI Analysis (SQLite-cached, scoped, pausable/resumable + thermal-safe)
    var similarGroups: [SimilarGroup] = []
    var lowQualityIDs: [String] = []
    /// Only holds flagged low-quality items (~2-5% of library) instead of 100k items on @MainActor!
    var qualityScoreByID: [String: MediaQualityScore] = [:]
    var smartScanProgress = SmartScanProgress()
    var hasCompletedSimilarScan = false
    var hasCompletedBlurryScan = false
    var similarCheckpoint: SmartScanCheckpointRecord?
    var blurryCheckpoint: SmartScanCheckpointRecord?

    var isBootstrapped = false
    var isLoadingLibrary = false
    var isDeletingTrash = false
    var deleteErrorMessage: String?
    var deleteSuccessMessage: String?

    /// Incremented whenever the library contents mutate so SwipeDeckViewModel syncs cleanly.
    private(set) var libraryRevision: UInt64 = 0
    var disablePhotoKitWritesForTesting = false

    // MARK: - Race Condition Protection (Background Snapshot vs PHChange vs User Mutations)
    private(set) var mutationEpoch: UInt64 = 0
    private var reloadGeneration: UInt64 = 0
    private var pendingFavoriteOverrides: [String: (value: Bool, epoch: UInt64)] = [:]
    private var suppressObserverReloadUntil: Date?

    // MARK: - Incremental Delta Persistence Buffer (O(1) SQLite WAL writes)
    private var pendingAddReviewed: Set<String> = []
    private var pendingRemoveReviewed: Set<String> = []
    private var pendingTrashDirty = false
    private var pendingStatsDirty = false
    private var pendingPrefsDirty = false
    private var saveTask: Task<Void, Never>?

    private var rawAlbums: [RawAlbumCollection] = []
    private var albumItemIDsByID: [String: [String]] = [:]
    private var reloadDebounceTask: Task<Void, Never>?
    private var smartScanTask: Task<Void, Never>?
    private var activeScanController: ScanController?
    private var activeScanToken: UUID?
    private var activeMonthSizeTasks: Set<String> = []
    private var activeAlbumSizeTasks: Set<String> = []
    private var activeFilterSizeTasks: Set<String> = []

    init(
        localStore: LocalStore = .shared,
        sizeCache: AssetSizeCache = .shared,
        smartService: SmartAnalysisService = .shared
    ) {
        self.localStore = localStore
        self.sizeCache = sizeCache
        self.smartService = smartService
    }

    var hasPhotoAccess: Bool {
        authorizationStatus == .authorized || authorizationStatus == .limited
    }

    var isLimitedAccess: Bool {
        authorizationStatus == .limited
    }

    var trashCount: Int {
        pendingTrashIDs.count
    }

    var totalLibraryCount: Int {
        counters.totalCount
    }

    var reviewedExistingCount: Int {
        counters.reviewedExistingCount
    }

    var overallProgress: Double {
        guard totalLibraryCount > 0 else { return 0 }
        return min(1, Double(reviewedExistingCount) / Double(totalLibraryCount))
    }

    // MARK: - Bootstrap & Permissions

    func bootstrap() async {
        guard !isBootstrapped else { return }

        let saved = await localStore.load()
        reviewedIDs = saved.reviewedIDs
        pendingTrashIDs = saved.pendingTrashIDs
        pendingTrashSet = Set(saved.pendingTrashIDs)
        stats = saved.stats
        dailyGoal = saved.dailyGoal
        autoPlayVideos = saved.autoPlayVideos
        hapticsEnabled = saved.hapticsEnabled
        soundEffectsEnabled = saved.soundEffectsEnabled
        smartScanScope = saved.smartScanScope
        smartScanProgress.scope = saved.smartScanScope
        isBootstrapped = true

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

    // MARK: - Incremental PHPhotoLibrary Change Observer (Zero Full Reload on Favorite!)

    private func startObservingLibrary() {
        photoService.startObservingChanges { [weak self] event in
            guard let self else { return }
            self.handlePhotoLibraryEvent(event)
        }
    }

    func handlePhotoLibraryEvent(_ event: LibraryChangeEvent) {
        switch event {
        case .fullReload:
            if let suppressUntil = suppressObserverReloadUntil, Date() < suppressUntil {
                return
            }
            scheduleDebouncedFullReload()

        case let .incremental(inserted, removedIDs, changed):
            // Fast path: pure metadata changes (e.g., Favorite toggle or edit) — patch in O(changed.count)!
            if inserted.isEmpty && removedIDs.isEmpty {
                applyIncrementalMetadataChanges(changed)
                return
            }

            if let suppressUntil = suppressObserverReloadUntil, Date() < suppressUntil {
                return
            }

            // Insertions or removals: coalesce into a single debounced background snapshot build
            scheduleDebouncedFullReload()
        }
    }

    /// Patches changed PHAssets in O(changed.count) on @MainActor while respecting in-flight user favorite overrides.
    func applyIncrementalMetadataChanges(_ changed: [MediaItem]) {
        guard !changed.isEmpty else { return }
        var invalidatedSizeIDs: [String] = []
        var anyEffectiveChange = false

        for var fresh in changed {
            guard let idx = indexByID[fresh.id], idx < allItems.count else { continue }
            let existing = allItems[idx]

            // Race-condition protection: if user recently toggled favorite locally and PhotoKit hasn't caught up yet,
            // preserve the user's newer local value; if PhotoKit matches, clear the pending override.
            if let override = pendingFavoriteOverrides[fresh.id] {
                if fresh.isFavorite == override.value {
                    pendingFavoriteOverrides.removeValue(forKey: fresh.id)
                } else {
                    fresh.isFavorite = override.value
                }
            }

            if existing.isFavorite != fresh.isFavorite {
                counters.applyFavoriteChange(wasFavorite: existing.isFavorite, isNowFavorite: fresh.isFavorite)
            }

            // Cache invalidation on photo edit (modificationDate changed)
            if abs(existing.modificationTimestamp - fresh.modificationTimestamp) > 0.5 {
                invalidatedSizeIDs.append(fresh.id)
                assetInfoCache.removeValue(forKey: fresh.id)
            }

            allItems[idx] = fresh
            itemByID[fresh.id] = fresh
            anyEffectiveChange = true
        }

        if !invalidatedSizeIDs.isEmpty {
            let cache = sizeCache
            let ids = invalidatedSizeIDs
            Task.detached(priority: .utility) {
                await cache.invalidate(assetIDs: ids)
            }
        }

        if anyEffectiveChange {
            rebuildTrashItemsCache()
            libraryRevision &+= 1
        }
    }

    private func scheduleDebouncedFullReload() {
        reloadDebounceTask?.cancel()
        reloadDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            await self.reloadLibrary()
        }
    }

    // MARK: - Background Snapshot Build + Race-Condition Reconciliation

    func reloadLibrary() async {
        guard hasPhotoAccess else { return }

        reloadGeneration &+= 1
        let myGeneration = reloadGeneration
        let startEpoch = mutationEpoch
        isLoadingLibrary = true
        defer {
            if reloadGeneration == myGeneration {
                isLoadingLibrary = false
            }
        }

        let fetched = await photoService.fetchAllMediaItemsAsync()
        guard reloadGeneration == myGeneration else { return }

        await commitFetchedItems(fetched, expectedGeneration: myGeneration, startEpoch: startEpoch)

        // Load persisted AI results & checkpoints for active scope
        await loadPersistedSmartState()

        // Background albums + trash size refresh + cache pruning
        let validIDs = Set(itemByID.keys)
        Task { [weak self] in
            guard let self, self.reloadGeneration == myGeneration else { return }
            let albums = await self.photoService.fetchAlbumsAsync()
            guard self.reloadGeneration == myGeneration else { return }
            self.commitFetchedAlbums(albums)
            await self.refreshTrashTotalBytes()
        }

        let sizeCacheRef = sizeCache
        let smartServiceRef = smartService
        Task.detached(priority: .utility) {
            await sizeCacheRef.prune(validIDs: validIDs)
            await smartServiceRef.pruneCaches(validIDs: validIDs)
        }
    }

    /// Commits a fetched `[MediaItem]` list by building `LibrarySnapshot` off-main-thread and reconciling any
    /// concurrent user mutations (`mutationEpoch`) that occurred while the background task was running.
    func commitFetchedItems(
        _ fetched: [MediaItem],
        expectedGeneration: UInt64? = nil,
        startEpoch: UInt64? = nil
    ) async {
        let initialReviewed = reviewedIDs
        let initialTrash = pendingTrashSet
        let currentMonthBytes = monthByteCache
        let favOverrides = pendingFavoriteOverrides

        var snapshot = await Task.detached(priority: .userInitiated) {
            var adjusted = fetched
            if !favOverrides.isEmpty {
                for i in adjusted.indices {
                    if let ov = favOverrides[adjusted[i].id] {
                        adjusted[i].isFavorite = ov.value
                    }
                }
            }
            return LibrarySnapshot.build(
                items: adjusted,
                reviewedIDs: initialReviewed,
                pendingTrashSet: initialTrash,
                monthByteCache: currentMonthBytes
            )
        }.value

        if let expectedGeneration, reloadGeneration != expectedGeneration {
            return
        }

        // Race-condition protection: if the user swiped, favorited, undid, or restored while the snapshot built,
        // rebuild against the latest live user state so ZERO mutations are ever dropped!
        if let startEpoch, mutationEpoch != startEpoch {
            let latestReviewed = reviewedIDs
            let latestTrash = pendingTrashSet
            let latestOverrides = pendingFavoriteOverrides
            let latestMonthBytes = monthByteCache
            let baseItems = snapshot.items
            snapshot = await Task.detached(priority: .userInitiated) {
                var adjusted = baseItems
                if !latestOverrides.isEmpty {
                    for i in adjusted.indices {
                        if let ov = latestOverrides[adjusted[i].id] {
                            adjusted[i].isFavorite = ov.value
                        }
                    }
                }
                return LibrarySnapshot.build(
                    items: adjusted,
                    reviewedIDs: latestReviewed,
                    pendingTrashSet: latestTrash,
                    monthByteCache: latestMonthBytes
                )
            }.value

            if let expectedGeneration, reloadGeneration != expectedGeneration {
                return
            }
        }

        // Single atomic swap on @MainActor (< 1 ms)
        allItems = snapshot.items
        itemByID = snapshot.itemByID
        indexByID = snapshot.indexByID
        monthBuckets = snapshot.monthBuckets
        monthIndexByInt = snapshot.monthIndexByInt
        counters = snapshot.counters

        // Reconcile pendingTrashIDs against existing PHAssets (auto-clean externally deleted items)
        let reconciledTrash = pendingTrashIDs.filter { itemByID[$0] != nil }
        if reconciledTrash.count != pendingTrashIDs.count {
            pendingTrashIDs = reconciledTrash
            pendingTrashSet = Set(reconciledTrash)
            pendingTrashDirty = true
            scheduleDeltaSave()
        }
        rebuildTrashItemsCache()

        if !rawAlbums.isEmpty {
            commitFetchedAlbums(rawAlbums)
        }

        pruneSmartResults()
        libraryRevision &+= 1
    }

    private func commitFetchedAlbums(_ albums: [RawAlbumCollection]) {
        rawAlbums = albums
        var albumLookup: [String: [String]] = [:]
        albumLookup.reserveCapacity(albums.count)
        for a in albums {
            albumLookup[a.id] = a.itemIDs
        }
        albumItemIDsByID = albumLookup

        var buckets: [AlbumBucket] = []
        buckets.reserveCapacity(albums.count)
        var reverseIndex: [String: [Int]] = [:]

        for raw in albums {
            let existing = raw.itemIDs.filter { itemByID[$0] != nil }
            guard !existing.isEmpty else { continue }
            let bucketIdx = buckets.count
            var reviewed = 0
            for id in existing {
                if reviewedIDs.contains(id) { reviewed += 1 }
                reverseIndex[id, default: []].append(bucketIdx)
            }
            buckets.append(AlbumBucket(
                id: raw.id,
                title: raw.title,
                isSmartAlbum: raw.isSmartAlbum,
                systemImage: raw.systemImage,
                totalCount: existing.count,
                reviewedCount: reviewed,
                itemIDs: existing,
                coverAssetID: existing.first,
                cachedBytes: albumByteCache[raw.id]
            ))
        }

        albumBuckets = buckets
        albumIndicesByItemID = reverseIndex
    }

    private func rebuildTrashItemsCache() {
        var result: [MediaItem] = []
        result.reserveCapacity(pendingTrashIDs.count)
        for id in pendingTrashIDs {
            if let item = itemByID[id] {
                result.append(item)
            }
        }
        trashItems = result
    }

    /// Directly populates library state in unit tests and 10k/50k/100k benchmarks (without PhotoKit).
    func loadSnapshotForTesting(items: [MediaItem], albums: [RawAlbumCollection] = []) async {
        await commitFetchedItems(items)
        if !albums.isEmpty {
            commitFetchedAlbums(albums)
        }
    }

    // MARK: - O(1) Filter Counts & Deck Preparation

    func unreviewedCount(for filter: DeckFilter) -> Int {
        switch filter {
        case .allUnreviewed:
            return counters.unreviewedAll
        case .quick20:
            return min(20, counters.unreviewedAll)
        case .screenshots:
            return counters.unreviewedScreenshots
        case .heavyVideos:
            return counters.unreviewedVideos
        case .onThisDay:
            return counters.unreviewedOnThisDay
        case .blurryOrDark:
            var count = 0
            for id in lowQualityIDs {
                if itemByID[id] != nil && !reviewedIDs.contains(id) && !pendingTrashSet.contains(id) {
                    count += 1
                }
            }
            return count
        case let .month(year, month):
            let key = year * 100 + month
            if let idx = monthIndexByInt[key] {
                let bucket = monthBuckets[idx]
                // Fast exact count: total - reviewed - inTrashInMonth
                var inTrashUnreviewed = 0
                for trashID in pendingTrashIDs {
                    if let item = itemByID[trashID], item.yearMonthInt == key, !reviewedIDs.contains(trashID) {
                        inTrashUnreviewed += 1
                    }
                }
                return max(0, bucket.totalCount - bucket.reviewedCount - inTrashUnreviewed)
            }
            return 0
        case let .album(id, _):
            let ids = albumItemIDsByID[id] ?? []
            var count = 0
            for itemID in ids {
                if itemByID[itemID] != nil && !reviewedIDs.contains(itemID) && !pendingTrashSet.contains(itemID) {
                    count += 1
                }
            }
            return count
        }
    }

    func unreviewedItemIDs(for filter: DeckFilter) -> [String] {
        switch filter {
        case .allUnreviewed:
            return allItems.compactMap { (!reviewedIDs.contains($0.id) && !pendingTrashSet.contains($0.id)) ? $0.id : nil }
        case .quick20:
            var ids: [String] = []
            ids.reserveCapacity(20)
            for item in allItems {
                if !reviewedIDs.contains(item.id) && !pendingTrashSet.contains(item.id) {
                    ids.append(item.id)
                    if ids.count == 20 { break }
                }
            }
            return ids
        case .screenshots:
            return allItems.compactMap { ($0.isScreenshot && !reviewedIDs.contains($0.id) && !pendingTrashSet.contains($0.id)) ? $0.id : nil }
        case .heavyVideos:
            return allItems.compactMap { ($0.isVideo && !reviewedIDs.contains($0.id) && !pendingTrashSet.contains($0.id)) ? $0.id : nil }
        case .onThisDay:
            let c = counters
            return allItems.compactMap {
                (c.isOnThisDay($0) && !reviewedIDs.contains($0.id) && !pendingTrashSet.contains($0.id)) ? $0.id : nil
            }
        case .blurryOrDark:
            return lowQualityIDs.filter { itemByID[$0] != nil && !reviewedIDs.contains($0) && !pendingTrashSet.contains($0) }
        case let .month(year, month):
            let key = year * 100 + month
            guard let idx = monthIndexByInt[key] else { return [] }
            return monthBuckets[idx].itemIDs.filter { !reviewedIDs.contains($0) && !pendingTrashSet.contains($0) }
        case let .album(id, _):
            let ids = albumItemIDsByID[id] ?? []
            return ids.filter { itemByID[$0] != nil && !reviewedIDs.contains($0) && !pendingTrashSet.contains($0) }
        }
    }

    func items(for filter: DeckFilter, sortOrder: DeckSortOrder) async -> [MediaItem] {
        let itemsSnapshot = allItems
        let reviewed = reviewedIDs
        let trash = pendingTrashSet
        let c = counters
        let monthBucketIDs: [String]? = {
            if case let .month(year, month) = filter, let idx = monthIndexByInt[year * 100 + month] {
                return monthBuckets[idx].itemIDs
            }
            return nil
        }()
        let albumIDs: [String]? = {
            if case let .album(id, _) = filter {
                return albumItemIDsByID[id]
            }
            return nil
        }()
        let lowIDs = lowQualityIDs
        let lookup = itemByID

        // Off-main filtering & chronological ordering (zero O(N log N) sort for newest/oldest since allItems is already sorted!)
        var filtered: [MediaItem] = await Task.detached(priority: .userInitiated) {
            var result: [MediaItem] = []
            switch filter {
            case .allUnreviewed:
                result.reserveCapacity(c.unreviewedAll)
                for item in itemsSnapshot where !reviewed.contains(item.id) && !trash.contains(item.id) {
                    result.append(item)
                }
            case .quick20:
                var pool: [MediaItem] = []
                pool.reserveCapacity(c.unreviewedAll)
                for item in itemsSnapshot where !reviewed.contains(item.id) && !trash.contains(item.id) {
                    pool.append(item)
                }
                result = Array(pool.shuffled().prefix(20))
            case .screenshots:
                result.reserveCapacity(c.unreviewedScreenshots)
                for item in itemsSnapshot where item.isScreenshot && !reviewed.contains(item.id) && !trash.contains(item.id) {
                    result.append(item)
                }
            case .heavyVideos:
                result.reserveCapacity(c.unreviewedVideos)
                for item in itemsSnapshot where item.isVideo && !reviewed.contains(item.id) && !trash.contains(item.id) {
                    result.append(item)
                }
            case .onThisDay:
                for item in itemsSnapshot where c.isOnThisDay(item) && !reviewed.contains(item.id) && !trash.contains(item.id) {
                    result.append(item)
                }
            case .blurryOrDark:
                for id in lowIDs where !reviewed.contains(id) && !trash.contains(id) {
                    if let item = lookup[id] { result.append(item) }
                }
            case .month:
                if let ids = monthBucketIDs {
                    result.reserveCapacity(ids.count)
                    for id in ids where !reviewed.contains(id) && !trash.contains(id) {
                        if let item = lookup[id] { result.append(item) }
                    }
                }
            case .album:
                if let ids = albumIDs {
                    result.reserveCapacity(ids.count)
                    for id in ids where !reviewed.contains(id) && !trash.contains(id) {
                        if let item = lookup[id] { result.append(item) }
                    }
                }
            }

            if case .blurryOrDark = filter {
                return result
            }
            if case .quick20 = filter {
                if sortOrder == .newestFirst {
                    result.sort { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
                } else if sortOrder == .oldestFirst {
                    result.sort { ($0.creationDate ?? .distantFuture) < ($1.creationDate ?? .distantFuture) }
                }
                return result
            }

            // `allItems`, month buckets, and album lists come from PhotoKit already sorted newest-first!
            switch sortOrder {
            case .newestFirst:
                return result
            case .oldestFirst:
                return Array(result.reversed())
            case .largestFirst:
                return result
            }
        }.value

        if sortOrder == .largestFirst && !filtered.isEmpty {
            let ids = filtered.map(\.id)
            var modMap: [String: Double] = [:]
            modMap.reserveCapacity(filtered.count)
            for item in filtered {
                modMap[item.id] = item.modificationTimestamp
            }

            // 1) Instant cache lookup from Memory + SQLite WAL
            var cachedInfos = await sizeCache.lookupCachedRecords(for: ids, modTimestamps: modMap)
            let missingCount = ids.count - cachedInfos.count

            // 2) If few uncached items (<= 150), fetch exact sizes immediately; if huge video library,
            // sort INSTANTLY using cached real bytes + resolution*duration heuristic, and warm exact sizes in background!
            if missingCount > 0 && missingCount <= 150 {
                cachedInfos = await sizeCache.batchInfo(for: ids, modTimestamps: modMap, priority: .userInitiated)
            } else if missingCount > 150 && !disablePhotoKitWritesForTesting {
                let topToWarm = Array(filtered.sorted {
                    let l = cachedInfos[$0.id]?.byteSize ?? $0.estimatedVideoBytes
                    let r = cachedInfos[$1.id]?.byteSize ?? $1.estimatedVideoBytes
                    return l > r
                }.prefix(200).map(\.id))
                let cacheRef = sizeCache
                Task.detached(priority: .utility) {
                    _ = await cacheRef.batchInfo(for: topToWarm, modTimestamps: modMap, priority: .utility)
                }
            }

            for (id, info) in cachedInfos {
                assetInfoCache[id] = info
            }

            filtered.sort { lhs, rhs in
                let lSize = cachedInfos[lhs.id]?.byteSize ?? lhs.estimatedVideoBytes
                let rSize = cachedInfos[rhs.id]?.byteSize ?? rhs.estimatedVideoBytes
                if lSize != rSize { return lSize > rSize }
                return (lhs.creationDate ?? .distantPast) > (rhs.creationDate ?? .distantPast)
            }
        }

        return filtered
    }

    // MARK: - Info & Size Caching (with Modification-Date Invalidation)

    func info(for assetID: String) -> AssetFileInfo? {
        assetInfoCache[assetID]
    }

    func loadInfoIfNeeded(for assetID: String) {
        if disablePhotoKitWritesForTesting || assetInfoCache[assetID] != nil { return }
        let modTs = itemByID[assetID]?.modificationTimestamp
        let cacheRef = sizeCache
        Task { [weak self] in
            let info = await cacheRef.info(for: assetID, modificationTimestamp: modTs)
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
        let cacheRef = sizeCache
        Task.detached(priority: .utility) {
            await cacheRef.markInCloud(for: assetID, isInCloud: true)
        }
    }

    func loadMonthSizeIfNeeded(for bucket: MonthBucket) {
        guard monthByteCache[bucket.id] == nil, !activeMonthSizeTasks.contains(bucket.id) else {
            return
        }
        activeMonthSizeTasks.insert(bucket.id)
        let ids = bucket.itemIDs
        let bucketID = bucket.id
        let bucketYM = bucket.yearMonthInt
        let cacheRef = sizeCache
        Task { [weak self] in
            let total = await cacheRef.totalBytes(for: ids)
            await MainActor.run {
                guard let self else { return }
                self.activeMonthSizeTasks.remove(bucketID)
                self.monthByteCache[bucketID] = total
                if let idx = self.monthIndexByInt[bucketYM], idx < self.monthBuckets.count {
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
        let cacheRef = sizeCache
        Task { [weak self] in
            let total = await cacheRef.totalBytes(for: ids)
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
        // Avoid saturating PhotoKit XPC on first launch if a filter has > 2,500 uncached items
        guard ids.count <= 2_500 else { return }

        activeFilterSizeTasks.insert(filter.id)
        let filterID = filter.id
        let cacheRef = sizeCache
        Task { [weak self] in
            let total = await cacheRef.totalBytes(for: ids)
            await MainActor.run {
                guard let self else { return }
                self.activeFilterSizeTasks.remove(filterID)
                self.filterByteCache[filterID] = total
            }
        }
    }

    // MARK: - v2.1 Offline Smart AI Analysis (Scoped, Checkpointed, Pause/Resume & Thermal Guard)

    var totalSimilarPotentialSavingsBytes: Int64 {
        similarGroups.reduce(Int64(0)) { $0 + $1.potentialSavingsBytes }
    }

    var totalSimilarRedundantCount: Int {
        similarGroups.reduce(0) { $0 + max(0, $1.count - 1) }
    }

    func loadPersistedSmartState() async {
        let scope = smartScanScope
        async let savedGroups = smartService.loadPersistedSimilarGroups(scope: scope)
        async let savedLowScores = smartService.loadPersistedLowQualityScores()
        async let simCP = smartService.loadCheckpoint(kind: .similar, scope: scope)
        async let blurCP = smartService.loadCheckpoint(kind: .blurry, scope: scope)

        let groups = await savedGroups
        let lowScores = await savedLowScores
        let sCP = await simCP
        let bCP = await blurCP

        similarGroups = groups
        qualityScoreByID = lowScores
        similarCheckpoint = sCP
        blurryCheckpoint = bCP

        hasCompletedSimilarScan = (sCP?.status == "completed")
        hasCompletedBlurryScan = (bCP?.status == "completed" || sCP?.status == "completed")

        // Build scoped lowQualityIDs sorted worst-first
        let scopedLow = lowScores.values
            .filter { score in
                guard let item = itemByID[score.assetID] else { return false }
                return !item.isScreenshot && scope.includes(date: item.creationDate)
            }
            .sorted { lhs, rhs in
                let ls = lhs.isTooDark ? -100.0 + lhs.brightness : lhs.sharpness
                let rs = rhs.isTooDark ? -100.0 + rhs.brightness : rhs.sharpness
                return ls < rs
            }
            .map(\.assetID)
        lowQualityIDs = scopedLow
        pruneSmartResults()

        // Restore paused progress indicator if a previous scan was paused or interrupted
        if !smartScanProgress.isScanning {
            if let sCP, sCP.status == "paused" || sCP.status == "running" {
                let reason = sCP.pauseReason.flatMap(SmartScanPauseReason.init(rawValue:)) ?? .userPaused
                smartScanProgress = SmartScanProgress(
                    scanned: sCP.scannedCount,
                    total: sCP.totalCount,
                    isScanning: false,
                    isPaused: true,
                    pauseReason: reason,
                    kind: .similar,
                    scope: scope
                )
            } else if let bCP, bCP.status == "paused" || bCP.status == "running" {
                let reason = bCP.pauseReason.flatMap(SmartScanPauseReason.init(rawValue:)) ?? .userPaused
                smartScanProgress = SmartScanProgress(
                    scanned: bCP.scannedCount,
                    total: bCP.totalCount,
                    isScanning: false,
                    isPaused: true,
                    pauseReason: reason,
                    kind: .blurry,
                    scope: scope
                )
            } else {
                smartScanProgress = SmartScanProgress(scope: scope)
            }
        }
    }

    private func handleScopeChanged() async {
        cancelSmartScan(clearCheckpoint: false)
        await loadPersistedSmartState()
    }

    func runSimilarScan(force: Bool = false) {
        if smartScanProgress.isScanning && smartScanProgress.kind == .similar { return }
        if hasCompletedSimilarScan && !force && !smartScanProgress.isPaused { return }

        cancelSmartScan(clearCheckpoint: false)

        let scope = smartScanScope
        let trashSet = pendingTrashSet
        let photosToScan = allItems.filter {
            !$0.isVideo && !trashSet.contains($0.id) && scope.includes(date: $0.creationDate)
        }
        guard !photosToScan.isEmpty else {
            hasCompletedSimilarScan = true
            hasCompletedBlurryScan = true
            similarGroups = []
            lowQualityIDs = []
            smartScanProgress = SmartScanProgress(scope: scope)
            return
        }

        let token = UUID()
        let controller = ScanController()
        activeScanToken = token
        activeScanController = controller
        smartScanProgress = SmartScanProgress(
            scanned: 0,
            total: photosToScan.count,
            isScanning: true,
            isPaused: false,
            pauseReason: nil,
            kind: .similar,
            scope: scope
        )

        let serviceRef = smartService
        smartScanTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await serviceRef.runSimilarScan(
                photos: photosToScan,
                scope: scope,
                forceReset: force,
                controller: controller
            ) { scanned, total in
                Task { @MainActor [weak self] in
                    guard let self, self.activeScanToken == token, self.smartScanProgress.isScanning else { return }
                    self.smartScanProgress = SmartScanProgress(
                        scanned: scanned,
                        total: total,
                        isScanning: true,
                        isPaused: false,
                        pauseReason: nil,
                        kind: .similar,
                        scope: scope
                    )
                }
            }
            guard self.activeScanToken == token else { return }
            self.activeScanToken = nil
            self.activeScanController = nil
            self.smartScanTask = nil

            switch outcome {
            case let .completed(result):
                self.similarGroups = result.similarGroups
                for (id, score) in result.lowQualityScores {
                    self.qualityScoreByID[id] = score
                }
                self.lowQualityIDs = result.lowQualityIDs
                self.hasCompletedSimilarScan = true
                self.hasCompletedBlurryScan = true
                self.similarCheckpoint = await serviceRef.loadCheckpoint(kind: .similar, scope: scope)
                self.smartScanProgress = SmartScanProgress(
                    scanned: photosToScan.count,
                    total: photosToScan.count,
                    isScanning: false,
                    isPaused: false,
                    pauseReason: nil,
                    kind: nil,
                    scope: scope
                )
                self.pruneSmartResults()
                Task { [weak self] in
                    await self?.enrichSimilarGroupSizes()
                }

            case let .paused(reason, scanned, total, partial):
                self.similarGroups = partial.similarGroups
                for (id, score) in partial.lowQualityScores {
                    self.qualityScoreByID[id] = score
                }
                self.lowQualityIDs = partial.lowQualityIDs
                self.similarCheckpoint = await serviceRef.loadCheckpoint(kind: .similar, scope: scope)
                self.smartScanProgress = SmartScanProgress(
                    scanned: scanned,
                    total: total,
                    isScanning: false,
                    isPaused: true,
                    pauseReason: reason,
                    kind: .similar,
                    scope: scope
                )
                self.pruneSmartResults()

            case .cancelled:
                self.smartScanProgress = SmartScanProgress(scope: scope)
            }
        }
    }

    func runBlurryScan(force: Bool = false) {
        if smartScanProgress.isScanning && smartScanProgress.kind == .blurry { return }
        if hasCompletedBlurryScan && !force && !smartScanProgress.isPaused { return }

        cancelSmartScan(clearCheckpoint: false)

        let scope = smartScanScope
        let trashSet = pendingTrashSet
        let photosToScan = allItems.filter {
            !$0.isVideo && !$0.isScreenshot && !trashSet.contains($0.id) && scope.includes(date: $0.creationDate)
        }
        guard !photosToScan.isEmpty else {
            hasCompletedBlurryScan = true
            lowQualityIDs = []
            smartScanProgress = SmartScanProgress(scope: scope)
            return
        }

        let token = UUID()
        let controller = ScanController()
        activeScanToken = token
        activeScanController = controller
        smartScanProgress = SmartScanProgress(
            scanned: 0,
            total: photosToScan.count,
            isScanning: true,
            isPaused: false,
            pauseReason: nil,
            kind: .blurry,
            scope: scope
        )

        let serviceRef = smartService
        smartScanTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await serviceRef.runBlurryOnlyScan(
                photos: photosToScan,
                scope: scope,
                forceReset: force,
                controller: controller
            ) { scanned, total in
                Task { @MainActor [weak self] in
                    guard let self, self.activeScanToken == token, self.smartScanProgress.isScanning else { return }
                    self.smartScanProgress = SmartScanProgress(
                        scanned: scanned,
                        total: total,
                        isScanning: true,
                        isPaused: false,
                        pauseReason: nil,
                        kind: .blurry,
                        scope: scope
                    )
                }
            }
            guard self.activeScanToken == token else { return }
            self.activeScanToken = nil
            self.activeScanController = nil
            self.smartScanTask = nil

            switch outcome {
            case let .completed(result):
                for (id, score) in result.lowQualityScores {
                    self.qualityScoreByID[id] = score
                }
                self.lowQualityIDs = result.lowQualityIDs
                self.hasCompletedBlurryScan = true
                self.blurryCheckpoint = await serviceRef.loadCheckpoint(kind: .blurry, scope: scope)
                self.smartScanProgress = SmartScanProgress(
                    scanned: photosToScan.count,
                    total: photosToScan.count,
                    isScanning: false,
                    isPaused: false,
                    pauseReason: nil,
                    kind: nil,
                    scope: scope
                )
                self.pruneSmartResults()

            case let .paused(reason, scanned, total, partial):
                for (id, score) in partial.lowQualityScores {
                    self.qualityScoreByID[id] = score
                }
                self.lowQualityIDs = partial.lowQualityIDs
                self.blurryCheckpoint = await serviceRef.loadCheckpoint(kind: .blurry, scope: scope)
                self.smartScanProgress = SmartScanProgress(
                    scanned: scanned,
                    total: total,
                    isScanning: false,
                    isPaused: true,
                    pauseReason: reason,
                    kind: .blurry,
                    scope: scope
                )
                self.pruneSmartResults()

            case .cancelled:
                self.smartScanProgress = SmartScanProgress(scope: scope)
            }
        }
    }

    func pauseSmartScan() {
        guard smartScanProgress.isScanning else { return }
        activeScanController?.pauseByUser()
    }

    func resumeSmartScan() {
        guard smartScanProgress.isPaused, let kind = smartScanProgress.kind else { return }
        switch kind {
        case .similar:
            runSimilarScan(force: false)
        case .blurry:
            runBlurryScan(force: false)
        }
    }

    func cancelSmartScan(clearCheckpoint: Bool = true) {
        let activeKind = smartScanProgress.kind
        let activeScope = smartScanScope
        activeScanToken = nil
        activeScanController?.cancel()
        activeScanController = nil
        smartScanTask?.cancel()
        smartScanTask = nil
        smartScanProgress = SmartScanProgress(scope: activeScope)

        if clearCheckpoint, let activeKind {
            if activeKind == .similar { similarCheckpoint = nil }
            if activeKind == .blurry { blurryCheckpoint = nil }
            let serviceRef = smartService
            Task {
                await serviceRef.clearCheckpoint(kind: activeKind, scope: activeScope)
            }
        }
    }

    private func enrichSimilarGroupSizes() async {
        let allIDs = similarGroups.flatMap(\.itemIDs)
        guard !allIDs.isEmpty else { return }
        let sizes = await sizeCache.batchSizes(for: allIDs, priority: .userInitiated)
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
        let trashSet = pendingTrashSet
        similarGroups = similarGroups.compactMap { group in
            let remaining = group.itemIDs.filter { itemByID[$0] != nil && !trashSet.contains($0) }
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
        lowQualityIDs = lowQualityIDs.filter { itemByID[$0] != nil && !trashSet.contains($0) }
    }

    // MARK: - O(1) Incremental Mutation Engine (Zero Full Rebuilds on Swipe!)

    private func applyItemDelta(
        item: MediaItem,
        wasReviewed: Bool,
        isNowReviewed: Bool,
        wasInTrash: Bool,
        isNowInTrash: Bool
    ) {
        counters.applyItemStatusChange(
            item: item,
            wasReviewed: wasReviewed,
            isNowReviewed: isNowReviewed,
            wasInTrash: wasInTrash,
            isNowInTrash: isNowInTrash
        )

        if wasReviewed != isNowReviewed {
            let delta = isNowReviewed ? 1 : -1
            if let mIdx = monthIndexByInt[item.yearMonthInt], mIdx < monthBuckets.count {
                monthBuckets[mIdx].reviewedCount = max(0, monthBuckets[mIdx].reviewedCount + delta)
            }
            if let aIndices = albumIndicesByItemID[item.id] {
                for aIdx in aIndices where aIdx < albumBuckets.count {
                    albumBuckets[aIdx].reviewedCount = max(0, albumBuckets[aIdx].reviewedCount + delta)
                }
            }
        }
    }

    func stageMultipleForTrash(_ trashIDs: [String], markKeptIDs: [String] = []) {
        mutationEpoch &+= 1
        var trashChanged = false

        for id in trashIDs {
            guard let item = itemByID[id] else { continue }
            let wasReviewed = reviewedIDs.contains(id)
            let wasInTrash = pendingTrashSet.contains(id)
            if !wasInTrash {
                pendingTrashIDs.insert(id, at: 0)
                pendingTrashSet.insert(id)
                trashChanged = true
            }
            stats.recordReview(kept: false)
            applyItemDelta(item: item, wasReviewed: wasReviewed, isNowReviewed: wasReviewed, wasInTrash: wasInTrash, isNowInTrash: true)
        }

        for id in markKeptIDs {
            guard let item = itemByID[id] else { continue }
            let wasReviewed = reviewedIDs.contains(id)
            let wasInTrash = pendingTrashSet.contains(id)
            if !wasReviewed {
                reviewedIDs.insert(id)
                recordReviewedAdded(id)
            }
            if wasInTrash {
                pendingTrashIDs.removeAll { $0 == id }
                pendingTrashSet.remove(id)
                trashChanged = true
            }
            stats.recordReview(kept: true)
            applyItemDelta(item: item, wasReviewed: wasReviewed, isNowReviewed: true, wasInTrash: wasInTrash, isNowInTrash: false)
        }

        if trashChanged {
            rebuildTrashItemsCache()
            pendingTrashDirty = true
        }
        pendingStatsDirty = true
        pruneSmartResults()
        scheduleDeltaSave()
        if trashChanged {
            Task { await refreshTrashTotalBytes() }
        }
    }

    func refreshTrashTotalBytes() async {
        guard !disablePhotoKitWritesForTesting else { return }
        let ids = pendingTrashIDs
        guard !ids.isEmpty else {
            trashTotalBytes = 0
            return
        }
        var modMap: [String: Double] = [:]
        modMap.reserveCapacity(ids.count)
        for id in ids {
            if let item = itemByID[id] {
                modMap[id] = item.modificationTimestamp
            }
        }
        let infos = await sizeCache.batchInfo(for: ids, modTimestamps: modMap, priority: .userInitiated)
        var total: Int64 = 0
        for id in ids {
            if let info = infos[id] {
                total += info.byteSize
                assetInfoCache[id] = info
            }
        }
        trashTotalBytes = total
    }

    // MARK: - O(1) Swipe Mutations

    func stageForTrash(_ item: MediaItem) {
        mutationEpoch &+= 1
        let wasReviewed = reviewedIDs.contains(item.id)
        let wasInTrash = pendingTrashSet.contains(item.id)

        if !wasInTrash {
            pendingTrashIDs.insert(item.id, at: 0)
            pendingTrashSet.insert(item.id)
            trashItems.insert(item, at: 0)
            pendingTrashDirty = true
        }

        stats.recordReview(kept: false)
        pendingStatsDirty = true

        applyItemDelta(item: item, wasReviewed: wasReviewed, isNowReviewed: wasReviewed, wasInTrash: wasInTrash, isNowInTrash: true)
        scheduleDeltaSave()

        if let cached = assetInfoCache[item.id] {
            if !wasInTrash {
                trashTotalBytes += cached.byteSize
            }
        } else {
            Task { await refreshTrashTotalBytes() }
        }
    }

    func markKept(_ item: MediaItem) {
        mutationEpoch &+= 1
        let wasReviewed = reviewedIDs.contains(item.id)
        let wasInTrash = pendingTrashSet.contains(item.id)

        if !wasReviewed {
            reviewedIDs.insert(item.id)
            recordReviewedAdded(item.id)
        }
        if wasInTrash {
            pendingTrashIDs.removeAll { $0 == item.id }
            pendingTrashSet.remove(item.id)
            trashItems.removeAll { $0.id == item.id }
            pendingTrashDirty = true
        }

        stats.recordReview(kept: true)
        pendingStatsDirty = true

        applyItemDelta(item: item, wasReviewed: wasReviewed, isNowReviewed: true, wasInTrash: wasInTrash, isNowInTrash: false)
        scheduleDeltaSave()
    }

    func markFavoritedAndKept(_ item: MediaItem) {
        mutationEpoch &+= 1
        let wasReviewed = reviewedIDs.contains(item.id)
        let wasInTrash = pendingTrashSet.contains(item.id)

        if !wasReviewed {
            reviewedIDs.insert(item.id)
            recordReviewedAdded(item.id)
        }
        if wasInTrash {
            pendingTrashIDs.removeAll { $0 == item.id }
            pendingTrashSet.remove(item.id)
            trashItems.removeAll { $0.id == item.id }
            pendingTrashDirty = true
        }

        stats.recordReview(kept: true)
        pendingStatsDirty = true

        applyItemDelta(item: item, wasReviewed: wasReviewed, isNowReviewed: true, wasInTrash: wasInTrash, isNowInTrash: false)
        updateLocalFavoriteFlag(true, for: item.id)
        scheduleDeltaSave()

        if !item.isFavorite {
            pendingFavoriteOverrides[item.id] = (value: true, epoch: mutationEpoch)
            if !disablePhotoKitWritesForTesting {
                let targetID = item.id
                Task { [weak self] in
                    try? await self?.photoService.setFavorite(true, for: targetID)
                }
            }
        }
    }

    func undoDecision(_ decision: SwipeDecision) {
        mutationEpoch &+= 1
        let id = decision.item.id
        let item = itemByID[id] ?? decision.item
        let wasReviewed = reviewedIDs.contains(id)
        let wasInTrash = pendingTrashSet.contains(id)

        if decision.previousWasReviewed {
            if !wasReviewed {
                reviewedIDs.insert(id)
                recordReviewedAdded(id)
            }
        } else {
            if wasReviewed {
                reviewedIDs.remove(id)
                recordReviewedRemoved(id)
            }
        }

        var trashChanged = false
        if decision.previousWasInTrash {
            if !wasInTrash {
                pendingTrashIDs.insert(id, at: 0)
                pendingTrashSet.insert(id)
                trashItems.insert(item, at: 0)
                trashChanged = true
            }
        } else {
            if wasInTrash {
                pendingTrashIDs.removeAll { $0 == id }
                pendingTrashSet.remove(id)
                trashItems.removeAll { $0.id == id }
                trashChanged = true
            }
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
                pendingFavoriteOverrides[id] = (value: false, epoch: mutationEpoch)
                if !disablePhotoKitWritesForTesting {
                    Task { [weak self] in
                        try? await self?.photoService.setFavorite(false, for: id)
                    }
                }
            }
        }

        applyItemDelta(
            item: item,
            wasReviewed: wasReviewed,
            isNowReviewed: decision.previousWasReviewed,
            wasInTrash: wasInTrash,
            isNowInTrash: decision.previousWasInTrash
        )

        if trashChanged {
            pendingTrashDirty = true
            Task { await refreshTrashTotalBytes() }
        }
        pendingStatsDirty = true
        scheduleDeltaSave()
    }

    private func updateLocalFavoriteFlag(_ isFavorite: Bool, for id: String) {
        if var item = itemByID[id] {
            let oldFav = item.isFavorite
            item.isFavorite = isFavorite
            itemByID[id] = item
            if let idx = indexByID[id], idx < allItems.count {
                allItems[idx].isFavorite = isFavorite
            }
            counters.applyFavoriteChange(wasFavorite: oldFav, isNowFavorite: isFavorite)
        }
    }

    // MARK: - Trash Basket Actions

    func restoreFromTrash(id: String) {
        mutationEpoch &+= 1
        let wasReviewed = reviewedIDs.contains(id)
        let wasInTrash = pendingTrashSet.contains(id)

        pendingTrashIDs.removeAll { $0 == id }
        pendingTrashSet.remove(id)
        trashItems.removeAll { $0.id == id }
        if wasReviewed {
            reviewedIDs.remove(id)
            recordReviewedRemoved(id)
        }

        if let item = itemByID[id] {
            applyItemDelta(item: item, wasReviewed: wasReviewed, isNowReviewed: false, wasInTrash: wasInTrash, isNowInTrash: false)
        }
        pendingTrashDirty = true
        scheduleDeltaSave()
        Task { await refreshTrashTotalBytes() }
    }

    func restoreAllTrash() {
        mutationEpoch &+= 1
        let ids = pendingTrashIDs
        pendingTrashIDs.removeAll()
        pendingTrashSet.removeAll()
        trashItems.removeAll()
        trashTotalBytes = 0

        for id in ids {
            let wasReviewed = reviewedIDs.contains(id)
            if wasReviewed {
                reviewedIDs.remove(id)
                recordReviewedRemoved(id)
            }
            if let item = itemByID[id] {
                applyItemDelta(item: item, wasReviewed: wasReviewed, isNowReviewed: false, wasInTrash: true, isNowInTrash: false)
            }
        }
        pendingTrashDirty = true
        scheduleDeltaSave()
    }

    func deleteAllPendingTrash(l10n: AppLocalization) async {
        let idsToDelete = pendingTrashIDs
        guard !idsToDelete.isEmpty, !isDeletingTrash else { return }

        isDeletingTrash = true
        deleteErrorMessage = nil
        deleteSuccessMessage = nil
        defer { isDeletingTrash = false }

        let bytesMap = await sizeCache.batchSizes(for: idsToDelete)
        let bytesToFree = idsToDelete.reduce(Int64(0)) { $0 + (bytesMap[$1] ?? 0) }

        do {
            // Suppress redundant PHChange echo reload for 2s since we explicitly reload right below
            suppressObserverReloadUntil = Date().addingTimeInterval(2.0)
            try await photoService.deleteAssets(withIDs: idsToDelete)

            mutationEpoch &+= 1
            let deletedSet = Set(idsToDelete)
            pendingTrashIDs.removeAll { deletedSet.contains($0) }
            pendingTrashSet.subtract(deletedSet)
            rebuildTrashItemsCache()
            for id in idsToDelete {
                if reviewedIDs.remove(id) != nil {
                    recordReviewedRemoved(id)
                }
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
            pendingTrashDirty = true
            pendingStatsDirty = true
            await flushPendingSave()
            await reloadLibrary()
        } catch let nsError as NSError {
            suppressObserverReloadUntil = nil
            if nsError.domain == PHPhotosErrorDomain && nsError.code == PHPhotosError.userCancelled.rawValue {
                deleteErrorMessage = l10n.t("trash.delete.error.cancelled")
            } else {
                deleteErrorMessage = nsError.localizedDescription
            }
        }
    }

    func resetReviewedHistory() {
        mutationEpoch &+= 1
        reviewedIDs.removeAll()
        pendingAddReviewed.removeAll()
        pendingRemoveReviewed.removeAll()

        // Recompute counters & bucket reviewedCounts in a single fast pass
        for idx in monthBuckets.indices {
            monthBuckets[idx].reviewedCount = 0
        }
        for idx in albumBuckets.indices {
            albumBuckets[idx].reviewedCount = 0
        }

        let trashSet = pendingTrashSet
        var unrevAll = 0
        var unrevShot = 0
        var unrevVid = 0
        var unrevDay = 0
        for item in allItems where !trashSet.contains(item.id) {
            unrevAll += 1
            if item.isScreenshot { unrevShot += 1 }
            if item.isVideo { unrevVid += 1 }
            if counters.isOnThisDay(item) { unrevDay += 1 }
        }
        counters.reviewedExistingCount = 0
        counters.unreviewedAll = unrevAll
        counters.unreviewedScreenshots = unrevShot
        counters.unreviewedVideos = unrevVid
        counters.unreviewedOnThisDay = unrevDay

        let storeRef = localStore
        Task {
            await storeRef.clearAllReviewed()
        }
    }

    // MARK: - Coalesced O(1) SQLite WAL Delta Persistence

    private func recordReviewedAdded(_ id: String) {
        pendingRemoveReviewed.remove(id)
        pendingAddReviewed.insert(id)
    }

    private func recordReviewedRemoved(_ id: String) {
        pendingAddReviewed.remove(id)
        pendingRemoveReviewed.insert(id)
    }

    private func schedulePrefsDeltaSave() {
        pendingPrefsDirty = true
        scheduleDeltaSave()
    }

    private func scheduleDeltaSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self else { return }
            await self.flushPendingSave()
        }
    }

    func flushPendingSave() async {
        saveTask?.cancel()
        saveTask = nil

        let addRev = Array(pendingAddReviewed)
        let remRev = Array(pendingRemoveReviewed)
        let trashPayload: [String]? = pendingTrashDirty ? pendingTrashIDs : nil
        let statsPayload: CleanupStats? = pendingStatsDirty ? stats : nil
        let prefsPayload: AppPreferencesPayload? = pendingPrefsDirty ? AppPreferencesPayload(
            dailyGoal: dailyGoal,
            autoPlayVideos: autoPlayVideos,
            hapticsEnabled: hapticsEnabled,
            soundEffectsEnabled: soundEffectsEnabled,
            smartScanScope: smartScanScope
        ) : nil

        pendingAddReviewed.removeAll(keepingCapacity: true)
        pendingRemoveReviewed.removeAll(keepingCapacity: true)
        pendingTrashDirty = false
        pendingStatsDirty = false
        pendingPrefsDirty = false

        guard !addRev.isEmpty || !remRev.isEmpty || trashPayload != nil || statsPayload != nil || prefsPayload != nil else {
            return
        }

        await localStore.applyDelta(
            addReviewed: addRev,
            removeReviewed: remRev,
            pendingTrashIDs: trashPayload,
            stats: statsPayload,
            prefs: prefsPayload
        )
    }

    func flushForBackground() async {
        await flushPendingSave()
        await localStore.flushWAL()
    }
}
