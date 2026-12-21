import Foundation
import Testing
@testable import Bitwing
@testable import TorrentKit

private final class MediaFlowFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let russian = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "language" })?.value == "ru-RU"
        let show = russian ? "Сериал" : "Show"
        let json: String
        switch url.path {
        case "/3/search/tv":
            json = #"{"results":[{"id":11,"name":"\#(show)","original_name":"Show","original_language":"en","first_air_date":"2010-01-03"}]}"#
        case "/3/tv/11":
            let first = russian ? "Первый" : "One"
            json = #"{"id":11,"name":"\#(show)","original_name":"Show","original_language":"en","first_air_date":"2010-01-03","seasons":[{"id":71,"season_number":1,"name":"\#(first)","episode_count":1},{"id":72,"season_number":2,"name":"Two","episode_count":2}]}"#
        case "/3/tv/11/season/1":
            let pilot = russian ? "Пилот" : "Pilot"
            json = #"{"id":71,"season_number":1,"episodes":[{"id":81,"episode_number":1,"name":"\#(pilot)"}]}"#
        case "/3/tv/11/season/2":
            json = #"{"id":72,"season_number":2,"episodes":[{"id":82,"episode_number":1,"name":"First"},{"id":83,"episode_number":2,"name":"Second"}]}"#
        case "/3/search/movie":
            let film = russian ? "Фильм" : "Film"
            json = #"{"results":[{"id":15,"title":"\#(film)","original_title":"Film","original_language":"en","release_date":"2002-01-01"}]}"#
        case "/3/movie/16":
            json = #"{"id":16,"title":"New Film","release_date":"2003-01-01"}"#
        default: json = "{}"
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func input(_ paths: [String]) -> MediaInput {
    let files = paths.enumerated().map {
        ContentFile(index: $0.offset, name: $0.element, progress: 0, size: 10, priority: 1, availability: nil)
    }
    return MediaInput(id: UUID(), name: "Release", files: files)
}

@MainActor private func wizard(_ inputs: [MediaInput], naming: MediaNamingOptions = .init(),
                               language: String = "en-US") async -> MediaFlow {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MediaFlowFixture.self]
    let client = TMDBClient(token: "test", language: language, session: URLSession(configuration: config))
    let flow = MediaFlow(inputs: inputs, client: client, naming: naming)
    await flow.run(flow.request)
    return flow
}

@Test @MainActor func tmdbPreferencesAreIndependentOfInterfaceLanguage() throws {
    let suite = "BitwingTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("en", forKey: AppLanguage.key)
    let settings = MediaSettings(defaults: defaults)
    #expect(settings.metadataLanguage == .app && !settings.includeSeasonAndEpisodeIDs)
    #expect(settings.metadataLanguage.code(for: .ru) == "ru-RU")
    #expect(settings.metadataLanguage.code(for: .en) == "en-US")
    #expect(settings.metadataLanguage.code(for: .system) == AppLanguage.system.metadataLanguage)
    #expect(GeneralSection.matching("язык метаданных") == [.media])
    #expect(GeneralSection.matching("ID TMDB") == [.media])
    settings.metadataLanguage = .ru
    settings.includeSeasonAndEpisodeIDs = true
    let restored = MediaSettings(defaults: defaults)
    #expect(restored.metadataLanguage.code(for: .en) == "ru-RU")
    #expect(restored.naming.includeSeasonAndEpisodeIDs)
    #expect(defaults.string(forKey: AppLanguage.key) == "en")
    restored.metadataLanguage = .en
    #expect(MediaSettings(defaults: defaults).metadataLanguage.code(for: .ru) == "en-US")
    restored.metadataLanguage = .app
    restored.includeSeasonAndEpisodeIDs = false
    let reset = MediaSettings(defaults: defaults)
    #expect(reset.metadataLanguage == .app && !reset.naming.includeSeasonAndEpisodeIDs)
    #expect(reset.createMovieFolder)
}

@Test @MainActor func tmdbLanguageAndSeasonIDsReachWizardPreviewAndPlan() async throws {
    let options = MediaNamingOptions(includeSeasonAndEpisodeIDs: true)
    let language = TMDBLanguage.ru.code(for: .en)
    let show = input(["Show.S01E01.mkv", "Show.S01E01.rus.forced.srt"])
    let film = input(["Film.2002.mkv"])
    let flow = await wizard([show, film], naming: options, language: language)
    let title = try #require(flow.results.first)
    #expect(title.displayName == "Сериал (Show) (2010)")
    flow.choose(title)
    await flow.run(flow.request)
    #expect(flow.seasons.first?.name == "Первый")
    let base = "Сериал (Show) (2010) [tmdbid-11]/Season 01 [tmdbid-71]/Сериал (Show) S01E01 - Пилот [tmdbid-81]"
    let files = [base + ".mkv", base + ".rus.forced.srt"]
    let preview = try flow.mapping(for: flow.videos[0])
    #expect(preview.map(\.path) == files)
    flow.advance(skip: false)
    await flow.run(flow.request)
    flow.choose(try #require(flow.results.first))
    await flow.run(flow.request)
    flow.advance(skip: false)
    #expect(flow.step == .review && flow.error == nil)
    #expect(flow.plans[show.id]?.changes.map(\.path) == files)
    let movie = "Фильм (Film) (2002) [tmdbid-15]"
    #expect(flow.plans[film.id]?.changes.first?.path == movie + "/" + movie + ".mkv")

    let again = await wizard([input(files)], naming: options, language: language)
    #expect(again.query == "#11")
    again.choose(try #require(again.results.first))
    await again.run(again.request)
    again.advance(skip: false)
    #expect(again.step == .review && again.changeCount == 0)
    #expect(again.choices[0]?.map(\.path) == files)
}

@Test @MainActor func movieFolderSettingPersistsAndControlsReviewedPaths() async throws {
    let suite = "BitwingTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = MediaSettings(defaults: defaults)
    #expect(settings.createMovieFolder)
    #expect(GeneralSection.matching("папку для фильма") == [.media])
    let movie = input(["Release/Film.2002.mkv", "Release/Film.2002.rus.srt"])
    let name = "Film (2002) [tmdbid-15]"
    for enabled in [true, false, true] {
        settings.createMovieFolder = enabled
        let restored = MediaSettings(defaults: defaults)
        #expect(restored.createMovieFolder == enabled)
        let flow = await wizard([movie], naming: restored.naming)
        flow.choose(try #require(flow.results.first))
        await flow.run(flow.request)
        let base = enabled ? name + "/" + name : name
        let paths = [base + ".mkv", base + ".rus.srt"]
        let preview = try flow.mapping(for: flow.videos[0])
        #expect(preview.map(\.path) == paths)
        flow.advance(skip: false)
        #expect(flow.plans[movie.id]?.changes.map(\.path) == paths)
    }
}

@Test @MainActor func mediaWizardHandlesSeasonFoldersAndManualCorrections() async throws {
    let show = input(["Show/Season 01/01.mkv", "Show/Season 02/02.mkv", "Show/Season 02/02.eng.srt"])
    let flow = await wizard([show], naming: .init(createMovieFolder: false))
    #expect(flow.works.count == 1 && flow.kind == .tv && flow.query == "Show")
    flow.choose(try #require(flow.results.first))
    await flow.run(flow.request)
    #expect(flow.videos.map(\.season) == [1, 2])
    #expect(flow.loaded.count == 2 && flow.error == nil)
    flow.videos[1].episode = 9
    flow.advance(skip: false)
    #expect(flow.step == .mapping && flow.error != nil && flow.plans.isEmpty)
    flow.videos[1].episode = 2
    flow.advance(skip: false)
    #expect(flow.step == .review && flow.error == nil)
    let changes = try #require(flow.plans[show.id]?.changes)
    #expect(changes.map(\.seasonID) == [71, 72, 72])
    #expect(changes.map(\.episodeIDs) == [[81], [83], [83]])
    #expect(changes.last?.path == "Show (2010) [tmdbid-11]/Season 02/Show S02E02 - Second.eng.srt")
    flow.back()
    #expect(flow.step == .mapping && flow.selected?.id == 11 && flow.loaded.count == 2)
    flow.videos[1].episode = 1
    flow.advance(skip: false)
    flow.back()
    #expect(flow.videos[1].episode == 1)
    flow.advance(skip: false)
    #expect(flow.plans[show.id]?.changes.last?.episodeIDs == [82])
}

@Test @MainActor func mediaWizardHandlesManualSeasonAndPartialRename() async throws {
    let release = input(["Show (2010) [tmdbid-11]/Season 02/Show S02E01 - First.mkv",
                         "Show.01.mkv", "Show.02.mkv"])
    let flow = await wizard([release])
    #expect(flow.query == "#11")
    flow.choose(try #require(flow.results.first))
    await flow.run(flow.request)
    flow.advance(skip: false)
    await flow.run(flow.request)
    #expect(flow.kind == .tv && flow.position == 1)
    flow.choose(try #require(flow.results.first))
    await flow.run(flow.request)
    flow.assign(season: 2, missingOnly: true)
    await flow.run(flow.request)
    #expect(flow.videos.allSatisfy { $0.season == 2 })
    flow.advance(skip: false)
    #expect(flow.error != nil && flow.step == .mapping)
    flow.videos[0].included = false
    flow.advance(skip: false)
    #expect(flow.step == .review && flow.changeCount == 1)
    #expect(flow.plans[release.id]?.changes.first?.file.name == "Show.02.mkv")
}

@Test @MainActor func mediaWizardChecksBatchCollisionsAndBacktracking() async throws {
    let a = input(["A.Movie.2002.mkv"])
    let b = input(["B.Movie.2002.mkv"])
    let flow = await wizard([a, b])
    for _ in 0..<2 {
        flow.choose(try #require(flow.results.first))
        await flow.run(flow.request)
        flow.advance(skip: false)
        if flow.step == .search { await flow.run(flow.request) }
    }
    #expect(flow.step == .mapping && flow.error != nil)
    flow.back()
    flow.query = "#16"
    flow.search()
    await flow.run(flow.request)
    flow.choose(try #require(flow.results.first))
    await flow.run(flow.request)
    flow.advance(skip: false)
    #expect(flow.step == .review && flow.plans.count == 2)
    #expect(flow.plans[b.id]?.changes.first?.titleID == 16)
    flow.back()
    #expect(flow.step == .mapping && flow.selected?.id == 16 && flow.query == "#16")
    flow.advance(skip: true)
    #expect(flow.step == .review && flow.plans.count == 1 && flow.plans[b.id] == nil)
    let empty = await wizard([input(["notes.txt", "Sample.avi"])])
    #expect(empty.step == .review && empty.works.isEmpty && empty.plans.isEmpty)
}
