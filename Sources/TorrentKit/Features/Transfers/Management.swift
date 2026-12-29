import Foundation

package struct ShareLimits: Equatable, Sendable {
    package internal(set) var ratio = -2.0
    package internal(set) var seeding = -2
    package internal(set) var inactive = -2
    package internal(set) var mode = "Default"
    package internal(set) var action = "Default"
}

package enum QueueMove: String, CaseIterable, Sendable {
    case top = "topPrio", up = "increasePrio", down = "decreasePrio", bottom = "bottomPrio"
}

package enum DownloadMode: String, CaseIterable, Sendable {
    case sequential = "toggleSequentialDownload"
    case firstLast = "toggleFirstLastPiecePrio"

    package func value(in transfer: Transfer) -> Bool? {
        switch self {
        case .sequential: transfer.sequential
        case .firstLast: transfer.firstLast
        }
    }
}

package enum TransferCommand: Sendable {
    case queue(QueueMove)
    case force(Bool)
    case toggle(DownloadMode)
    case category(String, create: Bool)
    case replaceTags(Set<String>)
    case tags(add: Set<String>, remove: Set<String>)
    case rename(String)
    case path(old: String, name: String, folder: Bool)
    case limits(download: Int64?, upload: Int64?, ratio: Double?, preserving: ShareLimits)

    package static func validName(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            value.rangeOfCharacter(from: .controlCharacters) == nil
    }

    package static func validComponent(_ name: String) -> Bool {
        validName(name) && ![".", ".."].contains(name) && !name.contains("/") && !name.contains("\\")
    }

    static func renamed(_ path: String, name: String) throws -> String {
        var components = path.components(separatedBy: "/")
        guard validComponent(name), components.allSatisfy(validComponent) else { throw ClientError.files }
        components[components.count - 1] = name
        return components.joined(separator: "/")
    }
}

extension API {
    package func useAlternateLimits(_ enabled: Bool) async throws {
        try await post("transfer/setSpeedLimitsMode", fields: [("mode", enabled ? "1" : "0")])
    }

    package func manage(_ command: TransferCommand, ids: Set<String>) async throws {
        guard let id = ids.first, ids.allSatisfy(Self.validHash) else { throw ClientError.selection }
        let targets = [("hashes", ids.sorted().joined(separator: "|"))]
        switch command {
        case .queue(let move):
            do { try await post("torrents/" + move.rawValue, fields: targets) }
            catch ClientError.http(409) { throw TransferFailure.queueDisabled }
        case .force(let state):
            try await post("torrents/setForceStart", fields: targets + [("value", String(state))])
        case .toggle(let mode):
            try await post("torrents/" + mode.rawValue, fields: targets)
        case .category(let category, let create):
            guard (!create && category.isEmpty) || TransferCommand.validName(category) else { throw ClientError.selection }
            if create { try await post("torrents/createCategory", fields: [("category", category)]) }
            try await post("torrents/setCategory", fields: targets + [("category", category)])
        case .replaceTags(let tags):
            guard tags.allSatisfy({ TransferCommand.validName($0) && !$0.contains(",") }) else { throw OptionError.name }
            try await post("torrents/setTags", fields: targets + [("tags", tags.sorted().joined(separator: ","))])
        case .tags(let added, let removed):
            guard added.isDisjoint(with: removed), added.union(removed).allSatisfy({
                TransferCommand.validName($0) && !$0.contains(",")
            }) else { throw ClientError.selection }
            // An empty removeTags parameter would remove every tag.
            for (endpoint, tags) in [("addTags", added), ("removeTags", removed)] where !tags.isEmpty {
                try await post("torrents/" + endpoint, fields: targets + [("tags", tags.sorted().joined(separator: ","))])
            }
        case .rename(let name):
            guard ids.count == 1, TransferCommand.validName(name) else { throw ClientError.selection }
            try await post("torrents/rename", fields: [("hash", id), ("name", name)])
        case .path(let old, let name, let folder):
            guard ids.count == 1 else { throw ClientError.files }
            let path = try TransferCommand.renamed(old, name: name)
            try await post(folder ? "torrents/renameFolder" : "torrents/renameFile",
                           fields: [("hash", id), ("oldPath", old), ("newPath", path)])
        case .limits(let download, let upload, let ratio, let limits):
            guard ids.count == 1, [download, upload].compactMap({ $0 }).allSatisfy({ (0...Int64(Int32.max)).contains($0) }),
                  ratio.map({ $0.isFinite && ($0 >= 0 || $0 == -1 || $0 == -2) }) ?? true
            else { throw ClientError.selection }
            for (endpoint, value) in [("setDownloadLimit", download), ("setUploadLimit", upload)] {
                if let value { try await post("torrents/" + endpoint, fields: targets + [("limit", String(value))]) }
            }
            if let ratio {
                try await post("torrents/setShareLimits", fields: targets + [
                    ("ratioLimit", String(ratio)), ("seedingTimeLimit", String(limits.seeding)),
                    ("inactiveSeedingTimeLimit", String(limits.inactive)),
                    ("shareLimitAction", limits.action), ("shareLimitsMode", limits.mode)
                ])
            }
        }
    }

    // Only the default location can use the disk value from sync/maindata on older servers.
    package func availableSpace(path: String, preferences: ServerPreferences?, temporary: TemporaryPath = .standard, folder: String = "") async -> Int64? {
        let custom = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let standard = preferences?.values["save_path"]?.text ?? ""
        let destination = custom.isEmpty ? standard : custom
        var available = try? await freeSpace(at: destination)
        if available == nil && (custom.isEmpty || custom == standard) && !Task.isCancelled {
            available = try? await sync(rid: 0).server_state?.free_space_on_disk
        }
        guard let available, available >= 0, !Task.isCancelled else { return nil }
        if temporary == .custom || (temporary == .standard && preferences?.values["temp_path_enabled"] == .bool(true)) {
            let temp = temporary == .custom ? folder : preferences?.values["temp_path"]?.text ?? ""
            guard !temp.isEmpty else { return nil }
            if temp != destination {
                guard let partial = try? await freeSpace(at: temp) else { return nil }
                return min(available, partial)
            }
        }
        return available
    }
}
