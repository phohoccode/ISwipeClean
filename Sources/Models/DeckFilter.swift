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
    case blurryOrDark
    case month(year: Int, month: Int)
    case album(id: String, title: String)

    var id: String {
        switch self {
        case .allUnreviewed: return "all"
        case .quick20: return "quick20"
        case .screenshots: return "screenshots"
        case .heavyVideos: return "heavyVideos"
        case .onThisDay: return "onThisDay"
        case .blurryOrDark: return "blurryOrDark"
        case let .month(year, month): return String(format: "month-%04d-%02d", year, month)
        case let .album(id, _): return "album-\(id)"
        }
    }

    var systemImage: String {
        switch self {
        case .allUnreviewed: return "rectangle.stack"
        case .quick20: return "bolt.fill"
        case .screenshots: return "camera.viewfinder"
        case .heavyVideos: return "film.stack"
        case .onThisDay: return "calendar.badge.clock"
        case .blurryOrDark: return "aqi.medium"
        case .month: return "calendar"
        case .album: return "rectangle.stack.badge.person.crop"
        }
    }

    var supportsSortToggle: Bool {
        switch self {
        case .heavyVideos, .screenshots, .blurryOrDark:
            return false
        case .allUnreviewed, .quick20, .onThisDay, .month, .album:
            return true
        }
    }

    var defaultSortOrder: DeckSortOrder {
        switch self {
        case .heavyVideos:
            return .largestFirst
        case .screenshots:
            return .oldestFirst
        case .allUnreviewed, .quick20, .onThisDay, .blurryOrDark, .month, .album:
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
        case .blurryOrDark: return l10n.t("filter.blurry.title")
        case let .month(year, month): return l10n.monthTitle(year: year, month: month)
        case let .album(_, title): return title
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
        case .blurryOrDark: return l10n.t("filter.blurry.subtitle")
        case .month: return l10n.t("filter.month.subtitle")
        case .album: return l10n.t("filter.album.subtitle")
        }
    }
}
