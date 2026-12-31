import SwiftUI

struct ActionDockView: View {
    let canUndo: Bool
    let isDisabled: Bool
    let onUndo: () -> Void
    let onDelete: () -> Void
    let onFavorite: () -> Void
    let onKeep: () -> Void

    @Environment(AppLocalization.self) private var l10n

    // Tinder-style balanced hierarchy: secondary buttons (Undo, Favorite) = 50pt, primary (Delete, Keep) = 62pt
    private let secondarySize: CGFloat = 50
    private let primarySize: CGFloat = 62

    var body: some View {
        GlassEffectContainer(spacing: 16) {
            HStack(spacing: 16) {
                Button(action: onUndo) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(canUndo ? .primary : .secondary)
                        .frame(width: secondarySize, height: secondarySize)
                        .contentShape(.circle)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                .buttonStyle(.plain)
                .opacity(canUndo ? 1.0 : 0.45)
                .disabled(!canUndo)
                .accessibilityLabel(l10n.t("swipe.action.undo"))

                Button(action: onDelete) {
                    Image(systemName: "xmark")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.red)
                        .frame(width: primarySize, height: primarySize)
                        .contentShape(.circle)
                        .glassEffect(.regular.tint(.red.opacity(0.16)).interactive(), in: .circle)
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .opacity(isDisabled ? 0.45 : 1.0)
                .accessibilityLabel(l10n.t("swipe.action.delete"))

                Button(action: onFavorite) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.pink)
                        .frame(width: secondarySize, height: secondarySize)
                        .contentShape(.circle)
                        .glassEffect(.regular.tint(.pink.opacity(0.16)).interactive(), in: .circle)
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .opacity(isDisabled ? 0.45 : 1.0)
                .accessibilityLabel(l10n.t("swipe.action.favorite"))

                Button(action: onKeep) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.green)
                        .frame(width: primarySize, height: primarySize)
                        .contentShape(.circle)
                        .glassEffect(.regular.tint(.green.opacity(0.16)).interactive(), in: .circle)
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .opacity(isDisabled ? 0.45 : 1.0)
                .accessibilityLabel(l10n.t("swipe.action.keep"))
            }
        }
    }
}
