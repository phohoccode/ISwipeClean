import Foundation
import Photos

private final class PhotoLibraryObserverProxy: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    private let onChange: @Sendable () -> Void

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        onChange()
    }
}

@MainActor
final class PhotoLibraryService {
    private var assetMap: [String: PHAsset] = [:]
    private var observerProxy: PhotoLibraryObserverProxy?

    var authorizationStatus: PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    func requestAuthorization() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    func startObservingChanges(onChange: @escaping @MainActor () -> Void) {
        stopObservingChanges()
        let proxy = PhotoLibraryObserverProxy {
            Task { @MainActor in
                onChange()
            }
        }
        observerProxy = proxy
        PHPhotoLibrary.shared().register(proxy)
    }

    func stopObservingChanges() {
        if let proxy = observerProxy {
            PHPhotoLibrary.shared().unregisterChangeObserver(proxy)
            observerProxy = nil
        }
    }

    /// Fetches all image and video metadata off the main thread so large libraries (5,000+ items) never hitch the UI.
    func fetchAllMediaItemsAsync() async -> [MediaItem] {
        let items = await Task.detached(priority: .userInitiated) {
            Self.fetchAllMediaItemsSync()
        }.value
        assetMap.removeAll(keepingCapacity: true)
        return items
    }

    private nonisolated static func fetchAllMediaItemsSync() -> [MediaItem] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )

        let fetchResult = PHAsset.fetchAssets(with: options)
        var items: [MediaItem] = []
        items.reserveCapacity(fetchResult.count)

        let calendar = Calendar.current
        fetchResult.enumerateObjects { asset, _, _ in
            items.append(MediaItem.from(asset: asset, calendar: calendar))
        }
        return items
    }

    func asset(for id: String) -> PHAsset? {
        if let cached = assetMap[id] {
            return cached
        }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
        if let fetched {
            assetMap[id] = fetched
        }
        return fetched
    }

    func assets(for ids: [String]) -> [PHAsset] {
        let missing = ids.filter { assetMap[$0] == nil }
        if !missing.isEmpty {
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: missing, options: nil)
            fetchResult.enumerateObjects { asset, _, _ in
                self.assetMap[asset.localIdentifier] = asset
            }
        }
        return ids.compactMap { assetMap[$0] }
    }

    func setFavorite(_ isFavorite: Bool, for assetID: String) async throws {
        try await Self.performSetFavorite(isFavorite, for: assetID)
        if let updated = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject {
            assetMap[assetID] = updated
        }
    }

    func deleteAssets(withIDs ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        try await Self.performDeleteAssets(withIDs: ids)
        for id in ids {
            assetMap.removeValue(forKey: id)
        }
    }

    // MARK: - Nonisolated PhotoKit Change Blocks (Swift 6 Safe)
    // PHPhotoLibrary invokes performChanges closures on its internal background transaction queue.
    // Keeping these static methods nonisolated prevents Swift 6 from attaching @MainActor runtime assertions.

    private nonisolated static func performSetFavorite(_ isFavorite: Bool, for assetID: String) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
            guard let asset = fetchResult.firstObject else { return }
            let request = PHAssetChangeRequest(for: asset)
            request.isFavorite = isFavorite
        }
    }

    private nonisolated static func performDeleteAssets(withIDs ids: [String]) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            guard fetchResult.count > 0 else { return }
            PHAssetChangeRequest.deleteAssets(fetchResult)
        }
    }
}
