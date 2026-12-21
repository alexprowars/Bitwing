import Foundation
import Observation
import TorrentKit

struct MediaInput: Identifiable, Sendable {
    let id: UUID
    let name: String
    let files: [ContentFile]
}

@MainActor @Observable
final class MediaProgress {
    private(set) var count = 0
    private(set) var total = 0

    func update(_ count: Int, _ total: Int) {
        self.count = count
        self.total = total
    }

    func add(_ draft: TorrentDraft, options: DownloadOptions, plan: MediaPlan, using api: API) async throws {
        update(0, plan.changes.count)
        defer { update(0, 0) }
        try await api.addMedia(draft, options: options, plan: plan) { [self] done, total in
            await update(done, total)
        }
    }
}

@MainActor @Observable
final class MediaFlow: Identifiable {
    enum Step { case search, mapping, review }
    struct Work: Sendable {
        let input: MediaInput
        let group: MediaGroup
    }

    private struct Mapping {
        let query: String
        let results: [TMDBTitle]
        let title: TMDBTitle
        let seasons: [TMDBSeasonInfo]
        let loaded: [Int: TMDBSeason]
        let videos: [MediaVideo]
    }

    @ObservationIgnored private var history = [Int: Mapping]()
    private let client: TMDBClient
    private let naming: MediaNamingOptions
    let inputs: [MediaInput]
    private(set) var works = [Work]()
    private(set) var position = 0
    private(set) var step = Step.search
    private(set) var busy = true
    private(set) var results = [TMDBTitle]()
    private(set) var selected: TMDBTitle?
    private(set) var seasons = [TMDBSeasonInfo]()
    private(set) var loaded = [Int: TMDBSeason]()
    private(set) var plans = [UUID: MediaPlan]()
    private(set) var choices = [Int: [MediaChange]]()
    private(set) var error: String?
    var query = ""
    var kind = MediaKind.movie
    var videos = [MediaVideo]()
    var request = UUID()
    private var initialized = false
    private var searchYear: Int?

    init(inputs: [MediaInput], client: TMDBClient, naming: MediaNamingOptions) {
        self.inputs = inputs
        self.client = client
        self.naming = naming
    }

    var current: Work? { works.indices.contains(position) ? works[position] : nil }
    var selectedCount: Int { videos.count { $0.included } }
    var changeCount: Int { plans.values.reduce(0) { $0 + $1.changes.count } }

    func run(_ id: UUID) async {
        guard id == request, !Task.isCancelled else { return }
        busy = true
        error = nil
        defer { if id == request { busy = false } }
        do {
            if !initialized {
                let sources = inputs
                let parsed = try await Task.detached(priority: .userInitiated) {
                    try sources.flatMap { input in
                        try MediaGroup.parse(input.files).map { Work(input: input, group: $0) }
                    }
                }.value
                guard !Task.isCancelled, id == request else { return }
                works = parsed
                initialized = true
                guard !parsed.isEmpty else { step = .review; return }
                reset()
            }
            switch step {
            case .search:
                let found = try await client.search(query, kind: kind, year: searchYear)
                guard !Task.isCancelled, id == request else { return }
                results = found
                if found.isEmpty, !query.isEmpty { error = L("Ничего не найдено. Измените название или тип.") }
            case .mapping:
                guard let selected, selected.kind == .tv else { return }
                if seasons.isEmpty {
                    let info = try await client.seasons(selected.id)
                    guard !Task.isCancelled, id == request else { return }
                    seasons = info
                    let regular = info.filter { $0.seasonNumber > 0 }
                    if regular.count == 1, let only = regular.first {
                        for i in videos.indices where videos[i].season == nil && videos[i].absolute == nil {
                            videos[i].season = only.seasonNumber
                        }
                    }
                }
                let requested = Set(videos.compactMap(\.season))
                for info in seasons where requested.contains(info.seasonNumber) && loaded[info.seasonNumber] == nil {
                    let data = try await client.season(info, show: selected.id)
                    guard !Task.isCancelled, id == request else { return }
                    loaded[info.seasonNumber] = data
                }
            case .review: break
            }
        } catch {
            if id == request && !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func reset() {
        guard let group = current?.group else { return }
        step = .search
        kind = group.kind
        query = group.query
        searchYear = group.year
        results = []
        selected = nil
        videos = group.videos
        seasons = []
        loaded = [:]
        error = nil
    }

    func refresh() { busy = true; error = nil; request = UUID() }

    func search() {
        results = []
        searchYear = nil
        refresh()
    }

    func choose(_ title: TMDBTitle) {
        guard let group = current?.group else { return }
        selected = title
        seasons = []
        loaded = [:]
        videos = group.videos
        if title.kind != group.kind {
            for i in videos.indices { videos[i].included = videos.count == 1 }
        }
        step = .mapping
        refresh()
    }

    func assign(season: Int, to fileID: Int? = nil, directory: String? = nil, missingOnly: Bool = false) {
        for i in videos.indices where (fileID == nil || videos[i].id == fileID) &&
            (directory == nil || videos[i].directory == directory) && (!missingOnly || videos[i].season == nil) {
            videos[i].season = season
        }
        refresh()
    }

    func mapping(for video: MediaVideo) throws -> [MediaChange] {
        guard let selected else { throw MediaError.mapping }
        return try MediaChange.make(video: video, title: selected, season: video.season.flatMap { loaded[$0] },
                                    naming: naming)
    }

    private func validate(_ items: [Int: [MediaChange]]) throws -> [UUID: MediaPlan] {
        var output = [UUID: MediaPlan]()
        var destinations = Set(inputs.flatMap { input in input.files.map { $0.name.lowercased() } })
        for input in inputs {
            let changes = works.indices.filter { works[$0].input.id == input.id }.flatMap { items[$0] ?? [] }
            guard !changes.isEmpty else { continue }
            let plan = try MediaPlan(files: input.files, changes: changes)
            for change in plan.changes where !destinations.insert(change.path.lowercased()).inserted {
                throw MediaError.collision(change.path)
            }
            if !plan.changes.isEmpty { output[input.id] = plan }
        }
        return output
    }

    private func showCurrentWork() {
        if let saved = history[position] {
            query = saved.query
            kind = saved.title.kind
            searchYear = nil
            results = saved.results
            selected = saved.title
            seasons = saved.seasons
            loaded = saved.loaded
            videos = saved.videos
            step = .mapping
            error = nil
        } else {
            reset()
            refresh()
        }
    }

    func advance(skip: Bool) {
        guard current != nil else { return }
        do {
            var next = choices
            next[position] = skip ? [] : try videos.filter(\.included).flatMap { try mapping(for: $0) }
            let reviewed = try validate(next)
            if let selected, !skip {
                history[position] = Mapping(query: query, results: results, title: selected, seasons: seasons,
                                            loaded: loaded, videos: videos)
            } else {
                history[position] = nil
            }
            choices = next
            plans = reviewed
            position += 1
            if position == works.count {
                step = .review
                error = nil
            } else {
                showCurrentWork()
            }
        } catch { self.error = error.localizedDescription }
    }

    func back() {
        error = nil
        if step == .mapping {
            step = .search
            selected = nil
        } else if position > 0 {
            position -= 1
            choices[position] = nil
            plans = [:]
            showCurrentWork()
        }
    }
}
