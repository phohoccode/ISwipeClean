import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

struct CachedAssetSizeRecord: Sendable, Equatable {
    let assetID: String
    let modificationTimestamp: Double
    let schemaVersion: Int
    let info: AssetFileInfo
}

struct CachedQualityRecord: Sendable, Equatable {
    let assetID: String
    let modificationTimestamp: Double
    let algoVersion: Int
    let score: MediaQualityScore
}

struct SmartScanCheckpointRecord: Sendable, Equatable {
    let kind: String
    let scope: String
    let algoVersion: Int
    let status: String // "running", "paused", "completed"
    let scannedCount: Int
    let totalCount: Int
    let lastAssetID: String?
    let pauseReason: String?
    let updatedAt: Double
}

struct PersistedSimilarGroupRecord: Sendable, Equatable {
    let scope: String
    let algoVersion: Int
    let group: SimilarGroup
}

private final class SQLiteHandleBox: @unchecked Sendable {
    var handle: OpaquePointer?

    deinit {
        if let handle {
            sqlite3_close_v2(handle)
        }
    }
}

/// Thread-safe SQLite + WAL persistence engine for ISwipeClean (progress, asset sizes, AI caches & checkpoints).
/// Zero external dependencies — uses iOS system libsqlite3 directly.
actor SQLiteDatabase {
    static let shared = SQLiteDatabase()

    static let currentSchemaVersion: Int = 1

    private let handleBox = SQLiteHandleBox()
    private var db: OpaquePointer? {
        get { handleBox.handle }
        set { handleBox.handle = newValue }
    }
    private let databaseURL: URL
    private let isInMemory: Bool

    init(databaseURL: URL? = nil, inMemory: Bool = false) {
        self.isInMemory = inMemory
        if let databaseURL {
            self.databaseURL = databaseURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let folder = appSupport.appendingPathComponent("ISwipeClean", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            self.databaseURL = folder.appendingPathComponent("iswipeclean.sqlite", isDirectory: false)
        }
    }

    // MARK: - Lifecycle & Corruption Recovery

    @discardableResult
    func openIfNeeded() -> Bool {
        if db != nil { return true }

        let path = isInMemory ? ":memory:" : databaseURL.path
        if !isInMemory {
            let folder = databaseURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        if openConnection(at: path) {
            if configurePragmasAndSchema() {
                return true
            }
            closeInternal()
        }

        // Recovery path: quarantine corrupt database files and recreate cleanly
        guard !isInMemory else { return false }
        quarantineCorruptDatabaseFiles()
        if openConnection(at: path), configurePragmasAndSchema() {
            return true
        }
        closeInternal()
        return false
    }

    func close() {
        closeInternal()
    }

    func walCheckpointTruncate() {
        guard openIfNeeded(), let db else { return }
        sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil)
    }

    func journalMode() -> String {
        guard openIfNeeded(), let db else { return "" }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "PRAGMA journal_mode;", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW,
              let cStr = sqlite3_column_text(stmt, 0) else {
            return ""
        }
        return String(cString: cStr).lowercased()
    }

    func integrityCheckPassed() -> Bool {
        guard openIfNeeded(), let db else { return false }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "PRAGMA quick_check;", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW,
              let cStr = sqlite3_column_text(stmt, 0) else {
            return false
        }
        return String(cString: cStr).lowercased() == "ok"
    }

    private func openConnection(at path: String) -> Bool {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        if rc == SQLITE_OK, let handle {
            db = handle
            return true
        }
        if let handle {
            sqlite3_close_v2(handle)
        }
        return false
    }

    private func closeInternal() {
        if let db {
            sqlite3_close_v2(db)
            self.db = nil
        }
    }

    private func quarantineCorruptDatabaseFiles() {
        let fm = FileManager.default
        let suffix = ".corrupt-\(Int(Date().timeIntervalSince1970))"
        let paths = [
            databaseURL.path,
            databaseURL.path + "-wal",
            databaseURL.path + "-shm"
        ]
        for p in paths where fm.fileExists(atPath: p) {
            try? fm.moveItem(atPath: p, toPath: p + suffix)
        }
    }

    private func configurePragmasAndSchema() -> Bool {
        guard db != nil else { return false }
        // Configure WAL + durability + low lock contention
        if !isInMemory {
            guard execute("PRAGMA journal_mode = WAL;") else { return false }
        }
        guard execute("PRAGMA synchronous = NORMAL;"),
              execute("PRAGMA busy_timeout = 5000;"),
              execute("PRAGMA temp_store = MEMORY;"),
              execute("PRAGMA cache_size = -8000;"),
              execute("PRAGMA foreign_keys = ON;") else {
            return false
        }

        // Verify basic integrity before running DDL
        var checkStmt: OpaquePointer?
        defer { sqlite3_finalize(checkStmt) }
        if sqlite3_prepare_v2(db, "PRAGMA quick_check;", -1, &checkStmt, nil) == SQLITE_OK,
           sqlite3_step(checkStmt) == SQLITE_ROW,
           let cStr = sqlite3_column_text(checkStmt, 0) {
            if String(cString: cStr).lowercased() != "ok" {
                return false
            }
        } else {
            return false
        }

        let ddl = """
        CREATE TABLE IF NOT EXISTS schema_meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS app_kv (
            key TEXT PRIMARY KEY,
            blob BLOB NOT NULL
        );

        CREATE TABLE IF NOT EXISTS reviewed_assets (
            asset_id TEXT PRIMARY KEY,
            updated_at REAL NOT NULL
        );

        CREATE TABLE IF NOT EXISTS pending_trash (
            asset_id TEXT PRIMARY KEY,
            sort_order INTEGER NOT NULL,
            staged_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_pending_trash_order ON pending_trash(sort_order ASC);

        CREATE TABLE IF NOT EXISTS asset_sizes (
            asset_id TEXT PRIMARY KEY,
            mod_ts REAL NOT NULL,
            schema_version INTEGER NOT NULL,
            byte_size INTEGER NOT NULL,
            is_local INTEGER NOT NULL,
            format_label TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS ai_quality_cache (
            asset_id TEXT PRIMARY KEY,
            mod_ts REAL NOT NULL,
            algo_version INTEGER NOT NULL,
            sharpness REAL NOT NULL,
            brightness REAL NOT NULL,
            is_blurry INTEGER NOT NULL,
            is_too_dark INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_ai_quality_low ON ai_quality_cache(algo_version, is_blurry, is_too_dark);

        CREATE TABLE IF NOT EXISTS ai_similar_groups (
            scope TEXT NOT NULL,
            group_id TEXT NOT NULL,
            algo_version INTEGER NOT NULL,
            best_item_id TEXT NOT NULL,
            creation_ts REAL,
            item_ids_blob BLOB NOT NULL,
            sharpness_blob BLOB NOT NULL,
            bytes_blob BLOB NOT NULL,
            PRIMARY KEY (scope, group_id)
        );

        CREATE TABLE IF NOT EXISTS ai_scan_checkpoints (
            kind TEXT NOT NULL,
            scope TEXT NOT NULL,
            algo_version INTEGER NOT NULL,
            status TEXT NOT NULL,
            scanned_count INTEGER NOT NULL,
            total_count INTEGER NOT NULL,
            last_asset_id TEXT,
            pause_reason TEXT,
            updated_at REAL NOT NULL,
            PRIMARY KEY (kind, scope)
        );

        CREATE TABLE IF NOT EXISTS ai_scan_processed (
            kind TEXT NOT NULL,
            scope TEXT NOT NULL,
            asset_id TEXT NOT NULL,
            mod_ts REAL NOT NULL,
            algo_version INTEGER NOT NULL,
            PRIMARY KEY (kind, scope, asset_id)
        );
        """

        guard execute(ddl) else { return false }
        _ = execute("INSERT OR REPLACE INTO schema_meta (key, value) VALUES ('schema_version', '\(Self.currentSchemaVersion)');")
        return true
    }

    // MARK: - Transaction Helpers

    @discardableResult
    private func execute(_ sql: String) -> Bool {
        guard let db else { return false }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if let errMsg {
            sqlite3_free(errMsg)
        }
        return rc == SQLITE_OK
    }

    @discardableResult
    private func inTransaction(_ body: () -> Bool) -> Bool {
        guard openIfNeeded(), execute("BEGIN IMMEDIATE;") else { return false }
        let ok = body()
        if ok {
            if execute("COMMIT;") {
                return true
            }
            _ = execute("ROLLBACK;")
            return false
        } else {
            _ = execute("ROLLBACK;")
            return false
        }
    }

    // MARK: - App State (Reviewed, Trash, Stats, Preferences)

    func loadPersistedAppState() -> PersistedAppState? {
        guard openIfNeeded(), let db else { return nil }

        // Check if database has ever been initialized with app state
        let hasKV = getKVBlob(key: "meta.initialized") != nil
        let reviewed = loadReviewedIDsInternal(db: db)
        let trash = loadPendingTrashIDsInternal(db: db)

        if !hasKV && reviewed.isEmpty && trash.isEmpty {
            return nil
        }

        let decoder = PropertyListDecoder()
        let stats: CleanupStats = getKVBlob(key: "stats").flatMap {
            try? decoder.decode(CleanupStats.self, from: $0)
        } ?? CleanupStats()

        let prefs: AppPreferencesPayload = getKVBlob(key: "prefs").flatMap {
            try? decoder.decode(AppPreferencesPayload.self, from: $0)
        } ?? AppPreferencesPayload()

        return PersistedAppState(
            reviewedIDs: reviewed,
            pendingTrashIDs: trash,
            stats: stats,
            dailyGoal: prefs.dailyGoal,
            autoPlayVideos: prefs.autoPlayVideos,
            hapticsEnabled: prefs.hapticsEnabled,
            soundEffectsEnabled: prefs.soundEffectsEnabled,
            smartScanScope: prefs.smartScanScope
        )
    }

    @discardableResult
    func saveFullAppState(_ state: PersistedAppState) -> Bool {
        let now = Date().timeIntervalSince1970
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let statsBlob = try? encoder.encode(state.stats),
              let prefsBlob = try? encoder.encode(AppPreferencesPayload(
                dailyGoal: state.dailyGoal,
                autoPlayVideos: state.autoPlayVideos,
                hapticsEnabled: state.hapticsEnabled,
                soundEffectsEnabled: state.soundEffectsEnabled,
                smartScanScope: state.smartScanScope
              )) else {
            return false
        }

        return inTransaction {
            guard let db else { return false }
            guard execute("DELETE FROM reviewed_assets;"),
                  execute("DELETE FROM pending_trash;") else { return false }

            // Batch insert reviewed_assets
            var revStmt: OpaquePointer?
            defer { sqlite3_finalize(revStmt) }
            guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO reviewed_assets (asset_id, updated_at) VALUES (?, ?);", -1, &revStmt, nil) == SQLITE_OK else {
                return false
            }
            for id in state.reviewedIDs {
                sqlite3_reset(revStmt)
                sqlite3_clear_bindings(revStmt)
                sqlite3_bind_text(revStmt, 1, id, -1, sqliteTransient)
                sqlite3_bind_double(revStmt, 2, now)
                if sqlite3_step(revStmt) != SQLITE_DONE { return false }
            }

            // Batch insert pending_trash preserving order
            var trashStmt: OpaquePointer?
            defer { sqlite3_finalize(trashStmt) }
            guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO pending_trash (asset_id, sort_order, staged_at) VALUES (?, ?, ?);", -1, &trashStmt, nil) == SQLITE_OK else {
                return false
            }
            for (idx, id) in state.pendingTrashIDs.enumerated() {
                sqlite3_reset(trashStmt)
                sqlite3_clear_bindings(trashStmt)
                sqlite3_bind_text(trashStmt, 1, id, -1, sqliteTransient)
                sqlite3_bind_int64(trashStmt, 2, Int64(idx))
                sqlite3_bind_double(trashStmt, 3, now)
                if sqlite3_step(trashStmt) != SQLITE_DONE { return false }
            }

            guard setKVBlobInternal(db: db, key: "stats", data: statsBlob),
                  setKVBlobInternal(db: db, key: "prefs", data: prefsBlob),
                  setKVBlobInternal(db: db, key: "meta.initialized", data: Data([1])) else {
                return false
            }
            return true
        }
    }

    /// O(1) incremental mutation write — avoids rewriting 50,000+ reviewed IDs after every swipe!
    @discardableResult
    func applyAppStateDelta(
        addReviewed: [String],
        removeReviewed: [String],
        pendingTrashIDs: [String]?,
        stats: CleanupStats?,
        prefs: AppPreferencesPayload?
    ) -> Bool {
        let now = Date().timeIntervalSince1970
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let statsBlob = stats.flatMap { try? encoder.encode($0) }
        let prefsBlob = prefs.flatMap { try? encoder.encode($0) }

        return inTransaction {
            guard let db else { return false }

            if !addReviewed.isEmpty {
                var stmt: OpaquePointer?
                defer { sqlite3_finalize(stmt) }
                guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO reviewed_assets (asset_id, updated_at) VALUES (?, ?);", -1, &stmt, nil) == SQLITE_OK else {
                    return false
                }
                for id in addReviewed {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
                    sqlite3_bind_double(stmt, 2, now)
                    if sqlite3_step(stmt) != SQLITE_DONE { return false }
                }
            }

            if !removeReviewed.isEmpty {
                var stmt: OpaquePointer?
                defer { sqlite3_finalize(stmt) }
                guard sqlite3_prepare_v2(db, "DELETE FROM reviewed_assets WHERE asset_id = ?;", -1, &stmt, nil) == SQLITE_OK else {
                    return false
                }
                for id in removeReviewed {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
                    if sqlite3_step(stmt) != SQLITE_DONE { return false }
                }
            }

            if let pendingTrashIDs {
                guard execute("DELETE FROM pending_trash;") else { return false }
                if !pendingTrashIDs.isEmpty {
                    var stmt: OpaquePointer?
                    defer { sqlite3_finalize(stmt) }
                    guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO pending_trash (asset_id, sort_order, staged_at) VALUES (?, ?, ?);", -1, &stmt, nil) == SQLITE_OK else {
                        return false
                    }
                    for (idx, id) in pendingTrashIDs.enumerated() {
                        sqlite3_reset(stmt)
                        sqlite3_clear_bindings(stmt)
                        sqlite3_bind_text(stmt, 1, id, -1, sqliteTransient)
                        sqlite3_bind_int64(stmt, 2, Int64(idx))
                        sqlite3_bind_double(stmt, 3, now)
                        if sqlite3_step(stmt) != SQLITE_DONE { return false }
                    }
                }
            }

            if let statsBlob {
                guard setKVBlobInternal(db: db, key: "stats", data: statsBlob) else { return false }
            }
            if let prefsBlob {
                guard setKVBlobInternal(db: db, key: "prefs", data: prefsBlob) else { return false }
            }
            guard setKVBlobInternal(db: db, key: "meta.initialized", data: Data([1])) else { return false }
            return true
        }
    }

    @discardableResult
    func clearAllReviewed() -> Bool {
        inTransaction {
            execute("DELETE FROM reviewed_assets;")
        }
    }

    private func loadReviewedIDsInternal(db: OpaquePointer) -> Set<String> {
        var result: Set<String> = []
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT asset_id FROM reviewed_assets;", -1, &stmt, nil) == SQLITE_OK else {
            return result
        }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cStr = sqlite3_column_text(stmt, 0) {
                result.insert(String(cString: cStr))
            }
        }
        return result
    }

    private func loadPendingTrashIDsInternal(db: OpaquePointer) -> [String] {
        var result: [String] = []
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT asset_id FROM pending_trash ORDER BY sort_order ASC;", -1, &stmt, nil) == SQLITE_OK else {
            return result
        }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cStr = sqlite3_column_text(stmt, 0) {
                result.append(String(cString: cStr))
            }
        }
        return result
    }

    private func getKVBlob(key: String) -> Data? {
        guard let db else { return nil }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT blob FROM app_kv WHERE key = ?;", -1, &stmt, nil) == SQLITE_OK else {
            return nil
        }
        sqlite3_bind_text(stmt, 1, key, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        guard let bytes = sqlite3_column_blob(stmt, 0) else { return nil }
        let count = Int(sqlite3_column_bytes(stmt, 0))
        return Data(bytes: bytes, count: count)
    }

    private func setKVBlobInternal(db: OpaquePointer, key: String, data: Data) -> Bool {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO app_kv (key, blob) VALUES (?, ?);", -1, &stmt, nil) == SQLITE_OK else {
            return false
        }
        sqlite3_bind_text(stmt, 1, key, -1, sqliteTransient)
        let rc = data.withUnsafeBytes { ptr in
            sqlite3_bind_blob(stmt, 2, ptr.baseAddress, Int32(data.count), sqliteTransient)
        }
        guard rc == SQLITE_OK else { return false }
        return sqlite3_step(stmt) == SQLITE_DONE
    }

    // MARK: - Asset Sizes Cache (Invalidated by assetID + modificationTimestamp + schemaVersion)

    func loadAllAssetSizes(schemaVersion: Int) -> [String: CachedAssetSizeRecord] {
        guard openIfNeeded(), let db else { return [:] }
        var map: [String: CachedAssetSizeRecord] = [:]
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(
            db,
            "SELECT asset_id, mod_ts, schema_version, byte_size, is_local, format_label FROM asset_sizes WHERE schema_version = ?;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK else {
            return map
        }
        sqlite3_bind_int(stmt, 1, Int32(schemaVersion))
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idC = sqlite3_column_text(stmt, 0),
                  let fmtC = sqlite3_column_text(stmt, 5) else { continue }
            let id = String(cString: idC)
            let modTs = sqlite3_column_double(stmt, 1)
            let ver = Int(sqlite3_column_int(stmt, 2))
            let byteSize = sqlite3_column_int64(stmt, 3)
            let isLocal = sqlite3_column_int(stmt, 4) != 0
            let fmt = String(cString: fmtC)
            map[id] = CachedAssetSizeRecord(
                assetID: id,
                modificationTimestamp: modTs,
                schemaVersion: ver,
                info: AssetFileInfo(byteSize: byteSize, isLocallyAvailable: isLocal, formatLabel: fmt)
            )
        }
        return map
    }

    func fetchAssetSizes(for ids: [String], schemaVersion: Int) -> [String: CachedAssetSizeRecord] {
        guard openIfNeeded(), let db, !ids.isEmpty else { return [:] }
        var map: [String: CachedAssetSizeRecord] = [:]
        map.reserveCapacity(ids.count)

        let chunkSize = 400
        var start = 0
        while start < ids.count {
            let end = min(start + chunkSize, ids.count)
            let chunk = Array(ids[start..<end])
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let sql = "SELECT asset_id, mod_ts, schema_version, byte_size, is_local, format_label FROM asset_sizes WHERE schema_version = ? AND asset_id IN (\(placeholders));"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int(stmt, 1, Int32(schemaVersion))
                for (i, id) in chunk.enumerated() {
                    sqlite3_bind_text(stmt, Int32(i + 2), id, -1, sqliteTransient)
                }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    guard let idC = sqlite3_column_text(stmt, 0),
                          let fmtC = sqlite3_column_text(stmt, 5) else { continue }
                    let id = String(cString: idC)
                    map[id] = CachedAssetSizeRecord(
                        assetID: id,
                        modificationTimestamp: sqlite3_column_double(stmt, 1),
                        schemaVersion: Int(sqlite3_column_int(stmt, 2)),
                        info: AssetFileInfo(
                            byteSize: sqlite3_column_int64(stmt, 3),
                            isLocallyAvailable: sqlite3_column_int(stmt, 4) != 0,
                            formatLabel: String(cString: fmtC)
                        )
                    )
                }
            }
            sqlite3_finalize(stmt)
            start = end
        }
        return map
    }

    @discardableResult
    func upsertAssetSizes(_ records: [CachedAssetSizeRecord]) -> Bool {
        guard !records.isEmpty else { return true }
        return inTransaction {
            guard let db else { return false }
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            let sql = """
            INSERT OR REPLACE INTO asset_sizes (asset_id, mod_ts, schema_version, byte_size, is_local, format_label)
            VALUES (?, ?, ?, ?, ?, ?);
            """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
            for rec in records {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                sqlite3_bind_text(stmt, 1, rec.assetID, -1, sqliteTransient)
                sqlite3_bind_double(stmt, 2, rec.modificationTimestamp)
                sqlite3_bind_int(stmt, 3, Int32(rec.schemaVersion))
                sqlite3_bind_int64(stmt, 4, rec.info.byteSize)
                sqlite3_bind_int(stmt, 5, rec.info.isLocallyAvailable ? 1 : 0)
                sqlite3_bind_text(stmt, 6, rec.info.formatLabel, -1, sqliteTransient)
                if sqlite3_step(stmt) != SQLITE_DONE { return false }
            }
            return true
        }
    }

    @discardableResult
    func pruneAssetSizes(validIDs: Set<String>) -> Int {
        guard openIfNeeded(), let db else { return 0 }
        // Collect IDs in DB that are no longer in validIDs
        var stale: [String] = []
        var selectStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT asset_id FROM asset_sizes;", -1, &selectStmt, nil) == SQLITE_OK {
            while sqlite3_step(selectStmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(selectStmt, 0) {
                    let id = String(cString: cStr)
                    if !validIDs.contains(id) {
                        stale.append(id)
                    }
                }
            }
        }
        sqlite3_finalize(selectStmt)

        guard !stale.isEmpty else { return 0 }
        let ok = inTransaction {
            var delStmt: OpaquePointer?
            defer { sqlite3_finalize(delStmt) }
            guard sqlite3_prepare_v2(db, "DELETE FROM asset_sizes WHERE asset_id = ?;", -1, &delStmt, nil) == SQLITE_OK else {
                return false
            }
            for id in stale {
                sqlite3_reset(delStmt)
                sqlite3_clear_bindings(delStmt)
                sqlite3_bind_text(delStmt, 1, id, -1, sqliteTransient)
                if sqlite3_step(delStmt) != SQLITE_DONE { return false }
            }
            return true
        }
        return ok ? stale.count : 0
    }

    // MARK: - AI Quality Cache (Invalidated by assetID + modificationTimestamp + algoVersion)

    func loadQualityRecords(algoVersion: Int) -> [String: CachedQualityRecord] {
        guard openIfNeeded(), let db else { return [:] }
        var map: [String: CachedQualityRecord] = [:]
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT asset_id, mod_ts, algo_version, sharpness, brightness, is_blurry, is_too_dark FROM ai_quality_cache WHERE algo_version = ?;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return map }
        sqlite3_bind_int(stmt, 1, Int32(algoVersion))
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idC = sqlite3_column_text(stmt, 0) else { continue }
            let id = String(cString: idC)
            let score = MediaQualityScore(
                assetID: id,
                sharpness: sqlite3_column_double(stmt, 3),
                brightness: sqlite3_column_double(stmt, 4),
                isBlurry: sqlite3_column_int(stmt, 5) != 0,
                isTooDark: sqlite3_column_int(stmt, 6) != 0
            )
            map[id] = CachedQualityRecord(
                assetID: id,
                modificationTimestamp: sqlite3_column_double(stmt, 1),
                algoVersion: Int(sqlite3_column_int(stmt, 2)),
                score: score
            )
        }
        return map
    }

    func loadLowQualityScores(algoVersion: Int) -> [String: MediaQualityScore] {
        guard openIfNeeded(), let db else { return [:] }
        var map: [String: MediaQualityScore] = [:]
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
        SELECT asset_id, sharpness, brightness, is_blurry, is_too_dark
        FROM ai_quality_cache
        WHERE algo_version = ? AND (is_blurry = 1 OR is_too_dark = 1);
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return map }
        sqlite3_bind_int(stmt, 1, Int32(algoVersion))
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idC = sqlite3_column_text(stmt, 0) else { continue }
            let id = String(cString: idC)
            map[id] = MediaQualityScore(
                assetID: id,
                sharpness: sqlite3_column_double(stmt, 1),
                brightness: sqlite3_column_double(stmt, 2),
                isBlurry: sqlite3_column_int(stmt, 3) != 0,
                isTooDark: sqlite3_column_int(stmt, 4) != 0
            )
        }
        return map
    }

    @discardableResult
    func upsertQualityRecords(_ records: [CachedQualityRecord]) -> Bool {
        guard !records.isEmpty else { return true }
        return inTransaction {
            guard let db else { return false }
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            let sql = """
            INSERT OR REPLACE INTO ai_quality_cache
            (asset_id, mod_ts, algo_version, sharpness, brightness, is_blurry, is_too_dark)
            VALUES (?, ?, ?, ?, ?, ?, ?);
            """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
            for rec in records {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                sqlite3_bind_text(stmt, 1, rec.assetID, -1, sqliteTransient)
                sqlite3_bind_double(stmt, 2, rec.modificationTimestamp)
                sqlite3_bind_int(stmt, 3, Int32(rec.algoVersion))
                sqlite3_bind_double(stmt, 4, rec.score.sharpness)
                sqlite3_bind_double(stmt, 5, rec.score.brightness)
                sqlite3_bind_int(stmt, 6, rec.score.isBlurry ? 1 : 0)
                sqlite3_bind_int(stmt, 7, rec.score.isTooDark ? 1 : 0)
                if sqlite3_step(stmt) != SQLITE_DONE { return false }
            }
            return true
        }
    }

    @discardableResult
    func pruneAICaches(validIDs: Set<String>, currentAlgoVersion: Int) -> Bool {
        guard openIfNeeded(), let db else { return false }
        var staleQuality: [String] = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT asset_id, algo_version FROM ai_quality_cache;", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let idC = sqlite3_column_text(stmt, 0) {
                    let id = String(cString: idC)
                    let ver = Int(sqlite3_column_int(stmt, 1))
                    if ver != currentAlgoVersion || !validIDs.contains(id) {
                        staleQuality.append(id)
                    }
                }
            }
        }
        sqlite3_finalize(stmt)

        return inTransaction {
            if !staleQuality.isEmpty {
                var delStmt: OpaquePointer?
                defer { sqlite3_finalize(delStmt) }
                guard sqlite3_prepare_v2(db, "DELETE FROM ai_quality_cache WHERE asset_id = ?;", -1, &delStmt, nil) == SQLITE_OK else {
                    return false
                }
                for id in staleQuality {
                    sqlite3_reset(delStmt)
                    sqlite3_clear_bindings(delStmt)
                    sqlite3_bind_text(delStmt, 1, id, -1, sqliteTransient)
                    if sqlite3_step(delStmt) != SQLITE_DONE { return false }
                }
            }

            // Remove old algo versions from checkpoints / similar groups / processed
            _ = execute("DELETE FROM ai_similar_groups WHERE algo_version != \(currentAlgoVersion);")
            _ = execute("DELETE FROM ai_scan_checkpoints WHERE algo_version != \(currentAlgoVersion);")
            _ = execute("DELETE FROM ai_scan_processed WHERE algo_version != \(currentAlgoVersion);")
            return true
        }
    }

    // MARK: - AI Similar Groups Persistence

    func loadSimilarGroups(scope: String, algoVersion: Int) -> [SimilarGroup] {
        guard openIfNeeded(), let db else { return [] }
        let decoder = PropertyListDecoder()
        var groups: [SimilarGroup] = []
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
        SELECT group_id, best_item_id, creation_ts, item_ids_blob, sharpness_blob, bytes_blob
        FROM ai_similar_groups
        WHERE scope = ? AND algo_version = ?;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_text(stmt, 1, scope, -1, sqliteTransient)
        sqlite3_bind_int(stmt, 2, Int32(algoVersion))
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let gidC = sqlite3_column_text(stmt, 0),
                  let bestC = sqlite3_column_text(stmt, 1),
                  let idsPtr = sqlite3_column_blob(stmt, 3),
                  let sharpPtr = sqlite3_column_blob(stmt, 4),
                  let bytesPtr = sqlite3_column_blob(stmt, 5) else { continue }

            let gid = String(cString: gidC)
            let bestID = String(cString: bestC)
            let creationDate: Date? = sqlite3_column_type(stmt, 2) == SQLITE_NULL
                ? nil
                : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))

            let idsData = Data(bytes: idsPtr, count: Int(sqlite3_column_bytes(stmt, 3)))
            let sharpData = Data(bytes: sharpPtr, count: Int(sqlite3_column_bytes(stmt, 4)))
            let bytesData = Data(bytes: bytesPtr, count: Int(sqlite3_column_bytes(stmt, 5)))

            guard let itemIDs = try? decoder.decode([String].self, from: idsData),
                  let sharpness = try? decoder.decode([String: Double].self, from: sharpData),
                  let bytes = try? decoder.decode([String: Int64].self, from: bytesData) else { continue }

            groups.append(SimilarGroup(
                id: gid,
                itemIDs: itemIDs,
                bestItemID: bestID,
                creationDate: creationDate,
                sharpnessByID: sharpness,
                bytesByID: bytes
            ))
        }
        return groups
    }

    @discardableResult
    func replaceSimilarGroups(_ groups: [SimilarGroup], scope: String, algoVersion: Int) -> Bool {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return inTransaction {
            guard let db else { return false }
            var delStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM ai_similar_groups WHERE scope = ?;", -1, &delStmt, nil) == SQLITE_OK {
                sqlite3_bind_text(delStmt, 1, scope, -1, sqliteTransient)
                _ = sqlite3_step(delStmt)
            }
            sqlite3_finalize(delStmt)

            var insStmt: OpaquePointer?
            defer { sqlite3_finalize(insStmt) }
            let sql = """
            INSERT OR REPLACE INTO ai_similar_groups
            (scope, group_id, algo_version, best_item_id, creation_ts, item_ids_blob, sharpness_blob, bytes_blob)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?);
            """
            guard sqlite3_prepare_v2(db, sql, -1, &insStmt, nil) == SQLITE_OK else { return false }
            for group in groups {
                guard let idsData = try? encoder.encode(group.itemIDs),
                      let sharpData = try? encoder.encode(group.sharpnessByID),
                      let bytesData = try? encoder.encode(group.bytesByID) else { continue }
                sqlite3_reset(insStmt)
                sqlite3_clear_bindings(insStmt)
                sqlite3_bind_text(insStmt, 1, scope, -1, sqliteTransient)
                sqlite3_bind_text(insStmt, 2, group.id, -1, sqliteTransient)
                sqlite3_bind_int(insStmt, 3, Int32(algoVersion))
                sqlite3_bind_text(insStmt, 4, group.bestItemID, -1, sqliteTransient)
                if let date = group.creationDate {
                    sqlite3_bind_double(insStmt, 5, date.timeIntervalSince1970)
                } else {
                    sqlite3_bind_null(insStmt, 5)
                }
                _ = idsData.withUnsafeBytes { sqlite3_bind_blob(insStmt, 6, $0.baseAddress, Int32(idsData.count), sqliteTransient) }
                _ = sharpData.withUnsafeBytes { sqlite3_bind_blob(insStmt, 7, $0.baseAddress, Int32(sharpData.count), sqliteTransient) }
                _ = bytesData.withUnsafeBytes { sqlite3_bind_blob(insStmt, 8, $0.baseAddress, Int32(bytesData.count), sqliteTransient) }
                if sqlite3_step(insStmt) != SQLITE_DONE { return false }
            }
            return true
        }
    }

    // MARK: - AI Scan Checkpoints & Processed Set (Pause / Resume / Crash Recovery)

    func loadScanCheckpoint(kind: String, scope: String, algoVersion: Int) -> SmartScanCheckpointRecord? {
        guard openIfNeeded(), let db else { return nil }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
        SELECT kind, scope, algo_version, status, scanned_count, total_count, last_asset_id, pause_reason, updated_at
        FROM ai_scan_checkpoints
        WHERE kind = ? AND scope = ? AND algo_version = ?;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_text(stmt, 1, kind, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 2, scope, -1, sqliteTransient)
        sqlite3_bind_int(stmt, 3, Int32(algoVersion))
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }

        let status = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? "paused"
        let lastAsset = sqlite3_column_text(stmt, 6).map { String(cString: $0) }
        let pauseReason = sqlite3_column_text(stmt, 7).map { String(cString: $0) }

        return SmartScanCheckpointRecord(
            kind: kind,
            scope: scope,
            algoVersion: algoVersion,
            status: status,
            scannedCount: Int(sqlite3_column_int(stmt, 4)),
            totalCount: Int(sqlite3_column_int(stmt, 5)),
            lastAssetID: lastAsset,
            pauseReason: pauseReason,
            updatedAt: sqlite3_column_double(stmt, 8)
        )
    }

    func loadProcessedTimestamps(kind: String, scope: String, algoVersion: Int) -> [String: Double] {
        guard openIfNeeded(), let db else { return [:] }
        var map: [String: Double] = [:]
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT asset_id, mod_ts FROM ai_scan_processed WHERE kind = ? AND scope = ? AND algo_version = ?;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return map }
        sqlite3_bind_text(stmt, 1, kind, -1, sqliteTransient)
        sqlite3_bind_text(stmt, 2, scope, -1, sqliteTransient)
        sqlite3_bind_int(stmt, 3, Int32(algoVersion))
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let idC = sqlite3_column_text(stmt, 0) {
                map[String(cString: idC)] = sqlite3_column_double(stmt, 1)
            }
        }
        return map
    }

    @discardableResult
    func saveScanCheckpoint(
        _ checkpoint: SmartScanCheckpointRecord,
        newlyProcessed: [(assetID: String, modTs: Double)],
        newQualityRecords: [CachedQualityRecord],
        partialSimilarGroups: [SimilarGroup]? = nil
    ) -> Bool {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return inTransaction {
            guard let db else { return false }

            // 1) Upsert checkpoint metadata
            var cpStmt: OpaquePointer?
            defer { sqlite3_finalize(cpStmt) }
            let cpSQL = """
            INSERT OR REPLACE INTO ai_scan_checkpoints
            (kind, scope, algo_version, status, scanned_count, total_count, last_asset_id, pause_reason, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            guard sqlite3_prepare_v2(db, cpSQL, -1, &cpStmt, nil) == SQLITE_OK else { return false }
            sqlite3_bind_text(cpStmt, 1, checkpoint.kind, -1, sqliteTransient)
            sqlite3_bind_text(cpStmt, 2, checkpoint.scope, -1, sqliteTransient)
            sqlite3_bind_int(cpStmt, 3, Int32(checkpoint.algoVersion))
            sqlite3_bind_text(cpStmt, 4, checkpoint.status, -1, sqliteTransient)
            sqlite3_bind_int(cpStmt, 5, Int32(checkpoint.scannedCount))
            sqlite3_bind_int(cpStmt, 6, Int32(checkpoint.totalCount))
            if let lastID = checkpoint.lastAssetID {
                sqlite3_bind_text(cpStmt, 7, lastID, -1, sqliteTransient)
            } else {
                sqlite3_bind_null(cpStmt, 7)
            }
            if let reason = checkpoint.pauseReason {
                sqlite3_bind_text(cpStmt, 8, reason, -1, sqliteTransient)
            } else {
                sqlite3_bind_null(cpStmt, 8)
            }
            sqlite3_bind_double(cpStmt, 9, checkpoint.updatedAt)
            guard sqlite3_step(cpStmt) == SQLITE_DONE else { return false }

            // 2) Upsert newly processed asset timestamps
            if !newlyProcessed.isEmpty {
                var procStmt: OpaquePointer?
                defer { sqlite3_finalize(procStmt) }
                let procSQL = """
                INSERT OR REPLACE INTO ai_scan_processed (kind, scope, asset_id, mod_ts, algo_version)
                VALUES (?, ?, ?, ?, ?);
                """
                guard sqlite3_prepare_v2(db, procSQL, -1, &procStmt, nil) == SQLITE_OK else { return false }
                for entry in newlyProcessed {
                    sqlite3_reset(procStmt)
                    sqlite3_clear_bindings(procStmt)
                    sqlite3_bind_text(procStmt, 1, checkpoint.kind, -1, sqliteTransient)
                    sqlite3_bind_text(procStmt, 2, checkpoint.scope, -1, sqliteTransient)
                    sqlite3_bind_text(procStmt, 3, entry.assetID, -1, sqliteTransient)
                    sqlite3_bind_double(procStmt, 4, entry.modTs)
                    sqlite3_bind_int(procStmt, 5, Int32(checkpoint.algoVersion))
                    if sqlite3_step(procStmt) != SQLITE_DONE { return false }
                }
            }

            // 3) Upsert newly computed quality records
            if !newQualityRecords.isEmpty {
                var qStmt: OpaquePointer?
                defer { sqlite3_finalize(qStmt) }
                let qSQL = """
                INSERT OR REPLACE INTO ai_quality_cache
                (asset_id, mod_ts, algo_version, sharpness, brightness, is_blurry, is_too_dark)
                VALUES (?, ?, ?, ?, ?, ?, ?);
                """
                guard sqlite3_prepare_v2(db, qSQL, -1, &qStmt, nil) == SQLITE_OK else { return false }
                for rec in newQualityRecords {
                    sqlite3_reset(qStmt)
                    sqlite3_clear_bindings(qStmt)
                    sqlite3_bind_text(qStmt, 1, rec.assetID, -1, sqliteTransient)
                    sqlite3_bind_double(qStmt, 2, rec.modificationTimestamp)
                    sqlite3_bind_int(qStmt, 3, Int32(rec.algoVersion))
                    sqlite3_bind_double(qStmt, 4, rec.score.sharpness)
                    sqlite3_bind_double(qStmt, 5, rec.score.brightness)
                    sqlite3_bind_int(qStmt, 6, rec.score.isBlurry ? 1 : 0)
                    sqlite3_bind_int(qStmt, 7, rec.score.isTooDark ? 1 : 0)
                    if sqlite3_step(qStmt) != SQLITE_DONE { return false }
                }
            }

            // 4) Upsert partial similar groups if supplied
            if let partialSimilarGroups, !partialSimilarGroups.isEmpty {
                var gStmt: OpaquePointer?
                defer { sqlite3_finalize(gStmt) }
                let gSQL = """
                INSERT OR REPLACE INTO ai_similar_groups
                (scope, group_id, algo_version, best_item_id, creation_ts, item_ids_blob, sharpness_blob, bytes_blob)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?);
                """
                guard sqlite3_prepare_v2(db, gSQL, -1, &gStmt, nil) == SQLITE_OK else { return false }
                for group in partialSimilarGroups {
                    guard let idsData = try? encoder.encode(group.itemIDs),
                          let sharpData = try? encoder.encode(group.sharpnessByID),
                          let bytesData = try? encoder.encode(group.bytesByID) else { continue }
                    sqlite3_reset(gStmt)
                    sqlite3_clear_bindings(gStmt)
                    sqlite3_bind_text(gStmt, 1, checkpoint.scope, -1, sqliteTransient)
                    sqlite3_bind_text(gStmt, 2, group.id, -1, sqliteTransient)
                    sqlite3_bind_int(gStmt, 3, Int32(checkpoint.algoVersion))
                    sqlite3_bind_text(gStmt, 4, group.bestItemID, -1, sqliteTransient)
                    if let date = group.creationDate {
                        sqlite3_bind_double(gStmt, 5, date.timeIntervalSince1970)
                    } else {
                        sqlite3_bind_null(gStmt, 5)
                    }
                    _ = idsData.withUnsafeBytes { sqlite3_bind_blob(gStmt, 6, $0.baseAddress, Int32(idsData.count), sqliteTransient) }
                    _ = sharpData.withUnsafeBytes { sqlite3_bind_blob(gStmt, 7, $0.baseAddress, Int32(sharpData.count), sqliteTransient) }
                    _ = bytesData.withUnsafeBytes { sqlite3_bind_blob(gStmt, 8, $0.baseAddress, Int32(bytesData.count), sqliteTransient) }
                    if sqlite3_step(gStmt) != SQLITE_DONE { return false }
                }
            }

            return true
        }
    }

    @discardableResult
    func clearScanCheckpoint(kind: String, scope: String) -> Bool {
        inTransaction {
            guard let db else { return false }
            var s1: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM ai_scan_checkpoints WHERE kind = ? AND scope = ?;", -1, &s1, nil) == SQLITE_OK {
                sqlite3_bind_text(s1, 1, kind, -1, sqliteTransient)
                sqlite3_bind_text(s1, 2, scope, -1, sqliteTransient)
                _ = sqlite3_step(s1)
            }
            sqlite3_finalize(s1)

            var s2: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM ai_scan_processed WHERE kind = ? AND scope = ?;", -1, &s2, nil) == SQLITE_OK {
                sqlite3_bind_text(s2, 1, kind, -1, sqliteTransient)
                sqlite3_bind_text(s2, 2, scope, -1, sqliteTransient)
                _ = sqlite3_step(s2)
            }
            sqlite3_finalize(s2)
            return true
        }
    }
}

struct AppPreferencesPayload: Codable, Sendable, Equatable {
    var dailyGoal: Int = 20
    var autoPlayVideos: Bool = true
    var hapticsEnabled: Bool = true
    var soundEffectsEnabled: Bool = true
    var smartScanScope: SmartScanScope = .lastYear
}
