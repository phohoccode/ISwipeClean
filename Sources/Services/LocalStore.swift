import Foundation

struct PersistedAppState: Codable, Sendable, Equatable {
    var reviewedIDs: Set<String> = []
    var pendingTrashIDs: [String] = []
    var stats: CleanupStats = CleanupStats()
    var dailyGoal: Int = 20
    var autoPlayVideos: Bool = true
    var hapticsEnabled: Bool = true
    var soundEffectsEnabled: Bool = true
    var smartScanScope: SmartScanScope = .lastYear

    init(
        reviewedIDs: Set<String> = [],
        pendingTrashIDs: [String] = [],
        stats: CleanupStats = CleanupStats(),
        dailyGoal: Int = 20,
        autoPlayVideos: Bool = true,
        hapticsEnabled: Bool = true,
        soundEffectsEnabled: Bool = true,
        smartScanScope: SmartScanScope = .lastYear
    ) {
        self.reviewedIDs = reviewedIDs
        self.pendingTrashIDs = pendingTrashIDs
        self.stats = stats
        self.dailyGoal = dailyGoal
        self.autoPlayVideos = autoPlayVideos
        self.hapticsEnabled = hapticsEnabled
        self.soundEffectsEnabled = soundEffectsEnabled
        self.smartScanScope = smartScanScope
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reviewedIDs = try c.decodeIfPresent(Set<String>.self, forKey: .reviewedIDs) ?? []
        pendingTrashIDs = try c.decodeIfPresent([String].self, forKey: .pendingTrashIDs) ?? []
        stats = try c.decodeIfPresent(CleanupStats.self, forKey: .stats) ?? CleanupStats()
        dailyGoal = try c.decodeIfPresent(Int.self, forKey: .dailyGoal) ?? 20
        autoPlayVideos = try c.decodeIfPresent(Bool.self, forKey: .autoPlayVideos) ?? true
        hapticsEnabled = try c.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? true
        soundEffectsEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundEffectsEnabled) ?? true
        smartScanScope = try c.decodeIfPresent(SmartScanScope.self, forKey: .smartScanScope) ?? .lastYear
    }
}

/// SQLite + WAL backed persistence store with safe transactional migration from legacy v1/v2.0 state.json.
actor LocalStore {
    static let shared = LocalStore()

    private let database: SQLiteDatabase
    private let legacyJSONURL: URL
    private let fileManager: FileManager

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
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            let folder = appSupport.appendingPathComponent("ISwipeClean", isDirectory: true)
            try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            self.legacyJSONURL = folder.appendingPathComponent("state.json", isDirectory: false)
        }
    }

    func load() async -> PersistedAppState {
        // 1) Primary path: SQLite + WAL
        if let state = await database.loadPersistedAppState() {
            return state
        }

        // 2) Safe one-time migration from legacy state.json (never loses user history)
        if fileManager.fileExists(atPath: legacyJSONURL.path),
           let data = try? Data(contentsOf: legacyJSONURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let legacy = try? decoder.decode(PersistedAppState.self, from: data) {
                let committed = await database.saveFullAppState(legacy)
                if committed {
                    archiveLegacyFile()
                }
                return legacy
            }
        }

        return PersistedAppState()
    }

    func save(_ state: PersistedAppState) async {
        _ = await database.saveFullAppState(state)
    }

    /// O(1) incremental persistence for swipe / undo / trash / settings updates.
    func applyDelta(
        addReviewed: [String] = [],
        removeReviewed: [String] = [],
        pendingTrashIDs: [String]? = nil,
        stats: CleanupStats? = nil,
        prefs: AppPreferencesPayload? = nil
    ) async {
        _ = await database.applyAppStateDelta(
            addReviewed: addReviewed,
            removeReviewed: removeReviewed,
            pendingTrashIDs: pendingTrashIDs,
            stats: stats,
            prefs: prefs
        )
    }

    func clearAllReviewed() async {
        _ = await database.clearAllReviewed()
    }

    func flushWAL() async {
        await database.walCheckpointTruncate()
    }

    private func archiveLegacyFile() {
        let backupURL = legacyJSONURL.appendingPathExtension("migrated.bak")
        if fileManager.fileExists(atPath: backupURL.path) {
            try? fileManager.removeItem(at: backupURL)
        }
        try? fileManager.moveItem(atPath: legacyJSONURL.path, toPath: backupURL.path)
    }
}
