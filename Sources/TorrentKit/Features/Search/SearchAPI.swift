import Foundation

package enum SearchFailure: LocalizedError, Equatable, Sendable {
    case plugin, unavailable, expired, failed, unconfirmed
    package var errorDescription: String? {
        switch self {
        case .plugin: L("Укажите прямую HTTPS-ссылку на файл плагина .py.")
        case .unavailable: L("Источник недоступен. Проверьте подключение и список плагинов.")
        case .expired: L("Задача поиска на сервере больше недоступна.")
        case .failed: L("Сервер отклонил поиск. Проверьте доступность Python и выбранных плагинов.")
        case .unconfirmed: L("Сервер принял запрос, но изменение пока не подтверждено. Обновите список плагинов.")
        }
    }
}

package struct SearchCategory: Decodable, Hashable, Identifiable, Sendable {
    package let id, name: String
    package init(id: String, name: String) { self.id = id; self.name = name }
    package var title: String {
        switch id {
        case "all": L("Все категории")
        case "movies": L("Фильмы")
        case "tv": L("Сериалы")
        case "music": L("Музыка")
        case "games": L("Игры")
        case "books": L("Книги")
        case "software": L("Программы")
        case "anime": L("Аниме")
        case "pictures": L("Изображения")
        case "other": L("Прочее")
        default: name
        }
    }
    package static let all = SearchCategory(id: "all", name: "All")
}

package struct SearchPlugin: Identifiable, Decodable, Equatable, Sendable {
    package let name, fullName, version: String
    package let enabled: Bool
    package let supportedCategories: [SearchCategory]
    package var id: String { name }
    package var title: String { fullName.isEmpty ? name : fullName }
    package static func validID(_ value: String) -> Bool {
        !value.isEmpty && value == value.trimmingCharacters(in: .whitespacesAndNewlines) &&
            !value.contains("|") && !["enabled", "all", "multi"].contains(value.lowercased()) &&
            value.rangeOfCharacter(from: .controlCharacters) == nil
    }
    package static func installURL(_ raw: String) -> URL? {
        guard let url = SearchLink.web(raw), url.scheme?.lowercased() == "https",
              url.pathExtension.lowercased() == "py", url.fragment == nil,
              !raw.contains("|"), !url.path.contains("|") else { return nil }
        return url
    }
}

package enum PluginCommand: Equatable, Sendable {
    case enable(String, Bool), install(String), remove(String), update
}

package struct SearchPage: Decodable, Sendable {
    package struct Record: Decodable, Sendable {
        package let fileName, fileUrl, engineName: String
        package let siteUrl, descrLink: String?
        package let fileSize, pubDate: Int64?
        package let nbSeeders, nbLeechers: Int?
    }
    package let status: String
    package let total: Int
    package let results: [Record]
}

extension API {
    package func searchPlugins() async throws -> [SearchPlugin] {
        let list: [SearchPlugin] = try await fetch("search/plugins")
        var names = Set<String>()
        return list.filter { SearchPlugin.validID($0.id) && names.insert($0.id).inserted }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    package func changePlugin(_ action: PluginCommand) async throws {
        switch action {
        case .enable(let id, let enabled):
            guard SearchPlugin.validID(id) else { throw SearchFailure.unavailable }
            try await post("search/enablePlugin", fields: [("names", id), ("enable", String(enabled))])
        case .install(let raw):
            guard let url = SearchPlugin.installURL(raw) else { throw SearchFailure.plugin }
            try await post("search/installPlugin", fields: [("sources", url.absoluteString)])
        case .remove(let id):
            guard SearchPlugin.validID(id) else { throw SearchFailure.unavailable }
            try await post("search/uninstallPlugin", fields: [("names", id)])
        case .update:
            try await post("search/updatePlugins", fields: [])
        }
    }

    package func startSearch(_ pattern: String, plugins: Set<String>, category: String) async throws -> Int {
        let pattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty, !plugins.isEmpty, plugins.allSatisfy(SearchPlugin.validID),
              !category.isEmpty else { throw SearchFailure.unavailable }
        struct Job: Decodable { let id: Int }
        do {
            let result = try await send(form("search/start", fields: [
                ("pattern", pattern), ("plugins", plugins.sorted().joined(separator: "|")), ("category", category)
            ]))
            guard let id = (try? JSONDecoder().decode(Job.self, from: result))?.id, id > 0 else {
                throw ClientError.response
            }
            return id
        } catch ClientError.http(409) { throw SearchFailure.failed }
    }

    package func searchPage(id: Int, offset: Int) async throws -> SearchPage {
        guard id > 0, offset >= 0 else { throw SearchFailure.expired }
        do {
            let page: SearchPage = try await fetch("search/results", .init(name: "id", value: String(id)),
                .init(name: "offset", value: String(offset)), .init(name: "limit", value: "300"))
            guard ["Running", "Stopped"].contains(page.status), page.total >= offset,
                  page.results.count <= page.total - offset, !page.results.isEmpty || page.total == offset
            else { throw ClientError.response }
            return page
        } catch ClientError.http(404) { throw SearchFailure.expired }
    }

    package func stopSearch(id: Int) async throws {
        guard id > 0 else { throw SearchFailure.expired }
        try await post("search/stop", fields: [("id", String(id))])
    }

    package func deleteSearch(id: Int) async throws {
        guard id > 0 else { throw SearchFailure.expired }
        try await post("search/delete", fields: [("id", String(id))])
    }
}
