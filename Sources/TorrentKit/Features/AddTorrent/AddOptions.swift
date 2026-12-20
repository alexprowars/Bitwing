import Foundation

package enum ManagementMode: Sendable { case standard, manual, automatic }
package enum TemporaryPath: Sendable { case standard, disabled, custom }

package enum OptionError: LocalizedError {
    case name, speed, limits, path, conflict, unavailable, incomplete
    package var errorDescription: String? {
        switch self {
        case .name: L("Проверьте название, категорию и метки.")
        case .speed: L("Введите скорость в КБ/с от 0 до 2 097 151.")
        case .limits: L("Проверьте рейтинг и время раздачи. Время указывается в целых минутах.")
        case .path: L("Укажите папку для неполных загрузок.")
        case .conflict: L("Данные изменились на сервере. Обновите список и повторите попытку.")
        case .unavailable: L("Сервер отклонил изменения. Проверьте параметры и обновите список.")
        case .incomplete: L("Файл ещё не готов или получен не полностью.")
        }
    }
}

package struct LimitDraft: Equatable, Sendable {
    // Empty fields inherit the server setting. -1 explicitly removes a limit.
    package var ratio = ""
    package var seeding = ""
    package var inactive = ""
    package var action = "Default"
    package var mode = "Default"
    package init() {}
    package var isDestructive: Bool { action == "Remove" || action == "RemoveWithContent" }
    package var valid: Bool { (try? fields()) != nil }

    func fields(includeDefaults: Bool = false) throws -> [(String, String)] {
        let r = ratio.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
        guard let value = Double(r.isEmpty ? "-2" : r), value.isFinite,
            r.isEmpty || value >= 0 || value == -1,
            ["Default", "MatchAny", "MatchAll"].contains(mode),
            ["Default", "Stop", "Remove", "RemoveWithContent", "EnableSuperSeeding"].contains(action)
        else { throw OptionError.limits }
        var result: [(String, String)] = []
        if includeDefaults || !r.isEmpty { result.append(("ratioLimit", String(value))) }
        for (key, text) in [("seedingTimeLimit", seeding), ("inactiveSeedingTimeLimit", inactive)] {
            if text.isEmpty && !includeDefaults { continue }
            guard let number = Int32(text.isEmpty ? "-2" : text.replacingOccurrences(of: "−", with: "-")),
                text.isEmpty || number >= -1
            else { throw OptionError.limits }
            result.append((key, String(number)))
        }
        if includeDefaults || mode != "Default" { result.append(("shareLimitsMode", mode)) }
        if includeDefaults || action != "Default" { result.append(("shareLimitAction", action)) }
        return result
    }
}

extension Source {
    package static func link(_ input: String) throws -> Source {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if SearchLink.web(value) != nil { return .web(value) }
        return .magnet(try validatedMagnet(value))
    }
}

package func tagList(_ text: String) throws -> [String] {
    var seen = Set<String>()
    return try text.split(separator: ",").compactMap {
        let name = $0.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        guard TransferCommand.validName(name) else { throw OptionError.name }
        return seen.insert(name).inserted ? name : nil
    }
}

extension DownloadOptions {
    package var validationError: String? {
        do {
            _ = try parameters()
            return nil
        } catch { return error.localizedDescription }
    }

    func parameters() throws -> [(String, String)] {
        var result = [
            ("stopped", String(!start)), ("firstLastPiecePrio", String(firstLast)),
            ("sequentialDownload", String(sequential)), ("addToTopOfQueue", String(queueTop)),
        ]
        for (key, value) in [
            ("rename", rename), ("category", category), ("tags", try tagList(tags).joined(separator: ",")),
        ] {
            let text = value.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            guard TransferCommand.validName(text) else { throw OptionError.name }
            result.append((key, text))
        }
        if management == .automatic {
            result.append(("autoTMM", "true"))
        } else {
            let path = path.trimmingCharacters(in: .whitespaces)
            if !path.isEmpty { result.append(("savepath", path)) }
            if management == .manual || !path.isEmpty || temporary != .standard { result.append(("autoTMM", "false")) }
            if temporary != .standard { result.append(("useDownloadPath", String(temporary == .custom))) }
            if temporary == .custom {
                let folder = temporaryPath.trimmingCharacters(in: .whitespaces)
                guard !folder.isEmpty else { throw OptionError.path }
                result.append(("downloadPath", folder))
            }
        }
        if !layout.isEmpty { result.append(("contentLayout", layout)) }
        if !stopCondition.isEmpty { result.append(("stopCondition", stopCondition)) }
        if forced && start { result.append(("forced", "true")) }
        if seedMode { result.append(("seedMode", "true")) }
        for (key, raw) in [("dlLimit", downloadLimit), ("upLimit", uploadLimit)] where !raw.isEmpty {
            guard let speed = Double(raw.replacingOccurrences(of: ",", with: ".")), speed.isFinite,
                speed == 0 || (speed * 1024 >= 1 && speed * 1024 <= Double(Int32.max))
            else { throw OptionError.speed }
            result.append((key, String(Int((speed * 1024).rounded()))))
        }
        return result + (try limits.fields())
    }
}

extension ServerPreferences {
    package var defaultDirectory: String { values["save_path"]?.text ?? "" }
    package var autoManagement: Bool { values["auto_tmm_enabled"] == .bool(true) }
    package var rssProcessing: Bool { values["rss_processing_enabled"] == .bool(true) }
    package var rssDownloading: Bool { values["rss_auto_downloading_enabled"] == .bool(true) }
}
