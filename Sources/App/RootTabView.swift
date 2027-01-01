import SwiftUI

enum AppTab: Hashable {
    case browse
    case swipe
    case trash
    case stats
}

struct RootTabView: View {
    @Environment(LibraryViewModel.self) private var library
    @Environment(SwipeDeckViewModel.self) private var deckVM
    @Environment(AppLocalization.self) private var l10n
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedTab: AppTab = .browse
    @State private var hasLoadedInitialDeck = false
    @State private var isShowingLaunchSplash = true

    var body: some View {
        ZStack {
            Group {
                if !library.isBootstrapped {
                    Color(.systemGroupedBackground).ignoresSafeArea()
                } else if !library.hasPhotoAccess {
                    PermissionView()
                } else {
                    TabView(selection: $selectedTab) {
                        Tab(l10n.t("tab.browse"), systemImage: "square.grid.2x2", value: AppTab.browse) {
                            BrowseView(
                                onSelectFilter: { filter in
                                    openFilterInSwipe(filter)
                                },
                                onOpenTrash: {
                                    selectedTab = .trash
                                },
                                onManualRefresh: {
                                    triggerManualRefreshWithSplash()
                                }
                            )
                        }

                        Tab(l10n.t("tab.swipe"), systemImage: "rectangle.stack", value: AppTab.swipe) {
                            SwipeDeckView(
                                isTabActive: selectedTab == .swipe && scenePhase == .active,
                                onOpenTrash: {
                                    selectedTab = .trash
                                },
                                onOpenBrowse: {
                                    selectedTab = .browse
                                }
                            )
                        }

                        Tab(l10n.t("tab.trash"), systemImage: "trash", value: AppTab.trash) {
                            TrashBasketView(
                                onGoSwipe: {
                                    if deckVM.remainingCount == 0 {
                                        openFilterInSwipe(.allUnreviewed)
                                    } else {
                                        selectedTab = .swipe
                                    }
                                }
                            )
                        }
                        .badge(library.trashCount)

                        Tab(l10n.t("tab.stats"), systemImage: "chart.bar", value: AppTab.stats) {
                            StatsView(
                                onDidResetHistory: {
                                    Task {
                                        await deckVM.loadDeck(filter: deckVM.activeFilter, library: library)
                                    }
                                }
                            )
                        }
                    }
                }
            }

            if isShowingLaunchSplash {
                LaunchLoadingView()
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
                    .zIndex(10)
            }
        }
        .task {
            let start = ContinuousClock.now
            await library.bootstrap()
            if library.hasPhotoAccess && !hasLoadedInitialDeck {
                hasLoadedInitialDeck = true
                // Load initial swipe deck asynchronously so launch splash opens Browse immediately
                Task {
                    await deckVM.loadDeck(filter: .allUnreviewed, library: library)
                }
            }
            // Allow the Liquid Glass card-swipe animation to complete smoothly
            let elapsed = ContinuousClock.now - start
            if elapsed < .milliseconds(850) {
                try? await Task.sleep(for: .milliseconds(850) - elapsed)
            }
            withAnimation(.easeOut(duration: 0.36)) {
                isShowingLaunchSplash = false
            }
        }
        .onChange(of: library.hasPhotoAccess) { _, granted in
            if granted && !hasLoadedInitialDeck {
                hasLoadedInitialDeck = true
                Task {
                    await deckVM.loadDeck(filter: .allUnreviewed, library: library)
                }
            }
        }
        .onChange(of: library.libraryRevision) { _, _ in
            if hasLoadedInitialDeck {
                deckVM.syncAfterLibraryChange(library: library)
            }
        }
        .onChange(of: selectedTab) { _, newTab in
            deckVM.isSwipeTabActive = (newTab == .swipe)
            if newTab != .swipe {
                library.mediaLoader.stopAllPreheating()
            } else {
                deckVM.preheatUpcoming(library: library)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await library.refreshAuthorizationStatus()
                }
            } else if phase == .inactive || phase == .background {
                Task {
                    await library.flushForBackground()
                }
            }
        }
    }

    private func openFilterInSwipe(_ filter: DeckFilter) {
        selectedTab = .swipe
        Task {
            await deckVM.loadDeck(filter: filter, library: library)
        }
    }

    private func triggerManualRefreshWithSplash() {
        guard !isShowingLaunchSplash else { return }
        withAnimation(.easeIn(duration: 0.2)) {
            isShowingLaunchSplash = true
        }
        Task {
            let start = ContinuousClock.now
            await library.reloadLibrary()
            if hasLoadedInitialDeck {
                deckVM.syncAfterLibraryChange(library: library)
            }
            let elapsed = ContinuousClock.now - start
            if elapsed < .milliseconds(780) {
                try? await Task.sleep(for: .milliseconds(780) - elapsed)
            }
            withAnimation(.easeOut(duration: 0.36)) {
                isShowingLaunchSplash = false
            }
        }
    }
}
