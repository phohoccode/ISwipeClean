import Photos
import SwiftUI
import UIKit

enum CompareResolution {
    case keepFirstTrashSecond
    case keepSecondTrashFirst
    case keepBoth
    case trashBoth
}

struct CompareSheetView: View {
    let first: MediaItem
    let second: MediaItem
    let onResolve: (CompareResolution) -> Void

    @Environment(LibraryViewModel.self) private var library
    @Environment(AppLocalization.self) private var l10n
    @Environment(\.dismiss) private var dismiss

    @State private var firstImage: UIImage?
    @State private var secondImage: UIImage?
    @State private var firstSharpness: Double?
    @State private var secondSharpness: Double?
    @State private var isSideBySide = false

    private let actionButtonHeight: CGFloat = 46

    private var sharperIndex: Int? {
        guard let s1 = firstSharpness, let s2 = secondSharpness, abs(s1 - s2) > 12 else { return nil }
        return s1 > s2 ? 1 : 2
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Group {
                    if isSideBySide {
                        HStack(spacing: 8) {
                            comparePane(item: first, index: 1, image: firstImage, isSharper: sharperIndex == 1)
                            comparePane(item: second, index: 2, image: secondImage, isSharper: sharperIndex == 2)
                        }
                    } else {
                        VStack(spacing: 8) {
                            comparePane(item: first, index: 1, image: firstImage, isSharper: sharperIndex == 1)
                            comparePane(item: second, index: 2, image: secondImage, isSharper: sharperIndex == 2)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)

                // Uniform 46pt Decision Buttons (Smart Apple Blue highlight on sharper photo)
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        comparePrimaryButton(
                            title: l10n.t("compare.keep1_trash2"),
                            isRecommended: sharperIndex == 1
                        ) {
                            onResolve(.keepFirstTrashSecond)
                            dismiss()
                        }

                        comparePrimaryButton(
                            title: l10n.t("compare.keep2_trash1"),
                            isRecommended: sharperIndex == 2
                        ) {
                            onResolve(.keepSecondTrashFirst)
                            dismiss()
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            onResolve(.keepBoth)
                            dismiss()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark")
                                    .font(.subheadline.weight(.bold))
                                Text(l10n.t("compare.keep_both"))
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .foregroundStyle(.green)
                            .frame(maxWidth: .infinity)
                            .frame(height: actionButtonHeight)
                            .contentShape(.capsule)
                            .glassEffect(.regular.tint(.green.opacity(0.16)).interactive(), in: .capsule)
                        }
                        .buttonStyle(.plain)

                        Button {
                            onResolve(.trashBoth)
                            dismiss()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "trash")
                                    .font(.subheadline.weight(.bold))
                                Text(l10n.t("compare.trash_both"))
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity)
                            .frame(height: actionButtonHeight)
                            .contentShape(.capsule)
                            .glassEffect(.regular.tint(.red.opacity(0.16)).interactive(), in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(l10n.t("compare.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.snappy) {
                            isSideBySide.toggle()
                        }
                    } label: {
                        Image(systemName: isSideBySide ? "rectangle.split.1x2" : "rectangle.split.2x1")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(l10n.t("common.close")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .task {
            loadComparisonData()
        }
    }

    @ViewBuilder
    private func comparePrimaryButton(title: String, isRecommended: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(isRecommended ? .white : .primary)
                .frame(maxWidth: .infinity)
                .frame(height: actionButtonHeight)
                .background {
                    if isRecommended {
                        Capsule().fill(Color.accentColor.gradient)
                    }
                }
                .contentShape(.capsule)
                .glassEffect(
                    isRecommended ? .regular.tint(Color.accentColor.opacity(0.35)).interactive() : .regular.interactive(),
                    in: .capsule
                )
        }
        .buttonStyle(.plain)
    }

    private func comparePane(item: MediaItem, index: Int, image: UIImage?, isSharper: Bool) -> some View {
        let info = library.info(for: item.id)

        return GeometryReader { proxy in
            ZStack {
                Color(.secondarySystemGroupedBackground)

                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                } else {
                    ProgressView()
                }

                VStack {
                    HStack(spacing: 5) {
                        Text("#\(index)")
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .glassEffect(.regular, in: .capsule)

                        if isSharper {
                            HStack(spacing: 3) {
                                Image(systemName: "sparkles")
                                    .font(.caption2.weight(.bold))
                                if !isSideBySide {
                                    Text(l10n.t("compare.sharper"))
                                        .font(.caption2.weight(.bold))
                                        .lineLimit(1)
                                }
                            }
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, isSideBySide ? 7 : 9)
                            .frame(height: 28)
                            .glassEffect(.regular.tint(.green.opacity(0.45)), in: .capsule)
                        }

                        Spacer(minLength: 4)

                        if let info, info.byteSize > 0 {
                            Text(SizeFormatter.compactString(fromBytes: info.byteSize))
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 8)
                                .frame(height: 28)
                                .glassEffect(.regular, in: .capsule)
                        }
                    }
                    .padding(10)

                    Spacer()

                    HStack(spacing: 6) {
                        Text(l10n.cardDateString(for: item.creationDate))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        if item.pixelWidth > 0 && item.pixelHeight > 0 {
                            Text("\(item.pixelWidth)×\(item.pixelHeight)")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                    )
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func loadComparisonData() {
        library.loadInfoIfNeeded(for: first.id)
        library.loadInfoIfNeeded(for: second.id)

        let target = CGSize(width: 900, height: 900)
        if let a1 = library.photoService.asset(for: first.id) {
            library.mediaLoader.requestImage(for: a1, targetSize: target, contentMode: .aspectFill, highQuality: false) { outcome in
                if let img = outcome.image { firstImage = img }
            }
        }
        if let a2 = library.photoService.asset(for: second.id) {
            library.mediaLoader.requestImage(for: a2, targetSize: target, contentMode: .aspectFill, highQuality: false) { outcome in
                if let img = outcome.image { secondImage = img }
            }
        }

        Task {
            if !first.isVideo {
                firstSharpness = await SmartAnalysisService.shared.sharpnessScore(
                    for: first.id,
                    modificationTimestamp: first.modificationTimestamp
                )
            }
            if !second.isVideo {
                secondSharpness = await SmartAnalysisService.shared.sharpnessScore(
                    for: second.id,
                    modificationTimestamp: second.modificationTimestamp
                )
            }
        }
    }
}
