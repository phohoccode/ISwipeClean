import AVFoundation
import Photos
#if canImport(UIKit)
import UIKit
typealias PlatformImage = UIImage
#else
import AppKit
typealias PlatformImage = NSImage
#endif

private struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
}

private final class ImageManagerBox: @unchecked Sendable {
    let manager: PHCachingImageManager

    init() {
        let mgr = PHCachingImageManager()
        mgr.allowsCachingHighQualityImages = false
        self.manager = mgr
    }
}

struct ImageLoadOutcome: @unchecked Sendable {
    let image: PlatformImage?
    let isInCloud: Bool
    let isDegraded: Bool
}

@MainActor
final class MediaLoaderService {
    static let shared = MediaLoaderService()

    private let managerBox = ImageManagerBox()
    private var preheatedAssets: [PHAsset] = []
    private var preheatedSize: CGSize = .zero

    @discardableResult
    func requestImage(
        for asset: PHAsset,
        targetSize: CGSize,
        contentMode: PHImageContentMode = .aspectFill,
        highQuality: Bool = false,
        completion: @escaping @MainActor (ImageLoadOutcome) -> Void
    ) -> PHImageRequestID {
        Self.performRequestImage(
            managerBox: managerBox,
            assetBox: UncheckedBox(value: asset),
            targetSize: targetSize,
            contentMode: contentMode,
            highQuality: highQuality,
            completion: completion
        )
    }

    func cancelRequest(_ requestID: PHImageRequestID) {
        guard requestID != PHInvalidImageRequestID else { return }
        managerBox.manager.cancelImageRequest(requestID)
    }

    func updatePreheating(assets: [PHAsset], targetSize: CGSize) {
        if !preheatedAssets.isEmpty {
            managerBox.manager.stopCachingImages(
                for: preheatedAssets,
                targetSize: preheatedSize,
                contentMode: .aspectFill,
                options: nil
            )
        }
        preheatedAssets = assets
        preheatedSize = targetSize

        guard !assets.isEmpty else { return }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        managerBox.manager.startCachingImages(
            for: assets,
            targetSize: targetSize,
            contentMode: .aspectFill,
            options: options
        )
    }

    func stopAllPreheating() {
        managerBox.manager.stopCachingImagesForAllAssets()
        preheatedAssets = []
    }

    @discardableResult
    func requestPlayerItem(
        for asset: PHAsset,
        completion: @escaping @MainActor (AVPlayerItem?, Bool) -> Void
    ) -> PHImageRequestID {
        Self.performRequestPlayerItem(
            managerBox: managerBox,
            assetBox: UncheckedBox(value: asset),
            completion: completion
        )
    }

    @discardableResult
    func requestLivePhoto(
        for asset: PHAsset,
        targetSize: CGSize,
        completion: @escaping @MainActor (PHLivePhoto?, Bool) -> Void
    ) -> PHImageRequestID {
        Self.performRequestLivePhoto(
            managerBox: managerBox,
            assetBox: UncheckedBox(value: asset),
            targetSize: targetSize,
            completion: completion
        )
    }

    // MARK: - Nonisolated PhotoKit Request Helpers (Swift 6 Safe)
    // Keeping resultHandler closures inside nonisolated static methods prevents Swift 6 from
    // inserting @MainActor executor assertions when PhotoKit invokes callbacks on background queues.

    private nonisolated static func performRequestImage(
        managerBox: ImageManagerBox,
        assetBox: UncheckedBox<PHAsset>,
        targetSize: CGSize,
        contentMode: PHImageContentMode,
        highQuality: Bool,
        completion: @escaping @MainActor (ImageLoadOutcome) -> Void
    ) -> PHImageRequestID {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = highQuality ? .highQualityFormat : .opportunistic
        options.resizeMode = highQuality ? .exact : .fast

        return managerBox.manager.requestImage(
            for: assetBox.value,
            targetSize: targetSize,
            contentMode: contentMode,
            options: options
        ) { image, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
            if cancelled { return }
            let isInCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
            let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            let outcome = ImageLoadOutcome(image: image, isInCloud: isInCloud, isDegraded: isDegraded)
            Task { @MainActor in
                completion(outcome)
            }
        }
    }

    private nonisolated static func performRequestPlayerItem(
        managerBox: ImageManagerBox,
        assetBox: UncheckedBox<PHAsset>,
        completion: @escaping @MainActor (AVPlayerItem?, Bool) -> Void
    ) -> PHImageRequestID {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .automatic

        return managerBox.manager.requestPlayerItem(forVideo: assetBox.value, options: options) { playerItem, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
            if cancelled { return }
            let isInCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
            let boxed = UncheckedBox(value: playerItem)
            Task { @MainActor in
                completion(boxed.value, isInCloud)
            }
        }
    }

    private nonisolated static func performRequestLivePhoto(
        managerBox: ImageManagerBox,
        assetBox: UncheckedBox<PHAsset>,
        targetSize: CGSize,
        completion: @escaping @MainActor (PHLivePhoto?, Bool) -> Void
    ) -> PHImageRequestID {
        let options = PHLivePhotoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat

        return managerBox.manager.requestLivePhoto(
            for: assetBox.value,
            targetSize: targetSize,
            contentMode: .aspectFill,
            options: options
        ) { livePhoto, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
            if cancelled { return }
            let isInCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
            let boxed = UncheckedBox(value: livePhoto)
            Task { @MainActor in
                completion(boxed.value, isInCloud)
            }
        }
    }
}
