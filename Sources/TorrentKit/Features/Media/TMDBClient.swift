import Foundation

package enum MediaKind: String, CaseIterable, Sendable {
    case movie, tv
    package var label: String { self == .movie ? L("Фильм") : L("Сериал") }
}

package struct TMDBTitle: Identifiable, Hashable, Sendable {
    package let id: Int
    package let kind: MediaKind
    package let title: String
    let original: String
    let originalLanguage: String?
    let metadataLanguage: String
    package let year: Int?
    package let overview: String

    // Compare against the language requested for this result, which may differ from the interface.
    var originalForNaming: String? {
        guard let originalLanguage, let source = Locale.Language(identifier: originalLanguage).languageCode,
              let target = Locale.Language(identifier: metadataLanguage).languageCode,
              source != target, !["xx", "und"].contains(source.identifier),
              !original.isEmpty, title.caseInsensitiveCompare(original) != .orderedSame,
              !title.lowercased().hasSuffix("(\(original.lowercased()))") else { return nil }
        return original
    }

    package var displayName: String {
        title + (originalForNaming.map { " (\($0))" } ?? "") + (year.map { " (\($0))" } ?? "")
    }
}

package struct TMDBSeasonInfo: Decodable, Identifiable, Sendable {
    package let id, seasonNumber, episodeCount: Int
    package let name: String
}

package struct TMDBSeason: Decodable, Identifiable, Sendable {
    package struct Episode: Decodable, Identifiable, Sendable {
        package let id, episodeNumber: Int
        package let name: String
    }
    package let id, seasonNumber: Int
    package let episodes: [Episode]
}

package enum TMDBError: LocalizedError {
    case token, response, limit, missing, connection

    package var errorDescription: String? {
        switch self {
        case .token: L("TMDB отклонил токен. Проверьте токен доступа в настройках.")
        case .response: L("Не удалось прочитать ответ TMDB.")
        case .limit: L("Слишком много запросов к TMDB. Повторите позже.")
        case .missing: L("Запись не найдена в TMDB.")
        case .connection: L("Нет связи с TMDB. Проверьте подключение и повторите поиск.")
        }
    }
}

/// Never share server cookies, headers, redirects or response caches with TMDB.
package struct TMDBClient: Sendable {
    private let token: String
    private let session: URLSession
    private let language: String
    private static let redirectGuard = NoRedirect()

    package init(token: String, language: String) {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 25
        self.init(token: token, language: language, session: URLSession(configuration: config))
    }

    init(token: String, language: String, session: URLSession) {
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.language = language
        self.session = session
    }

    private func get<T: Decodable>(_ path: String, _ query: [URLQueryItem] = []) async throws -> T {
        guard !token.isEmpty, token.utf8.count <= 4096,
              token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw TMDBError.token }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "api.themoviedb.org"
        url.path = "/3/" + path
        url.queryItems = query + [.init(name: "language", value: language)]
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let endpoint = url.url else { throw TMDBError.response }
        var request = URLRequest(url: endpoint)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        try Task.checkCancellation()
        let response: (Data, URLResponse)
        do { response = try await session.data(for: request, delegate: Self.redirectGuard) }
        catch {
            try Task.checkCancellation()
            throw TMDBError.connection
        }
        try Task.checkCancellation()
        switch (response.1 as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 401, 403: throw TMDBError.token
        case 404: throw TMDBError.missing
        case 429: throw TMDBError.limit
        default: throw TMDBError.response
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(T.self, from: response.0) }
        catch { throw TMDBError.response }
    }

    package func verify() async throws {
        struct Auth: Decodable { let success: Bool }
        let auth: Auth = try await get("authentication")
        guard auth.success else { throw TMDBError.token }
    }

    private struct Result: Decodable {
        let id: Int
        let title, originalTitle, name, originalName, originalLanguage, releaseDate, firstAirDate, overview: String?

        func value(_ kind: MediaKind, language: String) -> TMDBTitle? {
            guard id > 0, let text = (title ?? name)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return nil }
            let year = (releaseDate ?? firstAirDate).flatMap { Int($0.prefix(4)) }
            let original = (originalTitle ?? originalName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return TMDBTitle(id: id, kind: kind, title: text, original: original,
                             originalLanguage: originalLanguage, metadataLanguage: language,
                             year: year, overview: overview ?? "")
        }
    }

    /// The release year is a ranking hint. A TV season may have aired years after the premiere.
    package func search(_ query: String, kind: MediaKind, year: Int? = nil) async throws -> [TMDBTitle] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        if text.hasPrefix("#"), let id = Int(text.dropFirst()), id > 0 {
            let item: Result = try await get("\(kind.rawValue)/\(id)")
            guard item.id == id, let value = item.value(kind, language: language) else { throw TMDBError.response }
            return [value]
        }
        struct Page: Decodable { let results: [Result] }
        let page: Page = try await get("search/" + kind.rawValue, [.init(name: "query", value: text)])
        var seen = Set<Int>()
        let titles = page.results.compactMap { $0.value(kind, language: language) }.filter { seen.insert($0.id).inserted }
        guard let year, kind == .movie else { return titles }
        return titles.filter { $0.year == year } + titles.filter { $0.year != year }
    }

    package func seasons(_ show: Int) async throws -> [TMDBSeasonInfo] {
        struct Details: Decodable { let id: Int; let seasons: [TMDBSeasonInfo] }
        let data: Details = try await get("tv/\(show)")
        guard data.id == show, data.seasons.allSatisfy({ $0.id > 0 && $0.seasonNumber >= 0 }),
              Set(data.seasons.map(\.seasonNumber)).count == data.seasons.count else { throw TMDBError.response }
        return data.seasons.sorted { $0.seasonNumber < $1.seasonNumber }
    }

    package func season(_ info: TMDBSeasonInfo, show: Int) async throws -> TMDBSeason {
        let data: TMDBSeason = try await get("tv/\(show)/season/\(info.seasonNumber)")
        guard data.seasonNumber == info.seasonNumber, data.id == info.id,
              data.episodes.allSatisfy({ $0.id > 0 && $0.episodeNumber >= 0 }),
              Set(data.episodes.map(\.episodeNumber)).count == data.episodes.count else { throw TMDBError.response }
        return data
    }
}
