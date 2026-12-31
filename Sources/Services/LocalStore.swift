import Foundation

struct PersistedAppState: Codable, Sendable, Equatable {
    var reviewedIDs: Set<String> = []
    var pendingTrashIDs: [String] = []
    var stats: CleanupStats = CleanupStats()
    var dailyGoal: Int = 20
    var autoPlayVideos: Bool = true
    var hapticsEnabled: Bool = true
    var soundEffectsEnabled: Bool = true

    init(
        reviewedIDs: Set<String> = [],
        pendingTrashIDs: [String] = [],
        stats: CleanupStats = CleanupStats(),
        dailyGoal: Int = 20,
        autoPlayVideos: Bool = true,
        hapticsEnabled: Bool = true,
        soundEffectsEnabled: Bool = true
    ) {
        self.reviewedIDs = reviewedIDs
        self.pendingTrashIDs = pendingTrashIDs
        self.stats = stats
        self.dailyGoal = dailyGoal
        self.autoPlayVideos = autoPlayVideos
        self.hapticsEnabled = hapticsEnabled
        self.soundEffectsEnabled = soundEffectsEnabled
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
    }
}

actor LocalStore {
    static let shared = LocalStore()

    private let fileURL: URL

    init(fileManager: FileManager = .default) {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let folder = appSupport.appendingPathComponent("ISwipeClean", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        self.fileURL = folder.appendingPathComponent("state.json", isDirectory: false)
    }

    func load() -> PersistedAppState {
        guard let data = try? Data(contentsOf: fileURL) else {
            return PersistedAppState()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(PersistedAppState.self, from: data)) ?? PersistedAppState()
    }

    func save(_ state: PersistedAppState) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}
