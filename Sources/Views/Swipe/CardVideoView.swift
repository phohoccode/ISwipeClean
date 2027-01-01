import AVFoundation
import Observation
import Photos
import SwiftUI
import UIKit

final class PlayerLayerHostView: UIView {
    override static var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        playerLayer.videoGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private struct AVPlayerSurface: UIViewRepresentable {
    let player: AVPlayer?

    func makeUIView(context: Context) -> PlayerLayerHostView {
        let view = PlayerLayerHostView()
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerLayerHostView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

private final class VideoLoopObserver: NSObject, @unchecked Sendable {
    private let onEnd: @MainActor () -> Void

    init(onEnd: @escaping @MainActor () -> Void) {
        self.onEnd = onEnd
    }

    @objc func handleDidPlayToEnd(_ notification: Notification) {
        let callback = onEnd
        Task { @MainActor in
            callback()
        }
    }
}

@MainActor
private enum VideoAudioSessionCache {
    static var lastIsMuted: Bool?
}

@MainActor
@Observable
private final class CardVideoController {
    var player: AVPlayer?
    var isReadyToDisplay = false

    private var requestID: PHImageRequestID = PHInvalidImageRequestID
    private var loopObserver: VideoLoopObserver?
    private var activeAssetID: String?

    func sync(assetID: String, isActive: Bool, isMuted: Bool, library: LibraryViewModel) {
        guard isActive else {
            teardown(library: library)
            return
        }

        if activeAssetID == assetID, let player {
            updateAudioSessionIfNeeded(isMuted: isMuted)
            player.isMuted = isMuted
            player.play()
            return
        }

        teardown(library: library)
        activeAssetID = assetID

        guard let asset = library.photoService.asset(for: assetID) else { return }

        requestID = library.mediaLoader.requestPlayerItem(for: asset) { [weak self] playerItem, isInCloud in
            guard let self else { return }
            if isInCloud {
                library.markAssetInCloud(true, for: assetID)
            }
            guard self.activeAssetID == assetID, let playerItem else { return }

            let newPlayer = AVPlayer(playerItem: playerItem)
            self.updateAudioSessionIfNeeded(isMuted: isMuted)
            newPlayer.isMuted = isMuted
            newPlayer.actionAtItemEnd = .none

            let observer = VideoLoopObserver { [weak self] in
                guard let self, self.activeAssetID == assetID else { return }
                self.player?.seek(to: .zero)
                self.player?.play()
            }
            NotificationCenter.default.addObserver(
                observer,
                selector: #selector(VideoLoopObserver.handleDidPlayToEnd(_:)),
                name: .AVPlayerItemDidPlayToEndTime,
                object: playerItem
            )
            self.loopObserver = observer
            self.player = newPlayer
            withAnimation(.easeIn(duration: 0.18)) {
                self.isReadyToDisplay = true
            }
            newPlayer.play()
        }
    }

    func setMuted(_ isMuted: Bool) {
        updateAudioSessionIfNeeded(isMuted: isMuted)
        player?.isMuted = isMuted
    }

    private func updateAudioSessionIfNeeded(isMuted: Bool) {
        guard VideoAudioSessionCache.lastIsMuted != isMuted else { return }
        VideoAudioSessionCache.lastIsMuted = isMuted
        let session = AVAudioSession.sharedInstance()
        if isMuted {
            try? session.setCategory(.ambient, options: [.mixWithOthers])
        } else {
            // Allow video sound even when the iPhone hardware Ring/Silent switch is on Mute
            try? session.setCategory(.playback, options: [.mixWithOthers])
            try? session.setActive(true)
        }
    }

    func teardown(library: LibraryViewModel) {
        activeAssetID = nil
        if requestID != PHInvalidImageRequestID {
            library.mediaLoader.cancelRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
        if let observer = loopObserver {
            NotificationCenter.default.removeObserver(observer)
            loopObserver = nil
        }
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        isReadyToDisplay = false
    }
}

struct CardVideoView: View {
    let assetID: String
    let isActive: Bool
    let isMuted: Bool

    @Environment(LibraryViewModel.self) private var library
    @State private var controller = CardVideoController()

    var body: some View {
        ZStack {
            if let player = controller.player, controller.isReadyToDisplay {
                AVPlayerSurface(player: player)
                    .transition(.opacity)
            }
        }
        .onAppear {
            controller.sync(assetID: assetID, isActive: isActive, isMuted: isMuted, library: library)
        }
        .onDisappear {
            controller.teardown(library: library)
        }
        .onChange(of: isActive) { _, _ in
            controller.sync(assetID: assetID, isActive: isActive, isMuted: isMuted, library: library)
        }
        .onChange(of: assetID) { _, _ in
            controller.sync(assetID: assetID, isActive: isActive, isMuted: isMuted, library: library)
        }
        .onChange(of: isMuted) { _, newMuted in
            controller.setMuted(newMuted)
        }
    }
}
