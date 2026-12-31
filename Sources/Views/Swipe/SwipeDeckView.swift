import SwiftUI

struct SwipeDeckView: View {
    @Environment(LibraryViewModel.self) private var library
    @Environment(SwipeDeckViewModel.self) private var deckVM
    @Environment(AppLocalization.self) private var l10n
    @Environment(\.displayScale) private var displayScale

    let isTabActive: Bool
    let onOpenTrash: () -> Void
    let onOpenBrowse: () -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var isAnimatingThrow = false
    @State private var thresholdCrossed = false
    @State private var thresholdHapticTrigger = 0
    @State private var commitHapticTrigger = 0

    private let horizontalThreshold: CGFloat = 108
    private let verticalUpThreshold: CGFloat = 105

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                topStatusBar
                    .padding(.horizontal, 16)
                    .padding(.top, 6)

                deckStage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 16)

                ActionDockView(
                    canUndo: deckVM.canUndo && !isAnimatingThrow,
                    isDisabled: deckVM.topCard == nil || isAnimatingThrow || deckVM.isPreparingDeck,
                    onUndo: {
                        deckVM.undo(library: library)
                        if library.hapticsEnabled {
                            commitHapticTrigger &+= 1
                        }
                    },
                    onDelete: { triggerProgrammaticSwipe(.trash) },
                    onFavorite: { triggerProgrammaticSwipe(.favorite) },
                    onKeep: { triggerProgrammaticSwipe(.keep) }
                )
                .padding(.top, 16)
                .padding(.bottom, 12)
            }
            .background(Color(.systemGroupedBackground))
            .toolbar(.hidden, for: .navigationBar)
            .sensoryFeedback(.impact(weight: .light), trigger: thresholdHapticTrigger)
            .sensoryFeedback(.impact(weight: .medium), trigger: commitHapticTrigger)
            .sheet(item: Binding(
                get: { deckVM.inspectedItem },
                set: { deckVM.inspectedItem = $0 }
            )) { item in
                ZoomPreviewSheet(item: item, onRestoreFromTrash: nil)
            }
        }
    }

    // MARK: - Top Bar

    private var topStatusBar: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 8) {
                // Active filter title + remaining count
                Button(action: onOpenBrowse) {
                    HStack(spacing: 7) {
                        Image(systemName: deckVM.activeFilter.systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(deckVM.activeFilter.title(l10n: l10n))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("•")
                            .foregroundStyle(.secondary)
                        Text(l10n.t("swipe.remaining", deckVM.deck.count))
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .foregroundStyle(.primary)
                .glassEffect(.regular.interactive(), in: .capsule)

                Spacer(minLength: 4)

                // Sort flip button when supported by filter
                if deckVM.activeFilter.supportsSortToggle {
                    Button {
                        Task {
                            await deckVM.toggleSortOrder(library: library)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.caption2.weight(.bold))
                            Text(sortOrderLabel)
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    }
                    .foregroundStyle(.primary)
                    .glassEffect(.regular.interactive(), in: .capsule)
                }

                // Floating Trash Basket Pill
                Button(action: onOpenTrash) {
                    HStack(spacing: 5) {
                        Image(systemName: "trash.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(library.trashCount > 0 ? .red : .secondary)
                        Text("\(library.trashCount)")
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                        if library.trashTotalBytes > 0 {
                            Text("•")
                                .foregroundStyle(.secondary)
                            Text(SizeFormatter.compactString(fromBytes: library.trashTotalBytes))
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                        }
                    }
                    .foregroundStyle(library.trashCount > 0 ? .primary : .secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                }
                .glassEffect(
                    library.trashCount > 0
                        ? .regular.tint(.red.opacity(0.14)).interactive()
                        : .regular.interactive(),
                    in: .capsule
                )
            }
        }
    }

    private var sortOrderLabel: String {
        switch deckVM.sortOrder {
        case .newestFirst: return l10n.t("swipe.sort.newest")
        case .oldestFirst: return l10n.t("swipe.sort.oldest")
        case .largestFirst: return l10n.t("swipe.sort.largest")
        }
    }

    // MARK: - Tinder Card Stack Stage

    private var deckStage: some View {
        GeometryReader { proxy in
            let availableWidth = max(240, proxy.size.width)
            // Reserve 28pt at bottom so depth 1 (+13pt) & depth 2 (+26pt) under-cards peek out cleanly
            let cardHeight = max(280, proxy.size.height - 28)
            let cardSize = CGSize(width: availableWidth, height: cardHeight)

            ZStack(alignment: .top) {
                if deckVM.isPreparingDeck {
                    VStack(spacing: 14) {
                        ProgressView()
                            .controlSize(.large)
                        Text(deckVM.activeFilter == .heavyVideos
                             ? l10n.t("swipe.calculating_videos")
                             : l10n.t("common.loading"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if deckVM.visibleCards.isEmpty {
                    emptyDeckState
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let progress = min(1.0, hypot(dragOffset.width, dragOffset.height) / 140.0)

                    // Render back-to-front (depth 2 -> 1 -> 0)
                    ForEach(Array(deckVM.visibleCards.reversed()), id: \.item.id) { entry in
                        let depth = entry.depth
                        let item = entry.item
                        let visual = cardTransform(for: depth, dragProgress: progress)

                        MediaCardView(
                            item: item,
                            isTopCard: depth == 0,
                            isVideoActive: isTabActive && depth == 0 && deckVM.inspectedItem == nil,
                            isMuted: deckVM.isMuted,
                            dragOffset: depth == 0 ? dragOffset : .zero,
                            cardSize: cardSize,
                            onToggleMute: { deckVM.isMuted.toggle() },
                            onInspect: { deckVM.inspectedItem = item }
                        )
                        .brightness(visual.brightness)
                        .scaleEffect(visual.scale, anchor: .bottom)
                        .offset(
                            x: depth == 0 ? dragOffset.width : 0,
                            y: (depth == 0 ? dragOffset.height : 0) + visual.offsetY
                        )
                        .rotationEffect(
                            depth == 0 ? .degrees(Double(dragOffset.width / 24.0)) : .zero,
                            anchor: .bottom
                        )
                        .zIndex(Double(3 - depth))
                        .allowsHitTesting(depth == 0 && !isAnimatingThrow)
                        .gesture(depth == 0 ? swipeGesture : nil)
                        .simultaneousGesture(
                            depth == 0
                                ? LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                                    if hypot(dragOffset.width, dragOffset.height) < 12 {
                                        deckVM.inspectedItem = item
                                    }
                                }
                                : nil
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onAppear {
                deckVM.updatePreheatTargetSize(cardSize, scale: displayScale)
                deckVM.preheatUpcoming(library: library)
            }
            .onChange(of: cardSize) { _, newSize in
                deckVM.updatePreheatTargetSize(newSize, scale: displayScale)
            }
        }
    }

    /// Interpolates exact Tinder card deck physics from ISwipeClean_PLAN.md:
    /// depth 0: scale 1.000, offsetY  0, brightness  0.00
    /// depth 1: scale 0.945, offsetY 13, brightness -0.14  -> rises toward depth 0
    /// depth 2: scale 0.890, offsetY 26, brightness -0.26  -> rises toward depth 1
    private func cardTransform(for depth: Int, dragProgress: CGFloat) -> (scale: CGFloat, offsetY: CGFloat, brightness: Double) {
        let p = max(0, min(1, dragProgress))
        switch depth {
        case 0:
            return (1.0, 0, 0)
        case 1:
            let scale = 0.945 + (1.0 - 0.945) * p
            let offsetY = 13.0 * (1.0 - p)
            let brightness = -0.14 * Double(1.0 - p)
            return (scale, offsetY, brightness)
        default:
            let scale = 0.890 + (0.945 - 0.890) * p
            let offsetY = 26.0 - (26.0 - 13.0) * p
            let brightness = -0.26 + (0.26 - 0.14) * Double(p)
            return (scale, offsetY, brightness)
        }
    }

    // MARK: - Gesture & Commit

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard !isAnimatingThrow else { return }
                dragOffset = value.translation

                let crossed = resolvedAction(for: value.translation, predicted: value.translation) != nil
                if crossed && !thresholdCrossed {
                    thresholdCrossed = true
                    if library.hapticsEnabled {
                        thresholdHapticTrigger &+= 1
                    }
                } else if !crossed {
                    thresholdCrossed = false
                }
            }
            .onEnded { value in
                guard !isAnimatingThrow else { return }
                thresholdCrossed = false
                if let action = resolvedAction(for: value.translation, predicted: value.predictedEndTranslation) {
                    commitSwipeWithFlyOff(action)
                } else {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                        dragOffset = .zero
                    }
                }
            }
    }

    private func resolvedAction(for translation: CGSize, predicted: CGSize) -> SwipeAction? {
        let dx = translation.width
        let dy = translation.height
        let pdx = predicted.width
        let pdy = predicted.height

        // Prioritize upward swipe for Favorite when clearly vertical
        if (dy < -verticalUpThreshold || pdy < -verticalUpThreshold * 1.45),
           abs(dy) > abs(dx) * 1.15 {
            return .favorite
        }
        if dx < -horizontalThreshold || pdx < -horizontalThreshold * 1.5 {
            return .trash
        }
        if dx > horizontalThreshold || pdx > horizontalThreshold * 1.5 {
            return .keep
        }
        return nil
    }

    private func triggerProgrammaticSwipe(_ action: SwipeAction) {
        guard !isAnimatingThrow, deckVM.topCard != nil else { return }
        commitSwipeWithFlyOff(action)
    }

    private func commitSwipeWithFlyOff(_ action: SwipeAction) {
        isAnimatingThrow = true
        if library.hapticsEnabled {
            commitHapticTrigger &+= 1
        }

        let targetOffset: CGSize
        switch action {
        case .trash:
            targetOffset = CGSize(width: -540, height: dragOffset.height + 40)
        case .keep:
            targetOffset = CGSize(width: 540, height: dragOffset.height + 40)
        case .favorite:
            targetOffset = CGSize(width: dragOffset.width * 0.4, height: -720)
        }

        withAnimation(.easeOut(duration: 0.22)) {
            dragOffset = targetOffset
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(210))
            deckVM.performSwipe(action, library: library)
            dragOffset = .zero
            isAnimatingThrow = false
        }
    }

    // MARK: - Empty State

    private var emptyDeckState: some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56))
                .foregroundStyle(.green)

            VStack(spacing: 6) {
                Text(l10n.t("swipe.empty.title"))
                    .font(.title2.weight(.bold))
                Text(l10n.t("swipe.empty.subtitle"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            VStack(spacing: 10) {
                if library.trashCount > 0 {
                    Button(action: onOpenTrash) {
                        Label(l10n.t("swipe.empty.open_trash", library.trashCount), systemImage: "trash.fill")
                            .fontWeight(.semibold)
                            .frame(maxWidth: 260)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.red)
                    .controlSize(.large)
                }

                Button(action: onOpenBrowse) {
                    Text(l10n.t("swipe.empty.browse_more"))
                        .fontWeight(.semibold)
                        .frame(maxWidth: 260)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
            .padding(.top, 6)
        }
        .padding(24)
    }
}
