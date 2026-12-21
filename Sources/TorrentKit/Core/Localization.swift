import Foundation

package enum AppLanguage: String {
    case system, ru, en
    package static let key = "interfaceLanguage"

    package static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
    }

    private var resolved: Self {
        if self != .system { return self }
        return Bundle.main.preferredLocalizations.first == "en" ? .en : .ru
    }

    package var metadataLanguage: String { resolved == .ru ? "ru-RU" : "en-US" }

    package var locale: Locale {
        switch self {
        case .system: .autoupdatingCurrent
        case .ru: Locale(identifier: "ru_RU")
        case .en: Locale(identifier: "en_US")
        }
    }

    private static let english = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:))
    private static let russian = Bundle.main.path(forResource: "ru", ofType: "lproj").flatMap(Bundle.init(path:))

    func localized(_ key: String) -> String {
        let bundle = resolved == .en ? Self.english : Self.russian
        return bundle?.localizedString(forKey: key, value: key, table: nil) ?? key
    }
}

// Both AppKit and SwiftUI use the current in-app language. Raw values used for
// persistence and table column identifiers must never depend on that choice.
package func L(_ key: String, _ arguments: Any...) -> String {
    let language = AppLanguage.current
    let format = language.localized(key)
    guard !arguments.isEmpty else { return format }
    return String(format: format, locale: language.locale, arguments: arguments.map { String(describing: $0) })
}
