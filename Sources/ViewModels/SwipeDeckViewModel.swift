import Foundation
import Observation
import Photos
import UIKit

@MainActor
@Observable
final class SwipeDeckViewModel {
    var activeFilter: DeckFilter = .allUnreviewed
    var sortOrder: DeckSortOrder = .newestFirst
    var deck: [MediaItem] = []
    var undoStack: [SwipeDecision] = []

    var isPreparingDeck = false
    var isMuted = true
    var isSwipeTabActive = false
    var inspectedItem: MediaItem?
    var lastHapticTrigger = 0

    private var preheatSize: CGSize = CGSize(width: 1179, height: 1800)

    var topCard: MediaItem? {
        deck.first
    }

    var visibleCards: [(depth: Int, item: MediaItem)] {
        Array(deck.prefix(3).enumerated()).map { (depth: $0.offset, item: $0.element) }
    }

    var canUndo: Bool {
        !undoStack.isEmpty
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
        isPreparingDeck = false
        preheatUpcoming(library: library)
    }

    func toggleSortOrder(library: LibraryViewModel) async {
        guard activeFilter.supportsSortToggle else { return }
        let nextOrder = sortOrder.toggledChronological
        await loadDeck(filter: activeFilter, library: library, customSortOrder: nextOrder)
    }

    func performSwipe(_ action: SwipeAction, library: LibraryViewModel) {
        guard !deck.isEmpty else { return }
        let current = deck.removeFirst()

        let decision = SwipeDecision(
            item: current,
            action: action,
            previousWasFavorite: current.isFavorite,
            previousWasReviewed: library.reviewedIDs.contains(current.id),
            previousWasInTrash: library.pendingTrashIDs.contains(current.id)
        )
        undoStack.append(decision)
        if undoStack.count > 100 {
            undoStack.removeFirst(undoStack.count - 100)
        }

        switch action {
        case .trash:
            library.stageForTrash(current)
        case .keep:
            library.markKept(current)
        case .favorite:
            library.markFavoritedAndKept(current)
        }

        lastHapticTrigger &+= 1
        preheatUpcoming(library: library)
    }

    func resolveCompare(_ resolution: CompareResolution, library: LibraryViewModel) {
        guard deck.count >= 2 else { return }
        let first = deck[0]
        let second = deck[1]
        deck.removeFirst(2)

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

        lastHapticTrigger &+= 1
        preheatUpcoming(library: library)
    }

    func undo(library: LibraryViewModel) {
        guard let last = undoStack.popLast() else { return }
        library.undoDecision(last)

        var restored = last.item
        restored.isFavorite = last.previousWasFavorite
        deck.removeAll { $0.id == restored.id }
        deck.insert(restored, at: 0)

        lastHapticTrigger &+= 1
        preheatUpcoming(library: library)
    }

    func syncAfterLibraryChange(library: LibraryViewModel) {
        let validIDs = Set(library.itemByID.keys)
        let trashSet = library.pendingTrashSet
        deck.removeAll { item in
            !validIDs.contains(item.id) || trashSet.contains(item.id)
        }
        // Keep favorite flags up-to-date on remaining cards
        for idx in deck.indices {
            if let fresh = library.itemByID[deck[idx].id] {
                deck[idx].isFavorite = fresh.isFavorite
            }
        }
        preheatUpcoming(library: library)
    }

    func updatePreheatTargetSize(_ size: CGSize, scale: CGFloat) {
        let width = max(400, min(1400, size.width * scale))
        let height = max(500, min(2000, size.height * scale))
        preheatSize = CGSize(width: width, height: height)
    }

    func preheatUpcoming(library: LibraryViewModel) {
        let upcomingItems = Array(deck.prefix(5))
        let assets = upcomingItems.compactMap { library.photoService.asset(for: $0.id) }
        library.mediaLoader.updatePreheating(assets: assets, targetSize: preheatSize)
        for item in upcomingItems {
            library.loadInfoIfNeeded(for: item.id)
        }
    }
}
