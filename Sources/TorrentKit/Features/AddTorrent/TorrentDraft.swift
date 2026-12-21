import Foundation

package struct DownloadOptions: Sendable {
    package var path = ""
    package var management = ManagementMode.standard
    package var temporary = TemporaryPath.standard
    package var temporaryPath = ""
    package var category = ""
    package var tags = ""
    package var rename = ""
    package var layout = ""
    package var stopCondition = ""
    package var forced = false
    package var seedMode = false
    package var downloadLimit = ""
    package var uploadLimit = ""
    package var limits = LimitDraft()
    package var start = true
    package var firstLast = false
    package var sequential = false
    package var queueTop = false
    package init() {}
}

struct Metadata: Decodable {
    struct Info: Decodable {
        struct File: Decodable {
            let path: String
            let length: Int64
            let priority: Int?
        }
        let name: String
        let files: [File]
    }
    let infohash_v1, infohash_v2: String?
    let info: Info?
}

package struct TorrentDraft: Sendable {
    package let name: String
    package private(set) var files: [ContentFile]
    // Refers to the metadata cached on this server. Never submit the file again with filePriorities.
    package let source: String
    let torrentIDs: Set<String>

    init(metadata: Metadata, magnet: String?) throws {
        guard let info = metadata.info, !info.files.isEmpty else { throw ClientError.metadata }
        name = info.name
        let hashes = [metadata.infohash_v1, metadata.infohash_v2].compactMap { $0?.lowercased() }.filter(API.validHash)
        torrentIDs = Set(hashes + hashes.map { String($0.prefix(40)) })
        if let magnet {
            source = magnet
        } else {
            guard let hash = [metadata.infohash_v2, metadata.infohash_v1].compactMap({ $0 }).first(where: {
                [40, 64].contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isHexDigit }
            }) else { throw ClientError.metadata }
            source = hash
        }
        var total: Int64 = 0
        files = try info.files.enumerated().map { index, file in
            let priority = file.priority ?? FilePriority.normal.rawValue
            guard file.length >= 0, file.length <= Int64.max - total, !file.path.isEmpty,
                  FilePriority(rawValue: priority) != nil else { throw ClientError.metadata }
            total += file.length
            return ContentFile(index: index, name: file.path, progress: 0, size: file.length,
                               priority: priority, availability: nil)
        }
    }

    package var selectedCount: Int { files.count { $0.priority != 0 } }
    package var selectedBytes: Int64 { files.reduce(0) { $0 + ($1.priority == 0 ? 0 : $1.size) } }

    package mutating func setPriority(_ priority: FilePriority, indices: Set<Int>) {
        for index in indices where files.indices.contains(index) {
            files[index].priority = priority.rawValue
        }
    }

    // A user-initiated retry may replace expired cache data. Keep edits only for
    // the same ordered manifest. Never transfer an index to a different file.
    package mutating func restoreSelection(from previous: TorrentDraft) {
        guard source == previous.source, files.count == previous.files.count,
              zip(files, previous.files).allSatisfy({ $0.name == $1.name && $0.size == $1.size }) else { return }
        for index in files.indices { files[index].priority = previous.files[index].priority }
    }

    // Only the visual tree is sorted and filtered. The API expects the original file order.
    var priorities: String { files.map { String($0.priority) }.joined(separator: ",") }
}
