import AVFoundation
import Photos
import UIKit

private struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
}

struct ImageLoadOutcome: Sendable {
    let image: UIImage?
    let isInCloud: Bool
    let isDegraded: Bool
}

@MainActor
final class MediaLoaderService {
    static let shared = MediaLoaderService()

    private let imageManager = PHCachingImageManager()
    private var preheatedAssets: [PHAsset] = []
    private var preheatedSize: CGSize = .zero

    init() {
        imageManager.allowsCachingHighQualityImages = false
    }

    @discardableResult
    func requestImage(
        for asset: PHAsset,
        targetSize: CGSize,
        contentMode: PHImageContentMode = .aspectFill,
        highQuality: Bool = false,
        completion: @escaping @MainActor (ImageLoadOutcome) -> Void
    ) -> PHImageRequestID {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = highQuality ? .highQualityFormat : .opportunistic
        options.resizeMode = highQuality ? .exact : .fast

        return imageManager.requestImage(
            for: asset,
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

    func cancelRequest(_ requestID: PHImageRequestID) {
        guard requestID != PHInvalidImageRequestID else { return }
        imageManager.cancelImageRequest(requestID)
    }

    func updatePreheating(assets: [PHAsset], targetSize: CGSize) {
        if !preheatedAssets.isEmpty {
            imageManager.stopCachingImages(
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
        imageManager.startCachingImages(
            for: assets,
            targetSize: targetSize,
            contentMode: .aspectFill,
            options: options
        )
    }

    func stopAllPreheating() {
        imageManager.stopCachingImagesForAllAssets()
        preheatedAssets = []
    }

    @discardableResult
    func requestPlayerItem(
        for asset: PHAsset,
        completion: @escaping @MainActor (AVPlayerItem?, Bool) -> Void
    ) -> PHImageRequestID {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .automatic

        return imageManager.requestPlayerItem(forVideo: asset, options: options) { playerItem, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
            if cancelled { return }
            let isInCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
            let boxed = UncheckedBox(value: playerItem)
            Task { @MainActor in
                completion(boxed.value, isInCloud)
            }
        }
    }
}
