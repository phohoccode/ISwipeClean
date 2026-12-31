import PhotosUI
import SwiftUI
import UIKit

struct BrowseView: View {
    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n

    let onSelectFilter: (DeckFilter) -> Void
    let onOpenTrash: () -> Void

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
                    Button {
                        Task {
                            await library.reloadLibrary()
                        }
                    } label: {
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

                        quickFiltersSection

                        monthsSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 28)
                }
            }
            .background(Color(.systemGroupedBackground))
            .toolbar(.hidden, for: .navigationBar)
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
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l10n.t("browse.summary.freed"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(SizeFormatter.compactString(fromBytes: library.stats.totalBytesFreed))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }

                Spacer()

                if library.trashCount > 0 {
                    Button {
                        onOpenTrash()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "trash.fill")
                                .font(.caption.weight(.semibold))
                            Text("\(library.trashCount)")
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(.red)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .contentShape(.capsule)
                        .glassEffect(.regular.tint(.red.opacity(0.14)).interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(l10n.t("browse.summary.progress"))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(l10n.t("browse.summary.reviewed_of_total", library.reviewedExistingCount, library.totalLibraryCount))
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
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

    // MARK: - Quick Filters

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
                Text(filter.subtitle(l10n: l10n))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text("\(count)")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(count > 0 ? .primary : .secondary)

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
        case .month: return .blue
        }
    }

    // MARK: - Months List

    private var monthsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(l10n.t("browse.section.months"))
                .font(.title3.weight(.bold))
                .padding(.horizontal, 4)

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

    private func monthRow(_ bucket: MonthBucket) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.monthTitle(year: bucket.year, month: bucket.month))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)

                    HStack(spacing: 6) {
                        Text(l10n.t("common.items_count", bucket.totalCount))
                            .monospacedDigit()
                        if let bytes = bucket.cachedBytes {
                            Text("•")
                            Text(SizeFormatter.compactString(fromBytes: bytes))
                                .monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if bucket.isCompleted {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(l10n.t("browse.month.completed"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                } else {
                    Text("\(bucket.reviewedPercent)%")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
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
