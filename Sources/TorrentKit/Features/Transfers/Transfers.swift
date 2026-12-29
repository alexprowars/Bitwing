import Foundation

package enum Status: String, CaseIterable, Sendable {
    case downloading = "Загружается"
    case uploading = "Раздаётся"
    case stopped = "Остановлена"
    case queued = "В очереди"
    case checking = "Проверяется"
    case stalled = "Ожидание"
    case moving = "Переносится"
    case failed = "Ошибка"
    case unknown = "Неизвестно"

    init(_ raw: String) {
        switch raw {
        case "stoppedDL", "stoppedUP", "pausedDL", "pausedUP": self = .stopped
        case "downloading", "forcedDL", "metaDL", "forcedMetaDL", "allocating": self = .downloading
        case "uploading", "forcedUP": self = .uploading
        case "queuedDL", "queuedUP": self = .queued
        case "checkingDL", "checkingUP", "checkingResumeData": self = .checking
        case "moving": self = .moving
        case "stalledDL", "stalledUP": self = .stalled
        case "missingFiles", "error": self = .failed
        default: self = .unknown
        }
    }
}

// qBittorrent omits unchanged fields, even within individual torrent records.
struct TorrentChanges: Decodable, Sendable {
    let name, state, category, tags, save_path, content_path, magnet_uri: String?
    let priority: Int?
    let size, dlspeed, upspeed, downloaded, uploaded: Int64?
    let progress, ratio, ratio_limit: Double?
    let dl_limit, up_limit: Int64?
    let force_start, seq_dl, f_l_piece_prio: Bool?
    let seeding_time_limit, inactive_seeding_time_limit: Int?
    let share_limits_mode, share_limit_action: String?
    let added_on, completion_on, eta, num_complete, num_incomplete, num_seeds, num_leechs: Int?
}

package struct Transfer: Identifiable, Equatable, Sendable {
    package let id: String
    package private(set) var name = ""
    package private(set) var state = ""
    package private(set) var category = ""
    package private(set) var tags = [String]()
    package private(set) var path = ""
    package private(set) var contentPath = ""
    package private(set) var queuePosition: Int?
    package private(set) var magnetURI = ""
    package private(set) var size: Int64 = 0
    package private(set) var downloadRate: Int64 = 0
    package private(set) var uploadRate: Int64 = 0
    package private(set) var downloaded: Int64 = 0
    package private(set) var uploaded: Int64 = 0
    package private(set) var progress = 0.0
    package private(set) var ratio = 0.0
    package private(set) var added = 0
    package private(set) var completed = 0
    package private(set) var eta = 0
    package private(set) var seeds = 0
    package private(set) var totalSeeds = -1
    package private(set) var peers = 0
    package private(set) var totalPeers = -1

    package private(set) var forced = false
    package private(set) var sequential: Bool?
    package private(set) var firstLast: Bool?
    package private(set) var downloadLimit: Int64 = 0
    package private(set) var uploadLimit: Int64 = 0
    package private(set) var shareLimits = ShareLimits()

    package var status: Status { Status(state) }
    package var isComplete: Bool { progress >= 1 }
    package var isActiveDownload: Bool { !isComplete && status == .downloading }
    package var isStopped: Bool { status == .stopped }
    package var statusText: String {
        switch state {
        case "forcedDL", "forcedMetaDL": L("Принудительная загрузка")
        case "forcedUP": L("Принудительная отдача")
        case "stalledUP": L("Ждёт пиров")
        case "stalledDL": L("Ждёт сидов")
        case "missingFiles": L("Нет файлов")
        case "metaDL": L("Метаданные")
        default: L(status.rawValue)
        }
    }

    init(id: String) { self.id = id }

    mutating func apply(_ patch: TorrentChanges) {
        name = patch.name ?? name
        state = patch.state ?? state
        category = patch.category ?? category
        if let values = patch.tags {
            tags = values.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        path = patch.save_path ?? path
        contentPath = patch.content_path ?? contentPath
        if let position = patch.priority { queuePosition = position > 0 ? position : nil }
        magnetURI = patch.magnet_uri ?? magnetURI
        size = patch.size ?? size
        downloadRate = patch.dlspeed ?? downloadRate
        uploadRate = patch.upspeed ?? uploadRate
        downloaded = patch.downloaded ?? downloaded
        uploaded = patch.uploaded ?? uploaded
        progress = patch.progress ?? progress
        ratio = patch.ratio ?? ratio
        forced = patch.force_start ?? forced
        sequential = patch.seq_dl ?? sequential
        firstLast = patch.f_l_piece_prio ?? firstLast
        downloadLimit = patch.dl_limit ?? downloadLimit
        uploadLimit = patch.up_limit ?? uploadLimit
        shareLimits.ratio = patch.ratio_limit ?? shareLimits.ratio
        shareLimits.seeding = patch.seeding_time_limit ?? shareLimits.seeding
        shareLimits.inactive = patch.inactive_seeding_time_limit ?? shareLimits.inactive
        shareLimits.mode = patch.share_limits_mode ?? shareLimits.mode
        shareLimits.action = patch.share_limit_action ?? shareLimits.action
        added = patch.added_on ?? added
        completed = patch.completion_on ?? completed
        eta = patch.eta ?? eta
        seeds = patch.num_seeds ?? seeds
        totalSeeds = patch.num_complete ?? totalSeeds
        peers = patch.num_leechs ?? peers
        totalPeers = patch.num_incomplete ?? totalPeers
    }
}

struct ServerChanges: Decodable, Sendable {
    let dl_info_speed, up_info_speed, free_space_on_disk: Int64?
    let alltime_dl, alltime_ul, dl_info_data, up_info_data, dl_rate_limit, up_rate_limit: Int64?
    let total_peer_connections, queued_io_jobs, queued_tracker_announces: Int?
    let total_buffers_size, total_queued_size, total_wasted_session: Int64?
    let read_cache_hits, read_cache_overload, write_cache_overload: RatioValue?
    let average_time_queue, request_latency: RatioValue?
    let dht_nodes: Int?
    let connection_status: String?
    let use_alt_speed_limits, queueing: Bool?
    let global_ratio: RatioValue?
}

struct RatioValue: Decodable, Sendable {
    let value: Double?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        value = (try? c.decode(Double.self)) ?? (try? c.decode(String.self)).flatMap(Double.init)
    }
}

package struct Changes: Decodable, Sendable {
    let rid: Int
    let full_update: Bool?
    let torrents: [String: TorrentChanges]?
    let torrents_removed: [String]?
    let server_state: ServerChanges?
    let categories: [String: CategoryUpdate]?
    let categories_removed, tags, tags_removed: [String]?
    struct CategoryUpdate: Decodable, Sendable {}
}

package struct Library: Sendable {
    package private(set) var rid = 0
    package private(set) var items = [String: Transfer]()
    package private(set) var downloadRate: Int64 = 0
    package private(set) var uploadRate: Int64 = 0
    package private(set) var freeSpace: Int64?
    package private(set) var allTimeDownload: Int64 = 0
    package private(set) var allTimeUpload: Int64 = 0
    package private(set) var sessionDownload: Int64 = 0
    package private(set) var sessionUpload: Int64 = 0
    package private(set) var downloadLimit: Int64 = 0
    package private(set) var uploadLimit: Int64 = 0
    package private(set) var stats = ServerStats()
    package private(set) var dhtNodes = 0
    package private(set) var connectionStatus = ""
    package private(set) var queueingEnabled: Bool?
    package private(set) var alternate = false
    package private(set) var globalRatio: Double?
    package private(set) var categories = Set<String>()
    package private(set) var tags = Set<String>()
    package var activeDownloads: Int { items.values.count { $0.isActiveDownload } }
    package var availableCategories: [String] { categories.union(items.values.map(\.category)).subtracting([""]).sorted() }
    package var availableTags: [String] { tags.union(items.values.flatMap(\.tags)).subtracting([""]).sorted() }
    package init() {}

    // A new connection starts with an empty library. A refresh on the same connection
    // must compare against the previous snapshot, even when rid was reset to zero.
    @discardableResult
    package mutating func apply(_ changes: Changes) -> [Transfer] {
        let hasBaseline = rid != 0
        let previous = changes.full_update == true ? items : nil
        var finished = [Transfer]()
        if previous != nil { self = Library() }
        rid = changes.rid
        if let patches = changes.torrents {
            for (id, patch) in patches {
                let before = previous?[id] ?? items[id]
                items[id, default: Transfer(id: id)].apply(patch)
                guard hasBaseline, let after = items[id], after.isComplete, after.status != .checking else { continue }
                if let before {
                    guard !before.isComplete, before.status != .checking else { continue }
                } else {
                    // A small download may start and finish between two consecutive polls.
                    guard after.added > 0, after.completed >= after.added else { continue }
                }
                finished.append(after)
            }
        }
        for id in changes.torrents_removed ?? [] { items.removeValue(forKey: id) }
        if let categories = changes.categories { self.categories.formUnion(categories.keys) }
        categories.subtract(changes.categories_removed ?? [])
        tags.formUnion(changes.tags ?? [])
        tags.subtract(changes.tags_removed ?? [])
        if let state = changes.server_state {
            sessionDownload = state.dl_info_data ?? sessionDownload
            sessionUpload = state.up_info_data ?? sessionUpload
            downloadLimit = state.dl_rate_limit ?? downloadLimit
            uploadLimit = state.up_rate_limit ?? uploadLimit
            stats.apply(state)
            dhtNodes = state.dht_nodes ?? dhtNodes
            connectionStatus = state.connection_status ?? connectionStatus
            queueingEnabled = state.queueing ?? queueingEnabled
            alternate = state.use_alt_speed_limits ?? alternate
            if let ratio = state.global_ratio { globalRatio = ratio.value }
            downloadRate = state.dl_info_speed ?? downloadRate
            uploadRate = state.up_info_speed ?? uploadRate
            if let bytes = state.free_space_on_disk { freeSpace = bytes >= 0 ? bytes : nil }
            allTimeDownload = state.alltime_dl ?? allTimeDownload
            allTimeUpload = state.alltime_ul ?? allTimeUpload
        }
        return finished.filter { items[$0.id] != nil }
    }
}

package enum Filter: Hashable, Sendable {
    case all, complete, active, status(Status), category(String), tag(String)
    package func accepts(_ item: Transfer) -> Bool {
        switch self {
        case .all: true
        case .active: item.downloadRate > 0 || item.uploadRate > 0
        case .complete: item.isComplete
        case .status(let status): item.status == status
        case .category(let category): item.category == category
        case .tag(let tag): tag.isEmpty ? item.tags.isEmpty : item.tags.contains(tag)
        }
    }
}
