import AVKit
import Photos
import SwiftUI
import UIKit

struct ZoomPreviewSheet: View {
    let item: MediaItem
    let onRestoreFromTrash: (() -> Void)?

    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n
    @Environment(\.dismiss) private var dismiss

    @State private var fullImage: UIImage?
    @State private var videoPlayer: AVPlayer?
    @State private var imageRequestID: PHImageRequestID = PHInvalidImageRequestID
    @State private var videoRequestID: PHImageRequestID = PHInvalidImageRequestID

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    private var fileInfo: AssetFileInfo? {
        library.info(for: item.id)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if item.isVideo {
                    if let videoPlayer {
                        VideoPlayer(player: videoPlayer)
                            .ignoresSafeArea(edges: .horizontal)
                    } else {
                        ProgressView()
                            .tint(.white)
                    }
                } else {
                    if let fullImage {
                        GeometryReader { proxy in
                            Image(uiImage: fullImage)
                                .resizable()
                                .scaledToFit()
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .scaleEffect(scale)
                                .offset(offset)
                                .gesture(magnifyGesture)
                                .simultaneousGesture(scale > 1.01 ? panGesture : nil)
                                .onTapGesture(count: 2) {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                        if scale > 1.05 {
                                            scale = 1.0
                                            lastScale = 1.0
                                            offset = .zero
                                            lastOffset = .zero
                                        } else {
                                            scale = 2.6
                                            lastScale = 2.6
                                        }
                                    }
                                }
                        }
                    } else {
                        ProgressView()
                            .tint(.white)
                    }
                }

                // Bottom info + optional Restore CTA
                VStack {
                    Spacer()

                    VStack(spacing: 12) {
                        HStack(spacing: 6) {
                            Text(l10n.cardDateString(for: item.creationDate))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)

                            if item.pixelWidth > 0 && item.pixelHeight > 0 {
                                Text("·")
                                    .foregroundStyle(.white.opacity(0.6))
                                Text(l10n.t("zoom.dimensions", item.pixelWidth, item.pixelHeight))
                                    .font(.footnote)
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.85))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }

                            if let info = fileInfo, info.byteSize > 0 {
                                Text("·")
                                    .foregroundStyle(.white.opacity(0.6))
                                Text(SizeFormatter.compactString(fromBytes: info.byteSize))
                                    .font(.footnote.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .glassEffect(.regular, in: .capsule)
                        .padding(.horizontal, 16)

                        if let onRestoreFromTrash {
                            Button {
                                onRestoreFromTrash()
                                dismiss()
                            } label: {
                                Label(l10n.t("zoom.restore"), systemImage: "arrow.uturn.backward")
                                    .font(.headline)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.glassProminent)
                            .tint(.blue)
                            .controlSize(.large)
                            .padding(.horizontal, 20)
                        }
                    }
                    .padding(.bottom, 20)
                }
            }
            .navigationTitle(l10n.t("zoom.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(l10n.t("common.done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .onAppear {
            loadHighQualityMedia()
            library.loadInfoIfNeeded(for: item.id)
        }
        .onDisappear {
            cleanup()
        }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let next = lastScale * value.magnification
                scale = min(5.0, max(1.0, next))
            }
            .onEnded { _ in
                if scale <= 1.02 {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        scale = 1.0
                        lastScale = 1.0
                        offset = .zero
                        lastOffset = .zero
                    }
                } else {
                    lastScale = scale
                }
            }
    }

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                offset = CGSize(
                    width: lastOffset.width + value.translation.width,
                    height: lastOffset.height + value.translation.height
                )
            }
            .onEnded { _ in
                lastOffset = offset
            }
    }

    private func loadHighQualityMedia() {
        guard let asset = library.photoService.asset(for: item.id) else { return }
        if item.isVideo {
            videoRequestID = library.mediaLoader.requestPlayerItem(for: asset) { playerItem, _ in
                guard let playerItem else { return }
                let player = AVPlayer(playerItem: playerItem)
                videoPlayer = player
                player.play()
            }
        } else {
            imageRequestID = library.mediaLoader.requestImage(
                for: asset,
                targetSize: PHImageManagerMaximumSize,
                contentMode: .aspectFit,
                highQuality: true
            ) { outcome in
                if let img = outcome.image {
                    fullImage = img
                }
            }
        }
    }

    private func cleanup() {
        if imageRequestID != PHInvalidImageRequestID {
            library.mediaLoader.cancelRequest(imageRequestID)
            imageRequestID = PHInvalidImageRequestID
        }
        if videoRequestID != PHInvalidImageRequestID {
            library.mediaLoader.cancelRequest(videoRequestID)
            videoRequestID = PHInvalidImageRequestID
        }
        videoPlayer?.pause()
        videoPlayer = nil
    }
}
