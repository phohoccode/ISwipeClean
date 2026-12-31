import Charts
import Photos
import PhotosUI
import SwiftUI
import UIKit

struct StatsView: View {
    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n

    let onDidResetHistory: () -> Void

    @State private var showResetConfirm = false

    private let dailyGoalOptions = [10, 20, 50]

    var body: some View {
        @Bindable var bindableLibrary = library
        @Bindable var bindableL10n = l10n

        NavigationStack {
            VStack(spacing: 0) {
                CompactHeaderBar(title: l10n.t("stats.title"))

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
                        HStack {
                            Text(l10n.t("stats.chart.title"))
                                .font(.headline)
                            Spacer()
                            Text(l10n.t("stats.chart.today_progress", todayCount, library.dailyGoal))
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(todayCount >= library.dailyGoal ? .green : .secondary)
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

                // Settings Section
                Section(l10n.t("stats.settings.section")) {
                    Picker(l10n.t("stats.settings.daily_goal"), selection: $bindableLibrary.dailyGoal) {
                        ForEach(dailyGoalOptions, id: \.self) { goal in
                            Text(l10n.t("stats.settings.daily_goal_value", goal))
                                .monospacedDigit()
                                .tag(goal)
                        }
                    }

                    Picker(l10n.t("stats.settings.language"), selection: $bindableL10n.language) {
                        Text(l10n.t("stats.settings.language.system")).tag(AppLanguage.system)
                        Text(l10n.t("stats.settings.language.vi")).tag(AppLanguage.vietnamese)
                        Text(l10n.t("stats.settings.language.en")).tag(AppLanguage.english)
                    }

                    Toggle(l10n.t("stats.settings.autoplay_video"), isOn: $bindableLibrary.autoPlayVideos)
                    Toggle(l10n.t("stats.settings.haptics"), isOn: $bindableLibrary.hapticsEnabled)
                    Toggle(l10n.t("stats.settings.sounds"), isOn: $bindableLibrary.soundEffectsEnabled)

                    // Photo Library Permission Row
                    HStack {
                        Label(l10n.t("stats.settings.photo_permission"), systemImage: "photo.on.rectangle")
                        Spacer()
                        Text(permissionStatusLabel)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(permissionStatusColor)
                    }

                    if library.isLimitedAccess {
                        Button {
                            presentLimitedPicker()
                        } label: {
                            Label(l10n.t("permission.limited.manage"), systemImage: "photo.badge.plus")
                        }
                    }

                    Button {
                        openAppSettings()
                    } label: {
                        Label(l10n.t("common.settings"), systemImage: "gear")
                    }
                }

                // Reset Reviewed History
                Section {
                    Button(role: .destructive) {
                        showResetConfirm = true
                    } label: {
                        Label {
                            Text(l10n.t("stats.settings.reset_reviewed"))
                        } icon: {
                            Image(systemName: "arrow.counterclockwise")
                                .foregroundStyle(.red)
                        }
                        .foregroundStyle(.red)
                    }
                    .tint(.red)
                }

                // About & Author Attribution (GitHub)
                Section(l10n.t("stats.about.section")) {
                    if let githubURL = URL(string: "https://github.com/phohoccode/ISwipeClean") {
                        Link(destination: githubURL) {
                            HStack(spacing: 12) {
                                Label {
                                    Text(l10n.t("stats.about.github"))
                                        .foregroundStyle(.primary)
                                } icon: {
                                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                                        .foregroundStyle(Color.accentColor)
                                }
                                Spacer(minLength: 8)
                                Text("@phohoccode")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }

                    HStack {
                        Label {
                            Text(l10n.t("stats.about.version"))
                        } icon: {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(appVersionString)
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .contentMargins(.top, 6, for: .scrollContent)
            }
            .background(Color(.systemGroupedBackground))
            .toolbar(.hidden, for: .navigationBar)
            .alert(
                l10n.t("stats.settings.reset_reviewed.confirm.title"),
                isPresented: $showResetConfirm
            ) {
                Button(l10n.t("common.cancel"), role: .cancel) {}
                Button(l10n.t("stats.settings.reset_reviewed.confirm.action"), role: .destructive) {
                    library.resetReviewedHistory()
                    onDidResetHistory()
                }
            } message: {
                Text(l10n.t("stats.settings.reset_reviewed.confirm.message"))
            }
        }
    }

    private var appVersionString: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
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

    private var permissionStatusLabel: String {
        switch library.authorizationStatus {
        case .authorized: return l10n.t("permission.status.full")
        case .limited: return l10n.t("permission.status.limited")
        case .denied, .restricted: return l10n.t("permission.status.denied")
        default: return l10n.t("permission.status.not_determined")
        }
    }

    private var permissionStatusColor: Color {
        switch library.authorizationStatus {
        case .authorized: return .green
        case .limited: return .orange
        case .denied, .restricted: return .red
        default: return .secondary
        }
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
