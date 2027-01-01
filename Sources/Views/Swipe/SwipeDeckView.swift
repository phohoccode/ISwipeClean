import SwiftUI

struct SwipeDeckView: View {
    @Environment(LibraryViewModel.self) private var library
    @Environment(SwipeDeckViewModel.self) private var deckVM
    @Environment(AppLocalization.self) private var l10n
    @Environment(\.displayScale) private var displayScale

    let isTabActive: Bool
    let onOpenTrash: () -> Void
    let onOpenBrowse: () -> Void

    /// Automatically springs back to .zero on sub-threshold release or iOS gesture cancellation (e.g. Notification Center).
    @GestureState(
        resetTransaction: Transaction(
            animation: .interactiveSpring(response: 0.32, dampingFraction: 0.80)
        )
    )
    private var liveDragOffset: CGSize = .zero

    /// Tracks the specific card currently flying off-screen so the next card NEVER inherits its offset.
    @State private var throwingCardID: String?
    @State private var throwOffset: CGSize = .zero
    @State private var pendingThrowTask: Task<Void, Never>?
    @State private var pendingThrowAction: SwipeAction?

    @State private var thresholdCrossed = false
    @State private var thresholdHapticTrigger = 0
    @State private var commitHapticTrigger = 0
    @State private var isHoldingLivePhoto = false
    @State private var showCompareSheet = false

    private let horizontalThreshold: CGFloat = 108
    private let verticalUpThreshold: CGFloat = 105
    private let topPillHeight: CGFloat = 36

    private var isAnimatingThrow: Bool {
        throwingCardID != nil
    }

    private func damped(_ translation: CGSize) -> CGSize {
        let dampedY = translation.height > 0 ? translation.height * 0.28 : translation.height
        return CGSize(width: translation.width, height: dampedY)
    }

    private func offsetForCard(itemID: String, depth: Int) -> CGSize {
        if itemID == throwingCardID {
            return throwOffset
        }
        if depth == 0 && throwingCardID == nil {
            return damped(liveDragOffset)
        }
        return .zero
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                topStatusBar
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .zIndex(20)

                deckStage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 16)
                    .zIndex(10)

                if !deckVM.visibleCards.isEmpty && !deckVM.isPreparingDeck {
                    ActionDockView(
                        canUndo: deckVM.canUndo || pendingThrowAction != nil,
                        isDisabled: deckVM.topCard == nil || deckVM.isPreparingDeck,
                        onUndo: {
                            flushPendingThrowIfNeeded()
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
                    .padding(.bottom, 14)
                    .zIndex(20)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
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
            .sheet(isPresented: $showCompareSheet) {
                if let first = deckVM.topCard, let second = deckVM.secondCard {
                    CompareSheetView(first: first, second: second) { resolution in
                        deckVM.resolveCompare(resolution, library: library)
                        if library.hapticsEnabled {
                            commitHapticTrigger &+= 1
                        }
                    }
                }
            }
            .onDisappear {
                isHoldingLivePhoto = false
                flushPendingThrowIfNeeded()
            }
        }
    }

    // MARK: - Top Bar (Clean 2-Pill Equal 36pt Height)

    private var topStatusBar: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                // Active filter title + remaining count
                Button(action: onOpenBrowse) {
                    HStack(spacing: 7) {
                        Image(systemName: deckVM.activeFilter.systemImage)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(deckVM.activeFilter.title(l10n: l10n))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text("·")
                            .foregroundStyle(.secondary)
                        Text("\(deckVM.remainingCount)")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .frame(height: topPillHeight)
                    .contentShape(.capsule)
                    .glassEffect(.regular.interactive(), in: .capsule)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                // Sort flip button matched to exact same 36pt height
                if deckVM.activeFilter.supportsSortToggle {
                    Button {
                        flushPendingThrowIfNeeded()
                        Task {
                            await deckVM.toggleSortOrder(library: library)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.caption.weight(.bold))
                            Text(sortOrderLabel)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14)
                        .frame(height: topPillHeight)
                        .fixedSize(horizontal: true, vertical: false)
                        .contentShape(.capsule)
                        .glassEffect(.regular.interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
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
                    let leadOffset = throwingCardID != nil ? throwOffset : damped(liveDragOffset)
                    let progress = min(1.0, hypot(leadOffset.width, leadOffset.height) / 140.0)

                    ForEach(Array(deckVM.visibleCards.reversed()), id: \.item.id) { entry in
                        let depth = entry.depth
                        let item = entry.item
                        let cardOffset = offsetForCard(itemID: item.id, depth: depth)
                        let visual = cardTransform(for: depth, dragProgress: progress)
                        let isMovingTopCard = (item.id == throwingCardID) || (depth == 0 && throwingCardID == nil)

                        let isPlayingLive = depth == 0 && item.isLivePhoto && isHoldingLivePhoto && hypot(liveDragOffset.width, liveDragOffset.height) < 10 && !isAnimatingThrow

                        MediaCardView(
                            item: item,
                            isTopCard: depth == 0,
                            isVideoActive: isTabActive && depth == 0 && deckVM.inspectedItem == nil && throwingCardID == nil,
                            isPlayingLivePhoto: isPlayingLive,
                            isMuted: deckVM.isMuted,
                            canCompare: deckVM.remainingCount >= 2,
                            dragOffset: isMovingTopCard ? cardOffset : .zero,
                            cardSize: cardSize,
                            onToggleMute: { deckVM.isMuted.toggle() },
                            onCompare: {
                                flushPendingThrowIfNeeded()
                                if deckVM.remainingCount >= 2 {
                                    showCompareSheet = true
                                }
                            },
                            onInspect: { deckVM.inspectedItem = item }
                        )
                        .brightness(visual.brightness)
                        .scaleEffect(visual.scale, anchor: .bottom)
                        .offset(
                            x: cardOffset.width,
                            y: cardOffset.height + visual.offsetY
                        )
                        .rotationEffect(
                            isMovingTopCard ? .degrees(Double(cardOffset.width / 24.0)) : .zero,
                            anchor: .bottom
                        )
                        .zIndex(Double(3 - depth))
                        .allowsHitTesting(depth == 0 && !isAnimatingThrow)
                        .gesture(depth == 0 ? swipeGesture(for: item.id) : nil)
                        .onLongPressGesture(
                            minimumDuration: item.isLivePhoto ? 0.25 : 0.45,
                            maximumDistance: 16,
                            pressing: { pressing in
                                guard depth == 0 else { return }
                                if item.isLivePhoto {
                                    isHoldingLivePhoto = pressing
                                }
                            },
                            perform: {
                                guard depth == 0, !item.isLivePhoto else { return }
                                if hypot(liveDragOffset.width, liveDragOffset.height) < 12 && !isAnimatingThrow {
                                    deckVM.inspectedItem = item
                                }
                            }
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

    // MARK: - Gesture & Instant Rapid-Tap Commit

    private func swipeGesture(for cardID: String) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($liveDragOffset) { value, state, _ in
                guard !isAnimatingThrow else { return }
                state = value.translation
            }
            .onChanged { value in
                guard !isAnimatingThrow else { return }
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
                    commitSwipeWithFlyOff(action, cardID: cardID, startTranslation: value.translation)
                }
            }
    }

    private func resolvedAction(for translation: CGSize, predicted: CGSize) -> SwipeAction? {
        let dx = translation.width
        let dy = translation.height
        let pdx = predicted.width
        let pdy = predicted.height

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

    private func flushPendingThrowIfNeeded() {
        pendingThrowTask?.cancel()
        pendingThrowTask = nil
        guard let pendingAction = pendingThrowAction else { return }
        pendingThrowAction = nil

        var handoffTx = Transaction()
        handoffTx.disablesAnimations = true
        withTransaction(handoffTx) {
            deckVM.performSwipe(pendingAction, library: library)
            throwingCardID = nil
            throwOffset = .zero
        }
    }

    private func triggerProgrammaticSwipe(_ action: SwipeAction) {
        // Flush any in-flight fly-off immediately so rapid button taps NEVER drop!
        flushPendingThrowIfNeeded()
        guard let topCard = deckVM.topCard else { return }
        commitSwipeWithFlyOff(action, cardID: topCard.id, startTranslation: .zero)
    }

    private func commitSwipeWithFlyOff(_ action: SwipeAction, cardID: String, startTranslation: CGSize) {
        let startOffset = damped(startTranslation)

        var pinTx = Transaction()
        pinTx.disablesAnimations = true
        withTransaction(pinTx) {
            throwingCardID = cardID
            throwOffset = startOffset
            pendingThrowAction = action
        }

        if library.hapticsEnabled {
            commitHapticTrigger &+= 1
        }

        let targetOffset: CGSize
        switch action {
        case .trash:
            targetOffset = CGSize(width: -560, height: startOffset.height + 40)
        case .keep:
            targetOffset = CGSize(width: 560, height: startOffset.height + 40)
        case .favorite:
            targetOffset = CGSize(width: startOffset.width * 0.35, height: -740)
        }

        withAnimation(.easeOut(duration: 0.22)) {
            throwOffset = targetOffset
        }

        pendingThrowTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(225))
            guard !Task.isCancelled else { return }
            flushPendingThrowIfNeeded()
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
                        .lineLimit(1)
                        .frame(maxWidth: 260)
                }
                .buttonStyle(.glass)
                .controlSize(.large)

                if deckVM.canUndo {
                    Button {
                        deckVM.undo(library: library)
                        if library.hapticsEnabled {
                            commitHapticTrigger &+= 1
                        }
                    } label: {
                        Label(l10n.t("swipe.action.undo"), systemImage: "arrow.uturn.backward")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
                }
            }
            .padding(.top, 6)
        }
        .padding(24)
    }
}
