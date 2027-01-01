import PhotosUI
import SwiftUI
import UIKit

private enum BrowseGroupMode: String, CaseIterable, Identifiable {
    case months
    case albums

    var id: String { rawValue }
}

struct BrowseView: View {
    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n

    let onSelectFilter: (DeckFilter) -> Void
    let onOpenTrash: () -> Void
    let onManualRefresh: () -> Void

    @State private var groupMode: BrowseGroupMode = .months
    @State private var showSimilarSheet = false
    @State private var pendingOpenBlurryAfterScan = false

    private let quickFilters: [DeckFilter] = [
        .allUnreviewed,
        .quick20,
        .screenshots,
        .heavyVideos,
        .onThisDay
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                CompactHeaderBar(title: l10n.t("browse.title")) {
                    Button(action: onManualRefresh) {
                        Group {
                            if library.isLoadingLibrary {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                            }
                        }
                        .frame(width: 36, height: 36)
                        .contentShape(.circle)
                        .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .disabled(library.isLoadingLibrary)
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        if library.isLimitedAccess {
                            limitedAccessBanner
                        }

                        summaryCard

                        smartCleanupSection

                        quickFiltersSection

                        collectionsSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 28)
                }
            }
            .background(Color(.systemGroupedBackground))
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSimilarSheet) {
                SimilarPhotosView(onOpenTrash: onOpenTrash)
            }
            .onChange(of: library.hasCompletedBlurryScan) { _, completed in
                if completed && pendingOpenBlurryAfterScan {
                    pendingOpenBlurryAfterScan = false
                    onSelectFilter(.blurryOrDark)
                }
            }
        }
    }

    // MARK: - Limited Access Banner

    private var limitedAccessBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "photo.badge.exclamationmark")
                    .font(.title3)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t("permission.limited.banner.title"))
                        .font(.subheadline.weight(.semibold))
                    Text(l10n.t("permission.limited.banner.subtitle"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                Button {
                    presentLimitedPicker()
                } label: {
                    Text(l10n.t("permission.limited.manage"))
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    openAppSettings()
                } label: {
                    Text(l10n.t("common.settings"))
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Summary Card

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(l10n.t("browse.summary.freed"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(SizeFormatter.compactString(fromBytes: library.stats.totalBytesFreed))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(l10n.t("browse.summary.progress"))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(l10n.t("browse.summary.reviewed_of_total", library.reviewedExistingCount, library.totalLibraryCount))
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                ProgressView(value: library.overallProgress)
                    .tint(.accentColor)
            }

            Button {
                onSelectFilter(.allUnreviewed)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.stack.fill")
                    Text(l10n.t("browse.summary.continue"))
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - Smart Offline AI Cleanup (v2.1: Scoped, Checkpointed, Pause/Resume & Thermal Guard)

    private var isScanningSimilar: Bool {
        library.smartScanProgress.isScanning && library.smartScanProgress.kind == .similar
    }

    private var isPausedSimilar: Bool {
        library.smartScanProgress.isPaused && library.smartScanProgress.kind == .similar
    }

    private var isScanningBlurry: Bool {
        library.smartScanProgress.isScanning && library.smartScanProgress.kind == .blurry
    }

    private var isPausedBlurry: Bool {
        library.smartScanProgress.isPaused && library.smartScanProgress.kind == .blurry
    }

    private var smartCleanupSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(l10n.t("browse.section.smart"))
                .font(.title3.weight(.bold))
                .padding(.horizontal, 4)

            Picker(
                "",
                selection: Binding(
                    get: { library.smartScanScope },
                    set: { library.smartScanScope = $0 }
                )
            ) {
                ForEach(SmartScanScope.allCases) { scope in
                    Text(l10n.t(scope.localizationKey)).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .disabled(library.smartScanProgress.isScanning)

            VStack(spacing: 0) {
                // 1) Similar Photos (Apple Vision)
                Button {
                    showSimilarSheet = true
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "square.on.square.dashed")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.indigo)
                            .frame(width: 34, height: 34)
                            .background(Color.indigo.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(l10n.t("similar.title"))
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(similarSubtitle)
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(isPausedSimilar && library.smartScanProgress.pauseReason == .thermalCritical ? .orange : .secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        if isScanningSimilar {
                            Text("\(Int((library.smartScanProgress.fraction * 100).rounded()))%")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(Color.accentColor)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        } else if isPausedSimilar {
                            Text(l10n.t("smart.action.resume"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        } else if library.hasCompletedSimilarScan {
                            Text("\(library.similarGroups.count)")
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(library.similarGroups.isEmpty ? .secondary : .primary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        } else {
                            Text(l10n.t("browse.smart.scan"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider()
                    .padding(.leading, 58)

                // 2) Blurry & Too Dark Photos (Fast Dedicated Scan with Pause/Resume)
                HStack(spacing: 0) {
                    Button {
                        if library.hasCompletedBlurryScan && !isPausedBlurry {
                            onSelectFilter(.blurryOrDark)
                        } else if isPausedBlurry {
                            pendingOpenBlurryAfterScan = true
                            library.resumeSmartScan()
                        } else if !isScanningBlurry {
                            pendingOpenBlurryAfterScan = true
                            library.runBlurryScan()
                        }
                    } label: {
                        let blurryCount = library.unreviewedCount(for: .blurryOrDark)
                        HStack(spacing: 14) {
                            Image(systemName: "aqi.medium")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.orange)
                                .frame(width: 34, height: 34)
                                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(l10n.t("filter.blurry.title"))
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(blurrySubtitle)
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(isPausedBlurry && library.smartScanProgress.pauseReason == .thermalCritical ? .orange : .secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 8)

                            if isScanningBlurry {
                                Text("\(Int((library.smartScanProgress.fraction * 100).rounded()))%")
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(.orange)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            } else if isPausedBlurry {
                                Text(l10n.t("smart.action.resume"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            } else if library.hasCompletedBlurryScan {
                                Text("\(blurryCount)")
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(blurryCount > 0 ? .primary : .secondary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            } else {
                                Text(l10n.t("browse.smart.scan"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.leading, 14)
                        .padding(.trailing, (isScanningBlurry || isPausedBlurry) ? 6 : 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if isScanningBlurry {
                        HStack(spacing: 6) {
                            Button {
                                library.pauseSmartScan()
                            } label: {
                                Image(systemName: "pause.fill")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.orange)
                                    .frame(width: 28, height: 28)
                                    .background(Color.orange.opacity(0.14), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(l10n.t("smart.action.pause"))

                            Button {
                                pendingOpenBlurryAfterScan = false
                                library.cancelSmartScan()
                            } label: {
                                Text(l10n.t("common.cancel"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.red)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.red.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.trailing, 12)
                    } else if isPausedBlurry {
                        Button {
                            pendingOpenBlurryAfterScan = false
                            library.cancelSmartScan()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 26, height: 26)
                                .background(Color(.tertiarySystemFill), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 12)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private var similarSubtitle: String {
        if isScanningSimilar {
            return l10n.t(
                "similar.scanning.progress",
                library.smartScanProgress.scanned,
                library.smartScanProgress.total
            )
        }
        if isPausedSimilar {
            let key = library.smartScanProgress.pauseReason == .thermalCritical
                ? "smart.paused.thermal"
                : "smart.paused.user"
            return l10n.t(key, library.smartScanProgress.scanned, library.smartScanProgress.total)
        }
        if library.hasCompletedSimilarScan {
            if library.similarGroups.isEmpty {
                return l10n.t("similar.empty.title")
            }
            return l10n.t(
                "similar.summary.savings",
                library.totalSimilarRedundantCount,
                SizeFormatter.compactString(fromBytes: library.totalSimilarPotentialSavingsBytes)
            )
        }
        return l10n.t("similar.row.subtitle")
    }

    private var blurrySubtitle: String {
        if isScanningBlurry {
            return l10n.t(
                "similar.scanning.progress",
                library.smartScanProgress.scanned,
                library.smartScanProgress.total
            )
        }
        if isPausedBlurry {
            let key = library.smartScanProgress.pauseReason == .thermalCritical
                ? "smart.paused.thermal"
                : "smart.paused.user"
            return l10n.t(key, library.smartScanProgress.scanned, library.smartScanProgress.total)
        }
        return l10n.t("filter.blurry.subtitle")
    }

    // MARK: - Quick Filters (with Estimated Storage Size)

    private var quickFiltersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(l10n.t("browse.section.quick_filters"))
                .font(.title3.weight(.bold))
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(quickFilters.enumerated()), id: \.element.id) { index, filter in
                    Button {
                        onSelectFilter(filter)
                    } label: {
                        quickFilterRow(filter)
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        library.loadFilterSizeIfNeeded(for: filter)
                    }

                    if index < quickFilters.count - 1 {
                        Divider()
                            .padding(.leading, 58)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func quickFilterRow(_ filter: DeckFilter) -> some View {
        let count = library.unreviewedCount(for: filter)
        let bytes = library.filterByteCache[filter.id]

        return HStack(spacing: 14) {
            Image(systemName: filter.systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(iconTint(for: filter))
                .frame(width: 34, height: 34)
                .background(iconTint(for: filter).opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(filter.title(l10n: l10n))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(filter.subtitle(l10n: l10n))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(count)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(count > 0 ? .primary : .secondary)
                    .lineLimit(1)

                if let bytes, bytes > 0, count > 0 {
                    Text(SizeFormatter.compactString(fromBytes: bytes))
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func iconTint(for filter: DeckFilter) -> Color {
        switch filter {
        case .allUnreviewed: return .blue
        case .quick20: return .orange
        case .screenshots: return .purple
        case .heavyVideos: return .red
        case .onThisDay: return .teal
        case .blurryOrDark: return .orange
        case .month, .album: return .blue
        }
    }

    // MARK: - Collections Section (By Month / By Album Switcher)

    private var collectionsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $groupMode) {
                Text(l10n.t("browse.section.months")).tag(BrowseGroupMode.months)
                Text(l10n.t("browse.section.albums")).tag(BrowseGroupMode.albums)
            }
            .pickerStyle(.segmented)

            if groupMode == .months {
                monthsList
            } else {
                albumsList
            }
        }
    }

    private var monthsList: some View {
        Group {
            if library.isLoadingLibrary && library.monthBuckets.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(l10n.t("common.loading"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 28)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else if library.monthBuckets.isEmpty {
                Text(l10n.t("browse.section.months_empty"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 28)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(library.monthBuckets.enumerated()), id: \.element.id) { index, bucket in
                        Button {
                            onSelectFilter(.month(year: bucket.year, month: bucket.month))
                        } label: {
                            monthRow(bucket)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            library.loadMonthSizeIfNeeded(for: bucket)
                        }

                        if index < library.monthBuckets.count - 1 {
                            Divider()
                                .padding(.leading, 16)
                        }
                    }
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private var albumsList: some View {
        Group {
            if library.albumBuckets.isEmpty {
                Text(l10n.t("browse.section.albums_empty"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 28)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(library.albumBuckets.enumerated()), id: \.element.id) { index, bucket in
                        Button {
                            onSelectFilter(.album(id: bucket.id, title: bucket.title))
                        } label: {
                            albumRow(bucket)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            library.loadAlbumSizeIfNeeded(for: bucket)
                        }

                        if index < library.albumBuckets.count - 1 {
                            Divider()
                                .padding(.leading, 58)
                        }
                    }
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private func monthRow(_ bucket: MonthBucket) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.monthTitle(year: bucket.year, month: bucket.month))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(l10n.t("common.items_count", bucket.totalCount))
                            .monospacedDigit()
                            .lineLimit(1)
                        if let bytes = bucket.cachedBytes {
                            Text("·")
                            Text(SizeFormatter.compactString(fromBytes: bytes))
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                }

                Spacer(minLength: 8)

                if bucket.isCompleted {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(l10n.t("browse.month.completed"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                } else {
                    Text("\(bucket.reviewedPercent)%")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }

            ProgressView(value: bucket.progress)
                .tint(bucket.isCompleted ? .green : .accentColor)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func albumRow(_ bucket: AlbumBucket) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: bucket.systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(bucket.isSmartAlbum ? .pink : Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(
                        (bucket.isSmartAlbum ? Color.pink : Color.accentColor).opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(bucket.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(l10n.t("common.items_count", bucket.totalCount))
                            .monospacedDigit()
                            .lineLimit(1)
                        if let bytes = bucket.cachedBytes {
                            Text("·")
                            Text(SizeFormatter.compactString(fromBytes: bytes))
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                }

                Spacer(minLength: 8)

                if bucket.isCompleted {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Text("\(bucket.reviewedPercent)%")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }

            ProgressView(value: bucket.progress)
                .tint(bucket.isCompleted ? .green : .accentColor)
                .padding(.leading, 46)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func presentLimitedPicker() {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
            return
        }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: root)
    }
}
