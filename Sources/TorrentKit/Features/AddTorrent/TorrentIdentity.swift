import Foundation

// qBittorrent can use the first 20 bytes of a v2 info hash as the transfer ID.
func torrentIdentifiers(_ hashes: [String?], magnet: String? = nil) -> Set<String> {
    var ids = Set<String>()
    func insert(_ hash: String) {
        guard API.validHash(hash) else { return }
        let value = hash.lowercased()
        ids.insert(value)
        if value.count == 64 { ids.insert(String(value.prefix(40))) }
    }
    for case let hash? in hashes { insert(hash) }
    if let magnet, !magnet.isEmpty {
        for hash in SearchLink.magnet(magnet).hashes { insert(hash) }
    }
    return ids
}

extension Source {
    package var torrentIDs: Set<String> {
        guard case .magnet(let link) = self else { return [] }
        return torrentIdentifiers([], magnet: link)
    }
}

extension Library {
    package var torrentIDs: Set<String> {
        items.values.reduce(into: Set<String>()) { ids, item in
            ids.formUnion(torrentIdentifiers([item.id], magnet: item.magnetURI))
        }
    }
}

extension API {
    // Match locally. Do not send search hashes, URLs or private tracker tokens to other profiles.
    @concurrent package func torrentIDs() async throws -> Set<String> {
        struct Row: Decodable {
            let hash: String
            let infohash_v1, infohash_v2, magnet_uri: String?
        }
        let rows: [Row] = try await fetch("torrents/info")
        return rows.reduce(into: Set<String>()) { ids, row in
            ids.formUnion(torrentIdentifiers([row.hash, row.infohash_v1, row.infohash_v2], magnet: row.magnet_uri))
        }
    }
}
