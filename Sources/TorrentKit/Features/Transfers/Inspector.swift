import Foundation

package struct Properties: Decodable, Sendable {
    package let time_elapsed, seeding_time, eta, reannounce, last_seen: Int?
    package let nb_connections, nb_connections_limit, seeds, seeds_total, peers, peers_total: Int?
    package let total_downloaded, total_downloaded_session, total_uploaded, total_uploaded_session: Int64?
    package let dl_speed, dl_speed_avg, up_speed, up_speed_avg, dl_limit, up_limit, total_wasted: Int64?
    package let share_ratio: Double?
    package let total_size, piece_size: Int64?
    package let pieces_num, pieces_have, addition_date, completion_date, creation_date: Int?
    package let created_by, save_path, comment: String?
    package let infohash_v1, infohash_v2: String?
}

package struct Tracker: Decodable, Identifiable, Sendable {
    package let url: String
    package let status, tier, num_peers, num_seeds, num_leeches, num_downloaded: Int
    package let msg: String
    package let disabled_for_torrent: Bool?
    package let bt_version: Int?
    package var id: String { "\(tier):\(bt_version ?? 0):\(url)" }
    package var address: String { redactedAddress(url) }
    package var state: String {
        if disabled_for_torrent == true { return L("Отключён") }
        switch status {
        case 0: return L("Отключён")
        case 1: return L("Связи пока не было")
        case 2: return L("Работает")
        case 3: return L("Обновление")
        case 4: return L("Не работает")
        default: return L("н/д")
        }
    }
}

package struct WebSeed: Decodable, Identifiable, Sendable {
    package let url: String
    package var id: String { url }
    package var address: String { redactedAddress(url) }
}

// Private announce URLs often embed a passkey. Keep it out of the table and tooltips.
private func redactedAddress(_ url: String) -> String {
    guard !url.hasPrefix("**"), var parts = URLComponents(string: url), parts.host != nil else { return url }
    parts.user = nil
    parts.password = nil
    let hasQuery = parts.query != nil
    parts.query = nil
    parts.fragment = nil
    parts.path = parts.path.components(separatedBy: "/").map { $0.count >= 24 ? "..." : $0 }.joined(separator: "/")
    return (parts.string ?? parts.host ?? "—") + (hasQuery ? "?…" : "")
}

struct PeerSnapshot: Decodable {
    let peers: [String: PeerInfo]?
}

package struct Peer: Identifiable, Sendable {
    package let id: String
    package let info: PeerInfo
    package var ip: String { info.ip ?? id }
}

package struct PeerInfo: Decodable, Sendable {
    package let ip, connection, flags, flags_desc, client, files, country: String?
    package let port: Int?
    package let dl_speed, up_speed, downloaded, uploaded: Int64?
    package let progress, relevance: Double?
}

package enum FilePriority: Int, CaseIterable, Sendable {
    case skip = 0, normal = 1, high = 6, maximum = 7

    package var title: String {
        switch self {
        case .skip: L("Не загружать")
        case .normal: L("Обычный")
        case .high: L("Высокий")
        case .maximum: L("Максимальный")
        }
    }
}

package struct ContentFile: Decodable, Identifiable, Equatable, Sendable {
    package let index: Int
    package let name: String
    package let progress: Double
    package let size: Int64
    package internal(set) var priority: Int
    package let availability: Double?
    package var id: Int { index }
}
