import CoreGraphics
import Foundation
import Observation
import Photos

@MainActor
@Observable
final class SwipeDeckViewModel {
    static let compactionThreshold: Int = 512
    static let maxUndoHistory: Int = 100

    var activeFilter: DeckFilter = .allUnreviewed
    var sortOrder: DeckSortOrder = .newestFirst

    /// Backing storage of the active deck. Advancing cards uses O(1) `deckCursor` instead of O(N) `removeFirst()`.
    private(set) var deck: [MediaItem] = []
    private(set) var deckCursor: Int = 0
    var undoStack: [SwipeDecision] = []

    var isPreparingDeck = false
    var isMuted = true
    var isSwipeTabActive = false
    var inspectedItem: MediaItem?
    var lastHapticTrigger = 0
    var disablePreheatingForTesting = false

    private var preheatSize: CGSize = CGSize(width: 1179, height: 1800)
    private var preheatTask: Task<Void, Never>?

    var remainingCount: Int {
        max(0, deck.count - deckCursor)
    }

    var topCard: MediaItem? {
        deckCursor < deck.count ? deck[deckCursor] : nil
    }

    var secondCard: MediaItem? {
        deckCursor + 1 < deck.count ? deck[deckCursor + 1] : nil
    }

    var visibleCards: [(depth: Int, item: MediaItem)] {
        guard deckCursor < deck.count else { return [] }
        let end = min(deckCursor + 3, deck.count)
        var result: [(depth: Int, item: MediaItem)] = []
        result.reserveCapacity(end - deckCursor)
        for i in deckCursor..<end {
            result.append((depth: i - deckCursor, item: deck[i]))
        }
        return result
    }

    var canUndo: Bool {
        !undoStack.isEmpty
    }

    /// Direct deck setter used by unit tests and benchmarks.
    func setDeckForTesting(_ items: [MediaItem]) {
        deck = items
        deckCursor = 0
    }

    func loadDeck(
        filter: DeckFilter,
        library: LibraryViewModel,
        customSortOrder: DeckSortOrder? = nil
    ) async {
        activeFilter = filter
        sortOrder = customSortOrder ?? filter.defaultSortOrder
        isPreparingDeck = true
        let items = await library.items(for: filter, sortOrder: sortOrder)
        deck = items
        deckCursor = 0
        isPreparingDeck = false
        preheatUpcoming(library: library)
    }

    func toggleSortOrder(library: LibraryViewModel) async {
        guard activeFilter.supportsSortToggle else { return }
        let nextOrder = sortOrder.toggledChronological
        await loadDeck(filter: activeFilter, library: library, customSortOrder: nextOrder)
    }

    /// O(1) card advance + O(1) library mutation; compacts consumed prefix periodically without touching `undoStack`.
    func performSwipe(_ action: SwipeAction, library: LibraryViewModel) {
        guard deckCursor < deck.count else { return }
        let current = deck[deckCursor]
        deckCursor += 1

        let decision = SwipeDecision(
            item: current,
            action: action,
            previousWasFavorite: current.isFavorite,
            previousWasReviewed: library.reviewedIDs.contains(current.id),
            previousWasInTrash: library.pendingTrashSet.contains(current.id)
        )
        undoStack.append(decision)
        if undoStack.count > Self.maxUndoHistory {
            undoStack.removeFirst(undoStack.count - Self.maxUndoHistory)
        }

        switch action {
        case .trash:
            library.stageForTrash(current)
        case .keep:
            library.markKept(current)
        case .favorite:
            library.markFavoritedAndKept(current)
        }

        compactDeckIfNeeded()
        lastHapticTrigger &+= 1
        preheatUpcoming(library: library)
    }

    func resolveCompare(_ resolution: CompareResolution, library: LibraryViewModel) {
        guard remainingCount >= 2 else { return }
        let first = deck[deckCursor]
        let second = deck[deckCursor + 1]
        deckCursor += 2

        switch resolution {
        case .keepFirstTrashSecond:
            library.stageMultipleForTrash([second.id], markKeptIDs: [first.id])
        case .keepSecondTrashFirst:
            library.stageMultipleForTrash([first.id], markKeptIDs: [second.id])
        case .keepBoth:
            library.stageMultipleForTrash([], markKeptIDs: [first.id, second.id])
        case .trashBoth:
            library.stageMultipleForTrash([first.id, second.id], markKeptIDs: [])
        }

        compactDeckIfNeeded()
        lastHapticTrigger &+= 1
        preheatUpcoming(library: library)
    }

    /// Preserves 100% Undo History integrity both BEFORE and AFTER deck compaction.
    func undo(library: LibraryViewModel) {
        guard let last = undoStack.popLast() else { return }
        library.undoDecision(last)

        var restored = last.item
        restored.isFavorite = last.previousWasFavorite

        // Fast path O(1): item is still right behind the cursor (before compaction)
        if deckCursor > 0 && deck[deckCursor - 1].id == restored.id {
            deckCursor -= 1
            deck[deckCursor] = restored
        } else {
            // Post-compaction / re-ordered path: compact consumed prefix, deduplicate remaining tail, prepend restored
            if deckCursor > 0 {
                deck.removeFirst(deckCursor)
                deckCursor = 0
            }
            if let existingIdx = deck.firstIndex(where: { $0.id == restored.id }) {
                deck.remove(at: existingIdx)
            }
            deck.insert(restored, at: 0)
        }

        lastHapticTrigger &+= 1
        preheatUpcoming(library: library)
    }

    /// Compacts consumed prefix once `deckCursor` reaches threshold. Never mutates `undoStack`.
    func compactDeckIfNeeded() {
        guard deckCursor >= Self.compactionThreshold else { return }
        if deckCursor >= deck.count {
            deck.removeAll(keepingCapacity: false)
        } else {
            deck.removeFirst(deckCursor)
        }
        deckCursor = 0
    }

    func syncAfterLibraryChange(library: LibraryViewModel) {
        if deckCursor > 0 {
            if deckCursor >= deck.count {
                deck.removeAll(keepingCapacity: false)
            } else {
                deck.removeFirst(deckCursor)
            }
            deckCursor = 0
        }

        let itemByID = library.itemByID
        let trashSet = library.pendingTrashSet
        var filtered: [MediaItem] = []
        filtered.reserveCapacity(deck.count)

        for var item in deck {
            guard let fresh = itemByID[item.id], !trashSet.contains(item.id) else {
                continue
            }
            item.isFavorite = fresh.isFavorite
            filtered.append(item)
        }
        deck = filtered
        preheatUpcoming(library: library)
    }

    func updatePreheatTargetSize(_ size: CGSize, scale: CGFloat) {
        let width = max(400, min(1400, size.width * scale))
        let height = max(500, min(2000, size.height * scale))
        preheatSize = CGSize(width: width, height: height)
    }

    func preheatUpcoming(library: LibraryViewModel) {
        guard !disablePreheatingForTesting, deckCursor < deck.count else { return }
        let end = min(deckCursor + 6, deck.count)
        let upcomingItems = Array(deck[deckCursor..<end])
        let ids = upcomingItems.map(\.id)
        let targetSize = preheatSize

        for item in upcomingItems {
            library.loadInfoIfNeeded(for: item.id)
        }

        preheatTask?.cancel()
        preheatTask = Task { @MainActor [weak library] in
            guard let library, !Task.isCancelled else { return }
            await library.photoService.prefetchAssetsAsync(for: ids)
            guard !Task.isCancelled else { return }
            let assets = library.photoService.assets(for: ids)
            library.mediaLoader.updatePreheating(assets: assets, targetSize: targetSize)
        }
    }
}
