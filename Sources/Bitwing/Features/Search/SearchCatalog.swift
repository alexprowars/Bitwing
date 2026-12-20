import Foundation
import Observation
import TorrentKit

@MainActor @Observable
final class SearchCatalog: Identifiable {
    let server: Connection
    let api: API
    nonisolated let id = UUID()
    private(set) var plugins = [SearchPlugin]()
    private(set) var busy = false
    private(set) var loaded = false
    private(set) var error: String?
    private(set) var notice: String?

    init(server: Connection, api: API) {
        self.server = server
        self.api = api
    }

    func load(force: Bool = false) async {
        guard !busy, force || !loaded else { return }
        busy = true
        defer { busy = false }
        error = nil
        notice = nil
        do {
            // Search tabs and Settings share a catalog. Switching views must not cancel its load.
            plugins = try await Task { [api] in
                _ = try await api.version()
                return try await api.searchPlugins()
            }.value
            loaded = true
        } catch {
            self.error = Store.describe(error)
        }
    }

    // Installs and updates run asynchronously on qBittorrent. Poll only the read endpoint.
    func apply(_ action: PluginCommand) async {
        guard !busy, loaded else { return }
        busy = true
        error = nil
        notice = nil
        defer { busy = false }
        let original = plugins
        do {
            try await api.changePlugin(action)
            for attempt in 0..<7 {
                if attempt > 0 { try await Task.sleep(for: .seconds(1)) }
                let actual = try await api.searchPlugins()
                plugins = actual
                let confirmed: Bool
                switch action {
                case .enable(let id, let enabled):
                    confirmed = actual.contains { $0.id == id && $0.enabled == enabled }
                case .remove(let id): confirmed = !actual.contains { $0.id == id }
                case .install(let raw):
                    let name = SearchPlugin.installURL(raw)?.deletingPathExtension().lastPathComponent
                    confirmed = actual.contains { item in
                        item.id == name && !original.contains(item)
                    }
                case .update:
                    // The server provides no separate "check only" or completion endpoint.
                    if attempt == 6 {
                        notice = L("Запрос на обновление отправлен. Версии показаны по последнему ответу сервера.")
                        return
                    }
                    continue
                }
                if confirmed { notice = L("Список плагинов обновлён."); return }
            }
            throw SearchFailure.unconfirmed
        } catch {
            self.error = Store.describe(error)
        }
    }
}

@MainActor @Observable
final class SearchWorkspace {
    private(set) var catalogs = [UUID: SearchCatalog]()
    private(set) var tabs = [SearchTab]()
    var selectedID: UUID?
    var active: SearchTab? { tabs.first { $0.id == selectedID } }
    var settingsTarget: UUID?
    var settingsRequest: UUID?

    func synchronize(_ book: ServerBook, access: StoreAccess) {
        for profile in book.profiles where catalogs[profile.id]?.server != profile {
            catalogs[profile.id] = SearchCatalog(server: profile, api: access.api(profile))
        }
        let available = Set(book.profiles.map(\.id))
        catalogs = catalogs.filter { available.contains($0.key) }
        for tab in tabs where catalogs[tab.catalog.server.id] !== tab.catalog {
            close(tab)
        }
        if let settingsTarget, !available.contains(settingsTarget) { self.settingsTarget = nil }
    }

    func newTab(on server: UUID?) {
        guard let id = server ?? active?.catalog.server.id ?? catalogs.keys.first, let catalog = catalogs[id] else { return }
        let tab = SearchTab(catalog: catalog)
        if let active, active.catalog === catalog {
            tab.customSources = active.customSources
            tab.category = active.category
        }
        tabs.append(tab)
        selectedID = tab.id
    }

    func close(_ tab: SearchTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.stop()
        tabs.remove(at: index)
        if selectedID == tab.id { selectedID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id }
    }

    func requestSettings(for server: UUID) {
        settingsTarget = server
        settingsRequest = UUID()
    }
}
