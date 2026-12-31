import Photos
import PhotosUI
import SwiftUI
import UIKit

private struct LivePhotoSurface: UIViewRepresentable {
    let livePhoto: PHLivePhoto?
    let isPlaying: Bool
    let isMuted: Bool

    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFill
        view.clipsToBounds = true
        view.isMuted = isMuted
        view.livePhoto = livePhoto
        return view
    }

    func updateUIView(_ uiView: PHLivePhotoView, context: Context) {
        if uiView.livePhoto !== livePhoto {
            uiView.livePhoto = livePhoto
        }
        uiView.isMuted = isMuted

        if isPlaying {
            if !context.coordinator.wasPlaying {
                context.coordinator.wasPlaying = true
                uiView.startPlayback(with: .full)
            }
        } else {
            if context.coordinator.wasPlaying {
                context.coordinator.wasPlaying = false
                uiView.stopPlayback()
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var wasPlaying = false
    }
}

struct CardLivePhotoView: View {
    let assetID: String
    let isTopCard: Bool
    let isPlaying: Bool
    let isMuted: Bool
    let targetSize: CGSize

    @Environment(LibraryViewModel.self) private var library

    @State private var livePhoto: PHLivePhoto?
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID

    var body: some View {
        ZStack {
            if let livePhoto, isPlaying {
                LivePhotoSurface(
                    livePhoto: livePhoto,
                    isPlaying: isPlaying,
                    isMuted: isMuted
                )
                .transition(.opacity)
            }
        }
        .onAppear {
            if isTopCard {
                loadLivePhotoIfNeeded()
            }
        }
        .onDisappear {
            cancelLoad()
        }
        .onChange(of: isTopCard) { _, active in
            if active {
                loadLivePhotoIfNeeded()
            } else {
                cancelLoad()
            }
        }
        .onChange(of: assetID) { _, _ in
            cancelLoad()
            livePhoto = nil
            if isTopCard {
                loadLivePhotoIfNeeded()
            }
        }
    }

    private func loadLivePhotoIfNeeded() {
        guard livePhoto == nil,
              requestID == PHInvalidImageRequestID,
              let asset = library.photoService.asset(for: assetID) else { return }

        requestID = library.mediaLoader.requestLivePhoto(for: asset, targetSize: targetSize) { loaded, isInCloud in
            if isInCloud {
                library.markAssetInCloud(true, for: assetID)
            }
            if let loaded {
                livePhoto = loaded
            }
        }
    }

    private func cancelLoad() {
        if requestID != PHInvalidImageRequestID {
            library.mediaLoader.cancelRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
    }
}
