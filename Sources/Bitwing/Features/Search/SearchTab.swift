import Foundation
import Observation
import TorrentKit

@MainActor @Observable
final class SearchTab: Identifiable {
    nonisolated let id = UUID()
    private(set) var catalog: SearchCatalog
    var pattern = ""
    var category = "all"
    var customSources: Set<String>?
    var filter = SearchFilter()
    var selection: SearchRow.ID?
    var sort = [KeyPathComparator(\SearchRow.seeds, order: .reverse)]
    private(set) var hits = [SearchHit]()
    private(set) var submitted = ""
    private(set) var running = false
    private(set) var stopped = false
    private(set) var errors = [String]()
    @ObservationIgnored private var task: Task<Void, Never>?

    init(catalog: SearchCatalog) { self.catalog = catalog }

    func choose(_ next: SearchCatalog) {
        guard !running, next !== catalog else { return }
        catalog = next
        customSources = nil
        category = "all"
        submitted = ""
        resetResults()
    }

    private func resetResults() {
        stopped = false
        hits = []
        selection = nil
        errors = []
    }

    var options: [SearchPlugin] { catalog.plugins.filter(\.enabled) }

    func categories(_ options: [SearchPlugin]) -> [SearchCategory] {
        var unique: Set<String> = ["all"]
        let categories = options.flatMap(\.supportedCategories).filter { unique.insert($0.id).inserted }
        return [.all] + categories.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var selected: Set<String> { customSources ?? Set(options.map(\.id)) }

    func supports(_ plugin: SearchPlugin) -> Bool {
        category == "all" || plugin.supportedCategories.contains { $0.id == category }
    }

    var enabled: Set<String> { selected.intersection(options.filter { supports($0) }.map(\.id)) }

    func start() {
        let query = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosen = enabled
        guard !query.isEmpty, !chosen.isEmpty, !running else { return }
        let plugins = catalog.plugins.filter { $0.enabled && chosen.contains($0.id) }
        let engines = Dictionary(uniqueKeysWithValues: plugins.map { ($0.id, $0.title) })
        let api = catalog.api
        let category = self.category
        resetResults()
        submitted = query
        running = true
        task = Task {
            await collect(api, query: query, engines: engines, category: category)
            stopped = Task.isCancelled
            running = false
            task = nil
        }
    }

    func stop() {
        stopped = true
        task?.cancel()
    }

    private func collect(_ api: API, query: String, engines: [String: String], category: String) async {
        var job: Int?
        var finished = false
        do {
            try Task.checkCancellation()
            // Let the launch request finish even if Stop is pressed while waiting for the ID.
            let request = Task { try await api.startSearch(query, plugins: Set(engines.keys), category: category) }
            let id = try await request.value
            job = id
            var offset = 0
            while true {
                try Task.checkCancellation()
                let page = try await api.searchPage(id: id, offset: offset)
                try Task.checkCancellation()
                hits.append(contentsOf: page.results.map { SearchHit($0, engines: engines) })
                offset += page.results.count
                if offset < page.total && !page.results.isEmpty { continue }
                if page.status == "Stopped" { finished = true; break }
                try await Task.sleep(for: .milliseconds(950))
            }
        } catch {
            if !Task.isCancelled { errors.append("qBittorrent · " + Store.describe(error)) }
        }
        // Only release the temporary job created by this tab. Never enumerate or clear other clients' jobs.
        if let job {
            let cleanup = Task {
                if !finished { try? await api.stopSearch(id: job) }
                try? await api.deleteSearch(id: job)
            }
            await cleanup.value
        }
    }
}
