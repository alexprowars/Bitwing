import Foundation

/// A snapshot and its reviewed differences. Nothing here operates on local files.
package struct MediaPlan: Sendable {
    package let files: [ContentFile]
    package let changes: [MediaChange]

    package init(files: [ContentFile], changes: [MediaChange]) throws {
        let indexed = try Self.indexed(files)
        var used = Set<Int>()
        var leaves = Set(files.map { $0.name.lowercased() })
        var directories = Set(files.flatMap { Self.parents($0.name.lowercased()) })
        self.files = files
        self.changes = try changes.filter { change in
            let source = change.file
            guard indexed[source.index] == source, source.priority != 0, used.insert(source.index).inserted else {
                throw MediaError.stale
            }
            guard change.changed else { return false }
            guard Self.safe(source.name), Self.safe(change.path),
                  (source.name as NSString).pathExtension == (change.path as NSString).pathExtension else {
                throw MediaError.unsafePath
            }
            let key = change.path.lowercased()
            let ancestors = Self.parents(key)
            guard !leaves.contains(key), !directories.contains(key), leaves.isDisjoint(with: ancestors) else {
                throw MediaError.collision(change.path)
            }
            leaves.insert(key)
            directories.formUnion(ancestors)
            return true
        }
    }

    private static func parents(_ path: String) -> [String] {
        path.indices.filter { path[$0] == "/" }.map { String(path[..<$0]) }
    }

    private static func safe(_ path: String) -> Bool {
        path.utf8.count <= 4096 && path.components(separatedBy: "/").allSatisfy {
            TransferCommand.validComponent($0) && !$0.contains(":") && $0.utf8.count <= 255 &&
                !$0.hasSuffix(".") && !$0.hasSuffix(" ")
        }
    }

    static func indexed(_ files: [ContentFile]) throws -> [Int: ContentFile] {
        var result = [Int: ContentFile]()
        for file in files {
            guard file.index >= 0, file.size >= 0,
                  result.updateValue(file, forKey: file.index) == nil else { throw MediaError.stale }
        }
        return result
    }

    /// The server may add/remove one common root when applying the chosen content layout.
    /// No path substitutions are allowed for a transfer which was already in the queue.
    func rebased(on live: [ContentFile], allowLayout: Bool) throws -> MediaPlan {
        let current = try Self.indexed(live)
        guard files.count == current.count else { throw MediaError.stale }
        var layout: String?
        for file in files {
            guard let item = current[file.index], item.size == file.size,
                  (item.priority == 0) == (file.priority == 0) else { throw MediaError.stale }
            let signature: String
            if file.name == item.name { signature = "" }
            else if allowLayout, let slash = item.name.firstIndex(of: "/"), item.name[item.name.index(after: slash)...] == file.name {
                signature = "+" + item.name[..<slash]
            } else if allowLayout, let slash = file.name.firstIndex(of: "/"), file.name[file.name.index(after: slash)...] == item.name {
                signature = "-" + file.name[..<slash]
            } else { throw MediaError.stale }
            guard layout == nil || layout == signature else { throw MediaError.stale }
            layout = signature
        }
        return try MediaPlan(files: live, changes: changes.map { change in
            guard let file = current[change.id] else { throw MediaError.stale }
            return MediaChange(file: file, path: change.path, titleID: change.titleID,
                               seasonID: change.seasonID, episodeIDs: change.episodeIDs)
        })
    }
}

extension API {
    private struct Location: Decodable {
        let hash, save_path: String
        let download_path: String?
    }

    private func locations(_ hashes: Set<String>) async throws -> [Location] {
        guard !hashes.isEmpty, hashes.allSatisfy(Self.validHash) else { throw MediaError.stale }
        return try await fetch("torrents/info", .init(name: "hashes", value: hashes.sorted().joined(separator: "|")))
    }

    private func checkDestinations(_ changes: [MediaChange], hash: String) async throws {
        let matches = try await locations([hash])
        guard matches.count == 1, let info = matches.first, info.hash.lowercased() == hash.lowercased(),
              !info.save_path.isEmpty else { throw MediaError.stale }
        let roots = Set([info.save_path, info.download_path].compactMap { $0 }.filter { !$0.isEmpty })
        let groups = Dictionary(grouping: changes) { ($0.path as NSString).deletingLastPathComponent }
        for root in roots {
            for (directory, group) in groups {
                let folder = directory.isEmpty ? root : (root as NSString).appendingPathComponent(directory)
                let names: [String]
                do {
                    names = try await fetch("app/getDirectoryContent", .init(name: "dirPath", value: folder),
                                            .init(name: "mode", value: "all"))
                } catch ClientError.http(404) {
                    // New show/season directories normally don't exist yet.
                    continue
                }
                let occupied = Set(names.map { ($0 as NSString).lastPathComponent.lowercased() })
                for change in group {
                    let leaf = (change.path as NSString).lastPathComponent.lowercased()
                    if occupied.contains(leaf) || occupied.contains(leaf + ".!qb") {
                        throw MediaError.collision(change.path)
                    }
                }
            }
        }
    }

    private func waitForFiles(_ hash: String) async throws -> [ContentFile] {
        for _ in 0..<24 {
            do {
                let rows = try await files(hash)
                if !rows.isEmpty { return rows }
            } catch ClientError.http(404) { }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw MediaError.unconfirmed
    }

    private func confirm(_ change: MediaChange, hash: String) async throws {
        for _ in 0..<24 {
            let rows: [ContentFile] = try await fetch("torrents/files", .init(name: "hash", value: hash),
                                                       .init(name: "indexes", value: String(change.id)))
            guard let row = rows.first(where: { $0.index == change.id }),
                  row.size == change.file.size, row.priority > 0 else { throw MediaError.stale }
            if row.name == change.path { return }
            guard row.name == change.file.name else { throw MediaError.stale }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw MediaError.unconfirmed
    }

    package func applyMedia(_ plan: MediaPlan, hash: String, newlyAdded: Bool = false,
                            progress: @Sendable (Int, Int) async -> Void = { _, _ in }) async throws {
        guard Self.validHash(hash) else { throw ClientError.selection }
        guard !plan.changes.isEmpty else { return }
        let live = newlyAdded ? try await waitForFiles(hash) : try await files(hash)
        let current = try plan.rebased(on: live, allowLayout: newlyAdded)
        try await checkDestinations(current.changes, hash: hash)
        var expected = try MediaPlan.indexed(live).mapValues(\.name)
        for (i, change) in current.changes.enumerated() {
            try Task.checkCancellation()
            try await post("torrents/renameFile", fields: [
                ("hash", hash), ("oldPath", change.file.name), ("newPath", change.path)
            ])
            try await confirm(change, hash: hash)
            expected[change.id] = change.path
            await progress(i + 1, current.changes.count)
        }
        let actual = try await files(hash)
        guard try MediaPlan.indexed(actual).mapValues(\.name) == expected else { throw MediaError.unconfirmed }
    }

    /// Once the add request may have succeeded, never turn a failed rename into a retryable add.
    package func addMedia(_ draft: TorrentDraft, options: DownloadOptions, plan: MediaPlan,
                          progress: @Sendable (Int, Int) async -> Void = { _, _ in }) async throws {
        guard !plan.changes.isEmpty, draft.files == plan.files else { throw MediaError.stale }
        guard try await locations(draft.torrentIDs).isEmpty else { throw ClientError.addRejected }
        var stopped = options
        stopped.start = false
        let added: String?
        do { added = try await add(draft, options: stopped) }
        catch let error as ClientError where error == .expired || error == .addRejected ||
                error == .http(409) || error == .unauthorized { throw error }
        catch { throw MediaSubmissionError.unknown }
        guard let hash = added, draft.torrentIDs.contains(hash) else { throw MediaSubmissionError.unknown }
        do { try await applyMedia(plan, hash: hash, newlyAdded: true, progress: progress) }
        catch { throw MediaSubmissionError.rename(error.localizedDescription) }
        guard options.start else { return }
        do {
            if options.forced { try await manage(.force(true), ids: [hash]) }
            else { try await perform(.start, ids: [hash]) }
        } catch { throw MediaSubmissionError.start(error.localizedDescription) }
    }
}
