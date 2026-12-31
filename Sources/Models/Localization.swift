import Foundation
import Observation

enum AppLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case vietnamese = "vi"
    case english = "en"

    var id: String { rawValue }
}

@MainActor
@Observable
final class AppLocalization {
    private static let defaultsKey = "com.phohoccode.iswipeclean.language"

    var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: Self.defaultsKey)
        }
    }

    init() {
        if let saved = UserDefaults.standard.string(forKey: Self.defaultsKey),
           let parsed = AppLanguage(rawValue: saved) {
            self.language = parsed
        } else {
            self.language = .system
        }
    }

    var effectiveLocale: Locale {
        switch language {
        case .system:
            return Locale.autoupdatingCurrent
        case .vietnamese:
            return Locale(identifier: "vi_VN")
        case .english:
            return Locale(identifier: "en_US")
        }
    }

    var activeBundle: Bundle {
        let code: String?
        switch language {
        case .system:
            code = nil
        case .vietnamese:
            code = "vi"
        case .english:
            code = "en"
        }
        if let code,
           let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        return .main
    }

    func t(_ key: String) -> String {
        activeBundle.localizedString(forKey: key, value: key, table: nil)
    }

    func t(_ key: String, _ args: CVarArg...) -> String {
        let format = activeBundle.localizedString(forKey: key, value: key, table: nil)
        return String(format: format, locale: effectiveLocale, arguments: args)
    }

    func monthTitle(year: Int, month: Int) -> String {
        guard year > 0, (1...12).contains(month) else {
            return t("common.calculating")
        }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = 1
        guard let date = Calendar.current.date(from: components) else {
            return "\(month)/\(year)"
        }
        let formatter = DateFormatter()
        formatter.locale = effectiveLocale
        formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        let raw = formatter.string(from: date)
        return raw.prefix(1).uppercased(with: effectiveLocale) + raw.dropFirst()
    }

    func cardDateString(for date: Date?) -> String {
        guard let date else { return "" }
        let formatter = DateFormatter()
        formatter.locale = effectiveLocale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    func shortWeekdayString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = effectiveLocale
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        return formatter.string(from: date)
    }

    func relativeAgeText(for date: Date?, now: Date = .now) -> String? {
        guard let date else { return nil }
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return t("common.today")
        }
        if cal.isDateInYesterday(date) {
            return t("common.yesterday")
        }
        let days = cal.dateComponents([.day], from: date, to: now).day ?? 0
        if days > 0 {
            return t("common.days_ago", days)
        }
        return nil
    }
}
