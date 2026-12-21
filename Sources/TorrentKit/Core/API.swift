import Foundation

package enum ClientError: LocalizedError, Equatable, Sendable {
    case address, key, unauthorized, redirect, response, version, selection, invalidSource
    case port, credentials, header, files, fileConflict
    case metadata, expired, emptySelection, addRejected
    case http(Int)
    package var errorDescription: String? {
        switch self {
        case .address: L("Проверьте хост и путь. В адресе не должно быть логина, пароля или параметров.")
        case .port: L("Введите порт от 1 до 65535.")
        case .credentials: L("Проверьте логин и пароль.")
        case .header: L("Проверьте HTTP-заголовки. Нужны уникальные имена и значения. Служебные заголовки менять нельзя.")
        case .files: L("Выберите файлы одной раздачи.")
        case .fileConflict: L("Файл недоступен. Дождитесь метаданных или обновите содержимое раздачи.")
        case .key: L("Проверьте API-ключ qBittorrent. Он должен начинаться с qbt_ и содержать 32 символа.")
        case .unauthorized: L("Нет доступа. Проверьте способ входа, данные для подключения и настройки прокси.")
        case .redirect: L("Сервер перенаправил запрос. Укажите конечный адрес сервиса.")
        case .response: L("Неожиданный ответ. Проверьте, что по этому адресу доступен API qBittorrent.")
        case .version: L("Для подключения по ключу требуется qBittorrent 5.2 или новее.")
        case .selection: L("Выберите раздачи в списке.")
        case .invalidSource: L("Выберите файл .torrent или вставьте одну magnet-ссылку.")
        case .metadata: L("Не удалось прочитать список файлов. Проверьте источник и версию qBittorrent.")
        case .expired: L("Сервер отклонил параметры. Обновите список файлов и проверьте выбор.")
        case .emptySelection: L("Выберите хотя бы один файл.")
        case .addRejected: L("Сервер не добавил раздачу. Возможно, она уже есть в списке.")
        case .http(409): L("Сервер отклонил действие. Проверьте, не добавлена ли уже раздача.")
        case .http(404): L("Адрес API или раздача не найдены.")
        case .http(413): L("Размер торрент-файла превышает ограничение сервера.")
        case .http(let code): L("Сервер вернул ошибку HTTP %@.", code)
        }
    }

    package var retryable: Bool {
        if case .http(let status) = self { return status >= 500 || status == 408 }
        return false
    }
}

package enum Action: Equatable, Sendable {
    case start, stop, recheck, reannounce, remove(files: Bool)
    var path: String {
        switch self {
        case .start: "start"
        case .stop: "stop"
        case .recheck: "recheck"
        case .reannounce: "reannounce"
        case .remove: "delete"
        }
    }
}

package enum Source: Sendable {
    case magnet(String)
    case file(Data)
    case web(String)
    case plugin(url: String, name: String)
}

package struct ServerVersion: Sendable {
    package let app: String
    package let api: String
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

package struct API: Sendable {
    private let connection: Connection
    package var isLocal: Bool { connection.isLocal }
    package typealias LocalPort = @Sendable (Connection) async throws -> UInt16
    private let localPort: LocalPort?
    let session: URLSession
    private let cookies: HTTPCookieStorage?
    private static let redirectGuard = NoRedirect()

    package init(_ connection: Connection, session: URLSession? = nil, localPort: LocalPort? = nil) {
        self.connection = connection
        self.localPort = localPort
        cookies = connection.usesLogin ? URLSessionConfiguration.ephemeral.httpCookieStorage : nil
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCache = nil
            config.urlCredentialStorage = nil
            if connection.isLocal { config.connectionProxyDictionary = [:] }
            config.timeoutIntervalForRequest = 12
            config.timeoutIntervalForResource = 35
            self.session = URLSession(configuration: config)
        }
    }

    package func isBound(to server: Connection) -> Bool {
        connection.id == server.id && connection.base == server.base && connection.backend == server.backend &&
            connection.authentication == server.authentication && connection.headers == server.headers
    }

    func request(_ endpoint: String, query: [URLQueryItem] = []) -> URLRequest {
        var url = connection.base.appending(path: "api/v2").appending(path: endpoint)
        if !query.isEmpty {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            components.queryItems = query
            // Some proxies parse the query as form data and substitute spaces for literal plus signs.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            url = components.url!
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        for (field, value) in connection.headers { request.setValue(value, forHTTPHeaderField: field) }
        request.setValue(connection.base.absoluteString + "/", forHTTPHeaderField: "Referer")
        switch connection.authentication {
        case .apiKey(let key): request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        case .basic(let username, let password):
            let token = Data("\(username):\(password)".utf8).base64EncodedString()
            request.setValue("Basic " + token, forHTTPHeaderField: "Authorization")
        case .standard:
            // Isolate login cookies by profile, including when profiles share a proxy host.
            request.httpShouldHandleCookies = false
            if let stored = cookies?.cookies(for: url), !stored.isEmpty {
                for (field, value) in HTTPCookie.requestHeaderFields(with: stored) {
                    request.setValue(value, forHTTPHeaderField: field)
                }
            }
        case .anonymous: break
        }
        return request
    }

    // All clients (including search, the add sheet and All Servers) resolve the
    // managed endpoint on demand. Never send a token to a stale port after a restart.
    func routed(_ request: URLRequest) async throws -> URLRequest {
        guard connection.isLocal else { return request }
        guard let localPort, let url = request.url,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "http", parts.host == "127.0.0.1" else { throw ClientError.address }
        let port = try await localPort(connection)
        try Task.checkCancellation()
        guard port > 0 else { throw ClientError.port }
        parts.port = Int(port)
        var result = request
        result.url = parts.url
        result.setValue("http://127.0.0.1:\(port)/", forHTTPHeaderField: "Referer")
        return result
    }

    func send(_ request: URLRequest) async throws -> Data {
        let request = try await routed(request)
        let (data, response) = try await session.data(for: request, delegate: Self.redirectGuard)
        guard let http = response as? HTTPURLResponse else { throw ClientError.response }
        switch http.statusCode {
        case 200...299: break
        case 300...399: throw ClientError.redirect
        case 401, 403: throw ClientError.unauthorized
        default: throw ClientError.http(http.statusCode)
        }
        let prefix = String(decoding: data.prefix(100), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if prefix == "Fails." { throw ClientError.unauthorized }
        guard http.mimeType != "text/html", !prefix.hasPrefix("<")
        else { throw ClientError.response }
        if let cookies, let url = request.url, let value = http.value(forHTTPHeaderField: "Set-Cookie") {
            let received = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": value], for: url)
            cookies.setCookies(received, for: url, mainDocumentURL: connection.base)
        }
        return data
    }

    func fetch<T: Decodable>(_ path: String, _ query: URLQueryItem...) async throws -> T {
        let body = try await send(request(path, query: query))
        do { return try JSONDecoder().decode(T.self, from: body) }
        catch { throw ClientError.response }
    }

    func form(_ path: String, fields: [(String, String)]) throws -> URLRequest {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var command = request(path)
        command.httpMethod = "POST"
        command.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let form = try fields.map { name, value -> String in
            guard let encoded = value.addingPercentEncoding(withAllowedCharacters: safe) else { throw ClientError.response }
            return name + "=" + encoded
        }.joined(separator: "&")
        command.httpBody = Data(form.utf8)
        return command
    }

    func post(_ path: String, fields: [(String, String)]) async throws {
        let response = try await send(form(path, fields: fields))
        let result = String(decoding: response, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.isEmpty || result == "Ok." else { throw ClientError.response }
    }

    package func version() async throws -> ServerVersion {
        if case .standard(let username, let password) = connection.authentication {
            try await post("auth/login", fields: [("username", username), ("password", password)])
        }
        let app = String(decoding: try await send(request("app/version")), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let api = String(decoding: try await send(request("app/webapiVersion")), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard app.hasPrefix("v"), app.count < 64, api.first?.isNumber == true, api.count < 32
        else { throw ClientError.response }
        if case .apiKey = connection.authentication, api.compare("2.14.1", options: .numeric) == .orderedAscending {
            throw ClientError.version
        }
        return ServerVersion(app: app, api: api)
    }

    package func preferences() async throws -> ServerPreferences {
        let response: ServerPreferences = try await fetch("app/preferences")
        return isLocal ? response.excludingManagedSettings() : response
    }

    package func freeSpace(at path: String) async throws -> Int64 {
        guard !path.isEmpty else { throw ClientError.response }
        let data = try await send(request("app/getFreeSpaceAtPath", query: [.init(name: "path", value: path)]))
        let string = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let bytes = Int64(string), bytes >= 0 else { throw ClientError.response }
        return bytes
    }

    package func networkInterfaces() async throws -> [NetworkInterface] {
        try await fetch("app/networkInterfaceList")
    }

    package func interfaceAddresses(_ interface: String) async throws -> [String] {
        try await fetch("app/networkInterfaceAddressList", .init(name: "iface", value: interface))
    }

    package func apply(_ draft: PreferenceDraft) async throws -> ServerPreferences {
        let changes = try draft.patch()
        if isLocal, !ServerPreferences.managedKeys.isDisjoint(with: changes.keys) { throw ClientError.address }
        let current = try await preferences()
        guard !changes.isEmpty else { return current }
        let conflicts = try draft.conflicts(with: current)
        guard conflicts.isEmpty else { throw PreferenceSaveError.conflict(conflicts) }

        let json = String(decoding: try JSONEncoder().encode(changes), as: UTF8.self)
        try Task.checkCancellation()
        do {
            try await post("app/setPreferences", fields: [("json", json)])
        } catch is URLError {
            // A change to the Web UI listener can disconnect this client during the POST.
            throw PreferenceSaveError.unverified
        }
        // qBittorrent can accept a request while ignoring individual fields.
        guard let actual = try? await preferences() else { throw PreferenceSaveError.unverified }
        let missing = try draft.unconfirmed(in: actual)
        guard missing.isEmpty else { throw PreferenceSaveError.different(missing, actual) }
        return actual
    }

    package func sync(rid: Int) async throws -> Changes {
        let changes: Changes = try await fetch("sync/maindata", .init(name: "rid", value: String(rid)))
        guard rid != 0 || changes.full_update == true else { throw ClientError.response }
        return changes
    }

    package func exportTorrent(_ hash: String) async throws -> Data {
        guard Self.validHash(hash) else { throw ClientError.selection }
        do {
            let data = try await send(request("torrents/export", query: [.init(name: "hash", value: hash)]))
            // A .torrent is a binary bencoded dictionary. Reject proxy messages or empty success responses.
            guard data.first == 0x64, data.last == 0x65, data.range(of: Data("4:infod".utf8)) != nil
            else { throw TransferFailure.exportUnavailable }
            return data
        } catch ClientError.http(409) { throw TransferFailure.exportUnavailable }
    }

    package func files(_ hash: String) async throws -> [ContentFile] {
        try await fetch("torrents/files", .init(name: "hash", value: hash))
    }

    package func trackers(_ hash: String) async throws -> [Tracker] {
        try await fetch("torrents/trackers", .init(name: "hash", value: hash))
    }

    package func properties(_ hash: String) async throws -> Properties {
        try await fetch("torrents/properties", .init(name: "hash", value: hash))
    }

    package func pieceStates(_ hash: String) async throws -> [Int] {
        try await fetch("torrents/pieceStates", .init(name: "hash", value: hash))
    }

    package func webSeeds(_ hash: String) async throws -> [WebSeed] {
        try await fetch("torrents/webseeds", .init(name: "hash", value: hash))
    }

    package func peers(_ hash: String) async throws -> [Peer] {
        // rid=0 requests a complete snapshot, including the static fields of every peer.
        let result: PeerSnapshot = try await fetch("sync/torrentPeers", .init(name: "hash", value: hash),
                                                   .init(name: "rid", value: "0"))
        return (result.peers ?? [:]).map { Peer(id: $0.key, info: $0.value) }
    }

    static func validHash(_ id: String) -> Bool {
        [40, 64].contains(id.count) && id.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    package func setPriority(_ priority: FilePriority, hash: String, indices: Set<Int>) async throws {
        guard Self.validHash(hash), !indices.isEmpty, indices.allSatisfy({ (0...Int(Int32.max)).contains($0) })
        else { throw ClientError.files }
        do {
            try await post("torrents/filePrio", fields: [
                ("hash", hash), ("id", indices.sorted().map(String.init).joined(separator: "|")),
                ("priority", String(priority.rawValue))
            ])
        } catch ClientError.http(409) { throw ClientError.fileConflict }
    }

    // Only explicit hashes are accepted. qBittorrent also accepts "all", which this UI never sends.
    package func perform(_ action: Action, ids: Set<String>) async throws {
        guard !ids.isEmpty, ids.allSatisfy(Self.validHash) else { throw ClientError.selection }
        var fields = [("hashes", ids.sorted().joined(separator: "|"))]
        if case .remove(let files) = action { fields.append(("deleteFiles", String(files))) }
        try await post("torrents/" + action.path, fields: fields)
    }

    func multipart(_ endpoint: String, fields: [(String, String)] = [], file: Data? = nil) -> URLRequest {
        let boundary = "Torrent-" + UUID().uuidString
        var command = request(endpoint)
        command.httpMethod = "POST"
        command.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        for (key, value) in fields {
            body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n".utf8)
        }
        if let file {
            let rules = endpoint == "rss/importRules"
            let name = rules ? "rules" : "torrents"
            let filename = rules ? "rss-rules.json" : "upload.torrent"
            let type = rules ? "application/json" : "application/x-bittorrent"
            body.append(contentsOf: "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\nContent-Type: \(type)\r\n\r\n".utf8)
            body.append(file)
            body.append(contentsOf: "\r\n".utf8)
        }
        body.append(contentsOf: "--\(boundary)--\r\n".utf8)
        command.httpBody = body
        return command
    }

    // A magnet returns only hashes (HTTP 202) until peers supply the file list.
    package func preview(_ source: Source) async throws -> TorrentDraft? {
        do {
            switch source {
            case .file(let data):
                guard !data.isEmpty else { throw ClientError.invalidSource }
                let result = try await send(multipart("torrents/parseMetadata", file: data))
                let list = try JSONDecoder().decode([Metadata].self, from: result)
                guard list.count == 1 else { throw ClientError.metadata }
                return try TorrentDraft(metadata: list[0], magnet: nil)
            case .web(let url):
                guard SearchLink.web(url) != nil else { throw ClientError.invalidSource }
                let response = try await send(form("torrents/fetchMetadata", fields: [("source", url)]))
                let item = try JSONDecoder().decode(Metadata.self, from: response)
                guard item.info != nil else { return nil }
                return try TorrentDraft(metadata: item, magnet: nil)
            case .plugin(let url, let name):
                guard SearchLink.web(url) != nil, SearchPlugin.validID(name) else { throw ClientError.invalidSource }
                // Pass the plugin URL unchanged to form(), including any existing escapes.
                let result = try await send(form("torrents/fetchMetadata", fields: [
                    ("source", url), ("downloader", name)
                ]))
                let item = try JSONDecoder().decode(Metadata.self, from: result)
                guard item.info != nil else { return nil }
                return try TorrentDraft(metadata: item, magnet: nil)
            case .magnet(let link):
                let value = try Source.validatedMagnet(link)
                let result = try await send(form("torrents/fetchMetadata", fields: [("source", value)]))
                let item = try JSONDecoder().decode(Metadata.self, from: result)
                guard item.info != nil else { return nil }
                return try TorrentDraft(metadata: item, magnet: value)
            }
        } catch is DecodingError { throw ClientError.metadata }
        catch ClientError.http(415) { throw ClientError.metadata }
    }

    @discardableResult
    package func add(_ draft: TorrentDraft, options: DownloadOptions) async throws -> String? {
        guard draft.selectedCount > 0 else { throw ClientError.emptySelection }
        do {
            return try await submit(options, fields: [("urls", draft.source), ("filePriorities", draft.priorities)])
        } catch ClientError.http(400) { throw ClientError.expired }
    }

    package func add(_ source: Source, options: DownloadOptions) async throws {
        switch source {
        case .plugin, .web: throw ClientError.metadata
        case .magnet(let link): try await submit(options, fields: [("urls", Source.validatedMagnet(link))])
        case .file(let data):
            guard !data.isEmpty else { throw ClientError.invalidSource }
            try await submit(options, fields: [], file: data)
        }
    }

    @discardableResult
    private func submit(_ options: DownloadOptions, fields: [(String, String)], file: Data? = nil) async throws -> String? {
        let parameters = fields + (try options.parameters())
        let result = try await send(multipart("torrents/add", fields: parameters, file: file))
        struct Outcome: Decodable {
            let success_count, pending_count: Int
            let failure_count: Int?
            let added_torrent_ids: [String]?
        }
        if let outcome = try? JSONDecoder().decode(Outcome.self, from: result) {
            guard outcome.success_count > 0 || outcome.pending_count > 0 else { throw ClientError.addRejected }
            guard outcome.success_count == 1, outcome.pending_count == 0, (outcome.failure_count ?? 0) == 0,
                  let ids = outcome.added_torrent_ids, ids.count == 1, Self.validHash(ids[0]) else { return nil }
            return ids[0].lowercased()
        }
        guard String(decoding: result, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "Ok."
        else { throw ClientError.response }
        return nil
    }
}
