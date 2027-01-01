import Foundation
import Photos

enum LibraryChangeEvent: Sendable {
    case incremental(inserted: [MediaItem], removedIDs: [String], changed: [MediaItem])
    case fullReload
}

private final class FetchResultHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var fetchResult: PHFetchResult<PHAsset>?

    func set(_ result: PHFetchResult<PHAsset>?) {
        lock.lock()
        fetchResult = result
        lock.unlock()
    }

    func get() -> PHFetchResult<PHAsset>? {
        lock.lock()
        defer { lock.unlock() }
        return fetchResult
    }
}

private final class PhotoLibraryObserverProxy: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    private let fetchHolder: FetchResultHolder
    private let onEvent: @Sendable (LibraryChangeEvent) -> Void

    init(
        fetchHolder: FetchResultHolder,
        onEvent: @escaping @Sendable (LibraryChangeEvent) -> Void
    ) {
        self.fetchHolder = fetchHolder
        self.onEvent = onEvent
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        guard let current = fetchHolder.get() else {
            onEvent(.fullReload)
            return
        }
        guard let details = changeInstance.changeDetails(for: current) else {
            // Unrelated PhotoKit change (e.g., album metadata only or empty delta)
            return
        }

        fetchHolder.set(details.fetchResultAfterChanges)

        guard details.hasIncrementalChanges else {
            onEvent(.fullReload)
            return
        }

        let inserted = details.insertedObjects.map { MediaItem.from(asset: $0) }
        let removedIDs = details.removedObjects.map(\.localIdentifier)
        let changed = details.changedObjects.map { MediaItem.from(asset: $0) }

        guard !inserted.isEmpty || !removedIDs.isEmpty || !changed.isEmpty else {
            return
        }

        onEvent(.incremental(inserted: inserted, removedIDs: removedIDs, changed: changed))
    }
}

struct RawAlbumCollection: Sendable {
    let id: String
    let title: String
    let isSmartAlbum: Bool
    let systemImage: String
    let itemIDs: [String]
}

@MainActor
final class PhotoLibraryService {
    /// Bounded LRU cache of PHAssets to keep memory flat even when browsing/swiping 100k libraries.
    private var assetMap: [String: PHAsset] = [:]
    private var assetOrder: [String] = []
    private let maxCachedAssets: Int = 1_000

    private let fetchHolder = FetchResultHolder()
    private var observerProxy: PhotoLibraryObserverProxy?

    var authorizationStatus: PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    func requestAuthorization() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    func startObservingChanges(onEvent: @escaping @MainActor (LibraryChangeEvent) -> Void) {
        stopObservingChanges()
        let proxy = PhotoLibraryObserverProxy(fetchHolder: fetchHolder) { event in
            Task { @MainActor in
                onEvent(event)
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

    /// Fetches all image and video metadata off the main thread using fast POSIX date extraction.
    func fetchAllMediaItemsAsync() async -> [MediaItem] {
        let holder = fetchHolder
        let items = await Task.detached(priority: .userInitiated) {
            Self.fetchAllMediaItemsSync(holder: holder)
        }.value
        assetMap.removeAll(keepingCapacity: true)
        assetOrder.removeAll(keepingCapacity: true)
        return items
    }

    private nonisolated static func fetchAllMediaItemsSync(holder: FetchResultHolder) -> [MediaItem] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )

        let fetchResult = PHAsset.fetchAssets(with: options)
        holder.set(fetchResult)

        var items: [MediaItem] = []
        items.reserveCapacity(fetchResult.count)

        fetchResult.enumerateObjects { asset, _, _ in
            items.append(MediaItem.from(asset: asset))
        }
        return items
    }

    func fetchAlbumsAsync() async -> [RawAlbumCollection] {
        await Task.detached(priority: .utility) {
            Self.fetchAlbumsSync()
        }.value
    }

    private nonisolated static func fetchAlbumsSync() -> [RawAlbumCollection] {
        var result: [RawAlbumCollection] = []
        let assetOptions = PHFetchOptions()
        assetOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        assetOptions.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )

        // 1) User-created albums first
        let userAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        userAlbums.enumerateObjects { collection, _, _ in
            let title = collection.localizedTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { return }
            let assets = PHAsset.fetchAssets(in: collection, options: assetOptions)
            guard assets.count > 0 else { return }
            var ids: [String] = []
            ids.reserveCapacity(assets.count)
            assets.enumerateObjects { asset, _, _ in
                ids.append(asset.localIdentifier)
            }
            result.append(RawAlbumCollection(
                id: collection.localIdentifier,
                title: title,
                isSmartAlbum: false,
                systemImage: "rectangle.stack",
                itemIDs: ids
            ))
        }

        // 2) Curated Smart Albums
        let smartSubtypes: [(PHAssetCollectionSubtype, String)] = [
            (.smartAlbumFavorites, "heart.fill"),
            (.smartAlbumSelfPortraits, "person.crop.square"),
            (.smartAlbumLivePhotos, "livephoto"),
            (.smartAlbumBursts, "square.stack.3d.down.right"),
            (.smartAlbumPanoramas, "pano"),
            (.smartAlbumSlomoVideos, "slowmo"),
            (.smartAlbumTimelapses, "timelapse")
        ]

        for (subtype, symbol) in smartSubtypes {
            let fetched = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
            fetched.enumerateObjects { collection, _, _ in
                let title = collection.localizedTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !title.isEmpty else { return }
                let assets = PHAsset.fetchAssets(in: collection, options: assetOptions)
                guard assets.count > 0 else { return }
                var ids: [String] = []
                ids.reserveCapacity(assets.count)
                assets.enumerateObjects { asset, _, _ in
                    ids.append(asset.localIdentifier)
                }
                result.append(RawAlbumCollection(
                    id: collection.localIdentifier,
                    title: title,
                    isSmartAlbum: true,
                    systemImage: symbol,
                    itemIDs: ids
                ))
            }
        }

        return result
    }

    // MARK: - Bounded PHAsset Cache & Off-Main Batch Prefetch

    private func insertCachedAsset(_ asset: PHAsset) {
        let id = asset.localIdentifier
        if assetMap[id] == nil {
            assetOrder.append(id)
        }
        assetMap[id] = asset

        if assetMap.count > maxCachedAssets {
            let targetCount = maxCachedAssets * 4 / 5
            let removeCount = min(assetMap.count - targetCount, assetOrder.count)
            for i in 0..<removeCount {
                assetMap.removeValue(forKey: assetOrder[i])
            }
            assetOrder.removeFirst(removeCount)
        }
    }

    func asset(for id: String) -> PHAsset? {
        if let cached = assetMap[id] {
            return cached
        }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
        if let fetched {
            insertCachedAsset(fetched)
        }
        return fetched
    }

    func assets(for ids: [String]) -> [PHAsset] {
        let missing = ids.filter { assetMap[$0] == nil }
        if !missing.isEmpty {
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: missing, options: nil)
            fetchResult.enumerateObjects { asset, _, _ in
                self.insertCachedAsset(asset)
            }
        }
        return ids.compactMap { assetMap[$0] }
    }

    /// Batch-fetches missing PHAssets off the main thread so grids & swipe decks avoid 1-by-1 MainActor XPC stalls.
    func prefetchAssetsAsync(for ids: [String]) async {
        let missing = ids.filter { assetMap[$0] == nil }
        guard !missing.isEmpty else { return }

        struct AssetBox: @unchecked Sendable {
            let assets: [PHAsset]
        }

        let box = await Task.detached(priority: .userInitiated) {
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: missing, options: nil)
            var found: [PHAsset] = []
            found.reserveCapacity(fetchResult.count)
            fetchResult.enumerateObjects { asset, _, _ in
                found.append(asset)
            }
            return AssetBox(assets: found)
        }.value

        for asset in box.assets {
            insertCachedAsset(asset)
        }
    }

    func setFavorite(_ isFavorite: Bool, for assetID: String) async throws {
        try await Self.performSetFavorite(isFavorite, for: assetID)
        await prefetchAssetsAsync(for: [assetID])
    }

    func deleteAssets(withIDs ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        try await Self.performDeleteAssets(withIDs: ids)
        for id in ids {
            assetMap.removeValue(forKey: id)
        }
    }

    // MARK: - Nonisolated PhotoKit Change Blocks (Swift 6 Safe)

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
