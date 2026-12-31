import SwiftUI

struct LaunchLoadingView: View {
    @Environment(AppLocalization.self) private var l10n

    @State private var appeared = false
    @State private var swipePhase: Int = 0
    @State private var shimmerOffset: CGFloat = -1.2

    private var frontOffsetX: CGFloat {
        switch swipePhase {
        case 1: return -24
        case 2: return 24
        default: return 0
        }
    }

    private var frontRotation: Double {
        switch swipePhase {
        case 1: return -9
        case 2: return 9
        default: return 0
        }
    }

    private var accentTint: Color {
        switch swipePhase {
        case 1: return .red
        case 2: return .green
        default: return Color.accentColor
        }
    }

    private var badgeSymbol: String {
        switch swipePhase {
        case 1: return "xmark"
        case 2: return "checkmark"
        default: return "sparkles"
        }
    }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            // Soft dual ambient glow that shifts subtly with card swipe phase
            ZStack {
                Circle()
                    .fill(accentTint.opacity(0.18))
                    .frame(width: 260, height: 260)
                    .blur(radius: 64)
                    .offset(x: frontOffsetX * 1.1, y: -30)

                Circle()
                    .fill(Color.cyan.opacity(0.10))
                    .frame(width: 200, height: 200)
                    .blur(radius: 56)
                    .offset(x: -frontOffsetX * 0.8, y: 40)
            }
            .animation(.easeInOut(duration: 0.65), value: swipePhase)

            VStack(spacing: 28) {
                // Animated 3-card Liquid Glass swipe stack
                ZStack {
                    // Depth 2 card
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(.white.opacity(0.16), lineWidth: 1)
                        )
                        .frame(width: 82, height: 98)
                        .scaleEffect(swipePhase == 0 ? 0.86 : 0.90)
                        .offset(x: -frontOffsetX * 0.22, y: swipePhase == 0 ? 22 : 17)
                        .rotationEffect(.degrees(-frontRotation * 0.35))
                        .opacity(0.65)

                    // Depth 1 card
                    RoundedRectangle(cornerRadius: 23, style: .continuous)
                        .fill(.thinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 23, style: .continuous)
                                .strokeBorder(.white.opacity(0.24), lineWidth: 1)
                        )
                        .frame(width: 90, height: 106)
                        .scaleEffect(swipePhase == 0 ? 0.93 : 0.97)
                        .offset(x: -frontOffsetX * 0.14, y: swipePhase == 0 ? 11 : 7)
                        .rotationEffect(.degrees(-frontRotation * 0.2))
                        .opacity(0.88)

                    // Front hero card (Liquid Glass + animated swipe sway)
                    ZStack {
                        RoundedRectangle(cornerRadius: 25, style: .continuous)
                            .fill(Color.accentColor.gradient)
                            .frame(width: 98, height: 116)
                            .overlay(
                                RoundedRectangle(cornerRadius: 25, style: .continuous)
                                    .strokeBorder(.white.opacity(0.35), lineWidth: 1.2)
                            )
                            .shadow(color: accentTint.opacity(0.30), radius: 22, y: 12)

                        // Inner frosted photo icon
                        VStack(spacing: 10) {
                            Image(systemName: "photo.stack.fill")
                                .font(.system(size: 36, weight: .semibold))
                                .foregroundStyle(.white)

                            Capsule()
                                .fill(.white.opacity(0.38))
                                .frame(width: 34, height: 4)
                        }

                        // Floating micro status badge that responds to swipe phase
                        Image(systemName: badgeSymbol)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(accentTint.gradient, in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.45), lineWidth: 1))
                            .offset(x: 38, y: -44)
                            .scaleEffect(appeared ? 1 : 0.4)
                    }
                    .offset(x: frontOffsetX, y: swipePhase == 0 ? 0 : -4)
                    .rotationEffect(.degrees(frontRotation), anchor: .bottom)
                }
                .scaleEffect(appeared ? 1.0 : 0.84)
                .opacity(appeared ? 1.0 : 0.0)
                .frame(height: 140)
                .animation(.spring(response: 0.58, dampingFraction: 0.76), value: swipePhase)
                .animation(.spring(response: 0.52, dampingFraction: 0.82), value: appeared)

                // Shimmer title + Liquid Glass status pill
                VStack(spacing: 12) {
                    Text("ISwipeClean")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .overlay {
                            GeometryReader { proxy in
                                let width = proxy.size.width
                                LinearGradient(
                                    colors: [.clear, .white.opacity(0.75), .clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: width * 0.48)
                                .offset(x: shimmerOffset * width)
                            }
                            .mask(
                                Text("ISwipeClean")
                                    .font(.system(size: 28, weight: .bold, design: .rounded))
                            )
                        }

                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(l10n.t("common.loading"))
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .glassEffect(.regular, in: .capsule)
                }
                .opacity(appeared ? 1.0 : 0.0)
                .offset(y: appeared ? 0 : 10)
                .animation(.easeOut(duration: 0.42).delay(0.08), value: appeared)
            }
            .padding(24)
        }
        .onAppear {
            appeared = true
            withAnimation(.easeInOut(duration: 1.45).repeatForever(autoreverses: false)) {
                shimmerOffset = 1.4
            }
        }
        .task {
            let sequence = [1, 2, 0]
            var index = 0
            try? await Task.sleep(for: .milliseconds(220))
            while !Task.isCancelled {
                swipePhase = sequence[index % sequence.count]
                index += 1
                try? await Task.sleep(for: .milliseconds(560))
            }
        }
    }
}
