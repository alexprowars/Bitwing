import Foundation
import Synchronization
import Testing
@testable import TorrentKit

private func file(_ index: Int, _ name: String, _ priority: Int = 1, bytes: Int64 = 10) -> ContentFile {
    ContentFile(index: index, name: name, progress: 0.4, size: bytes, priority: priority, availability: nil)
}

private let show = TMDBTitle(id: 12, kind: .tv, title: "Test: Show", original: "",
                             originalLanguage: nil, metadataLanguage: "en-US", year: 2020, overview: "")
private let movie = TMDBTitle(id: 34, kind: .movie, title: "Film", original: "",
                              originalLanguage: nil, metadataLanguage: "en-US", year: 2001, overview: "")
private let season = TMDBSeason(id: 1202, seasonNumber: 2, episodes: [
    .init(id: 121, episodeNumber: 1, name: "One / two"), .init(id: 122, episodeNumber: 2, name: "Part two")
])

@Test func mediaGroupsMapOriginalIndicesAndFolders() throws {
    let files = [file(40, "Test.Show/S02/Test.Show.S02E02.rus.forced.srt"),
                 file(3, "Test.Show/S02/Test.Show.S02E02.mkv"),
                 file(10, "Test.Show/S01/Test.Show.S01E05.mkv"),
                 file(4, "Test.Show/S02/Test.Show.S02E01.mkv", 0), file(6, "sample.avi"),
                 file(9, "Test.Show/S02/Test.Show.S02E02.eng.srt", 0)]
    let groups = try MediaGroup.parse(files)
    #expect(groups.count == 1)
    let group = try #require(groups.first)
    #expect(group.videos.map(\.id) == [10, 3])
    #expect(group.videos.map(\.season) == [1, 2])
    let video = try #require(group.videos.last)
    let changes = try MediaChange.make(video: video, title: show, season: season)
    let root = "Test Show (2020) [tmdbid-12]/Season 02/Test Show S02E02 - Part two"
    #expect(changes.map(\.path) == [root + ".mkv", root + ".rus.forced.srt"])
    #expect(changes.map(\.id) == [3, 40])
    #expect(changes.allSatisfy { $0.titleID == 12 && $0.seasonID == 1202 && $0.episodeIDs == [122] })
    #expect(try MediaPlan(files: files, changes: changes).changes.count == 2)
    let renamed = [file(3, root + ".mkv"), file(40, root + ".rus.forced.srt")]
    let again = try #require(MediaGroup.parse(renamed).first)
    #expect(again.query == "#12")
    let next = try MediaChange.make(video: again.videos[0], title: show, season: season)
    #expect(try MediaPlan(files: renamed, changes: next).changes.isEmpty)
}

@Test func mediaSeasonSelectionAndUnknownNumbers() throws {
    let files = [file(8, "Test.Show.01.avi"), file(7, "Test.Show.02.avi")]
    let group = try #require(MediaGroup.parse(files).first)
    var video = group.videos[0]
    #expect(video.season == nil && video.episode == 1)
    #expect(throws: MediaError.self) { try MediaChange.make(video: video, title: show, season: season) }
    video.season = 2
    video.episodeEnd = 2
    let range = try MediaChange.make(video: video, title: show, season: season)
    #expect(range[0].episodeIDs == [121, 122])
    #expect(range[0].path.hasSuffix("S02E01-E02.avi"))
    let tagged = try MediaChange.make(video: video, title: show, season: season,
                                      naming: .init(includeSeasonAndEpisodeIDs: true))
    #expect(tagged[0].path == "Test Show (2020) [tmdbid-12]/Season 02 [tmdbid-1202]/Test Show S02E01-E02.avi")
    #expect(tagged[0].episodeIDs == [121, 122])
    video.episodeEnd = 8
    #expect(throws: MediaError.self) { try MediaChange.make(video: video, title: show, season: season) }
    let absolute = try MediaGroup.parse([file(0, "Show/0200-0300/Show 0255.mp4")])[0].videos[0]
    #expect(!absolute.included && absolute.absolute == 255 && absolute.episode == nil)
}

@Test func seasonAndEpisodeIDsNeverBecomeShowSearchIDs() throws {
    let name = "Test Show S02E02 - Part two [tmdbid-122].mkv"
    for parent in ["", "Season 02 [tmdbid-1202]/", "Test Show/Season 02 [tmdbid-1202]/"] {
        let group = try MediaGroup.parse([file(3, parent + name)])[0]
        #expect(group.kind == .tv && group.query == "Test Show")
        #expect(group.videos[0].season == 2 && group.videos[0].episode == 2)
    }
    let complete = "Test Show (2020) [tmdbid-12]/Season 02 [tmdbid-1202]/" + name
    let group = try MediaGroup.parse([file(3, complete)])[0]
    #expect(group.query == "#12")
    let removed = try MediaChange.make(video: group.videos[0], title: show, season: season)
    #expect(removed[0].path == "Test Show (2020) [tmdbid-12]/Season 02/Test Show S02E02 - Part two.mkv")
}

@Test func mediaMoviesPartsAndPathValidation() throws {
    let files = [file(0, "A.2.of.2.avi"), file(1, "A.1.of.2.avi"), file(2, "B.2010.mkv")]
    let groups = try MediaGroup.parse(files)
    #expect(groups.count == 2)
    let changes = try groups[0].videos.flatMap { try MediaChange.make(video: $0, title: movie, season: nil) }
    #expect(changes[0].path == "Film (2001) [tmdbid-34]/Film (2001) [tmdbid-34] - part1.avi")
    let flat = try groups[0].videos.flatMap {
        try MediaChange.make(video: $0, title: movie, season: nil, naming: .init(createMovieFolder: false))
    }
    #expect(flat.map(\.path) == ["Film (2001) [tmdbid-34] - part1.avi", "Film (2001) [tmdbid-34] - part2.avi"])
    let plan = try MediaPlan(files: files, changes: changes)
    #expect(throws: MediaError.self) { try plan.rebased(on: [file(0, "replaced.avi"), files[1], files[2]], allowLayout: false) }
    let nested = files.map { file($0.index, "New/" + $0.name) }
    #expect(try plan.rebased(on: nested.reversed(), allowLayout: true).changes.count == 2)
    #expect(throws: MediaError.self) { try plan.rebased(on: nested, allowLayout: false) }
    #expect(throws: MediaError.self) { try plan.rebased(on: [file(0, files[0].name, 0), files[1], files[2]], allowLayout: true) }
    for path in ["../other.avi", "/other.avi", "A//other.avi", "C:/other.avi", "a\\b.avi", "bad.exe",
                 "A.1.of.2.avi", "b.2010.mkv/other.avi", String(repeating: "я", count: 160) + ".avi"] {
        let invalid = MediaChange(file: files[0], path: path, titleID: 1, seasonID: nil, episodeIDs: [])
        #expect(throws: MediaError.self) { try MediaPlan(files: files, changes: [invalid]) }
    }
    #expect(throws: MediaError.self) { try MediaPlan(files: files + [file(5, changes[0].path, 0)], changes: changes) }
}

private final class MetadataFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        var code = 200
        var body = ""
        if url.host != "api.themoviedb.org" || url.scheme != "https" || url.absoluteString.contains("fixture-secret") ||
            request.value(forHTTPHeaderField: "Authorization") != "Bearer fixture-secret" ||
            request.value(forHTTPHeaderField: "Cookie") != nil || request.value(forHTTPHeaderField: "Referer") != nil {
            code = 401
        } else {
            switch url.path {
            case "/3/authentication": body = #"{"success":true}"#
            case "/3/search/movie":
                guard url.query?.contains("A%2BB%20%26%20C") == true, url.query?.contains("language=ru-RU") == true
                else { code = 400; break }
                body = #"{"results":[{"id":13,"title":"Older"},{"id":12,"title":"Кино","release_date":"2001-01-01","original_title":"A+B & C","original_language":"en"}]}"#
            case "/3/tv/63646":
                body = #"{"id":63646,"name":"Двойник","original_name":"Counterpart","original_language":"en","first_air_date":"2017-12-10"}"#
            case "/3/tv/12": body = #"{"id":12,"name":"Show","seasons":[{"id":21,"season_number":2,"name":"Season 2","episode_count":1}]}"#
            case "/3/tv/12/season/2": body = #"{"id":21,"season_number":2,"episodes":[{"id":41,"episode_number":3,"name":"Pilot"}]}"#
            default: code = 429
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func originalShowNameInPathsAndSubtitlesIsStable() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MetadataFixture.self]
    let api = TMDBClient(token: "fixture-secret", language: "ru-RU", session: URLSession(configuration: config))
    let source = "Counterpart.S01.1080p.AMZN/Counterpart.S01E01.1080p.AMZN"
    let files = [file(1, source + ".mkv"), file(2, source + ".rus.srt")]
    let video = try MediaGroup.parse(files)[0].videos[0]
    let titles = try await api.search("#63646", kind: .tv)
    let title = try #require(titles.first)
    #expect(title.displayName == "Двойник (Counterpart) (2017)")
    let first = TMDBSeason(id: 69655, seasonNumber: 1, episodes: [
        .init(id: 1390062, episodeNumber: 1, name: "Рубеж")
    ])
    let changes = try MediaChange.make(video: video, title: title, season: first)
    let path = "Двойник (Counterpart) (2017) [tmdbid-63646]/Season 01/Двойник (Counterpart) S01E01 - Рубеж"
    #expect(changes.map(\.path) == [path + ".mkv", path + ".rus.srt"])
    let renamed = changes.map { file($0.id, $0.path) }
    let again = try MediaGroup.parse(renamed)[0]
    #expect(again.query == "#63646")
    let proposed = try MediaChange.make(video: again.videos[0], title: title, season: first)
    #expect(proposed.count == 2 && proposed.allSatisfy { !$0.changed })
}

@Test func originalTitleRequiresDifferentLanguagesAndDistinctNames() {
    func display(_ local: String, _ original: String, _ language: String?, _ locale: String) -> String {
        TMDBTitle(id: 1, kind: .movie, title: local, original: original, originalLanguage: language,
                  metadataLanguage: locale, year: nil, overview: "").displayName
    }
    #expect(display("New title", "Old title", "en", "en-US") == "New title")
    #expect(display("Название", "Другое", "ru", "ru-RU") == "Название")
    #expect(display("Movie", "Фильм", "ru", "en-US") == "Movie (Фильм)")
    #expect(display("Solaris", "SOLARIS", "en", "ru-RU") == "Solaris")
    #expect(display("Кино", "", "en", "ru-RU") == "Кино")
    #expect(display("Кино", "Movie", nil, "ru-RU") == "Кино")
    #expect(display("Кино", "Movie", "xx", "ru-RU") == "Кино")
    #expect(display("Кино (Movie)", "Movie", "en", "ru-RU") == "Кино (Movie)")
}

@Test func originalTitleIsSanitizedAndFitsTheFileName() throws {
    let files = [file(1, "Example.2020.mp4")]
    let video = try MediaGroup.parse(files)[0].videos[0]
    let title = TMDBTitle(id: 42, kind: .movie, title: String(repeating: "Я", count: 100),
                          original: "空/海: " + String(repeating: "星", count: 90), originalLanguage: "ja",
                          metadataLanguage: "ru-RU", year: 2020, overview: "")
    let changes = try MediaChange.make(video: video, title: title, season: nil)
    let root = try #require(changes.first?.path.components(separatedBy: "/").first)
    #expect(root.contains(" (空 海 ") && root.hasSuffix(") (2020) [tmdbid-42]"))
    #expect(changes[0].path == root + "/" + root + ".mp4")
    #expect(try MediaPlan(files: files, changes: changes).changes.count == 1)
}

@Test func tmdbRequestsAndDecoding() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MetadataFixture.self]
    let session = URLSession(configuration: config)
    let api = TMDBClient(token: "fixture-secret", language: "ru-RU", session: session)
    try await api.verify()
    let results = try await api.search("A+B & C", kind: .movie, year: 2001)
    #expect(results.map(\.id) == [12, 13])
    #expect(results.first?.displayName == "Кино (A+B & C) (2001)")
    let film = try #require(results.first)
    let video = try MediaGroup.parse([file(0, "Movie.2001.mkv")])[0].videos[0]
    let path = try MediaChange.make(video: video, title: film, season: nil)[0].path
    #expect(path == "Кино (A+B & C) (2001) [tmdbid-12]/Кино (A+B & C) (2001) [tmdbid-12].mkv")
    let byID = try await api.search("#12", kind: .tv)
    #expect(byID.first?.title == "Show")
    let seasons = try await api.seasons(12)
    let detail = try await api.season(seasons[0], show: 12)
    #expect(detail.id == 21 && detail.episodes[0].id == 41)
    await #expect(throws: TMDBError.self) { try await api.search("Test", kind: .tv) }
    let invalid = TMDBClient(token: "bad\r\nheader", language: "ru-RU", session: session)
    await #expect(throws: TMDBError.self) { try await invalid.verify() }
}
