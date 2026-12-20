import Foundation

package struct TorrentCategory: Decodable, Equatable, Identifiable, Sendable {
    package var id: String { name }
    package var name = ""
    package var path = ""
    package var temporary = TemporaryPath.standard
    package var temporaryPath = ""
    package var limits = LimitDraft()
    package init() {}

    private enum Key: CodingKey {
        case name, savePath, download_path, ratio_limit, seeding_time_limit, inactive_seeding_time_limit
        case share_limit_action, share_limits_mode
    }
    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decodeIfPresent(String.self, forKey: .savePath) ?? ""
        if let folder = try? c.decode(String.self, forKey: .download_path) {
            temporary = .custom
            temporaryPath = folder
        } else if let flag = try c.decodeIfPresent(Bool.self, forKey: .download_path) {
            temporary = flag ? .custom : .disabled
        }
        if let ratio = try c.decodeIfPresent(Double.self, forKey: .ratio_limit), ratio != -2 {
            limits.ratio = String(ratio)
        }
        if let minutes = try c.decodeIfPresent(Int.self, forKey: .seeding_time_limit), minutes != -2 {
            limits.seeding = String(minutes)
        }
        if let minutes = try c.decodeIfPresent(Int.self, forKey: .inactive_seeding_time_limit), minutes != -2 {
            limits.inactive = String(minutes)
        }
        limits.mode = try c.decodeIfPresent(String.self, forKey: .share_limits_mode) ?? "Default"
        limits.action = try c.decodeIfPresent(String.self, forKey: .share_limit_action) ?? "Default"
    }
}

package enum EndpointEdit: Sendable {
    case add(String)
    case edit(old: String, new: String, tier: Int?)
    case remove([String])

    package func validated(webSeed: Bool) throws -> [(String, String)] {
        func checked(_ input: String) throws -> String {
            guard !input.contains("|"), !input.contains(where: \.isWhitespace),
                input.rangeOfCharacter(from: .controlCharacters) == nil,
                let url = URL(string: input), let host = url.host, !host.isEmpty,
                (webSeed ? ["https", "http"] : ["udp", "http", "https", "ws", "wss"]).contains(
                    url.scheme?.lowercased() ?? "")
            else { throw OptionError.unavailable }
            return input
        }
        switch self {
        case .edit(let old, let new, let tier):
            var fields = [(webSeed ? "origUrl" : "url", try checked(old)), ("newUrl", try checked(new))]
            if let tier {
                guard !webSeed, (0...255).contains(tier) else { throw OptionError.unavailable }
                fields.append(("tier", String(tier)))
            }
            return fields
        case .add(let text):
            let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard lines.contains(where: { !$0.isEmpty }) else { throw OptionError.unavailable }
            for url in lines where !url.isEmpty { _ = try checked(url) }
            return [
                ("urls", webSeed ? lines.filter { !$0.isEmpty }.joined(separator: "|") : lines.joined(separator: "\n"))
            ]
        case .remove(let names):
            guard !names.isEmpty else { throw ClientError.selection }
            let values = try Set(names).sorted().map { input in
                let url = try checked(input)
                // removeTrackers applies a second percent decode to each URL.
                if webSeed { return url }
                return url.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? url
            }
            return [("urls", values.joined(separator: "|"))]
        }
    }
}

extension API {
    package func folders(at path: String) async throws -> [String] {
        let result: [String] = try await fetch(
            "app/getDirectoryContent", .init(name: "dirPath", value: path),
            .init(name: "mode", value: "dirs"))
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    package func changeEndpoints(_ change: EndpointEdit, hash: String, webSeed: Bool) async throws {
        try await changeEndpoints(change, hashes: [hash], webSeed: webSeed)
    }

    package func changeEndpoints(_ change: EndpointEdit, hashes: Set<String>, webSeed: Bool) async throws {
        guard !hashes.isEmpty, hashes.allSatisfy(Self.validHash), !webSeed || hashes.count == 1 else {
            throw ClientError.selection
        }
        let hash = hashes.sorted().joined(separator: "|")
        let action: String
        switch change {
        case .add: action = webSeed ? "addWebSeeds" : "addTrackers"
        case .edit:
            guard hashes.count == 1 else { throw ClientError.selection }
            action = webSeed ? "editWebSeed" : "editTracker"
        case .remove: action = webSeed ? "removeWebSeeds" : "removeTrackers"
        }
        let values = try change.validated(webSeed: webSeed)
        try await catalogPost("torrents/" + action, [("hash", hash)] + values)
    }

    package func categories() async throws -> [String: TorrentCategory] { try await fetch("torrents/categories") }
    package func tags() async throws -> [String] { try await fetch("torrents/tags") }

    package func saveCategory(_ item: TorrentCategory, previous: TorrentCategory?) async throws {
        guard TransferCommand.validName(item.name), previous == nil || item.name == previous?.name else {
            throw OptionError.name
        }
        var values = [("category", item.name), ("savePath", item.path)]
        if previous != nil || item.temporary != .standard {
            values.append(("downloadPathEnabled", item.temporary == .standard ? "" : String(item.temporary == .custom)))
            if item.temporary == .custom { values.append(("downloadPath", item.temporaryPath)) }
        }
        values += try item.limits.fields(includeDefaults: previous != nil)
        guard try await categories()[item.name] == previous else { throw OptionError.conflict }
        try Task.checkCancellation()
        try await catalogPost(previous == nil ? "torrents/createCategory" : "torrents/editCategory", values)
    }

    package func removeCategories(_ names: Set<String>) async throws {
        guard !names.isEmpty, names.allSatisfy(TransferCommand.validName) else { throw OptionError.name }
        try await catalogPost("torrents/removeCategories", [("categories", names.sorted().joined(separator: "\n"))])
    }

    package func changeTags(_ tags: Set<String>, remove: Bool) async throws {
        guard !tags.isEmpty, tags.allSatisfy({ TransferCommand.validName($0) && !$0.contains(",") })
        else { throw OptionError.name }
        try await catalogPost(
            remove ? "torrents/deleteTags" : "torrents/createTags", [("tags", tags.sorted().joined(separator: ","))])
    }

    func catalogPost(_ endpoint: String, _ fields: [(String, String)]) async throws {
        do { try await post(endpoint, fields: fields) } catch ClientError.http(409) { throw OptionError.unavailable }
    }
}
