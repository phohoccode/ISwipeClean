import Foundation

enum DeckSortOrder: String, Codable, Sendable {
    case newestFirst
    case oldestFirst
    case largestFirst

    var toggledChronological: DeckSortOrder {
        switch self {
        case .newestFirst: return .oldestFirst
        case .oldestFirst: return .newestFirst
        case .largestFirst: return .largestFirst
        }
    }
}

enum DeckFilter: Hashable, Sendable, Identifiable {
    case allUnreviewed
    case quick20
    case screenshots
    case heavyVideos
    case onThisDay
    case month(year: Int, month: Int)

    var id: String {
        switch self {
        case .allUnreviewed: return "all"
        case .quick20: return "quick20"
        case .screenshots: return "screenshots"
        case .heavyVideos: return "heavyVideos"
        case .onThisDay: return "onThisDay"
        case let .month(year, month): return String(format: "month-%04d-%02d", year, month)
        }
    }

    var systemImage: String {
        switch self {
        case .allUnreviewed: return "rectangle.stack"
        case .quick20: return "bolt.fill"
        case .screenshots: return "camera.viewfinder"
        case .heavyVideos: return "film.stack"
        case .onThisDay: return "calendar.badge.clock"
        case .month: return "calendar"
        }
    }

    var supportsSortToggle: Bool {
        switch self {
        case .heavyVideos, .screenshots:
            return false
        case .allUnreviewed, .quick20, .onThisDay, .month:
            return true
        }
    }

    var defaultSortOrder: DeckSortOrder {
        switch self {
        case .heavyVideos:
            return .largestFirst
        case .screenshots:
            return .oldestFirst
        case .allUnreviewed, .quick20, .onThisDay, .month:
            return .newestFirst
        }
    }

    @MainActor
    func title(l10n: AppLocalization) -> String {
        switch self {
        case .allUnreviewed: return l10n.t("filter.all.title")
        case .quick20: return l10n.t("filter.quick20.title")
        case .screenshots: return l10n.t("filter.screenshots.title")
        case .heavyVideos: return l10n.t("filter.heavy_videos.title")
        case .onThisDay: return l10n.t("filter.on_this_day.title")
        case let .month(year, month): return l10n.monthTitle(year: year, month: month)
        }
    }

    @MainActor
    func subtitle(l10n: AppLocalization) -> String {
        switch self {
        case .allUnreviewed: return l10n.t("filter.all.subtitle")
        case .quick20: return l10n.t("filter.quick20.subtitle")
        case .screenshots: return l10n.t("filter.screenshots.subtitle")
        case .heavyVideos: return l10n.t("filter.heavy_videos.subtitle")
        case .onThisDay: return l10n.t("filter.on_this_day.subtitle")
        case .month: return l10n.t("filter.month.subtitle")
        }
    }
}
