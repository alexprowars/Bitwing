import Foundation

package enum LoginMode: String, CaseIterable, Sendable {
    case key = "Ключ API"
    case standard = "Стандартный вход"
    case basic = "Basic Auth"
    case anonymous = "Без пароля"
}

package struct HeaderDraft: Identifiable, Equatable, Sendable {
    package let id = UUID()
    package var name: String
    package var value: String
    package init(name: String = "", value: String = "") {
        self.name = name
        self.value = value
    }
}

package struct ServerDraft: Equatable, Sendable {
    private let original: Connection?
    package let id: UUID
    package var name = ""
    package var host = ""
    package var port = ""
    package var path = ""
    package var https = true
    package var mode = LoginMode.key
    package var username = ""
    package var secret = ""
    package var autoConnect = true
    package var headers: [HeaderDraft] = []

    package init(_ server: Connection? = nil) {
        original = server
        id = server?.id ?? UUID()
        guard let server else { return }
        name = server.name
        setAddress(server.base)
        autoConnect = server.autoConnect
        headers = server.headers.keys.sorted().map { HeaderDraft(name: $0) }
        switch server.authentication {
        case .anonymous: mode = .anonymous
        case .apiKey: mode = .key
        case .basic(let user, _): mode = .basic; username = user
        case .standard(let user, _): mode = .standard; username = user
        }
    }

    private mutating func setAddress(_ url: URL) {
        host = url.host ?? ""
        port = url.port.map(String.init) ?? ""
        path = url.path
        https = url.scheme == "https"
    }

    package mutating func parsePastedAddress() {
        guard host.contains("://"), let base = try? Connection.address(host, allowHTTP: true) else { return }
        setAddress(base)
    }

    package var needsUsername: Bool { mode == .standard || mode == .basic }
    package var editing: Bool { original != nil }
    package var isLocal: Bool { original?.isLocal == true }
    private func endpoint() throws -> URL {
        try Connection.address(host: host, port: port, path: path, https: https)
    }

    private var matchingProfile: Connection? {
        guard let original, original.base == (try? endpoint()) else { return nil }
        return original
    }

    private var savedSecret: String? {
        guard let original = matchingProfile else { return nil }
        switch (mode, original.authentication) {
        case (.key, .apiKey(let key)): return key
        case (.standard, .standard(let user, let password)), (.basic, .basic(let user, let password)):
            return user == username ? password : nil
        default: return nil
        }
    }

    package var hasSavedSecret: Bool { savedSecret != nil }
    package func hasSavedHeader(_ name: String) -> Bool { matchingProfile?.headers[name] != nil }
    package var ready: Bool {
        !host.isEmpty && (!needsUsername || !username.isEmpty) &&
            (mode == .anonymous || !secret.isEmpty || hasSavedSecret)
    }

    package func connection() throws -> Connection {
        if let original, original.isLocal { return try original.renamed(name, autoConnect: autoConnect) }
        let base = try endpoint()
        let value = secret.isEmpty ? (savedSecret ?? "") : secret
        let auth: Authentication = switch mode {
        case .key: .apiKey(value)
        case .standard: .standard(username: username, password: value)
        case .basic: .basic(username: username, password: value)
        case .anonymous: .anonymous
        }
        var fields: [String: String] = [:]
        for field in headers {
            let name = field.name.trimmingCharacters(in: .whitespaces)
            guard fields[name] == nil else { throw ClientError.header }
            fields[name] = field.value.isEmpty ? (matchingProfile?.headers[name] ?? "") : field.value
        }
        return try Connection(id: id, name: name, base: base, authentication: auth, headers: fields,
                              autoConnect: autoConnect, allowHTTP: !https)
    }
}
