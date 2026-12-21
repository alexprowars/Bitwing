import Foundation

/// qBittorrent uses 0 for the watched folder, 1 for the default path, or a server path.
package struct WatchedFolder: Identifiable, Equatable, Sendable {
    package enum Destination: CaseIterable, Sendable { case same, standard, custom }
    package let id = UUID()
    package var source = ""
    package var destination = Destination.standard
    package var path = ""

    package init() {}

    enum Target: Codable, Equatable {
        case same, standard, custom(String)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let path = try? container.decode(String.self) { self = .custom(path) }
            else {
                switch try container.decode(Int.self) {
                case 0: self = .same
                case 1: self = .standard
                default: throw ClientError.response
                }
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .same: try container.encode(0)
            case .standard: try container.encode(1)
            case .custom(let path): try container.encode(path)
            }
        }
    }

    init(source: String, target: Target) {
        self.source = source
        switch target {
        case .same: destination = .same
        case .standard: destination = .standard
        case .custom(let value): destination = .custom; path = value
        }
    }

    var target: Target {
        switch destination {
        case .same: .same
        case .standard: .standard
        case .custom: .custom(path)
        }
    }
}

enum PreferenceValue: Codable, Equatable, Sendable {
    case bool(Bool), integer(Int), decimal(Double), string(String)
    case folders([String: WatchedFolder.Target])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let value = try? c.decode(Bool.self) { self = .bool(value) }
        else if let value = try? c.decode(Int.self) { self = .integer(value) }
        else if let value = try? c.decode(Double.self) { self = .decimal(value) }
        else if let value = try? c.decode(String.self) { self = .string(value) }
        else { self = .folders(try c.decode([String: WatchedFolder.Target].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .bool(let v): try c.encode(v)
        case .integer(let v): try c.encode(v)
        case .decimal(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .folders(let v): try c.encode(v)
        }
    }

    var text: String {
        switch self {
        case .bool(let v): String(v)
        case .integer(let v): String(v)
        case .decimal(let v): String(v)
        case .string(let v): v
        case .folders: ""
        }
    }
}

package struct ServerPreferences: Decodable, Sendable {
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    let values: [String: PreferenceValue]

    static let managedKeys = Set(PreferencePage.webUI.groups.flatMap(\.fields).map(\.id))
    private init(values: [String: PreferenceValue]) { self.values = values }

    func excludingManagedSettings() -> Self {
        Self(values: values.filter { !Self.managedKeys.contains($0.key) })
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        var snapshot = [String: PreferenceValue]()
        for field in PreferenceField.byKey.values {
            let key = Key(stringValue: field.id)
            // The API also returns secrets in plaintext. Never read a saved password or API key.
            if case .password = field.control {
                if container.contains(key) { snapshot[field.id] = .string("") }
                continue
            }
            guard let value = try? container.decode(PreferenceValue.self, forKey: key),
                  field.accepts(value) else { continue }
            if case .clock = field.control {
                guard case .integer(let hour) = value, (0...23).contains(hour),
                      let minute = try? container.decode(Int.self, forKey: Key(stringValue: field.minutesKey)),
                      (0...59).contains(minute) else { continue }
                snapshot[field.minutesKey] = .integer(minute)
            }
            snapshot[field.id] = value
        }
        guard !snapshot.isEmpty else { throw ClientError.response }
        values = snapshot
    }

    package var downloadDefaults: DownloadOptions {
        var options = DownloadOptions()
        options.start = values["add_stopped_enabled"] != .bool(true)
        options.queueTop = values["add_to_top_of_queue"] == .bool(true)
        return options
    }
}
