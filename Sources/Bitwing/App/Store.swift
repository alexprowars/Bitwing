import Foundation
import Observation
import TorrentKit

enum Sheet: String, Identifiable {
    case connection, newServer, add, remove, edit, media
    var id: String { rawValue }
}

struct StoreAccess {
    let load: () throws -> ServerBook
    let save: (ServerBook) throws -> Void
    let api: (Connection) -> API
    let backend: LocalBackend

    init(load: @escaping () throws -> ServerBook = Keychain.load,
         save: @escaping (ServerBook) throws -> Void = Keychain.save,
         backend: LocalBackend = .shared, api: ((Connection) -> API)? = nil) {
        self.load = load
        self.save = save
        self.backend = backend
        self.api = api ?? { server in API(server, localPort: { try await backend.port(for: $0) }) }
    }
}

@MainActor @Observable
final class Store {
    static let shared = Store()
    let access: StoreAccess
    let metadata = MediaSettings()
    let mediaProgress = MediaProgress()
    init(access: StoreAccess = .init()) { self.access = access }
    var edit: TransferEdit?
    private(set) var mediaTransfer: Transfer?
    private var others: [Store]?
    @ObservationIgnored private weak var owner: Store?
    @ObservationIgnored private var focusHash: String?

    var allServers: Bool { others != nil }
    var sources: [Store] { [self] + (others ?? []) }
    var scopeTitle: String { allServers ? L("Все серверы") : serverName }
    var canAdd: Bool { !working && sheet == nil && (online || servers.profiles.count > 1) }

    func showAllServers() {
        guard !working, !allServers, servers.profiles.count > 1 else { return }
        if connection == nil, let first = servers.profiles.first { activate(first) }
        showingSearch = false
        selection = []
        filter = .all
        query = ""
        others = servers.profiles.filter { $0.id != connection?.id }.map { profile in
            let source = Store(access: access)
            source.owner = self
            source.activate(profile)
            return source
        }
        publishActivity()
    }

    private func leaveOverview() {
        for source in others ?? [] { source.polling?.cancel() }
        others = nil
    }

    func openTransfer(on server: Connection, hash: String) {
        guard !working, sheet == nil, sources.contains(where: { $0.connection == server }) else { return }
        showingSearch = false
        if server.id == connection?.id {
            leaveOverview()
            filter = .all
            query = ""
            selection = [hash]
            publishActivity()
        } else {
            switchServer(server)
            if server.id == connection?.id { focusHash = hash }
        }
        showDetails = true
    }

    func publishActivity() {
        if let owner { owner.publishActivity(); return }
        guard self === Store.shared else { return }
        SystemActivity.update(sources.filter(\.online))
    }

    let searches = SearchWorkspace()
    let localDownloads = LocalDownloads()
    let playback = PlaybackManager()
    private(set) var history = SpeedHistory()
    private(set) var tool: LibraryTool?
    var showingSearch: Bool {
        get { tool == .search }
        set { tool = newValue ? .search : nil }
    }

    func openTool(_ section: LibraryTool) {
        selection = []
        tool = section
    }

    func previewArticle(_ source: Source, server: Connection) {
        guard sheet == nil, !working, servers.profiles.contains(server) else { return }
        searchImport = (server, source)
        sheet = .add
    }
    private(set) var searchImport: (server: Connection, source: Source)?

    func showSearch(new: Bool = false) {
        selection = []
        if new || searches.active == nil {
            searches.newTab(on: showingSearch ? searches.active?.catalog.server.id : connection?.id ?? servers.selectedID)
        }
        showingSearch = true
    }

    func preview(_ hit: SearchHit, on server: Connection) {
        guard sheet == nil, !working, servers.profiles.contains(server) else { return }
        let source: Source
        switch hit.link {
        case .magnet(let link): source = .magnet(link)
        case .plugin(let url, let name): source = .plugin(url: url, name: name)
        case .unavailable: return
        }
        searchImport = (server, source)
        sheet = .add
    }

    private(set) var servers = ServerBook() {
        didSet {
            searches.synchronize(servers, access: access)
            if let stream = playback.stream, !servers.profiles.contains(where: stream.isBound) {
                playback.stop()
            }
        }
    }
    private(set) var sessionID = UUID()
    private(set) var fileRevision = 0
    private var loadedProfiles = false
    private(set) var connection: Connection?
    private(set) var api: API?
    private(set) var version: ServerVersion?
    private(set) var library = Library()
    private(set) var online = false
    private(set) var refreshing = false
    private(set) var working = false
    private(set) var connectionError: String?
    private(set) var lastSync: Date?
    var commandError: String?
    var sheet: Sheet? {
        didSet {
            if oldValue != nil, sheet == nil { dismissingSheet = true }
        }
    }
    private var dismissingSheet = false
    private(set) var pendingImports: [URL] = []
    var selection: Set<String> = []
    var filter = Filter.all
    var query = ""
    var showDetails = true
    var removal = [Transfer]()
    var sort = RowSort(column: .added, ascending: false)

    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var started = false

    var canManage: Bool { online && !working && sheet == nil }
    var selected: [Transfer] { selection.compactMap { library.items[$0] } }
    var canStart: Bool { canManage && selected.contains(where: \.isStopped) }
    var canStop: Bool { canManage && selected.contains { !$0.isStopped } }
    var filtered: [Transfer] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return library.items.values.filter {
            filter.accepts($0) && (term.isEmpty || $0.name.localizedStandardContains(term))
        }
    }

    var sortedRows: [Transfer] {
        let order = sort
        return filtered.sorted(by: order.precedes)
    }

    var serverName: String {
        guard let connection else { return L("Серверы") }
        return (owner?.servers ?? servers).displayName(connection)
    }

    // Do not replace a draft, interrupt a confirmation dialog or start a preview
    // before authentication has finished. Magnets remain separate from local file batches.
    var canPresentImport: Bool {
        !pendingImports.isEmpty && canAdd && !dismissingSheet && commandError == nil
    }

    func enqueue(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        pendingImports.append(contentsOf: urls)
        if started, api == nil, sheet == nil, !dismissingSheet { sheet = .connection }
    }

    func takeImport() -> URL? {
        guard sheet == .add, !working, !pendingImports.isEmpty else { return nil }
        return pendingImports.removeFirst()
    }

    func takeFileBatch() -> [URL] {
        guard sheet == .add, !working else { return [] }
        let files = pendingImports.prefix { $0.isFileURL && TorrentDrop.supported($0) }
        guard files.count > 1 else { return [] }
        pendingImports.removeFirst(files.count)
        return Array(files)
    }

    func cancelPendingImports() { pendingImports.removeAll() }

    func didDismissSheet() {
        removal = []
        edit = nil
        mediaTransfer = nil
        searchImport = nil
        dismissingSheet = false
    }

    func launch() {
        guard !started else { return }
        started = true
        do {
            try loadProfiles()
            for server in servers.profiles where server.isLocal && server.autoConnect && server.id != servers.selectedID {
                Task {
                    do { _ = try await access.backend.port(for: server) }
                    catch {
                        if servers.profiles.contains(server) { commandError = server.title + " · " + Self.describe(error) }
                    }
                }
            }
            if let profile = servers.startup {
                activate(profile)
            } else {
                sheet = .connection
            }
        } catch { connectionError = error.localizedDescription }
    }

    func loadProfiles() throws {
        guard !loadedProfiles else { return }
        servers = try access.load()
        loadedProfiles = true
    }

    private func persist(_ server: Connection, select: Bool) throws {
        try loadProfiles()
        var updated = servers
        updated.save(server, select: select)
        try access.save(updated)
        servers = updated
        if allServers && !select { leaveOverview(); showAllServers() }
    }

    func switchServer(_ server: Connection) {
        guard !working, servers.profiles.contains(server) else { return }
        do {
            if servers.selectedID != server.id { try persist(server, select: true) }
            activate(server)
            sheet = nil
        } catch { commandError = Self.describe(error) }
    }

    private func activate(_ server: Connection) {
        reset()
        connection = server
        api = access.api(server)
        refresh()
    }

    func saveOnly(_ server: Connection) throws {
        try persist(server, select: false)
        if connection?.id == server.id {
            if api?.isBound(to: server) == true {
                connection = server
            } else { reset() }
        }
    }

    func createLocal(_ server: Connection, downloads: URL, progress: Progress? = nil) async throws {
        try loadProfiles()
        guard server.isLocal, !servers.profiles.contains(where: { $0.id == server.id }) else { throw ClientError.address }
        guard downloads.isFileURL, (try? downloads.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              FileManager.default.isWritableFile(atPath: downloads.path) else { throw EngineError.folder }
        let backend = access.backend
        do {
            try await withTaskCancellationHandler {
                _ = try await backend.port(for: server, progress: progress)
                try Task.checkCancellation()
                _ = try await connect(server, testOnly: false, initialFolder: downloads)
            } onCancel: {
                Task { await backend.forget(server.id) }
            }
        } catch {
            await backend.forget(server.id)
            throw error
        }
    }

    func connect(_ new: Connection, testOnly: Bool, initialFolder: URL? = nil) async throws -> ServerVersion {
        let client = access.api(new)
        let info = try await client.version()
        if new.isLocal, let initialFolder, !testOnly {
            var preferences = PreferenceDraft(try await client.preferences())
            preferences.set("save_path", initialFolder.path)
            let result = try await client.apply(preferences)
            guard result.defaultDirectory == initialFolder.path else { throw EngineError.folder }
        }
        let first = try await client.sync(rid: 0)
        try Task.checkCancellation()
        if !testOnly {
            try persist(new, select: true)
            reset()
            connection = new
            api = client
            version = info
            accept(first)
            sheet = nil
            poll(immediately: false)
        }
        return info
    }

    func forget(_ id: UUID) throws {
        guard !working, loadedProfiles else { return }
        var updated = servers
        let local = updated.profiles.contains { $0.id == id && $0.isLocal }
        updated.remove(id)
        try access.save(updated)
        servers = updated
        if local { Task { await access.backend.forget(id) } }
        if connection?.id == id { reset() }
        else if allServers { leaveOverview(); showAllServers() }
    }

    private func reset() {
        leaveOverview()
        showingSearch = false
        focusHash = nil
        polling?.cancel()
        sessionID = UUID()
        connection = nil
        api = nil
        version = nil
        lastSync = nil
        history = SpeedHistory()
        library = Library()
        selection = []
        filter = .all
        query = ""
        online = false
        refreshing = false
        connectionError = nil
        commandError = nil
        removal = []
        if owner == nil { publishActivity() }
    }

    private func accept(_ changes: Changes) {
        let finished = library.apply(changes)
        if !finished.isEmpty {
            CompletionAlerts.shared.post(finished, server: serverName)
        }
        selection.formIntersection(filtered.map(\.id))
        if let focusHash {
            if library.items[focusHash] != nil { selection = [focusHash] }
            self.focusHash = nil
        }
        let timestamp = Date()
        history.record(at: timestamp, down: library.downloadRate, up: library.uploadRate)
        lastSync = timestamp
        online = true
        connectionError = nil
        publishActivity()
    }

    func limitSelection() {
        selection.formIntersection(filtered.map(\.id))
    }

    func refresh() { for source in sources { source.poll(immediately: true) } }

    // One sync stream per connection. A manual refresh invalidates any late answer.
    private func poll(immediately: Bool, until confirmed: ((Library) -> Bool)? = nil) {
        polling?.cancel()
        guard let api else { return }
        refreshing = immediately
        polling = Task { [weak self] in
            var full = immediately
            var delay: Duration = immediately ? .zero : .seconds(3)
            var followUps = 0
            var retryDelay = 4
            while !Task.isCancelled {
                if delay > .zero {
                    do { try await Task.sleep(for: delay) } catch { return }
                }
                guard let self, !Task.isCancelled else { return }
                do {
                    if self.version == nil {
                        let info = try await api.version()
                        try Task.checkCancellation()
                        self.version = info
                    }
                    let patch: Changes
                    do {
                        patch = try await api.sync(rid: full ? 0 : self.library.rid)
                    } catch ClientError.unauthorized where self.connection?.usesLogin == true && self.lastSync != nil {
                        // Only retry a read. Never replay a command after the session expires.
                        try Task.checkCancellation()
                        let info = try await api.version()
                        try Task.checkCancellation()
                        self.version = info
                        patch = try await api.sync(rid: 0)
                    }
                    try Task.checkCancellation()
                    self.accept(patch)
                    full = false
                    retryDelay = 4
                    // qBittorrent's first snapshot after a toggle can still contain the old flags.
                    // Keep the controls disabled during a few quick reads. Never repeat the POST.
                    if self.refreshing, let confirmed, followUps < 4, !confirmed(self.library) {
                        followUps += 1
                        delay = .milliseconds(followUps * 300)
                        continue
                    }
                    self.refreshing = false
                    delay = .seconds(3)
                } catch {
                    guard !Task.isCancelled else { return }
                    self.online = false
                    self.publishActivity()
                    self.refreshing = false
                    self.connectionError = Store.describe(error)
                    if let failure = error as? ClientError, !failure.retryable { return }
                    if error is EngineError { return }
                    full = true
                    delay = .seconds(retryDelay)
                    retryDelay = min(60, retryDelay * 2)
                }
            }
        }
    }

    static func describe(_ error: Error) -> String {
        if let network = error as? URLError {
            switch network.code {
            case .cannotFindHost, .cannotConnectToHost, .notConnectedToInternet, .timedOut, .networkConnectionLost:
                return L("Сервер недоступен. Проверьте подключение к домашней сети.")
            case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
                 .serverCertificateHasBadDate, .serverCertificateNotYetValid, .secureConnectionFailed:
                return L("Не удалось проверить защищённое соединение с сервером.")
            default: break
            }
        }
        return error.localizedDescription
    }

    var canOrganize: Bool { canManage && !allServers && selected.count == 1 && metadata.enabled }

    func prepareMedia() {
        guard canOrganize, let item = selected.first else { return }
        mediaTransfer = item
        sheet = .media
    }

    func organize(_ plan: MediaPlan, hash: String, session: UUID,
                  progress: @escaping @Sendable (Int, Int) async -> Void) async throws {
        guard sheet == .media, !working, online, sessionID == session, let api,
              mediaTransfer?.id == hash, library.items[hash] != nil else { throw MediaError.stale }
        working = true
        defer { working = false; fileRevision &+= 1; refresh() }
        try await api.applyMedia(plan, hash: hash, progress: progress)
        sheet = nil
    }

    func prepareEdit(_ kind: TransferEdit.Kind) {
        guard canManage, !allServers, let first = selected.first, kind.multiple || selected.count == 1 else { return }
        edit = TransferEdit(kind: kind, session: sessionID, first: first, ids: selection)
        sheet = .edit
    }

    var canForce: Bool { canManage && !allServers && selected.contains { !$0.forced } }
    var canUnforce: Bool { canManage && !allServers && selected.contains { $0.forced } }

    func force(_ value: Bool) {
        guard canManage, !allServers else { return }
        let targets = Set(selected.filter { $0.forced != value }.map(\.id))
        execute(.force(value), ids: targets)
    }

    var canChangeDownloadModes: Bool { canManage && !allServers && !refreshing }

    var downloadModes: [DownloadModeItem] {
        guard !allServers else { return [] }
        let downloads = selected.filter { !$0.isComplete }
        guard !downloads.isEmpty else { return [] }
        return DownloadMode.allCases.compactMap { mode in
            let values = downloads.compactMap { mode.value(in: $0) }
            guard values.count == downloads.count else { return nil }
            return DownloadModeItem(mode: mode, session: sessionID, ids: selection, values: Set(values))
        }
    }

    func setDownloadMode(_ item: DownloadModeItem, enabled: Bool) {
        guard let api, canChangeDownloadModes, sessionID == item.session, selection == item.ids else { return }
        // A sync can arrive while the menu is open.
        let mode = item.mode
        let targets = item.targets(in: library, enabled: enabled)
        guard !targets.isEmpty else { return }
        runCommand(until: { library in
            targets.allSatisfy { id in
                guard let transfer = library.items[id], !transfer.isComplete else { return true }
                return mode.value(in: transfer) == enabled
            }
        }) {
            try await api.manage(.toggle(mode), ids: targets)
        }
    }

    var queueIssue: String? {
        guard canManage, !allServers, !selection.isEmpty else { return nil }
        if library.queueingEnabled == false { return L("Очередь отключена на сервере") }
        if selected.contains(where: { $0.isComplete }) { return L("Выберите незавершённые раздачи") }
        return nil
    }

    var canMove: Bool { canManage && !allServers && !selection.isEmpty && queueIssue == nil }
    var canShare: Bool { canManage && !allServers && !selection.isEmpty }

    func move(_ action: QueueMove) {
        guard canMove else { return }
        execute(.queue(action), ids: selection)
    }

    func toggleSpeedMode() {
        guard canManage, let api, !allServers else { return }
        let mode = !library.alternate
        runCommand { try await api.useAlternateLimits(mode) }
    }

    func commit(_ edit: TransferEdit, command: TransferCommand) {
        guard edit.session == sessionID, sheet == .edit, online, !working else { return }
        sheet = nil
        guard edit.ids.isSubset(of: Set(library.items.keys)) else {
            commandError = ClientError.selection.localizedDescription
            return
        }
        if case .limits(_, _, .some, let existing) = command,
           let current = library.items[edit.first.id], current.shareLimits != existing {
            commandError = L("Ограничения изменились на сервере. Откройте настройки раздачи заново.")
            return
        }
        execute(command, ids: edit.ids)
    }

    private func execute(_ command: TransferCommand, ids: Set<String>) {
        guard let api, canManage, !allServers, !ids.isEmpty else { return }
        runCommand {
            defer { if case .path = command { self.fileRevision &+= 1 } }
            try await api.manage(command, ids: ids)
        }
    }

    private func runCommand(until confirmed: ((Library) -> Bool)? = nil,
                            _ operation: @escaping @MainActor () async throws -> Void) {
        working = true
        Task {
            defer { working = false }
            do {
                try await operation()
                if let confirmed { poll(immediately: true, until: confirmed) } else { refresh() }
            } catch {
                commandError = Self.describe(error)
                refresh()
            }
        }
    }

    func exportSelected(to destination: URL, items: [Transfer], session: UUID) {
        guard sessionID == session, canManage, !allServers, let api, !items.isEmpty else { return }
        working = true
        Task {
            defer { working = false }
            var errors = [String]()
            for item in items {
                guard sessionID == session else { return }
                do {
                    let bytes = try await api.exportTorrent(item.id)
                    try await TorrentExport.write(bytes, named: item.exportName, to: destination, multiple: items.count > 1)
                } catch {
                    errors.append(item.name + " — " + Self.describe(error))
                }
            }
            if !errors.isEmpty {
                commandError = L("Не удалось экспортировать %@ из %@.", errors.count, items.count)
                    + "\n" + errors.prefix(3).joined(separator: "\n")
            }
        }
    }

    func prepareRemoval() {
        guard canManage, !allServers, !selection.isEmpty else { return }
        removal = selected.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        sheet = .remove
    }

    func remove(files: Bool) {
        let targets = Set(removal.map(\.id))
        sheet = nil
        removal = []
        perform(.remove(files: files), ids: targets)
    }

    func perform(_ action: Action, ids: Set<String>? = nil) {
        guard let api, canManage, !allServers else { return }
        let targets = (ids ?? selection).filter { id in
            guard let item = library.items[id] else { return false }
            switch action {
            case .start: return item.isStopped
            case .stop: return !item.isStopped
            default: return true
            }
        }
        guard !targets.isEmpty else { return }
        working = true
        Task {
            do {
                try await api.perform(action, ids: targets)
            } catch {
                commandError = Self.describe(error)
            }
            working = false
            // Never replay a mutation on timeout. Check what actually reached the server.
            refresh()
        }
    }

    func setPriority(_ priority: FilePriority, indices: Set<Int>, hash: String, session: UUID) {
        guard let api, canManage, sessionID == session, selection == [hash],
              library.items[hash] != nil, !indices.isEmpty else { return }
        working = true
        Task {
            do {
                try await api.setPriority(priority, hash: hash, indices: indices)
            } catch {
                commandError = Self.describe(error)
            }
            working = false
            fileRevision &+= 1
            refresh()
        }
    }

    func applyPreferences(_ draft: PreferenceDraft, session: UUID) async throws -> ServerPreferences {
        guard let api, session == sessionID, canManage else {
            throw URLError(.notConnectedToInternet)
        }
        working = true
        defer { working = false; refresh() }
        return try await api.apply(draft)
    }

    func addBatch(_ batch: TorrentBatch, options: DownloadOptions, using api: API, server: Connection,
                  plans: [UUID: MediaPlan] = [:]) async throws {
        guard api.isBound(to: server), servers.profiles.contains(server), sheet == .add, !working,
              batch.canSubmit else { throw ClientError.selection }
        working = true
        defer { working = false; refresh() }
        await batch.send(using: api, options: options, plans: plans, progress: mediaProgress)
        if batch.accepted > 0 && !showingSearch && (allServers || server.id == connection?.id) {
            query = ""
            filter = .all
        }
        if !batch.hasProblems { sheet = nil }
    }

    func add(_ source: Source, draft: TorrentDraft?, options: DownloadOptions, using api: API, server: Connection,
             plan: MediaPlan? = nil) async throws {
        guard api.isBound(to: server), servers.profiles.contains(server), sheet == .add, !working else { throw URLError(.notConnectedToInternet) }
        working = true
        defer { working = false; refresh() }
        if let plan {
            guard let draft else { throw MediaError.stale }
            do { try await mediaProgress.add(draft, options: options, plan: plan, using: api) }
            catch let error as MediaSubmissionError {
                sheet = nil
                commandError = error.localizedDescription
                return
            }
        } else if let draft {
            try await api.add(draft, options: options)
        } else {
            try await api.add(source, options: options)
        }
        if !showingSearch && (allServers || server.id == connection?.id) { query = ""; filter = .all }
        sheet = nil
    }
}
