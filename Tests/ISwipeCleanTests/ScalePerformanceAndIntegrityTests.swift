import Darwin
import Foundation
import Photos
import XCTest

private final class AtomicThermalBox: @unchecked Sendable {
    private let lock = NSLock()
    private var state: ProcessInfo.ThermalState
    private var evalCount: Int = 0

    init(_ initial: ProcessInfo.ThermalState = .nominal) {
        self.state = initial
    }

    func get() -> ProcessInfo.ThermalState {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    func set(_ newState: ProcessInfo.ThermalState) {
        lock.lock()
        state = newState
        lock.unlock()
    }

    @discardableResult
    func incrementEvalCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        evalCount += 1
        return evalCount
    }

    func getEvalCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return evalCount
    }
}

final class ScalePerformanceAndIntegrityTests: XCTestCase {

    // MARK: - Helpers

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ISwipeCleanTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    private func makeSyntheticLibrary(count: Int, now: Date = Date(timeIntervalSince1970: 1_798_761_600)) -> [MediaItem] {
        var items: [MediaItem] = []
        items.reserveCapacity(count)
        let todayYMD = MediaItem.fastLocalYMD(from: now)

        for i in 0..<count {
            let daysAgo = (i * 1500) / max(1, count)
            let created = now.addingTimeInterval(-Double(daysAgo) * 86_400 - Double(i % 86_400))
            let ymd: (year: Int, month: Int, day: Int)
            if i % 500 == 0 && i > 0 {
                // Guarantee deterministic On This Day entries
                ymd = (todayYMD.year - 1 - (i % 3), todayYMD.month, todayYMD.day)
            } else {
                ymd = MediaItem.fastLocalYMD(from: created)
            }

            let isVideo = (i % 10 == 0)
            let isScreenshot = (!isVideo && i % 7 == 0)
            let isLive = (!isVideo && !isScreenshot && i % 4 == 0)
            let isFav = (i % 15 == 0)
            let modDate = created.addingTimeInterval(Double((i % 5) * 60))

            items.append(MediaItem(
                id: "ASSET-\(i)",
                creationDate: created,
                modificationDate: modDate,
                mediaKind: isVideo ? .video : .image,
                duration: isVideo ? Double(10 + (i % 240)) : 0,
                pixelWidth: isVideo ? (i % 20 == 0 ? 3840 : 1920) : 4032,
                pixelHeight: isVideo ? (i % 20 == 0 ? 2160 : 1080) : 3024,
                isFavorite: isFav,
                isScreenshot: isScreenshot,
                isLivePhoto: isLive,
                isBurst: false,
                year: ymd.year,
                month: ymd.month,
                day: ymd.day
            ))
        }
        return items
    }

    private func currentResidentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return -1 }
        return Double(info.resident_size) / (1024.0 * 1024.0)
    }

    // MARK: - 1. SQLite WAL Mode, Delta Persistence & Integrity

    func testSQLiteWALModeAndDeltaPersistence() async throws {
        let dir = try makeTempDir()
        let dbURL = dir.appendingPathComponent("test.sqlite")
        let db = SQLiteDatabase(databaseURL: dbURL)

        let opened = await db.openIfNeeded()
        XCTAssertTrue(opened)
        let mode = await db.journalMode()
        XCTAssertEqual(mode, "wal", "SQLite must run in WAL journal mode")
        let okIntegrity = await db.integrityCheckPassed()
        XCTAssertTrue(okIntegrity)

        var stats = CleanupStats()
        stats.recordReview(kept: true)
        stats.recordConfirmedDeletion(count: 3, bytesFreed: 12_345_678)
        let prefs = AppPreferencesPayload(
            dailyGoal: 35,
            autoPlayVideos: false,
            hapticsEnabled: true,
            soundEffectsEnabled: false,
            smartScanScope: .last30Days
        )

        let delta1 = await db.applyAppStateDelta(
            addReviewed: ["A1", "A2", "A3"],
            removeReviewed: [],
            pendingTrashIDs: ["T1", "T2"],
            stats: stats,
            prefs: prefs
        )
        XCTAssertTrue(delta1)

        let delta2 = await db.applyAppStateDelta(
            addReviewed: ["A4"],
            removeReviewed: ["A2"],
            pendingTrashIDs: ["T2", "T3"],
            stats: nil,
            prefs: nil
        )
        XCTAssertTrue(delta2)

        await db.walCheckpointTruncate()
        await db.close()

        // Reopen with fresh SQLiteDatabase instance to confirm disk durability
        let dbReopened = SQLiteDatabase(databaseURL: dbURL)
        let loaded = await dbReopened.loadPersistedAppState()
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.reviewedIDs, Set(["A1", "A3", "A4"]))
        XCTAssertEqual(loaded?.pendingTrashIDs, ["T2", "T3"])
        XCTAssertEqual(loaded?.stats.totalBytesFreed, 12_345_678)
        XCTAssertEqual(loaded?.stats.totalDeletedCount, 3)
        XCTAssertEqual(loaded?.dailyGoal, 35)
        XCTAssertEqual(loaded?.autoPlayVideos, false)
        XCTAssertEqual(loaded?.soundEffectsEnabled, false)
        XCTAssertEqual(loaded?.smartScanScope, .last30Days)
        await dbReopened.close()
    }

    // MARK: - 2. Safe Legacy JSON Migration (state.json & asset_sizes.json -> SQLite WAL)

    func testLegacyJSONMigrationSafetyAndIdempotency() async throws {
        let dir = try makeTempDir()
        let dbURL = dir.appendingPathComponent("migrated.sqlite")
        let legacyStateURL = dir.appendingPathComponent("state.json")
        let legacySizesURL = dir.appendingPathComponent("asset_sizes.json")

        // Create legacy v2.0.2 state.json (WITHOUT smartScanScope field!)
        var legacyReviewed: Set<String> = []
        for i in 0..<2_000 { legacyReviewed.insert("REV-\(i)") }
        let legacyTrash = (0..<100).map { "TRASH-\($0)" }
        var legacyStats = CleanupStats()
        legacyStats.recordReview(kept: true)
        legacyStats.recordConfirmedDeletion(count: 15, bytesFreed: 987_654_321)

        struct V202LegacyState: Codable {
            let reviewedIDs: Set<String>
            let pendingTrashIDs: [String]
            let stats: CleanupStats
            let dailyGoal: Int
            let autoPlayVideos: Bool
            let hapticsEnabled: Bool
            let soundEffectsEnabled: Bool
        }
        let v202 = V202LegacyState(
            reviewedIDs: legacyReviewed,
            pendingTrashIDs: legacyTrash,
            stats: legacyStats,
            dailyGoal: 40,
            autoPlayVideos: true,
            hapticsEnabled: false,
            soundEffectsEnabled: true
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(v202).write(to: legacyStateURL)

        var legacySizes: [String: AssetFileInfo] = [:]
        for i in 0..<1_000 {
            legacySizes["ASSET-\(i)"] = AssetFileInfo(
                byteSize: Int64(100_000 + i * 1024),
                isLocallyAvailable: i % 5 != 0,
                formatLabel: i % 3 == 0 ? "MOV" : "HEIC"
            )
        }
        try JSONEncoder().encode(legacySizes).write(to: legacySizesURL)

        // Run migration via LocalStore & AssetSizeCache
        let db = SQLiteDatabase(databaseURL: dbURL)
        let store = LocalStore(database: db, legacyJSONURL: legacyStateURL)
        let sizeCache = AssetSizeCache(database: db, legacyJSONURL: legacySizesURL)

        let migratedState = await store.load()
        XCTAssertEqual(migratedState.reviewedIDs.count, 2_000)
        XCTAssertEqual(migratedState.pendingTrashIDs, legacyTrash)
        XCTAssertEqual(migratedState.stats.totalBytesFreed, 987_654_321)
        XCTAssertEqual(migratedState.dailyGoal, 40)
        XCTAssertEqual(migratedState.hapticsEnabled, false)
        XCTAssertEqual(migratedState.smartScanScope, .lastYear, "Default scope after migration must be 1 year")

        // Verify legacy file safely archived to .migrated.bak
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyStateURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacyStateURL.appendingPathExtension("migrated.bak").path))

        // Verify asset_sizes migration
        let sampleLookups = await sizeCache.lookupCachedRecords(for: ["ASSET-0", "ASSET-5", "ASSET-999"])
        XCTAssertEqual(sampleLookups["ASSET-0"]?.byteSize, 100_000)
        XCTAssertEqual(sampleLookups["ASSET-5"]?.isLocallyAvailable, false)
        XCTAssertEqual(sampleLookups["ASSET-999"]?.formatLabel, "MOV")
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacySizesURL.appendingPathExtension("migrated.bak").path))

        // Reopen from scratch: must load cleanly & idempotently from SQLite
        await db.close()
        let db2 = SQLiteDatabase(databaseURL: dbURL)
        let store2 = LocalStore(database: db2, legacyJSONURL: legacyStateURL)
        let reloaded = await store2.load()
        XCTAssertEqual(reloaded, migratedState)
        await db2.close()
    }

    // MARK: - 3. Crash Recovery & Database Corruption Quarantine

    func testCorruptionQuarantineAndMidScanCrashRecovery() async throws {
        let dir = try makeTempDir()
        let corruptURL = dir.appendingPathComponent("corrupt.sqlite")
        try Data("NOT_A_VALID_SQLITE_HEADER_CORRUPTED_BYTES".utf8).write(to: corruptURL)

        let recoveredDB = SQLiteDatabase(databaseURL: corruptURL)
        let opened = await recoveredDB.openIfNeeded()
        XCTAssertTrue(opened, "Corrupt DB must be quarantined and recreated cleanly")
        let integrity = await recoveredDB.integrityCheckPassed()
        XCTAssertTrue(integrity)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(files.contains { $0.contains(".corrupt-") }, "Corrupt file must be quarantined rather than silently dropped")
        await recoveredDB.close()

        // Mid-scan crash recovery: save partial checkpoint (status = "running") then cold-restart service
        let scanDBURL = dir.appendingPathComponent("scan_crash.sqlite")
        let scanDB = SQLiteDatabase(databaseURL: scanDBURL)
        let photos = makeSyntheticLibrary(count: 200).filter { !$0.isVideo }
        let counter = AtomicThermalBox(.nominal)

        let serviceBeforeCrash = SmartAnalysisService(
            database: scanDB,
            thermalProvider: { counter.get() },
            testEvaluator: { item in
                _ = counter.incrementEvalCount()
                let isDark = item.id.hasSuffix("3")
                let score = MediaQualityScore(
                    assetID: item.id,
                    sharpness: isDark ? 20 : 120,
                    brightness: isDark ? 0.04 : 0.55,
                    isBlurry: false,
                    isTooDark: isDark
                )
                return SmartPhotoEvaluation(quality: score, similarityBucket: nil)
            }
        )

        // Pause right after 1 chunk (simulate interruption)
        let ctrl1 = ScanController()
        let outcome1 = await serviceBeforeCrash.runBlurryOnlyScan(
            photos: photos,
            scope: .allLibrary,
            forceReset: false,
            controller: ctrl1
        ) { scanned, _ in
            if scanned >= 50 {
                ctrl1.pauseByUser()
            }
        }
        guard case let .paused(reason, scanned1, _, _) = outcome1 else {
            return XCTFail("Expected paused outcome, got \(outcome1)")
        }
        XCTAssertEqual(reason, .userPaused)
        XCTAssertGreaterThanOrEqual(scanned1, 50)
        await scanDB.close()

        // Simulate cold restart with a brand new SQLiteDatabase & SmartAnalysisService instance!
        let scanDBAfterCrash = SQLiteDatabase(databaseURL: scanDBURL)
        let evalsBeforeResume = counter.getEvalCount()
        let serviceAfterCrash = SmartAnalysisService(
            database: scanDBAfterCrash,
            thermalProvider: { .nominal },
            testEvaluator: { item in
                counter.incrementEvalCount()
                let isDark = item.id.hasSuffix("3")
                let score = MediaQualityScore(
                    assetID: item.id,
                    sharpness: isDark ? 20 : 120,
                    brightness: isDark ? 0.04 : 0.55,
                    isBlurry: false,
                    isTooDark: isDark
                )
                return SmartPhotoEvaluation(quality: score, similarityBucket: nil)
            }
        )

        let cp = await serviceAfterCrash.loadCheckpoint(kind: .blurry, scope: .allLibrary)
        XCTAssertNotNil(cp)
        XCTAssertEqual(cp?.scannedCount, scanned1)

        let ctrl2 = ScanController()
        let outcome2 = await serviceAfterCrash.runBlurryOnlyScan(
            photos: photos,
            scope: .allLibrary,
            forceReset: false,
            controller: ctrl2
        ) { _, _ in }

        guard case let .completed(finalResult) = outcome2 else {
            return XCTFail("Expected completed outcome after resume")
        }
        let nonScreenshotCount = photos.filter { !$0.isScreenshot }.count
        let evalsTotal = counter.getEvalCount()
        // Total evaluations across BOTH runs should equal nonScreenshotCount (ZERO redundant re-work!)
        XCTAssertEqual(evalsTotal, nonScreenshotCount, "Resumed scan must skip already-checkpointed photos")
        XCTAssertGreaterThan(evalsTotal, evalsBeforeResume)
        XCTAssertFalse(finalResult.lowQualityIDs.isEmpty)
        await scanDBAfterCrash.close()
    }

    // MARK: - 4. Cache Invalidation by (assetID, modificationDate, algoVersion)

    func testCacheInvalidationByAssetIDModDateAndAlgoVersion() async throws {
        let dir = try makeTempDir()
        let db = SQLiteDatabase(databaseURL: dir.appendingPathComponent("invalidation.sqlite"))
        let sizeCache = AssetSizeCache(database: db)

        // AssetSizeCache invalidation
        await sizeCache.putCachedRecord(CachedAssetSizeRecord(
            assetID: "P1",
            modificationTimestamp: 1000.0,
            schemaVersion: AssetSizeCache.currentSchemaVersion,
            info: AssetFileInfo(byteSize: 4_000_000, isLocallyAvailable: true, formatLabel: "HEIC")
        ))
        let hit = await sizeCache.lookupCachedRecords(for: ["P1"], modTimestamps: ["P1": 1000.0])
        XCTAssertEqual(hit["P1"]?.byteSize, 4_000_000)

        let missOnEdit = await sizeCache.lookupCachedRecords(for: ["P1"], modTimestamps: ["P1": 2500.0])
        XCTAssertNil(missOnEdit["P1"], "Edited asset with newer modificationDate must invalidate cached size")

        // SmartAnalysisService invalidation by modificationDate AND algoVersion
        let evalCounter = AtomicThermalBox(.nominal)
        let now = Date()
        var photo = MediaItem(
            id: "EDIT-1",
            creationDate: now,
            modificationDate: Date(timeIntervalSince1970: 1000.0),
            mediaKind: .image,
            duration: 0,
            pixelWidth: 4032,
            pixelHeight: 3024,
            isFavorite: false,
            isScreenshot: false,
            isLivePhoto: false,
            isBurst: false,
            year: 2027,
            month: 1,
            day: 1
        )

        let sV2 = SmartAnalysisService(
            database: db,
            algoVersion: 2,
            thermalProvider: { .nominal },
            testEvaluator: { item in
                evalCounter.incrementEvalCount()
                let score = MediaQualityScore(assetID: item.id, sharpness: 10, brightness: 0.5, isBlurry: true, isTooDark: false)
                return SmartPhotoEvaluation(quality: score, similarityBucket: nil)
            }
        )

        // Scan #1: evaluates photo (count = 1)
        _ = await sV2.runBlurryOnlyScan(photos: [photo], scope: .allLibrary, controller: ScanController()) { _, _ in }
        XCTAssertEqual(evalCounter.getEvalCount(), 1)

        // Scan #2 unchanged: cache hit (count remains 1)
        _ = await sV2.runBlurryOnlyScan(photos: [photo], scope: .allLibrary, controller: ScanController()) { _, _ in }
        XCTAssertEqual(evalCounter.getEvalCount(), 1)

        // Scan #3 after photo edited (modificationDate changed): cache miss -> re-evaluated (count = 2)
        photo = MediaItem(
            id: "EDIT-1",
            creationDate: now,
            modificationDate: Date(timeIntervalSince1970: 2000.0),
            mediaKind: .image,
            duration: 0,
            pixelWidth: 4032,
            pixelHeight: 3024,
            isFavorite: false,
            isScreenshot: false,
            isLivePhoto: false,
            isBurst: false,
            year: 2027,
            month: 1,
            day: 1
        )
        _ = await sV2.runBlurryOnlyScan(photos: [photo], scope: .allLibrary, controller: ScanController()) { _, _ in }
        XCTAssertEqual(evalCounter.getEvalCount(), 2)

        // Scan #4 with bumped algoVersion = 3: cache miss -> re-evaluated (count = 3)
        let sV3 = SmartAnalysisService(
            database: db,
            algoVersion: 3,
            thermalProvider: { .nominal },
            testEvaluator: { item in
                evalCounter.incrementEvalCount()
                let score = MediaQualityScore(assetID: item.id, sharpness: 95, brightness: 0.5, isBlurry: false, isTooDark: false)
                return SmartPhotoEvaluation(quality: score, similarityBucket: nil)
            }
        )
        _ = await sV3.runBlurryOnlyScan(photos: [photo], scope: .allLibrary, controller: ScanController()) { _, _ in }
        XCTAssertEqual(evalCounter.getEvalCount(), 3)
        await db.close()
    }

    // MARK: - 5. Undo History Integrity Across Multiple Deck Compactions

    @MainActor
    func testUndoIntegrityAcrossMultipleDeckCompactions() async throws {
        let dir = try makeTempDir()
        let db = SQLiteDatabase(databaseURL: dir.appendingPathComponent("undo.sqlite"))
        let store = LocalStore(database: db, legacyJSONURL: dir.appendingPathComponent("no.json"))
        let sizeCache = AssetSizeCache(database: db, legacyJSONURL: dir.appendingPathComponent("nosize.json"))
        let smart = SmartAnalysisService(database: db)

        let library = LibraryViewModel(localStore: store, sizeCache: sizeCache, smartService: smart)
        library.disablePhotoKitWritesForTesting = true
        let deckVM = SwipeDeckViewModel()
        deckVM.disablePreheatingForTesting = true
        let items = makeSyntheticLibrary(count: 2_000)
        await library.loadSnapshotForTesting(items: items)
        deckVM.setDeckForTesting(items)

        // Swipe 1,200 cards (triggers 2 compactions at threshold 512!)
        var expectedLast100IDs: [String] = []
        for i in 0..<1_200 {
            let action: SwipeAction = (i % 3 == 0) ? .trash : (i % 3 == 1 ? .keep : .favorite)
            if i >= 1_100 {
                expectedLast100IDs.append(items[i].id)
            }
            deckVM.performSwipe(action, library: library)
        }

        XCTAssertLessThan(deckVM.deckCursor, SwipeDeckViewModel.compactionThreshold)
        XCTAssertEqual(deckVM.remainingCount, 800)
        XCTAssertEqual(deckVM.undoStack.count, SwipeDeckViewModel.maxUndoHistory)

        // Now undo ALL 100 items in undoStack (crossing the compaction boundary!)
        for expectedID in expectedLast100IDs.reversed() {
            deckVM.undo(library: library)
            XCTAssertEqual(deckVM.topCard?.id, expectedID, "Undo must restore exact LIFO card even after compaction")
        }

        XCTAssertEqual(deckVM.remainingCount, 900)
        XCTAssertEqual(deckVM.undoStack.count, 0)

        // Verify counters match a fresh ground-truth LibrarySnapshot.build with ZERO drift!
        let groundTruth = LibrarySnapshot.build(
            items: library.allItems,
            reviewedIDs: library.reviewedIDs,
            pendingTrashSet: library.pendingTrashSet,
            monthByteCache: [:]
        )
        XCTAssertEqual(library.counters, groundTruth.counters, "O(1) incremental counters must match ground truth exactly")
        for idx in library.monthBuckets.indices {
            XCTAssertEqual(
                library.monthBuckets[idx].reviewedCount,
                groundTruth.monthBuckets[idx].reviewedCount,
                "MonthBucket reviewedCount must match ground truth after 1,200 swipes + 100 undos"
            )
        }
        await db.close()
    }

    // MARK: - 6. Race Condition Protection (Background Snapshot vs PHChange vs User Mutations)

    @MainActor
    func testRaceConditionProtectionBetweenSnapshotPHChangeAndUserSwipes() async throws {
        let dir = try makeTempDir()
        let db = SQLiteDatabase(databaseURL: dir.appendingPathComponent("race.sqlite"))
        let library = LibraryViewModel(
            localStore: LocalStore(database: db, legacyJSONURL: dir.appendingPathComponent("none.json")),
            sizeCache: AssetSizeCache(database: db, legacyJSONURL: dir.appendingPathComponent("none2.json")),
            smartService: SmartAnalysisService(database: db)
        )
        library.disablePhotoKitWritesForTesting = true

        let items = makeSyntheticLibrary(count: 5_000)
        await library.loadSnapshotForTesting(items: items)

        let startEpoch = library.mutationEpoch

        // Start a background snapshot commit while simultaneously mutating user state!
        let reloadTask = Task { @MainActor in
            await library.commitFetchedItems(items, expectedGeneration: nil, startEpoch: startEpoch)
        }

        // Concurrently swipe 40 items & favorite a non-favorite item
        let favCandidate = items.first { !$0.isFavorite }!
        library.markFavoritedAndKept(favCandidate)
        for i in 10..<50 {
            if i % 2 == 0 {
                library.stageForTrash(items[i])
            } else {
                library.markKept(items[i])
            }
        }

        await reloadTask.value

        // Verify ZERO mutations were overwritten by the overlapping background snapshot!
        XCTAssertTrue(library.reviewedIDs.contains(favCandidate.id))
        XCTAssertEqual(library.itemByID[favCandidate.id]?.isFavorite, true)
        for i in 10..<50 {
            if i % 2 == 0 {
                XCTAssertTrue(library.pendingTrashSet.contains(items[i].id))
            } else {
                XCTAssertTrue(library.reviewedIDs.contains(items[i].id))
            }
        }

        // Simulate stale PHChange arriving with old `isFavorite == false` for favCandidate
        var staleAsset = favCandidate
        staleAsset.isFavorite = false
        library.handlePhotoLibraryEvent(.incremental(inserted: [], removedIDs: [], changed: [staleAsset]))
        XCTAssertEqual(library.itemByID[favCandidate.id]?.isFavorite, true, "Pending favorite override must win over stale PHChange")

        // Simulate confirming PHChange arriving with `isFavorite == true` and newer modificationDate -> invalidates assetInfoCache
        library.assetInfoCache[favCandidate.id] = AssetFileInfo(byteSize: 1_234, isLocallyAvailable: true, formatLabel: "HEIC")
        var editedAsset = MediaItem(
            id: favCandidate.id,
            creationDate: favCandidate.creationDate,
            modificationDate: (favCandidate.modificationDate ?? .now).addingTimeInterval(300),
            mediaKind: favCandidate.mediaKind,
            duration: favCandidate.duration,
            pixelWidth: favCandidate.pixelWidth,
            pixelHeight: favCandidate.pixelHeight,
            isFavorite: true,
            isScreenshot: favCandidate.isScreenshot,
            isLivePhoto: favCandidate.isLivePhoto,
            isBurst: favCandidate.isBurst,
            year: favCandidate.year,
            month: favCandidate.month,
            day: favCandidate.day
        )
        editedAsset.isFavorite = true
        library.handlePhotoLibraryEvent(.incremental(inserted: [], removedIDs: [], changed: [editedAsset]))
        XCTAssertNil(library.assetInfoCache[favCandidate.id], "Modified PHChange must invalidate cached AssetFileInfo")

        let truth = LibrarySnapshot.build(
            items: library.allItems,
            reviewedIDs: library.reviewedIDs,
            pendingTrashSet: library.pendingTrashSet,
            monthByteCache: [:]
        )
        XCTAssertEqual(library.counters, truth.counters)
        await db.close()
    }

    // MARK: - 7. AI Scan Scope (30d / 1y / All) & Thermal Critical Auto-Pause + Exact Accuracy Resume

    func testAIScanScopeAndThermalCriticalAutoPauseAccuracy() async throws {
        let dir = try makeTempDir()
        let db = SQLiteDatabase(databaseURL: dir.appendingPathComponent("thermal.sqlite"))
        let now = Date()

        // Create 3 time buckets: 10d ago (60 photos), 180d ago (60 photos), 500d ago (60 photos)
        var photos: [MediaItem] = []
        let offsets: [(String, Double)] = [("D10", 10), ("D180", 180), ("D500", 500)]
        for (prefix, days) in offsets {
            for i in 0..<60 {
                let dt = now.addingTimeInterval(-days * 86_400 - Double(i * 10))
                let ymd = MediaItem.fastLocalYMD(from: dt)
                photos.append(MediaItem(
                    id: "\(prefix)-\(i)",
                    creationDate: dt,
                    modificationDate: dt,
                    mediaKind: .image,
                    duration: 0,
                    pixelWidth: 4032,
                    pixelHeight: 3024,
                    isFavorite: false,
                    isScreenshot: false,
                    isLivePhoto: false,
                    isBurst: false,
                    year: ymd.year,
                    month: ymd.month,
                    day: ymd.day
                ))
            }
        }

        // Verify scope filtering counts
        XCTAssertEqual(photos.filter { SmartScanScope.last30Days.includes(date: $0.creationDate, relativeTo: now) }.count, 60)
        XCTAssertEqual(photos.filter { SmartScanScope.lastYear.includes(date: $0.creationDate, relativeTo: now) }.count, 120)
        XCTAssertEqual(photos.filter { SmartScanScope.allLibrary.includes(date: $0.creationDate, relativeTo: now) }.count, 180)

        // Run uninterrupted reference scan for .lastYear to establish exact ground truth
        let refDB = SQLiteDatabase(databaseURL: dir.appendingPathComponent("ref.sqlite"))
        let evaluator: SmartPhotoTestEvaluator = { item in
            let idx = Int(item.id.split(separator: "-").last ?? "0") ?? 0
            let isBlurry = (idx % 10 == 0)
            let bucket = (idx < 6) ? "DUP-\(item.id.prefix(3))-\(idx / 2)" : nil
            return SmartPhotoEvaluation(
                quality: MediaQualityScore(assetID: item.id, sharpness: isBlurry ? 15 : 150, brightness: 0.5, isBlurry: isBlurry, isTooDark: false),
                similarityBucket: bucket
            )
        }
        let refService = SmartAnalysisService(database: refDB, thermalProvider: { .nominal }, testEvaluator: evaluator)
        let refOutcome = await refService.runSimilarScan(photos: photos, scope: .lastYear, controller: ScanController()) { _, _ in }
        guard case let .completed(refResult) = refOutcome else {
            return XCTFail("Reference scan failed")
        }

        // Now run with thermal state spiking to .critical after 55 photos!
        let thermal = AtomicThermalBox(.nominal)
        let thermalService = SmartAnalysisService(
            database: db,
            thermalProvider: { thermal.get() },
            testEvaluator: { item in
                let count = thermal.incrementEvalCount()
                if count == 55 {
                    thermal.set(.critical)
                }
                return evaluator(item)
            }
        )

        let pausedOutcome = await thermalService.runSimilarScan(photos: photos, scope: .lastYear, controller: ScanController()) { _, _ in }
        guard case let .paused(reason, scannedAtPause, totalAtPause, _) = pausedOutcome else {
            return XCTFail("Expected auto-pause on .critical thermal state, got \(pausedOutcome)")
        }
        XCTAssertEqual(reason, .thermalCritical)
        XCTAssertLessThan(scannedAtPause, totalAtPause)
        XCTAssertEqual(totalAtPause, 120)

        // Cool down to .nominal and resume!
        thermal.set(.nominal)
        let resumedOutcome = await thermalService.runSimilarScan(photos: photos, scope: .lastYear, controller: ScanController()) { _, _ in }
        guard case let .completed(resumedResult) = resumedOutcome else {
            return XCTFail("Expected completed outcome on resume after thermal cool-down")
        }

        // Assert ZERO accuracy loss vs uninterrupted scan
        XCTAssertEqual(Set(resumedResult.lowQualityIDs), Set(refResult.lowQualityIDs), "Thermal pause+resume must preserve 100% quality detection accuracy")
        XCTAssertEqual(Set(resumedResult.similarGroups.map(\.id)), Set(refResult.similarGroups.map(\.id)), "Thermal pause+resume must preserve 100% similar group accuracy")

        await refDB.close()
        await db.close()
    }

    // MARK: - 8. Regression: Limited Access, iCloud Photos & Heavy Video Fast Path

    @MainActor
    func testRegressionLimitedAccessICloudAndHeavyVideos() async throws {
        let dir = try makeTempDir()
        let db = SQLiteDatabase(databaseURL: dir.appendingPathComponent("regression.sqlite"))
        let sizeCache = AssetSizeCache(database: db)
        let library = LibraryViewModel(
            localStore: LocalStore(database: db, legacyJSONURL: dir.appendingPathComponent("none.json")),
            sizeCache: sizeCache,
            smartService: SmartAnalysisService(database: db)
        )
        library.disablePhotoKitWritesForTesting = true

        let items = makeSyntheticLibrary(count: 2_500)
        await library.loadSnapshotForTesting(items: items)

        // Stage 3 items for trash, then simulate Limited Access revoking 2 of them
        library.stageForTrash(items[0])
        library.stageForTrash(items[1])
        library.stageForTrash(items[2])
        XCTAssertEqual(library.trashCount, 3)

        let limitedSubset = Array(items.dropFirst(2)) // items[0] & items[1] no longer accessible
        await library.commitFetchedItems(limitedSubset)
        XCTAssertEqual(library.trashCount, 1, "Limited Access reconciliation must clean inaccessible trash items")
        XCTAssertEqual(library.pendingTrashIDs, [items[2].id])

        // iCloud photo persistence
        let cloudID = items[5].id
        await sizeCache.putCachedRecord(CachedAssetSizeRecord(
            assetID: cloudID,
            modificationTimestamp: items[5].modificationTimestamp,
            schemaVersion: AssetSizeCache.currentSchemaVersion,
            info: AssetFileInfo(byteSize: 8_500_000, isLocallyAvailable: true, formatLabel: "HEIC")
        ))
        library.assetInfoCache[cloudID] = AssetFileInfo(byteSize: 8_500_000, isLocallyAvailable: true, formatLabel: "HEIC")
        library.markAssetInCloud(true, for: cloudID)
        XCTAssertEqual(library.info(for: cloudID)?.isLocallyAvailable, false)
        XCTAssertEqual(library.info(for: cloudID)?.byteSize, 8_500_000)

        // Heavy Videos filter with > 150 uncached videos must resolve immediately using heuristic + cache
        let clock = ContinuousClock()
        var videoDeck: [MediaItem] = []
        let videoDuration = await clock.measure {
            videoDeck = await library.items(for: .heavyVideos, sortOrder: .largestFirst)
        }
        XCTAssertGreaterThan(videoDeck.count, 200)
        XCTAssertLessThan(videoDuration, .milliseconds(500), "Heavy Videos filter must open instantaneously without blocking on XPC")
        // Verify sorted descending by estimatedVideoBytes
        for i in 0..<(min(50, videoDeck.count - 1)) {
            XCTAssertGreaterThanOrEqual(videoDeck[i].estimatedVideoBytes, videoDeck[i + 1].estimatedVideoBytes)
        }

        // Oldest-first vs Newest-first chronological verification
        let newest = await library.items(for: .allUnreviewed, sortOrder: .newestFirst)
        let oldest = await library.items(for: .allUnreviewed, sortOrder: .oldestFirst)
        XCTAssertEqual(newest.first?.id, oldest.last?.id)
        XCTAssertEqual(newest.last?.id, oldest.first?.id)
        await db.close()
    }

    // MARK: - 9. REAL Measured Before (v2.0.2) vs After (v2.1.0) Benchmarks at 10k, 50k, 100k

    @MainActor
    func testRealBenchmarksBeforeVsAfter10k50k100k() async throws {
        let clock = ContinuousClock()
        let scales = [10_000, 50_000, 100_000]

        func ms(_ d: Duration) -> Double {
            Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
        }

        print("========== REAL BENCHMARK REPORT (BEFORE v2.0.2 vs AFTER v2.1.0) ==========")
        let startMemMB = currentResidentMemoryMB()
        print(String(format: "Baseline Resident Memory: %.1f MB", startMemMB))

        for n in scales {
            let dir = try makeTempDir()
            let db = SQLiteDatabase(databaseURL: dir.appendingPathComponent("bench-\(n).sqlite"))
            let items = makeSyntheticLibrary(count: n)
            let sampleAlbums = [
                RawAlbumCollection(id: "ALB-1", title: "Live", isSmartAlbum: true, systemImage: "livephoto", itemIDs: items.prefix(n / 2).map(\.id)),
                RawAlbumCollection(id: "ALB-2", title: "Favs", isSmartAlbum: true, systemImage: "heart.fill", itemIDs: items.filter(\.isFavorite).map(\.id))
            ]

            // --- A) Date Extraction (Calendar.dateComponents vs POSIX localtime_r) ---
            let sampleDates = items.compactMap(\.creationDate)
            let calendar = Calendar.current
            let beforeDateDur = clock.measure {
                var acc = 0
                for d in sampleDates {
                    let c = calendar.dateComponents([.year, .month, .day], from: d)
                    acc &+= (c.year ?? 0) + (c.month ?? 0) + (c.day ?? 0)
                }
                XCTAssertNotEqual(acc, 0)
            }
            let afterDateDur = clock.measure {
                var acc = 0
                for d in sampleDates {
                    let c = MediaItem.fastLocalYMD(from: d)
                    acc &+= c.year + c.month + c.day
                }
                XCTAssertNotEqual(acc, 0)
            }

            // --- B) Snapshot / Initial Indexing (v2.0.2 String(format:) + rebuild vs v2.1.0 LibrarySnapshot.build) ---
            var reviewedHalf: Set<String> = []
            reviewedHalf.reserveCapacity(n / 4)
            for i in 0..<(n / 4) { reviewedHalf.insert(items[i].id) }
            let trashSet: Set<String> = Set(items.suffix(50).map(\.id))

            let beforeIndexDur = clock.measure {
                var map: [String: MediaItem] = [:]
                for item in items { map[item.id] = item }
                var grouped: [String: [MediaItem]] = [:]
                for item in items {
                    grouped[item.yearMonthKey, default: []].append(item)
                }
                let _ = grouped.compactMap { _, arr -> MonthBucket? in
                    guard let first = arr.first else { return nil }
                    let rev = arr.reduce(0) { $0 + (reviewedHalf.contains($1.id) ? 1 : 0) }
                    return MonthBucket(year: first.year, month: first.month, totalCount: arr.count, reviewedCount: rev, itemIDs: arr.map(\.id), cachedBytes: nil)
                }.sorted { $0.year != $1.year ? $0.year > $1.year : $0.month > $1.month }
            }
            let afterIndexDur = clock.measure {
                let snap = LibrarySnapshot.build(
                    items: items,
                    reviewedIDs: reviewedHalf,
                    pendingTrashSet: trashSet,
                    monthByteCache: [:]
                )
                XCTAssertEqual(snap.items.count, n)
            }

            // --- C) Per-Swipe Hot Path (v2.0.2 removeFirst + rebuildMonth/AlbumBuckets vs v2.1.0 O(1) cursor + delta) ---
            let swipeTrials = n >= 100_000 ? 20 : 50
            var legacyDeck = items
            var legacyReviewed = reviewedHalf
            let legacyItemByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            let beforeSwipeTotal = clock.measure {
                for _ in 0..<swipeTrials {
                    let top = legacyDeck.removeFirst()
                    legacyReviewed.insert(top.id)
                    // Exact v2.0.2 rebuildMonthBuckets + rebuildAlbumBuckets
                    var grouped: [String: [MediaItem]] = [:]
                    for item in items {
                        grouped[item.yearMonthKey, default: []].append(item)
                    }
                    let _ = grouped.count
                    let validIDs = Set(legacyItemByID.keys)
                    for raw in sampleAlbums {
                        let existing = raw.itemIDs.filter { validIDs.contains($0) }
                        let _ = existing.reduce(0) { $0 + (legacyReviewed.contains($1) ? 1 : 0) }
                    }
                }
            }

            let library = LibraryViewModel(
                localStore: LocalStore(database: db, legacyJSONURL: dir.appendingPathComponent("x.json")),
                sizeCache: AssetSizeCache(database: db, legacyJSONURL: dir.appendingPathComponent("y.json")),
                smartService: SmartAnalysisService(database: db)
            )
            library.disablePhotoKitWritesForTesting = true
            await library.loadSnapshotForTesting(items: items, albums: sampleAlbums)
            let deckVM = SwipeDeckViewModel()
            deckVM.disablePreheatingForTesting = true
            deckVM.setDeckForTesting(items)

            let afterSwipeTotal = clock.measure {
                for i in 0..<swipeTrials {
                    deckVM.performSwipe(i % 2 == 0 ? .keep : .trash, library: library)
                }
            }

            // --- D) BrowseView + StatsView Body Render Counts (v2.0.2 6x+4x scans vs v2.1.0 O(1) LibraryCounters) ---
            let beforeRenderDur = clock.measure {
                let excluded = legacyReviewed.union(trashSet)
                let c1 = items.reduce(0) { $0 + (excluded.contains($1.id) ? 0 : 1) }
                let c2 = items.reduce(0) { $0 + (($1.isScreenshot && !excluded.contains($1.id)) ? 1 : 0) }
                let c3 = items.reduce(0) { $0 + (($1.isVideo && !excluded.contains($1.id)) ? 1 : 0) }
                let c4 = items.reduce(0) { $0 + ($1.isFavorite ? 1 : 0) }
                let c5 = items.reduce(0) { $0 + (legacyReviewed.contains($1.id) ? 1 : 0) }
                let c6 = items.reduce(0) { $0 + ($1.isVideo ? 1 : 0) }
                XCTAssertGreaterThanOrEqual(c1 + c2 + c3 + c4 + c5 + c6, 0)
            }
            let afterRenderDur = clock.measure {
                let c1 = library.unreviewedCount(for: .allUnreviewed)
                let c2 = library.unreviewedCount(for: .screenshots)
                let c3 = library.unreviewedCount(for: .heavyVideos)
                let c4 = library.counters.favoriteCount
                let c5 = library.reviewedExistingCount
                let c6 = library.counters.videoCount
                XCTAssertGreaterThanOrEqual(c1 + c2 + c3 + c4 + c5 + c6, 0)
            }

            // --- E) Persistence Write per Swipe (v2.0.2 full JSON rewrite of reviewedIDs vs v2.1.0 SQLite WAL O(1) delta) ---
            let persistedFull = PersistedAppState(reviewedIDs: reviewedHalf, pendingTrashIDs: Array(trashSet))
            let jsonURL = dir.appendingPathComponent("legacy_bench.json")
            let beforePersistDur = clock.measure {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                if let data = try? encoder.encode(persistedFull) {
                    try? data.write(to: jsonURL, options: [.atomic])
                }
            }
            _ = await db.saveFullAppState(persistedFull)
            let afterPersistDur = await clock.measure {
                _ = await db.applyAppStateDelta(
                    addReviewed: ["NEW-SWIPE-ID"],
                    removeReviewed: [],
                    pendingTrashIDs: nil,
                    stats: library.stats,
                    prefs: nil
                )
            }

            let memMB = currentResidentMemoryMB()
            let beforeSwipeAvg = ms(beforeSwipeTotal) / Double(swipeTrials)
            let afterSwipeAvg = ms(afterSwipeTotal) / Double(swipeTrials)

            print("""
            --- SCALE N = \(n) ---
            Date Extraction:  BEFORE \(String(format: "%.2f", ms(beforeDateDur))) ms  -> AFTER \(String(format: "%.2f", ms(afterDateDur))) ms  (\(String(format: "%.1f", ms(beforeDateDur) / max(0.001, ms(afterDateDur))))x faster)
            Initial Indexing: BEFORE \(String(format: "%.2f", ms(beforeIndexDur))) ms  -> AFTER \(String(format: "%.2f", ms(afterIndexDur))) ms  (\(String(format: "%.1f", ms(beforeIndexDur) / max(0.001, ms(afterIndexDur))))x faster)
            Per-Swipe Avg:    BEFORE \(String(format: "%.2f", beforeSwipeAvg)) ms  -> AFTER \(String(format: "%.4f", afterSwipeAvg)) ms  (\(String(format: "%.0f", beforeSwipeAvg / max(0.0001, afterSwipeAvg)))x faster)
            View Render Counts: BEFORE \(String(format: "%.2f", ms(beforeRenderDur))) ms -> AFTER \(String(format: "%.4f", ms(afterRenderDur))) ms
            Persist per Swipe:  BEFORE \(String(format: "%.2f", ms(beforePersistDur))) ms -> AFTER \(String(format: "%.2f", ms(afterPersistDur))) ms  (\(String(format: "%.1f", ms(beforePersistDur) / max(0.001, ms(afterPersistDur))))x faster)
            Resident Memory:  \(String(format: "%.1f", memMB)) MB
            """)

            // Release Gate Performance Assertions (real measured ceilings!)
            XCTAssertLessThan(afterSwipeAvg, 2.0, "Per-swipe hot path at N=\(n) must stay well below 8.3ms 120Hz frame budget")
            XCTAssertLessThan(ms(afterRenderDur), 1.0, "Browse/Stats O(1) counter reads at N=\(n) must be < 1ms")
            XCTAssertLessThan(ms(afterPersistDur), 25.0, "SQLite WAL delta persist at N=\(n) must be < 25ms")
            XCTAssertLessThan(afterSwipeAvg, beforeSwipeAvg, "v2.1.0 swipe must outperform v2.0.2")
            XCTAssertLessThan(ms(afterDateDur), ms(beforeDateDur), "fastLocalYMD must outperform Calendar.dateComponents")

            await db.close()
        }
        print("==========================================================================")
    }
}
