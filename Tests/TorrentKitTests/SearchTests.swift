import Foundation
import Testing
@testable import TorrentKit

private func hit(_ title: String, _ link: SearchLink = .unavailable, mb: Int? = 1, seeds: Int? = 1) -> SearchHit {
    SearchHit(title: title, engine: "Sample", bytes: mb.map { Int64($0) * 1_048_576 }, seeds: seeds,
              leeches: nil, published: nil, page: nil, link: link)
}

@Test func groupByHashKeepsAllVersionsAndPrefersMoreSeeds() throws {
    let hex = "magnet:?xt=urn:btih:" + String(repeating: "0", count: 40)
    let base32 = "magnet:?xt=urn:btih:" + String(repeating: "A", count: 32)
    let v2 = "magnet:?xt=urn:btmh:1220" + String(repeating: "f", count: 64)
    let preferred = hit("ISO copy", .magnet(base32), seeds: 17)
    let results = [hit("ISO", .magnet(hex)), preferred, hit("ISO", .magnet(v2))]
    var filter = SearchFilter()
    let rows = filter.rows(results)
    #expect(rows.count == 2)
    let group = try #require(rows.first { $0.alternatives != nil })
    #expect(group.hit == preferred)
    #expect(group.alternatives?.map(\.hit) == [preferred, results[0]])
    #expect(results.last?.infoHash == String(repeating: "f", count: 64))
    filter.grouped = false
    #expect(filter.rows(results).map(\.hit) == results)
}

@Test func sizeAndNameFallbackOnlyGroupsKnownSizes() {
    let results = [hit("Ubuntu ISO"), hit("ubuntu  iso "), hit("Ubuntu ISO", mb: 2),
                   hit("Ubuntu ISO", mb: nil), hit("Ubuntu ISO", mb: nil)]
    #expect(SearchFilter().rows(results).count == 4)
}

@Test func filteringUnderstandsLocalizedSizesAndUnknownCounts() {
    let found = hit("Ubuntu 2", mb: 2, seeds: 10)
    let all = [found, hit("Ubuntu 1", mb: 1, seeds: 11), hit("Ubuntu 3", mb: 3, seeds: 12),
               hit("Ubuntu 4", mb: 2, seeds: nil), hit("Linux", mb: 2, seeds: 20), hit("Ubuntu 5", mb: nil)]
    var filter = SearchFilter()
    filter.text = "  UBUNTU "
    filter.minimum = "1,5"
    filter.maximum = "2.5"
    filter.minimumSeeds = "10"
    #expect(filter.rows(all).map(\.hit) == [found])
    filter.minimum = "3"
    #expect(!filter.valid && filter.rows(all).isEmpty)
    filter.minimum = "inf"
    #expect(!filter.valid)
    filter.minimum = ""
    filter.minimumSeeds = "-1"
    #expect(!filter.valid)
}

@Test func resultKeepsDownloadPrivateAndOnlyOpensWebPages() throws {
    let data = Data(#"{"fileName":"ISO %7C Linux","engineName":"example","fileUrl":"https://tracker.invalid/t?id=1","descrLink":"https://tracker.invalid/?passkey=test","pubDate":-1,"nbSeeders":-1}"#.utf8)
    let record = try JSONDecoder().decode(SearchPage.Record.self, from: data)
    let result = SearchHit(record, engines: ["example": "Example"])
    #expect(result.title == "ISO | Linux" && result.engine == "Example")
    #expect(result.link == .plugin(record.fileUrl, downloader: "example"))
    #expect(result.page == nil && result.published == 0 && result.seeds == -1)
    #expect(SearchHit(record, engines: [:]).link == .unavailable)
    for link in ["file:///tmp/test", "javascript:void()", "https://test@example.invalid", "https://example.invalid\n"] {
        #expect(SearchLink.web(link) == nil)
    }
    #expect(SearchLink.descriptionURL("https://example.invalid/page?id=45") != nil)
}

@Test func installationAcceptsOnlySingleHTTPSPluginURL() {
    for link in ["http://test.invalid/plugin.py", "https://test.invalid/plugin.py#test", "https://test.invalid/a.txt",
                 "https://test.invalid/one.py|https://test.invalid/two.py", "https://user:test@test.invalid/p.py"] {
        #expect(SearchPlugin.installURL(link) == nil)
    }
    #expect(SearchPlugin.installURL("https://test.invalid/plugin.py") != nil)
}
