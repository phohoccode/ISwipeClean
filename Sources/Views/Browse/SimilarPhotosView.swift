import Photos
import SwiftUI
import UIKit

struct SimilarPhotosView: View {
    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n
    @Environment(\.dismiss) private var dismiss

    let onOpenTrash: () -> Void

    /// Stores user-selected KEEP asset IDs per group ID (defaults to each group's bestItemID).
    @State private var keepSelectionsByGroup: [String: Set<String>] = [:]
    @State private var inspectedItem: MediaItem?
    @State private var showCleanAllConfirm = false
    @State private var hapticTrigger = 0

    var body: some View {
        NavigationStack {
            Group {
                if library.smartScanProgress.isScanning && library.smartScanProgress.kind == .similar {
                    scanningView
                } else if library.similarGroups.isEmpty {
                    emptyView
                } else {
                    ScrollView {
                        LazyVStack(spacing: 16) {
                            summaryHeaderCard

                            ForEach(library.similarGroups) { group in
                                SimilarGroupCard(
                                    group: group,
                                    keepIDs: keepIDs(for: group),
                                    onToggleKeep: { assetID in
                                        toggleKeep(assetID, in: group)
                                    },
                                    onInspect: { item in
                                        inspectedItem = item
                                    },
                                    onCleanGroup: {
                                        cleanGroup(group)
                                    }
                                )
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, 24)
                    }
                    .safeAreaInset(edge: .bottom) {
                        cleanAllFloatingBar
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(l10n.t("similar.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !(library.smartScanProgress.isScanning && library.smartScanProgress.kind == .similar) {
                        Button {
                            library.runSimilarScan(force: true)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(l10n.t("common.done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                if !library.hasCompletedSimilarScan && !(library.smartScanProgress.isScanning && library.smartScanProgress.kind == .similar) {
                    library.runSimilarScan()
                }
            }
            .sheet(item: $inspectedItem) { item in
                ZoomPreviewSheet(item: item, onRestoreFromTrash: nil)
            }
            .alert(
                l10n.t("similar.clean_all.confirm.title"),
                isPresented: $showCleanAllConfirm
            ) {
                Button(l10n.t("common.cancel"), role: .cancel) {}
                Button(l10n.t("similar.clean_all.confirm.action", totalSelectedTrashCount)) {
                    cleanAllGroups()
                }
            } message: {
                Text(l10n.t(
                    "similar.clean_all.confirm.message",
                    totalSelectedTrashCount,
                    SizeFormatter.compactString(fromBytes: totalSelectedSavingsBytes)
                ))
            }
            .sensoryFeedback(.impact(weight: .medium), trigger: hapticTrigger)
        }
    }

    // MARK: - Selection Helpers

    private func keepIDs(for group: SimilarGroup) -> Set<String> {
        if let custom = keepSelectionsByGroup[group.id] {
            return custom
        }
        return [group.bestItemID]
    }

    private func toggleKeep(_ assetID: String, in group: SimilarGroup) {
        var current = keepIDs(for: group)
        if current.contains(assetID) {
            // Allow deselecting, even all if user truly wants to trash entire cluster
            current.remove(assetID)
        } else {
            current.insert(assetID)
        }
        keepSelectionsByGroup[group.id] = current
    }

    private var totalSelectedTrashCount: Int {
        library.similarGroups.reduce(0) { partial, group in
            let keeps = keepIDs(for: group)
            return partial + group.itemIDs.filter { !keeps.contains($0) }.count
        }
    }

    private var totalSelectedSavingsBytes: Int64 {
        library.similarGroups.reduce(Int64(0)) { partial, group in
            let keeps = keepIDs(for: group)
            let bytes = group.itemIDs.reduce(Int64(0)) { sum, id in
                keeps.contains(id) ? sum : sum + (group.bytesByID[id] ?? 0)
            }
            return partial + bytes
        }
    }

    private func cleanGroup(_ group: SimilarGroup) {
        let keeps = keepIDs(for: group)
        let toTrash = group.itemIDs.filter { !keeps.contains($0) }
        let toKeep = group.itemIDs.filter { keeps.contains($0) }
        guard !toTrash.isEmpty else { return }

        withAnimation(.snappy) {
            library.stageMultipleForTrash(toTrash, markKeptIDs: toKeep)
            keepSelectionsByGroup.removeValue(forKey: group.id)
        }
        if library.hapticsEnabled {
            hapticTrigger &+= 1
        }
    }

    private func cleanAllGroups() {
        var allTrash: [String] = []
        var allKeep: [String] = []
        for group in library.similarGroups {
            let keeps = keepIDs(for: group)
            for id in group.itemIDs {
                if keeps.contains(id) {
                    allKeep.append(id)
                } else {
                    allTrash.append(id)
                }
            }
        }
        guard !allTrash.isEmpty else { return }
        withAnimation(.snappy) {
            library.stageMultipleForTrash(allTrash, markKeptIDs: allKeep)
            keepSelectionsByGroup.removeAll()
        }
        if library.hapticsEnabled {
            hapticTrigger &+= 1
        }
        dismiss()
        onOpenTrash()
    }

    // MARK: - Subviews

    private var scanningView: some View {
        VStack(spacing: 20) {
            Spacer()

            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 92, height: 92)
                Image(systemName: "sparkles")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .symbolEffect(.pulse, options: .repeating)
            }

            VStack(spacing: 8) {
                Text(l10n.t("similar.scanning.title"))
                    .font(.title3.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(l10n.t(
                    "similar.scanning.progress",
                    library.smartScanProgress.scanned,
                    library.smartScanProgress.total
                ))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }

            ProgressView(value: library.smartScanProgress.fraction)
                .tint(.accentColor)
                .padding(.horizontal, 44)

            Button {
                library.cancelSmartScan()
                dismiss()
            } label: {
                Text(l10n.t("common.cancel"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .contentShape(.capsule)
                    .glassEffect(.regular.interactive(), in: .capsule)
            }
            .buttonStyle(.plain)
            .padding(.top, 8)

            Spacer()
        }
        .padding(24)
    }

    private var emptyView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 52))
                .foregroundStyle(.green)
            Text(l10n.t("similar.empty.title"))
                .font(.title3.weight(.bold))
            Text(l10n.t("similar.empty.subtitle"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                library.runSimilarScan(force: true)
            } label: {
                Label(l10n.t("similar.rescan"), systemImage: "arrow.clockwise")
                    .fontWeight(.semibold)
            }
            .buttonStyle(.glass)
            .padding(.top, 4)
            Spacer()
        }
    }

    private var summaryHeaderCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "square.on.square.dashed")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 44, height: 44)
                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(l10n.t("similar.summary.groups", library.similarGroups.count))
                    .font(.headline)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(l10n.t(
                    "similar.summary.savings",
                    totalSelectedTrashCount,
                    SizeFormatter.compactString(fromBytes: totalSelectedSavingsBytes)
                ))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var cleanAllFloatingBar: some View {
        VStack(spacing: 0) {
            if totalSelectedTrashCount > 0 {
                Button {
                    showCleanAllConfirm = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "trash.fill")
                        Text(l10n.t(
                            "similar.clean_all.cta",
                            totalSelectedTrashCount,
                            SizeFormatter.compactString(fromBytes: totalSelectedSavingsBytes)
                        ))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .tint(.red)
                .controlSize(.large)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)
            }
        }
    }
}

private struct SimilarGroupCard: View {
    let group: SimilarGroup
    let keepIDs: Set<String>
    let onToggleKeep: (String) -> Void
    let onInspect: (MediaItem) -> Void
    let onCleanGroup: () -> Void

    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n

    private var trashCount: Int {
        group.itemIDs.filter { !keepIDs.contains($0) }.count
    }

    private var groupSavingsBytes: Int64 {
        group.itemIDs.reduce(Int64(0)) { sum, id in
            keepIDs.contains(id) ? sum : sum + (group.bytesByID[id] ?? 0)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("similar.group.header", group.count))
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                    if let date = group.creationDate {
                        Text(l10n.cardDateString(for: date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if groupSavingsBytes > 0 {
                    Text(SizeFormatter.compactString(fromBytes: groupSavingsBytes))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.red)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.red.opacity(0.12), in: Capsule())
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(group.itemIDs, id: \.self) { id in
                        if let item = library.itemByID[id] {
                            SimilarPhotoTile(
                                item: item,
                                isBest: id == group.bestItemID,
                                isKept: keepIDs.contains(id),
                                bytes: group.bytesByID[id] ?? 0,
                                onToggle: { onToggleKeep(id) },
                                onInspect: { onInspect(item) }
                            )
                        }
                    }
                }
            }

            if trashCount > 0 {
                Button(action: onCleanGroup) {
                    HStack(spacing: 6) {
                        Image(systemName: "trash")
                            .font(.caption.weight(.bold))
                        Text(l10n.t("similar.group.clean_cta", keepIDs.count, trashCount))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.glass)
                .tint(.red)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct SimilarPhotoTile: View {
    let item: MediaItem
    let isBest: Bool
    let isKept: Bool
    let bytes: Int64
    let onToggle: () -> Void
    let onInspect: () -> Void

    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n

    @State private var thumbnail: UIImage?
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID

    var body: some View {
        ZStack {
            Color(.tertiarySystemFill)

            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 128, height: 170)
                    .clipped()
            }

            // Dim slightly when marked to trash
            if !isKept {
                Color.black.opacity(0.28)
            }

            VStack {
                HStack(alignment: .top) {
                    if isBest {
                        Text(l10n.t("similar.badge.best"))
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.green.gradient, in: Capsule())
                    }

                    Spacer()

                    Image(systemName: isKept ? "checkmark.circle.fill" : "trash.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, isKept ? .green : .red)
                }
                .padding(7)

                Spacer()

                HStack {
                    if bytes > 0 {
                        Text(SizeFormatter.compactString(fromBytes: bytes))
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    Spacer()
                    Button(action: onInspect) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 7)
                .padding(.bottom, 6)
                .padding(.top, 14)
                .background(
                    LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                )
            }
        }
        .frame(width: 128, height: 170)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isKept ? Color.green : Color.red.opacity(0.6), lineWidth: isKept ? 2.5 : 1.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture(perform: onToggle)
        .onAppear {
            loadThumbnail()
        }
        .onDisappear {
            if requestID != PHInvalidImageRequestID {
                library.mediaLoader.cancelRequest(requestID)
                requestID = PHInvalidImageRequestID
            }
        }
    }

    private func loadThumbnail() {
        guard let asset = library.photoService.asset(for: item.id) else { return }
        requestID = library.mediaLoader.requestImage(
            for: asset,
            targetSize: CGSize(width: 360, height: 480),
            contentMode: .aspectFill,
            highQuality: false
        ) { outcome in
            if let img = outcome.image {
                thumbnail = img
            }
        }
    }
}
