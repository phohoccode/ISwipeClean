import SwiftUI

@main
struct ISwipeCleanApp: App {
    @State private var library = LibraryViewModel()
    @State private var deckVM = SwipeDeckViewModel()
    @State private var l10n = AppLocalization()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(library)
                .environment(deckVM)
                .environment(l10n)
                .environment(\.locale, l10n.effectiveLocale)
        }
    }
}
