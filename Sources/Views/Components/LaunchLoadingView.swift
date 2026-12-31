import SwiftUI

struct LaunchLoadingView: View {
    @Environment(AppLocalization.self) private var l10n

    @State private var isAnimating = false

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            // Subtle ambient glow
            Circle()
                .fill(Color.accentColor.opacity(0.14))
                .frame(width: 240, height: 240)
                .blur(radius: 56)
                .scaleEffect(isAnimating ? 1.08 : 0.94)
                .animation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true), value: isAnimating)

            VStack(spacing: 24) {
                // Signature 3-card stacked Liquid Glass motif
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color.accentColor.opacity(0.16))
                        .frame(width: 72, height: 84)
                        .scaleEffect(0.88)
                        .offset(y: isAnimating ? 18 : 13)
                        .rotationEffect(.degrees(isAnimating ? -7 : -4))

                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color.accentColor.opacity(0.28))
                        .frame(width: 78, height: 90)
                        .scaleEffect(0.94)
                        .offset(y: isAnimating ? 9 : 6)
                        .rotationEffect(.degrees(isAnimating ? 5 : 3))

                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color.accentColor.gradient)
                            .frame(width: 84, height: 96)
                            .shadow(color: Color.accentColor.opacity(0.28), radius: 18, y: 10)

                        Image(systemName: "photo.stack.fill")
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(.white)
                            .symbolEffect(.pulse, options: .repeating)
                    }
                    .offset(y: isAnimating ? -5 : 2)
                }
                .animation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true), value: isAnimating)
                .frame(height: 120)

                VStack(spacing: 10) {
                    Text("ISwipeClean")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)

                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(l10n.t("common.loading"))
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect(.regular, in: .capsule)
                }
            }
            .padding(24)
        }
        .onAppear {
            isAnimating = true
        }
    }
}
