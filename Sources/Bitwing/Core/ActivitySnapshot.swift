import Foundation

// Compiled into Bitwing and its WidgetKit extension. Never export profiles, hashes or names.
struct ActivitySnapshot: Codable, Equatable, Sendable {
    let date: Date
    let servers, downloads, uploads: Int
    let down, up: Int64
    let free: Int64?
    let language: String

    static var file: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "BitwingAppGroup") as? String,
              !group.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appending(path: "BitwingStatus.json")
    }

    static func read() -> Self? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func write() throws {
        if let file = Self.file { try JSONEncoder().encode(self).write(to: file, options: .atomic) }
    }
}
