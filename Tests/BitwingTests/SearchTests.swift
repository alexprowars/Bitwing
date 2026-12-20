import Foundation
import Synchronization
import Testing
import TorrentKit
@testable import Bitwing

private final class SearchServer: URLProtocol, @unchecked Sendable {
    static let commands = Mutex<[String: [String]]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func body() -> String {
        if let data = request.httpBody { return String(decoding: data, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var storage = [UInt8](repeating: 0, count: 512)
        let count = stream.read(&storage, maxLength: storage.count)
        return String(decoding: storage.prefix(max(0, count)), as: UTF8.self)
    }

    override func startLoading() {
        let url = request.url!
        let host = url.host!
        let path = url.path
        let post = request.httpMethod == "POST"
        let content = post ? body() : ""
        let history = Self.commands.withLock { state in
            if post { state[host, default: []].append(url.lastPathComponent + "?" + content) }
            return state[host, default: []]
        }
        let enabled = !history.contains("enablePlugin?names=example&enable=false")
        var output = ""
        var status = 200
        switch (post, path) {
        case (false, "/prefix/api/v2/app/version"): output = "v5.3.1"
        case (false, "/prefix/api/v2/app/webapiVersion"): output = "2.16.2"
        case (false, "/prefix/api/v2/search/plugins"):
            output = """
            [{"name":"example","fullName":"Example","version":"1.0","enabled":\(enabled),
              "supportedCategories":[{"id":"software","name":"Software"}]},
             {"name":"books","fullName":"Books","version":"1.2","enabled":true,
              "supportedCategories":[{"id":"books","name":"Books"}]},
             {"name":"offline","fullName":"Offline","version":"1.3","enabled":false,"supportedCategories":[]}]
            """
        case (true, "/prefix/api/v2/search/start"):
            switch content {
            case "pattern=A%2BB%20%26%20C&plugins=example&category=software": output = #"{"id":11}"#
            case "pattern=B&plugins=books%7Cexample&category=all": output = #"{"id":22}"#
            case "pattern=expired&plugins=books%7Cexample&category=all": output = #"{"id":33}"#
            default: status = 409
            }
        case (false, "/prefix/api/v2/search/results"):
            let record = #"{"fileName":"ISO","fileSize":2048,"nbSeeders":1,"nbLeechers":0,"pubDate":100,"engineName":"example","fileUrl":"https://tracker.invalid/get"}"#
            switch url.query {
            case "id=11&offset=0&limit=300": output = #"{"status":"Stopped","total":2,"results":[\#(record)]}"#
            case "id=11&offset=1&limit=300": output = #"{"status":"Stopped","total":2,"results":[\#(record)]}"#
            case "id=22&offset=0&limit=300": output = #"{"status":"Running","total":1,"results":[\#(record)]}"#
            case "id=22&offset=1&limit=300": output = #"{"status":"Running","total":1,"results":[]}"#
            default: status = 404
            }
        case (true, "/prefix/api/v2/search/stop"), (true, "/prefix/api/v2/search/delete"),
             (true, "/prefix/api/v2/search/enablePlugin"): break
        default: status = 404
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(output.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor private func searchStore(_ host: String) throws -> Store {
    let profile = try Connection(base: Connection.address("https://\(host)/prefix"), authentication: .anonymous)
    var book = ServerBook()
    book.save(profile, select: true)
    let store = Store(access: StoreAccess(load: { book }, save: { book = $0 }, api: { profile in
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SearchServer.self]
        return API(profile, session: URLSession(configuration: config))
    }))
    try store.loadProfiles()
    store.showSearch()
    return store
}

@Test @MainActor func tabsPageIndependentlyAndOnlyCancelTheirOwnJob() async throws {
    let store = try searchStore("tabs.invalid")
    let workspace = store.searches
    let first = try #require(workspace.active)
    await first.catalog.load()
    #expect(first.options.map(\.id) == ["books", "example"])
    first.category = "software"
    first.pattern = "  A+B & C "
    #expect(first.enabled == ["example"])
    first.start()
    store.showSearch(new: true)
    let other = try #require(workspace.active)
    #expect(first !== other && first.catalog === other.catalog)
    other.category = "all"
    other.pattern = "B"
    other.start()
    for _ in 0..<200 where first.running || other.hits.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
    #expect(first.hits.count == 2 && first.errors.isEmpty && !first.running)
    #expect(other.hits.count == 1 && other.running)
    workspace.close(other)
    for _ in 0..<200 where other.running { try await Task.sleep(for: .milliseconds(10)) }
    #expect(workspace.active === first && other.stopped && other.errors.isEmpty)
    let jobs = SearchServer.commands.withLock { $0["tabs.invalid"] ?? [] }.filter { !$0.hasPrefix("start?") }
    #expect(jobs == ["delete?id=11", "stop?id=22", "delete?id=22"])
    let hit = try #require(first.hits.first)
    store.preview(hit, on: first.catalog.server)
    #expect(store.sheet == .add && store.searchImport?.server == first.catalog.server)
    guard case .plugin(let url, let name) = store.searchImport?.source else {
        Issue.record("Expected an unsubmitted search preview")
        return
    }
    #expect(url == "https://tracker.invalid/get" && name == "example")
    store.sheet = nil
    store.didDismissSheet()
    #expect(store.searchImport == nil)
}

@Test @MainActor func pluginChangesReadBackBeforeBecomingSearchSources() async throws {
    let store = try searchStore("plugins.invalid")
    let tab = try #require(store.searches.active)
    await tab.catalog.load()
    tab.customSources = ["example", "offline"]
    #expect(tab.enabled == ["example"])
    await tab.catalog.apply(.enable("example", false))
    #expect(tab.catalog.error == nil && tab.enabled.isEmpty && tab.options.map(\.id) == ["books"])
    tab.pattern = "B"
    tab.start()
    #expect(!tab.running)
    #expect(SearchServer.commands.withLock { $0["plugins.invalid"] } == ["enablePlugin?names=example&enable=false"])
}

@Test @MainActor func expiredAndRejectedSearchRequestsAreReported() async throws {
    let store = try searchStore("errors.invalid")
    let tab = try #require(store.searches.active)
    await tab.catalog.load()
    let api = tab.catalog.api
    await #expect(throws: SearchFailure.failed) {
        try await api.startSearch("declined", plugins: ["example"], category: "all")
    }
    let id = try await api.startSearch("expired", plugins: ["books", "example"], category: "all")
    await #expect(throws: SearchFailure.expired) { try await api.searchPage(id: id, offset: 0) }
}
