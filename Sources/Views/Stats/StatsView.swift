import Charts
import SwiftUI

struct StatsView: View {
    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n

    let onDidResetHistory: () -> Void

    @State private var showSettings = false

    private var videoCount: Int {
        library.allItems.reduce(0) { $0 + ($1.isVideo ? 1 : 0) }
    }

    private var screenshotCount: Int {
        library.allItems.reduce(0) { $0 + ($1.isScreenshot ? 1 : 0) }
    }

    private var favoriteCount: Int {
        library.allItems.reduce(0) { $0 + ($1.isFavorite ? 1 : 0) }
    }

    private var regularPhotoCount: Int {
        max(0, library.allItems.count - videoCount - screenshotCount)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                CompactHeaderBar(title: l10n.t("stats.title")) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 36, height: 36)
                            .contentShape(.circle)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l10n.t("stats.settings.section"))
                }

                List {
                    // Hero & Stat Cards
                    Section {
                        VStack(spacing: 16) {
                            VStack(spacing: 4) {
                                Text(l10n.t("stats.hero.freed"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Text(SizeFormatter.compactString(fromBytes: library.stats.totalBytesFreed))
                                    .font(.system(size: 40, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.accentColor)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 6)

                            HStack(spacing: 10) {
                                statTile(
                                    title: l10n.t("stats.card.deleted"),
                                    value: "\(library.stats.totalDeletedCount)",
                                    icon: "trash.fill",
                                    tint: .red
                                )
                                statTile(
                                    title: l10n.t("stats.card.kept"),
                                    value: "\(library.stats.totalKeptCount)",
                                    icon: "checkmark.circle.fill",
                                    tint: .green
                                )
                                statTile(
                                    title: l10n.t("stats.card.streak"),
                                    value: l10n.t("stats.streak.days", library.stats.currentStreak()),
                                    icon: "flame.fill",
                                    tint: .orange
                                )
                            }
                        }
                        .padding(.vertical, 6)
                    }

                    // 7-Day Swift Charts
                    Section {
                        let points = library.stats.last7Days()
                        let todayCount = library.stats.todayReviewedCount()
                        let maxY = max(library.dailyGoal, points.map(\.reviewedCount).max() ?? 0, 10)

                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                Text(l10n.t("stats.chart.title"))
                                    .font(.headline)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(l10n.t("stats.chart.today_progress", todayCount, library.dailyGoal))
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(todayCount >= library.dailyGoal ? .green : .secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }

                            Chart {
                                ForEach(points) { point in
                                    BarMark(
                                        x: .value("Day", l10n.shortWeekdayString(for: point.date)),
                                        y: .value(l10n.t("stats.chart.reviewed"), point.reviewedCount)
                                    )
                                    .foregroundStyle(
                                        point.reviewedCount >= library.dailyGoal
                                            ? Color.green.gradient
                                            : Color.accentColor.gradient
                                    )
                                    .cornerRadius(6)
                                }

                                RuleMark(y: .value("Goal", library.dailyGoal))
                                    .foregroundStyle(.orange.opacity(0.85))
                                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                    .annotation(position: .top, alignment: .trailing) {
                                        Text(l10n.t("stats.chart.goal_label", library.dailyGoal))
                                            .font(.caption2.weight(.semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(.orange)
                                    }
                            }
                            .chartYScale(domain: 0...(maxY + 4))
                            .frame(height: 170)
                        }
                        .padding(.vertical, 6)
                    }

                    // Library Breakdown Section
                    Section(l10n.t("stats.breakdown.section")) {
                        VStack(alignment: .leading, spacing: 12) {
                            // Overall review progress
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(l10n.t("browse.summary.progress"))
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text("\(Int((library.overallProgress * 100).rounded()))%")
                                        .font(.subheadline.weight(.bold))
                                        .monospacedDigit()
                                        .foregroundStyle(Color.accentColor)
                                }

                                ProgressView(value: library.overallProgress)
                                    .tint(.accentColor)

                                HStack(spacing: 8) {
                                    Text(l10n.t("browse.summary.reviewed_of_total", library.reviewedExistingCount, library.totalLibraryCount))
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.82)
                                    Spacer(minLength: 4)
                                    if library.trashCount > 0 {
                                        Text(l10n.t(
                                            "stats.breakdown.pending_trash",
                                            library.trashCount,
                                            SizeFormatter.compactString(fromBytes: library.trashTotalBytes)
                                        ))
                                        .font(.caption.weight(.medium))
                                        .monospacedDigit()
                                        .foregroundStyle(.red)
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                    }
                                }
                            }

                            // Proportional media type bar
                            if library.totalLibraryCount > 0 {
                                segmentedLibraryBar
                                    .frame(height: 10)
                            }
                        }
                        .padding(.vertical, 4)

                        breakdownRow(
                            title: l10n.t("stats.breakdown.photos"),
                            count: regularPhotoCount,
                            icon: "photo.fill",
                            tint: .blue
                        )
                        breakdownRow(
                            title: l10n.t("stats.breakdown.videos"),
                            count: videoCount,
                            icon: "video.fill",
                            tint: .red
                        )
                        breakdownRow(
                            title: l10n.t("stats.breakdown.screenshots"),
                            count: screenshotCount,
                            icon: "camera.viewfinder",
                            tint: .purple
                        )
                        breakdownRow(
                            title: l10n.t("stats.breakdown.favorites"),
                            count: favoriteCount,
                            icon: "heart.fill",
                            tint: .pink
                        )
                    }

                    // Personal Insights & Records
                    Section(l10n.t("stats.insights.section")) {
                        insightRow(
                            title: l10n.t("stats.insights.best_day"),
                            value: l10n.t("common.items_count", library.stats.bestDayReviewedCount()),
                            icon: "trophy.fill",
                            tint: .yellow
                        )
                        insightRow(
                            title: l10n.t("stats.insights.avg_7d"),
                            value: l10n.t("stats.insights.per_day", library.stats.averageLast7Days()),
                            icon: "chart.line.uptrend.xyaxis",
                            tint: .teal
                        )
                        insightRow(
                            title: l10n.t("stats.insights.total_reviewed"),
                            value: l10n.t("common.items_count", library.stats.totalReviewedCount),
                            icon: "checkmark.seal.fill",
                            tint: .green
                        )
                    }
                }
                .contentMargins(.top, 6, for: .scrollContent)
            }
            .background(Color(.systemGroupedBackground))
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                SettingsView(onDidResetHistory: onDidResetHistory)
            }
        }
    }

    private var segmentedLibraryBar: some View {
        let total = max(1, Double(library.totalLibraryCount))
        let photoFrac = Double(regularPhotoCount) / total
        let videoFrac = Double(videoCount) / total
        let shotFrac = Double(screenshotCount) / total

        return GeometryReader { proxy in
            let w = proxy.size.width
            HStack(spacing: 2) {
                if regularPhotoCount > 0 {
                    Capsule()
                        .fill(Color.blue.gradient)
                        .frame(width: max(4, w * photoFrac))
                }
                if videoCount > 0 {
                    Capsule()
                        .fill(Color.red.gradient)
                        .frame(width: max(4, w * videoFrac))
                }
                if screenshotCount > 0 {
                    Capsule()
                        .fill(Color.purple.gradient)
                        .frame(width: max(4, w * shotFrac))
                }
            }
        }
    }

    private func breakdownRow(title: String, count: Int, icon: String, tint: Color) -> some View {
        let percent = library.totalLibraryCount > 0
            ? Int((Double(count) / Double(library.totalLibraryCount) * 100).rounded())
            : 0

        return HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 24)
            Text(title)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text("\(count)")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Text("(\(percent)%)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 40, alignment: .trailing)
        }
    }

    private func insightRow(title: String, value: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 24)
            Text(title)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func statTile(title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.headline.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
