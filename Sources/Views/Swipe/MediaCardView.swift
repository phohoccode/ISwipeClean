import Photos
import SwiftUI
import UIKit

struct MediaCardView: View {
    let item: MediaItem
    let isTopCard: Bool
    let isVideoActive: Bool
    let isPlayingLivePhoto: Bool
    let isMuted: Bool
    let canCompare: Bool
    let dragOffset: CGSize
    let cardSize: CGSize
    let onToggleMute: () -> Void
    let onCompare: () -> Void
    let onInspect: () -> Void

    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n
    @Environment(\.displayScale) private var displayScale

    @State private var image: UIImage?
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID

    private var fileInfo: AssetFileInfo? {
        library.info(for: item.id)
    }

    var body: some View {
        ZStack {
            // Base clean background
            Color(.secondarySystemBackground)

            // Full-bleed Photo / Video thumbnail
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: cardSize.width, height: cardSize.height)
                    .clipped()
            } else {
                ProgressView()
                    .controlSize(.regular)
            }

            // Auto-playing looping video strictly for depth == 0
            if item.isVideo && isTopCard && library.autoPlayVideos {
                CardVideoView(
                    assetID: item.id,
                    isActive: isVideoActive,
                    isMuted: isMuted
                )
                .frame(width: cardSize.width, height: cardSize.height)
                .clipped()
            }

            // Live Photo motion playback on press-and-hold (depth == 0)
            if item.isLivePhoto && isTopCard {
                CardLivePhotoView(
                    assetID: item.id,
                    isTopCard: isTopCard,
                    isPlaying: isPlayingLivePhoto,
                    isMuted: isMuted,
                    targetSize: CGSize(
                        width: max(400, min(1400, cardSize.width * displayScale)),
                        height: max(500, min(2000, cardSize.height * displayScale))
                    )
                )
                .frame(width: cardSize.width, height: cardSize.height)
                .clipped()
            }

            // Subtle top & bottom gradients so Liquid Glass pills and metadata stay crisp on white photos
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [
                        .black.opacity(0.32),
                        .clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 76)

                Spacer(minLength: 0)

                LinearGradient(
                    colors: [
                        .clear,
                        .black.opacity(0.28),
                        .black.opacity(0.72)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 150)
            }
            .allowsHitTesting(false)

            // Top Liquid Glass Badges & Controls
            VStack(spacing: 0) {
                topOverlay
                    .padding(.horizontal, 14)
                    .padding(.top, 14)

                Spacer(minLength: 0)

                bottomMetadata
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
            }

            // Interactive Swipe Stamps (top card only)
            if isTopCard {
                swipeStampsOverlay
                    .allowsHitTesting(false)
            }
        }
        .frame(width: cardSize.width, height: cardSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(isTopCard ? 0.22 : 0.14), radius: isTopCard ? 18 : 10, x: 0, y: 10)
        .onAppear {
            loadImage()
            library.loadInfoIfNeeded(for: item.id)
        }
        .onDisappear {
            cancelImageLoad()
        }
        .onChange(of: item.id) { _, _ in
            cancelImageLoad()
            image = nil
            loadImage()
            library.loadInfoIfNeeded(for: item.id)
        }
    }

    // MARK: - Top Overlay (Liquid Glass Pills)

    private var topOverlay: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                // Left media type + compact 34pt circular status badges
                HStack(spacing: 6) {
                    mediaTypeBadge

                    if let info = fileInfo, !info.isLocallyAvailable {
                        Image(systemName: "icloud")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .glassEffect(.regular, in: .circle)
                            .accessibilityLabel(l10n.t("swipe.badge.icloud"))
                    }

                    if item.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.pink)
                            .frame(width: 34, height: 34)
                            .glassEffect(.regular.tint(.pink.opacity(0.18)), in: .circle)
                            .accessibilityLabel(l10n.t("swipe.badge.favorite"))
                    }
                }

                Spacer(minLength: 4)

                // Right size badge + mute + compare + zoom (single-line guaranteed + high-priority 36pt taps)
                HStack(spacing: 6) {
                    if let info = fileInfo, info.byteSize > 0 {
                        Text(SizeFormatter.compactString(fromBytes: info.byteSize))
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .glassEffect(.regular, in: .capsule)
                    }

                    if item.isVideo && isTopCard {
                        Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .contentShape(.circle)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .highPriorityGesture(
                                TapGesture().onEnded {
                                    onToggleMute()
                                }
                            )
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel(l10n.t(isMuted ? "swipe.action.unmute" : "swipe.action.mute"))
                    }

                    if isTopCard && canCompare {
                        Image(systemName: "rectangle.split.2x1")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .contentShape(.circle)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .highPriorityGesture(
                                TapGesture().onEnded {
                                    onCompare()
                                }
                            )
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel(l10n.t("compare.title"))
                    }

                    if isTopCard {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .contentShape(.circle)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .highPriorityGesture(
                                TapGesture().onEnded {
                                    onInspect()
                                }
                            )
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel(l10n.t("swipe.action.zoom"))
                    }
                }
            }
        }
    }

    private var mediaTypeBadge: some View {
        HStack(spacing: 5) {
            if item.isVideo {
                Image(systemName: "video.fill")
                    .font(.caption2.weight(.bold))
                Text(videoBadgeText)
                    .monospacedDigit()
            } else if item.isScreenshot {
                Image(systemName: "camera.viewfinder")
                    .font(.caption2.weight(.bold))
                Text(l10n.t("swipe.badge.screenshot"))
            } else if item.isLivePhoto {
                Image(systemName: "livephoto")
                    .font(.caption2.weight(.bold))
                    .symbolEffect(.pulse, isActive: isPlayingLivePhoto)
                Text(l10n.t(isPlayingLivePhoto ? "swipe.badge.live_playing" : "swipe.badge.live"))
            } else {
                Text(fileInfo?.formatLabel.isEmpty == false ? (fileInfo?.formatLabel ?? "HEIC") : "HEIC")
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 10)
        .frame(height: 34)
        .glassEffect(.regular, in: .capsule)
    }

    private var videoBadgeText: String {
        if let res = item.videoResolutionTag {
            return "\(res) • \(item.formattedDuration)"
        }
        return "\(l10n.t("swipe.badge.video")) • \(item.formattedDuration)"
    }

    // MARK: - Bottom Metadata

    private var bottomMetadata: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 5) {
                if let q = library.qualityScoreByID[item.id], q.isLowQuality {
                    HStack(spacing: 5) {
                        Image(systemName: q.isTooDark ? "moon.fill" : "aqi.medium")
                            .font(.caption2.weight(.bold))
                        Text(l10n.t(q.isTooDark ? "swipe.badge.dark" : "swipe.badge.blurry"))
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .glassEffect(.regular.tint(.orange.opacity(0.42)), in: .capsule)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(l10n.cardDateString(for: item.creationDate))
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 1)

                    HStack(spacing: 6) {
                        if let age = l10n.relativeAgeText(for: item.creationDate) {
                            Text(age)
                                .lineLimit(1)
                        }
                        if item.pixelWidth > 0 && item.pixelHeight > 0 {
                            Text("·")
                            Text("\(item.pixelWidth)×\(item.pixelHeight)")
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.84))
                    .minimumScaleFactor(0.85)
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Swipe Stamps

    private var swipeStampsOverlay: some View {
        let dx = dragOffset.width
        let dy = dragOffset.height
        let isVerticalUp = dy < -28 && abs(dy) > abs(dx) * 1.15

        let deleteAlpha = isVerticalUp ? 0 : min(1, max(0, (-dx - 22) / 90))
        let keepAlpha = isVerticalUp ? 0 : min(1, max(0, (dx - 22) / 90))
        let favoriteAlpha = isVerticalUp ? min(1, max(0, (-dy - 28) / 90)) : 0

        return ZStack {
            // Subtle directional edge tint
            if deleteAlpha > 0 {
                Color.red.opacity(0.18 * deleteAlpha)
            } else if keepAlpha > 0 {
                Color.green.opacity(0.16 * keepAlpha)
            } else if favoriteAlpha > 0 {
                Color.pink.opacity(0.18 * favoriteAlpha)
            }

            VStack {
                HStack {
                    if keepAlpha > 0.01 {
                        stampView(
                            title: l10n.t("swipe.stamp.keep"),
                            systemImage: "checkmark",
                            color: .green
                        )
                        .rotationEffect(.degrees(-12))
                        .opacity(keepAlpha)
                        .scaleEffect(0.86 + 0.14 * keepAlpha)
                    }

                    Spacer()

                    if deleteAlpha > 0.01 {
                        stampView(
                            title: l10n.t("swipe.stamp.delete"),
                            systemImage: "trash.fill",
                            color: .red
                        )
                        .rotationEffect(.degrees(12))
                        .opacity(deleteAlpha)
                        .scaleEffect(0.86 + 0.14 * deleteAlpha)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 74)

                Spacer()

                if favoriteAlpha > 0.01 {
                    stampView(
                        title: l10n.t("swipe.stamp.favorite"),
                        systemImage: "heart.fill",
                        color: .pink
                    )
                    .opacity(favoriteAlpha)
                    .scaleEffect(0.86 + 0.14 * favoriteAlpha)
                    .padding(.bottom, 86)
                }
            }
        }
    }

    private func stampView(title: String, systemImage: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.title3.weight(.heavy))
            Text(title)
                .font(.title3.weight(.heavy))
                .tracking(1.2)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(color)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(color, lineWidth: 2.5)
        )
    }

    // MARK: - Image Loading

    private func loadImage() {
        guard let asset = library.photoService.asset(for: item.id) else { return }
        let targetWidth = max(400, min(1400, cardSize.width * displayScale))
        let targetHeight = max(500, min(2000, cardSize.height * displayScale))
        let targetSize = CGSize(width: targetWidth, height: targetHeight)

        requestID = library.mediaLoader.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: .aspectFill,
            highQuality: false
        ) { outcome in
            if let loaded = outcome.image {
                image = loaded
            }
            if outcome.isInCloud {
                library.markAssetInCloud(true, for: item.id)
            }
        }
    }

    private func cancelImageLoad() {
        if requestID != PHInvalidImageRequestID {
            library.mediaLoader.cancelRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
    }
}
