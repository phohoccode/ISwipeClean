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

    func fetchAllMediaItems() -> [MediaItem] {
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

        var newMap: [String: PHAsset] = [:]
        newMap.reserveCapacity(fetchResult.count)

        let calendar = Calendar.current
        fetchResult.enumerateObjects { asset, _, _ in
            newMap[asset.localIdentifier] = asset
            items.append(MediaItem.from(asset: asset, calendar: calendar))
        }

        assetMap = newMap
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
        ids.compactMap { asset(for: $0) }
    }

    func existingAssetIDs(from ids: [String]) -> Set<String> {
        guard !ids.isEmpty else { return [] }
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var found: Set<String> = []
        found.reserveCapacity(fetchResult.count)
        fetchResult.enumerateObjects { asset, _, _ in
            found.insert(asset.localIdentifier)
        }
        return found
    }

    func setFavorite(_ isFavorite: Bool, for assetID: String) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
            guard let asset = fetchResult.firstObject else { return }
            let request = PHAssetChangeRequest(for: asset)
            request.isFavorite = isFavorite
        }
        if let updated = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject {
            assetMap[assetID] = updated
        }
    }

    func deleteAssets(withIDs ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        try await PHPhotoLibrary.shared().performChanges {
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            guard fetchResult.count > 0 else { return }
            PHAssetChangeRequest.deleteAssets(fetchResult)
        }
        for id in ids {
            assetMap.removeValue(forKey: id)
        }
    }
}
