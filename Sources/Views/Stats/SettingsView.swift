import Photos
import PhotosUI
import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n
    @Environment(\.dismiss) private var dismiss

    let onDidResetHistory: () -> Void

    @State private var showResetConfirm = false

    private let dailyGoalOptions = [10, 20, 50]

    var body: some View {
        @Bindable var bindableLibrary = library
        @Bindable var bindableL10n = l10n

        NavigationStack {
            List {
                // Preferences
                Section(l10n.t("stats.settings.preferences")) {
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
                }

                // Photo Library Permissions
                Section(l10n.t("stats.settings.photo_permission")) {
                    HStack {
                        Label(l10n.t("stats.settings.access_level"), systemImage: "photo.on.rectangle")
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Text(permissionStatusLabel)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(permissionStatusColor)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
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

                // About & Author Attribution
                Section(l10n.t("stats.about.section")) {
                    if let githubURL = URL(string: "https://github.com/phohoccode/ISwipeClean") {
                        Link(destination: githubURL) {
                            HStack(spacing: 10) {
                                Label {
                                    Text(l10n.t("stats.about.github"))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                } icon: {
                                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                                        .foregroundStyle(Color.accentColor)
                                }
                                Spacer(minLength: 8)
                                Text("@phohoccode")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }

                    HStack {
                        Label {
                            Text(l10n.t("stats.about.version"))
                                .lineLimit(1)
                        } icon: {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        Text(appVersionString)
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            .navigationTitle(l10n.t("stats.settings.section"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(l10n.t("common.done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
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
