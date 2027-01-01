import Photos
import SwiftUI
import UIKit

struct TrashBasketView: View {
    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n

    let onGoSwipe: () -> Void

    @State private var inspectedItem: MediaItem?
    @State private var showRestoreAllConfirm = false
    @State private var hapticTrigger = 0

    private let columns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                CompactHeaderBar(title: l10n.t("trash.title")) {
                    if !library.trashItems.isEmpty {
                        Button {
                            showRestoreAllConfirm = true
                        } label: {
                            Text(l10n.t("trash.restore_all"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 14)
                                .frame(height: 36)
                                .contentShape(.capsule)
                                .glassEffect(.regular.interactive(), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .disabled(library.isDeletingTrash)
                    }
                }

                Group {
                    if library.trashItems.isEmpty {
                        emptyState
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                safetyNoticeBanner

                                if let success = library.deleteSuccessMessage {
                                    successBanner(success)
                                }

                                LazyVGrid(columns: columns, spacing: 4) {
                                    ForEach(library.trashItems) { item in
                                        TrashThumbnailCell(
                                            item: item,
                                            onTapInspect: {
                                                inspectedItem = item
                                            },
                                            onRestore: {
                                                withAnimation(.snappy(duration: 0.25)) {
                                                    library.restoreFromTrash(id: item.id)
                                                }
                                                if library.hapticsEnabled {
                                                    hapticTrigger &+= 1
                                                }
                                            }
                                        )
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .padding(.horizontal, 12)
                            .padding(.top, 4)
                            .padding(.bottom, 16)
                        }
                        .safeAreaInset(edge: .bottom) {
                            deleteFloatingBar
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .toolbar(.hidden, for: .navigationBar)
            .alert(
                l10n.t("trash.restore_all.confirm.title"),
                isPresented: $showRestoreAllConfirm
            ) {
                Button(l10n.t("common.cancel"), role: .cancel) {}
                Button(l10n.t("trash.restore_all.confirm.action", library.trashCount)) {
                    withAnimation(.snappy) {
                        library.restoreAllTrash()
                    }
                }
            } message: {
                Text(l10n.t("trash.restore_all.confirm.message", library.trashCount))
            }
            .alert(
                l10n.t("trash.delete.error.title"),
                isPresented: Binding(
                    get: { library.deleteErrorMessage != nil },
                    set: { if !$0 { library.deleteErrorMessage = nil } }
                )
            ) {
                Button(l10n.t("common.ok"), role: .cancel) {
                    library.deleteErrorMessage = nil
                }
            } message: {
                if let msg = library.deleteErrorMessage {
                    Text(msg)
                }
            }
            .sheet(item: $inspectedItem) { item in
                ZoomPreviewSheet(item: item) {
                    withAnimation(.snappy) {
                        library.restoreFromTrash(id: item.id)
                    }
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: hapticTrigger)
            .task(id: library.trashCount) {
                let initialBatch = Array(library.pendingTrashIDs.prefix(48))
                if !initialBatch.isEmpty {
                    await library.photoService.prefetchAssetsAsync(for: initialBatch)
                }
            }
        }
    }

    private var safetyNoticeBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "shield.checkered")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.blue)
                .padding(.top, 1)
            Text(l10n.t("trash.notice.recently_deleted"))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func successBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            Button {
                library.deleteSuccessMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var deleteFloatingBar: some View {
        VStack(spacing: 0) {
            Button {
                Task {
                    await library.deleteAllPendingTrash(l10n: l10n)
                }
            } label: {
                HStack(spacing: 10) {
                    if library.isDeletingTrash {
                        ProgressView()
                            .tint(.white)
                        Text(l10n.t("trash.cta.deleting"))
                            .fontWeight(.semibold)
                    } else {
                        Image(systemName: "trash.fill")
                            .fontWeight(.semibold)
                        Text(l10n.t(
                            "trash.cta.delete",
                            library.trashCount,
                            SizeFormatter.compactString(fromBytes: library.trashTotalBytes)
                        ))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .tint(.red)
            .controlSize(.large)
            .disabled(library.isDeletingTrash || library.trashItems.isEmpty)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            if let success = library.deleteSuccessMessage {
                successBanner(success)
                    .padding(.horizontal, 20)
            }

            Spacer()

            Image(systemName: "trash.slash")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                Text(l10n.t("trash.empty.title"))
                    .font(.title3.weight(.bold))
                Text(l10n.t("trash.empty.subtitle"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            Button(action: onGoSwipe) {
                Label(l10n.t("trash.empty.go_swipe"), systemImage: "rectangle.stack.fill")
                    .fontWeight(.semibold)
                    .padding(.horizontal, 16)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .padding(.top, 4)

            Spacer()
        }
    }
}

private struct TrashThumbnailCell: View {
    let item: MediaItem
    let onTapInspect: () -> Void
    let onRestore: () -> Void

    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n

    @State private var thumbnail: UIImage?
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID

    private var fileInfo: AssetFileInfo? {
        library.info(for: item.id)
    }

    var body: some View {
        GeometryReader { proxy in
            let side = proxy.size.width
            ZStack {
                Color(.secondarySystemFill)

                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .frame(width: side, height: side)
                        .clipped()
                }

                // Bottom gradient scrim for legible size/duration
                VStack {
                    Spacer()
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.78)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 40)
                }
                .allowsHitTesting(false)

                // Top badges & 1-tap restore button
                VStack {
                    HStack(alignment: .top) {
                        if item.isFavorite {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.pink)
                                .padding(5)
                                .background(.black.opacity(0.45), in: Circle())
                        }

                        Spacer(minLength: 0)

                        Button(action: onRestore) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 26, height: 26)
                                .background(.black.opacity(0.58), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(l10n.t("trash.restore_item"))
                    }
                    .padding(6)

                    Spacer(minLength: 0)

                    HStack(alignment: .bottom, spacing: 4) {
                        if let info = fileInfo, info.byteSize > 0 {
                            Text(SizeFormatter.compactString(fromBytes: info.byteSize))
                                .font(.system(size: 10, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }

                        Spacer(minLength: 2)

                        if item.isVideo {
                            Text(item.formattedDuration)
                                .font(.system(size: 10, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 5)
                }
            }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            .onTapGesture {
                onTapInspect()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipped()
        .onAppear {
            loadThumbnail()
            library.loadInfoIfNeeded(for: item.id)
        }
        .onDisappear {
            if requestID != PHInvalidImageRequestID {
                library.mediaLoader.cancelRequest(requestID)
                requestID = PHInvalidImageRequestID
            }
            thumbnail = nil
        }
    }

    private func loadThumbnail() {
        guard let asset = library.photoService.asset(for: item.id) else { return }
        requestID = library.mediaLoader.requestImage(
            for: asset,
            targetSize: CGSize(width: 360, height: 360),
            contentMode: .aspectFill,
            highQuality: false
        ) { outcome in
            if let img = outcome.image {
                thumbnail = img
            }
        }
    }
}
