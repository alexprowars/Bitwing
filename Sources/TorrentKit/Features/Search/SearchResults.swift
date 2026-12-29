import Foundation

package enum SearchLink: Equatable, Sendable {
    case magnet(String)
    case plugin(String, downloader: String)
    case unavailable

    package static func web(_ raw: String) -> URL? {
        guard let url = URL(string: raw), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              !raw.contains("\\"), raw.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return url
    }

    static func descriptionURL(_ raw: String?) -> URL? {
        guard let raw, let url = web(raw), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              !(parts.queryItems ?? []).contains(where: {
                  ["apikey", "api_key", "passkey", "token", "password"].contains(where: $0.name.lowercased().hasSuffix)
              }) else { return nil }
        return url
    }

    var hash: String? { hashes.first }

    // A hybrid magnet can advertise both a v1 and a v2 identity in separate xt fields.
    var hashes: [String] {
        guard case .magnet(let link) = self else { return [] }
        let items = URLComponents(string: link)?.queryItems ?? []
        return items.compactMap { field in
            guard field.name.lowercased() == "xt" else { return nil }
            let urn = field.value?.lowercased() ?? ""
            if urn.hasPrefix("urn:btih:") {
                let value = String(urn.dropFirst(9))
                if value.count == 40, API.validHash(value) { return value }
                if value.utf8.count == 32, let hex = Self.base32Hex(value) { return hex }
            }
            if urn.hasPrefix("urn:btmh:1220") {
                let value = String(urn.dropFirst(13))
                if value.count == 64, API.validHash(value) { return value }
            }
            return nil
        }
    }

    private static func base32Hex(_ value: String) -> String? {
        let digits = Array("abcdefghijklmnopqrstuvwxyz234567".utf8)
        var buffer = 0, bits = 0, hex = ""
        for char in value.utf8 {
            guard let index = digits.firstIndex(of: char) else { return nil }
            buffer = (buffer << 5) | index
            bits += 5
            if bits >= 8 {
                bits -= 8
                hex += String(format: "%02x", buffer >> bits)
                buffer &= (1 << bits) - 1
            }
        }
        return hex
    }
}

package struct SearchHit: Identifiable, Sendable, Equatable {
    package let id = UUID()
    package let title, engine: String
    package let bytes: Int64
    package let seeds, leeches, published: Int
    package let page: URL?
    package let link: SearchLink
    let infoHash: String?

    init(title: String, engine: String, bytes: Int64?, seeds: Int?, leeches: Int?, published: Int?,
         page: String?, link: SearchLink) {
        self.title = title
        self.engine = engine
        self.bytes = max(-1, bytes ?? -1)
        self.seeds = max(-1, seeds ?? -1)
        self.leeches = max(-1, leeches ?? -1)
        self.published = max(0, published ?? 0)
        self.page = SearchLink.descriptionURL(page)
        self.link = link
        self.infoHash = link.hash
    }

    package init(_ record: SearchPage.Record, engines: [String: String]) {
        let target: SearchLink
        if let magnet = try? Source.validatedMagnet(record.fileUrl) { target = .magnet(magnet) }
        else if engines[record.engineName] != nil, SearchLink.web(record.fileUrl) != nil {
            target = .plugin(record.fileUrl, downloader: record.engineName)
        } else { target = .unavailable }
        // The search plugin protocol reserves the pipe as a column separator.
        let title = record.fileName.replacingOccurrences(of: "%7C", with: "|", options: .caseInsensitive)
        self.init(title: title, engine: engines[record.engineName] ?? record.engineName,
                  bytes: record.fileSize, seeds: record.nbSeeders, leeches: record.nbLeechers,
                  published: record.pubDate.map(Int.init), page: record.descrLink, link: target)
    }

    var identity: String {
        if let infoHash { return "hash:" + infoHash }
        if bytes > 0 && !title.isEmpty {
            return "title:\(bytes):" + title.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        return id.uuidString
    }
}

package struct SearchRow: Identifiable, Sendable {
    package enum ID: Hashable, Sendable { case group(String), result(UUID) }
    package let id: ID
    package let hit: SearchHit
    package let alternatives: [SearchRow]?
    package var title: String { hit.title }
    package var engine: String { hit.engine }
    package var bytes: Int64 { hit.bytes }
    package var seeds: Int { hit.seeds }
    package var leeches: Int { hit.leeches }
    package var published: Int { hit.published }

    init(_ hit: SearchHit) {
        self.hit = hit
        id = .result(hit.id)
        alternatives = nil
    }

    init(group: [SearchHit]) {
        let ordered = group.sorted { $0.seeds > $1.seeds }
        hit = ordered.first(where: { $0.link != .unavailable }) ?? ordered[0]
        id = .group(hit.identity)
        alternatives = ordered.map(SearchRow.init)
    }
}

package struct SearchFilter: Sendable, Equatable {
    package var text = ""
    package var minimum = ""
    package var maximum = ""
    package var minimumSeeds = ""
    package var grouped = true
    package init() {}

    private func size(_ input: String) -> Int64? {
        guard let mb = Double(input.replacingOccurrences(of: ",", with: ".")), mb.isFinite,
              mb >= 0, mb * 1048576 < Double(Int64.max) else { return nil }
        return Int64(mb * 1048576)
    }

    package var valid: Bool {
        (minimum.isEmpty || size(minimum) != nil) && (maximum.isEmpty || size(maximum) != nil) &&
            (size(minimum) ?? 0) <= (size(maximum) ?? Int64.max) &&
            (minimumSeeds.isEmpty || (Int(minimumSeeds) ?? -1) >= 0)
    }

    package func rows(_ results: [SearchHit]) -> [SearchRow] {
        guard valid else { return [] }
        let min = size(minimum), max = size(maximum), seeds = Int(minimumSeeds)
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = results.filter { item in
            (term.isEmpty || item.title.localizedStandardContains(term)) &&
            (min.map { item.bytes >= $0 } ?? true) &&
            (max.map { item.bytes >= 0 && item.bytes <= $0 } ?? true) &&
            (seeds.map { item.seeds >= $0 } ?? true)
        }
        guard grouped else { return visible.map(SearchRow.init) }
        // Preserve the server's order for rows whose sort keys tie across polling updates.
        var positions = [String: Int]()
        var groups = [[SearchHit]]()
        for hit in visible {
            let key = hit.identity
            if let index = positions[key] {
                groups[index].append(hit)
            } else {
                positions[key] = groups.count
                groups.append([hit])
            }
        }
        return groups.map { $0.count == 1 ? SearchRow($0[0]) : SearchRow(group: $0) }
    }
}
