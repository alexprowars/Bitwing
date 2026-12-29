import Foundation
import TorrentKit

struct DuplicateIndex {
    struct Server {
        let name: String
        let ids: Set<String>?
    }
    let servers: [Server]

    var unchecked: [String] { servers.compactMap { $0.ids == nil ? $0.name : nil } }

    func matches(_ ids: Set<String>) -> [String] {
        guard !ids.isEmpty else { return [] }
        return servers.compactMap { $0.ids?.isDisjoint(with: ids) == false ? $0.name : nil }
    }

    func warning(_ ids: Set<String>) -> String? {
        let names = matches(ids)
        return names.isEmpty ? nil : L("Раздача уже добавлена — %@", names.joined(separator: ", "))
    }

    @MainActor static func load(store: Store, target: Connection, client: API) async -> Self {
        let book = store.servers
        let backend = store.access.backend
        // One snapshot per profile, shared by every file in this import. Reuse
        // live libraries and never log into an inactive manual-only profile.
        return await withTaskGroup(of: (UUID, Set<String>?)?.self) { group in
            var pending = 0
            for profile in book.profiles {
                let active = store.sources.first { $0.connection == profile }
                if let active, active.online {
                    let library = active.library
                    group.addTask { (profile.id, library.torrentIDs) }
                } else {
                    let api: API
                    let login: Bool
                    if profile == target {
                        api = client
                        login = false
                    } else if profile.isLocal {
                        api = API(profile, localPort: { try await backend.runningPort(for: $0) })
                        login = false
                    } else if profile.autoConnect && active == nil {
                        api = store.access.api(profile)
                        login = profile.usesLogin
                    } else { continue }
                    group.addTask {
                        do {
                            if login { _ = try await api.version() }
                            try Task.checkCancellation()
                            return (profile.id, try await api.torrentIDs())
                        } catch { return (profile.id, nil) }
                    }
                }
                pending += 1
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(4))
                return nil
            }
            var snapshots = [UUID: Set<String>]()
            while pending > 0, let result = await group.next(), let (id, ids) = result {
                snapshots[id] = ids
                pending -= 1
            }
            group.cancelAll()
            return Self(servers: book.profiles.map { Server(name: book.displayName($0), ids: snapshots[$0.id]) })
        }
    }
}

extension TorrentBatch {
    func duplicateSelections(in index: DuplicateIndex) -> [UUID] {
        entries.compactMap { entry in
            guard entry.selected, let draft = entry.draft, !index.matches(draft.torrentIDs).isEmpty else { return nil }
            return entry.id
        }
    }
}
