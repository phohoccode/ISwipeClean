import Photos
import SwiftUI
import UIKit

struct PermissionView: View {
    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n

    private var isDenied: Bool {
        library.authorizationStatus == .denied || library.authorizationStatus == .restricted
    }

    var body: some View {
        VStack(spacing: 26) {
            Spacer()

            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 108, height: 108)
                Image(systemName: isDenied ? "photo.badge.exclamationmark" : "photo.stack.fill")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(isDenied ? .orange : Color.accentColor)
            }

            VStack(spacing: 10) {
                Text(l10n.t(isDenied ? "permission.denied.title" : "permission.title"))
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)

                Text(l10n.t(isDenied ? "permission.denied.subtitle" : "permission.subtitle"))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Spacer()

            VStack(spacing: 12) {
                if isDenied {
                    Button {
                        openSettings()
                    } label: {
                        Label(l10n.t("common.settings"), systemImage: "gear")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                } else {
                    Button {
                        Task {
                            await library.requestPermission()
                        }
                    } label: {
                        Label(l10n.t("permission.button.allow"), systemImage: "photo.on.rectangle.angled")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                }

                if let githubURL = URL(string: "https://github.com/phohoccode/ISwipeClean") {
                    Link(destination: githubURL) {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left.forwardslash.chevron.right")
                                .font(.caption2.weight(.semibold))
                            Text(l10n.t("stats.footer.github"))
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
