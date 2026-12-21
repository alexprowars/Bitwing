import Foundation

package enum Authentication: Codable, Equatable, Sendable {
    case apiKey(String)
    case standard(username: String, password: String)
    case basic(username: String, password: String)
    case anonymous
}

package struct Connection: Codable, Identifiable, Equatable, Sendable {
    // Missing on older profiles. Even a remote profile at 127.0.0.1 belongs to the user.
    package enum Backend: String, Codable, Sendable { case qbittorrentNox }
    package let backend: Backend?
    package var isLocal: Bool { backend != nil }
    package let id: UUID
    package let name: String
    package let base: URL
    package let authentication: Authentication
    package let headers: [String: String]
    package let autoConnect: Bool

    package var title: String { name.isEmpty ? (isLocal ? L("Этот Mac") : base.host ?? base.absoluteString) : name }
    package var location: String { isLocal ? L("Этот Mac") + " · qbittorrent-nox" : base.absoluteString }
    package var usesLogin: Bool {
        if case .standard = authentication { return true }
        return false
    }

    package static func address(_ input: String, allowHTTP: Bool = false) throws -> URL {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: raw), let scheme = parts.scheme?.lowercased(),
              scheme == "https" || (scheme == "http" && allowHTTP),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, !parts.path.contains("\\"),
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              parts.port.map({ (1...65535).contains($0) }) ?? true
        else { throw ClientError.address }
        parts.scheme = scheme
        parts.host = host.lowercased()
        while parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath.removeLast() }
        guard let url = parts.url else { throw ClientError.address }
        return url
    }

    package static func address(host: String, port: String, path: String, https: Bool) throws -> URL {
        var host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = port.trimmingCharacters(in: .whitespaces)
        let path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, !host.contains(where: { "/?#@\\%".contains($0) || $0.isWhitespace }),
              !path.contains(where: { "?#".contains($0) }) else { throw ClientError.address }
        if host.contains(":"), !host.hasPrefix("[") {
            guard host.filter({ $0 == ":" }).count > 1 else { throw ClientError.address }
            host = "[\(host)]"
        }
        let scheme = https ? "https" : "http"
        guard var parts = URLComponents(string: "\(scheme)://\(host)"), parts.port == nil,
              parts.host?.isEmpty == false else { throw ClientError.address }
        if !port.isEmpty {
            guard port.allSatisfy(\.isNumber), let number = Int(port), (1...65535).contains(number)
            else { throw ClientError.port }
            parts.port = number
        }
        parts.path = path.hasPrefix("/") || path.isEmpty ? path : "/" + path
        guard let value = parts.string else { throw ClientError.address }
        return try address(value, allowHTTP: !https)
    }

    package init(address: String, key: String) throws {
        try self.init(base: Self.address(address), authentication: .apiKey(key))
    }

    // Only the engine manager knows the actual port. It changes on every launch.
    private static let loopback = URL(string: "http://127.0.0.1")!

    package static func local(name: String, autoConnect: Bool) throws -> Connection {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        var rng = SystemRandomNumberGenerator()
        let key = "qbt_" + String((0..<28).map { _ in alphabet.randomElement(using: &rng)! })
        return try Connection(name: name, base: loopback, authentication: .apiKey(key),
                              autoConnect: autoConnect, allowHTTP: true, backend: .qbittorrentNox)
    }

    package func renamed(_ name: String, autoConnect: Bool) throws -> Connection {
        try Connection(id: id, name: name, base: base, authentication: authentication, headers: headers,
                       autoConnect: autoConnect, allowHTTP: base.scheme == "http", backend: backend)
    }

    package init(id: UUID = UUID(), name: String = "", base: URL, authentication: Authentication,
                 headers: [String: String] = [:], autoConnect: Bool = true, allowHTTP: Bool = false,
                 backend: Backend? = nil) throws {
        if backend != nil {
            guard base == Self.loopback, headers.isEmpty, case .apiKey = authentication else { throw ClientError.address }
        }
        self.backend = backend
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.base = try Self.address(base.absoluteString, allowHTTP: allowHTTP)
        self.autoConnect = autoConnect
        switch authentication {
        case .apiKey(let key):
            let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard token.count == 32, token.hasPrefix("qbt_"),
                  token.dropFirst(4).allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
            else { throw ClientError.key }
            self.authentication = .apiKey(token)
        case .basic(let username, let password), .standard(let username, let password):
            guard !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !password.isEmpty else { throw ClientError.credentials }
            if case .basic = authentication, username.contains(":") { throw ClientError.credentials }
            self.authentication = authentication
        case .anonymous: self.authentication = .anonymous
        }
        // Never allow a proxy header to change the origin, authentication, cookies or HTTP framing.
        var reserved: Set<String> = ["host", "authorization", "cookie", "content-type", "content-length",
            "transfer-encoding", "connection", "upgrade", "origin", "referer", "proxy-authorization", "expect"]
        for (name, value) in headers {
            guard !name.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "!#$%&'*+-.^_|~".contains($0)) }),
                  !value.isEmpty, value.utf8.allSatisfy({ $0 >= 32 && $0 != 127 }),
                  reserved.insert(name.lowercased()).inserted else { throw ClientError.header }
        }
        self.headers = headers
    }
}

// One Keychain record binds each endpoint to its own secrets and makes profile edits atomic.
package struct ServerBook: Codable, Sendable {
    package private(set) var profiles: [Connection] = []
    package private(set) var selectedID: UUID?
    package var selected: Connection? { profiles.first { $0.id == selectedID } }
    package var startup: Connection? { selected?.autoConnect == true ? selected : nil }

    package init() {}

    package static func decode(_ data: Data) throws -> ServerBook {
        struct Legacy: Decodable { let address, key: String }
        let decoder = JSONDecoder()
        if let legacy = try? decoder.decode(Legacy.self, from: data) {
            var book = ServerBook()
            book.save(try Connection(address: legacy.address, key: legacy.key), select: true)
            return book
        }
        let saved = try decoder.decode(Self.self, from: data)
        var book = ServerBook()
        for server in saved.profiles {
            guard !book.profiles.contains(where: { $0.id == server.id }) else { throw ClientError.response }
            let checked = try Connection(id: server.id, name: server.name, base: server.base,
                                         authentication: server.authentication, headers: server.headers,
                                         autoConnect: server.autoConnect, allowHTTP: server.base.scheme == "http",
                                         backend: server.backend)
            book.save(checked, select: server.id == saved.selectedID)
        }
        return book
    }

    package func displayName(_ profile: Connection) -> String {
        let matches = profiles.filter { $0.title == profile.title }
        guard matches.count > 1, let index = matches.firstIndex(where: { $0.id == profile.id }) else {
            return profile.title
        }
        let host = profile.base.host ?? ""
        let suffix = matches.count(where: { $0.base.host == host }) == 1 && !host.isEmpty ? host : String(index + 1)
        return profile.title + " · " + suffix
    }

    package mutating func save(_ profile: Connection, select: Bool) {
        if let i = profiles.firstIndex(where: { $0.id == profile.id }) { profiles[i] = profile }
        else { profiles.append(profile) }
        if select { selectedID = profile.id }
    }

    package mutating func remove(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
    }
}
