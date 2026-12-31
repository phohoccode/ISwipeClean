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

                // Decision Buttons
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        Button {
                            onResolve(.keepFirstTrashSecond)
                            dismiss()
                        } label: {
                            Text(l10n.t("compare.keep1_trash2"))
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.blue)

                        Button {
                            onResolve(.keepSecondTrashFirst)
                            dismiss()
                        } label: {
                            Text(l10n.t("compare.keep2_trash1"))
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.indigo)
                    }

                    HStack(spacing: 10) {
                        Button {
                            onResolve(.keepBoth)
                            dismiss()
                        } label: {
                            Label(l10n.t("compare.keep_both"), systemImage: "checkmark")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.glass)
                        .tint(.green)

                        Button {
                            onResolve(.trashBoth)
                            dismiss()
                        } label: {
                            Label(l10n.t("compare.trash_both"), systemImage: "trash")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.glass)
                        .tint(.red)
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
                    HStack {
                        Text("#\(index)")
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .glassEffect(.regular, in: .capsule)

                        if isSharper {
                            Label(l10n.t("compare.sharper"), systemImage: "sparkles")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .glassEffect(.regular.tint(.green.opacity(0.45)), in: .capsule)
                        }

                        Spacer()

                        if let info, info.byteSize > 0 {
                            Text(SizeFormatter.compactString(fromBytes: info.byteSize))
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .glassEffect(.regular, in: .capsule)
                        }
                    }
                    .padding(10)

                    Spacer()

                    HStack {
                        Text(l10n.cardDateString(for: item.creationDate))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer()
                        if item.pixelWidth > 0 && item.pixelHeight > 0 {
                            Text("\(item.pixelWidth)×\(item.pixelHeight)")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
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
                firstSharpness = await SmartAnalysisService.shared.sharpnessScore(for: first.id)
            }
            if !second.isVideo {
                secondSharpness = await SmartAnalysisService.shared.sharpnessScore(for: second.id)
            }
        }
    }
}
