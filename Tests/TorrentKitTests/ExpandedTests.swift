import Foundation
import Synchronization
import Testing
@testable import TorrentKit

private let testHash = String(repeating: "1", count: 40)
private let token = "qbt_" + String(repeating: "x", count: 28)

private final class LocalResponse: URLProtocol, @unchecked Sendable {
    static let posts = Mutex<[String: [String: String]]>([:])
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let method = url.lastPathComponent
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buf = [UInt8](repeating: 0, count: 4096)
            while true {
                let read = stream.read(&buf, maxLength: buf.count)
                if read <= 0 { break }
                body.append(contentsOf: buf.prefix(read))
            }
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        var status = 200
        var output = ""
        if request.value(forHTTPHeaderField: "Authorization") != "Bearer " + token || url.host != "test.invalid" {
            status = 401
        } else if method == "downloadFile" {
            if query.first?.value != testHash || request.httpMethod != "GET" { status = 400 }
            switch query.last?.value {
            case "2": output = "payload"
            case "3": output = "short"
            case "4": status = 409
            default: status = 404
            }
        } else if request.httpMethod == "POST" {
            let text = String(decoding: body, as: UTF8.self)
            let fields = text.split(separator: "&").compactMap { part -> (String, String)? in
                let split = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard split.count == 2 else { return nil }
                return (String(split[0]), String(split[1]).removingPercentEncoding ?? "")
            }
            Self.posts.withLock { $0[method] = Dictionary(fields, uniquingKeysWith: { _, b in b }) }
        } else {
            switch method {
            case "items":
                if query.first?.value != "true" { status = 400 }
                output =
                    #"{"Folder":{"News":{"url":"https://feed.invalid/rss","articles":[{"id":"guid/1","title":"Test","torrentURL":"https://feed.invalid/test.torrent"},{"id":"2","isRead":true}]}}}"#
            case "rules": output = "{}"
            case "categories":
                output =
                    #"{"Data":{"name":"Data","savePath":"/data","download_path":false,"ratio_limit":2,"seeding_time_limit":-1}}"#
            case "matchingArticles": output = #"{"News":["Test"]}"#
            case "getDirectoryContent": output = #"["/data/10","/data/2"]"#
            default: status = 404
            }
        }
        let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/octet-stream", "Content-Length": String(output.utf8.count)])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(output.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func client() throws -> API {
    let conf = URLSessionConfiguration.ephemeral
    conf.protocolClasses = [LocalResponse.self]
    return try API(
        Connection(address: "https://test.invalid/prefix", key: token), session: URLSession(configuration: conf))
}

@Test func downloadCommitsCompleteFilesOnly() async throws {
    let api = try client()
    let fs = FileManager.default
    let folder = fs.temporaryDirectory.appending(component: UUID().uuidString)
    try fs.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fs.removeItem(at: folder) }
    let url = folder.appending(component: "output.txt")
    func get(_ index: Int, progress: Double = 1, replace: Bool = true) async throws {
        let file = ContentFile(
            index: index, name: "../other.txt", progress: progress, size: 7, priority: 1, availability: nil)
        #expect(file.suggestedName == "other.txt")
        try await api.downloadFile(file, hash: testHash, to: url, replace: replace) { _ in }
    }
    try Data("original".utf8).write(to: url)
    for index in [3, 4] {
        await #expect(throws: OptionError.incomplete) { try await get(index) }
    }
    await #expect(throws: ClientError.files) { try await get(2, progress: 0.99) }
    await #expect(throws: (any Error).self) { try await get(2, replace: false) }
    #expect(try String(contentsOf: url, encoding: .utf8) == "original")
    try await get(2)
    #expect(try String(contentsOf: url, encoding: .utf8) == "payload")
}

@Test func parametersForAdvancedAdd() throws {
    var o = DownloadOptions()
    o.rename = " Archive "
    o.category = "A/B"
    o.tags = "One, two,One"
    o.path = "/storage"
    o.temporary = .custom
    o.temporaryPath = "/temp"
    o.uploadLimit = "2,5"
    o.downloadLimit = "110"
    o.seedMode = true
    o.forced = true
    o.stopCondition = "FilesChecked"
    o.layout = "Subfolder"
    o.limits.ratio = "1,4"
    o.limits.seeding = "150"
    o.limits.inactive = "-1"
    o.limits.mode = "MatchAll"
    let f = Dictionary(uniqueKeysWithValues: try o.parameters())
    #expect(f["rename"] == "Archive" && f["tags"] == "One,two" && f["category"] == "A/B")
    #expect(f["forced"] == "true" && f["seedMode"] == "true" && f["autoTMM"] == "false")
    #expect(f["upLimit"] == "2560" && f["dlLimit"] == "112640" && f["useDownloadPath"] == "true")
    #expect(f["downloadPath"] == "/temp" && f["stopCondition"] == "FilesChecked" && f["contentLayout"] == "Subfolder")
    #expect(f["shareLimitsMode"] == "MatchAll" && f["ratioLimit"] == "1.4" && f["seedingTimeLimit"] == "150")
    o.management = .automatic
    o.start = false
    let auto = Dictionary(uniqueKeysWithValues: try o.parameters())
    #expect(auto["autoTMM"] == "true" && auto["downloadPath"] == nil && auto["savepath"] == nil && auto["forced"] == nil)
}

@Test func advancedAddRejectsMalformedParameters() throws {
    var o = DownloadOptions()
    o.downloadLimit = "nan"
    #expect(o.validationError != nil)
    o.downloadLimit = "0"
    o.limits.ratio = "-5"
    #expect(o.validationError != nil)
    o.limits.ratio = ""
    o.temporary = .custom
    #expect(o.validationError != nil)
    o.temporaryPath = "/d"
    #expect(o.validationError == nil)
    #expect(throws: ClientError.invalidSource) { try Source.link("file:///tmp/file.torrent") }
    guard case .web(let url) = try Source.link("https://test.invalid/file.torrent?a=%2B") else {
        Issue.record("Expected URL")
        return
    }
    #expect(url.hasSuffix("a=%2B"))
}

@Test func categoryEditorDefaultsAndRemotePath() async throws {
    let api = try client()
    let list = try await api.categories()
    let old = try #require(list["Data"])
    #expect(old.temporary == .disabled && old.limits.seeding == "-1")
    var edited = old
    edited.temporary = .standard
    edited.limits.ratio = ""
    try await api.saveCategory(edited, previous: old)
    let fields = LocalResponse.posts.withLock { $0["editCategory"] }
    #expect(fields?["ratioLimit"] == "-2.0" && fields?["downloadPathEnabled"] == "")
    await #expect(throws: OptionError.conflict) { try await api.saveCategory(edited, previous: nil) }
    let paths = try await api.folders(at: "/data")
    #expect(paths == ["/data/2", "/data/10"])
}

@Test func tagCatalogAndReplacement() async throws {
    let api = try client()
    try await api.changeTags(["two", "a + b"], remove: false)
    try await api.manage(.replaceTags([]), ids: [testHash])
    let fields = LocalResponse.posts.withLock { $0 }
    #expect(fields["createTags"]?["tags"] == "a + b,two")
    #expect(fields["setTags"]?["hashes"] == testHash && fields["setTags"]?["tags"] == "")
    await #expect(throws: OptionError.name) { try await api.changeTags(["a,b"], remove: true) }
}

@Test func trackersAndWebSeedWireFormat() async throws {
    let api = try client()
    let a = "https://a.invalid/tracker?a=%2F&b=+"
    let b = "udp://b.invalid:88/announce"
    try await api.changeEndpoints(.edit(old: a, new: b, tier: 7), hash: testHash, webSeed: false)
    try await api.changeEndpoints(.add(a + "\n" + b), hash: testHash, webSeed: false)
    try await api.changeEndpoints(.remove([a]), hash: testHash, webSeed: false)
    try await api.changeEndpoints(.edit(old: a, new: "https://x.invalid/new", tier: nil), hash: testHash, webSeed: true)
    let sent = LocalResponse.posts.withLock { $0 }
    #expect(sent["editTracker"]?["tier"] == "7" && sent["editTracker"]?["url"] == a)
    #expect(sent["removeTrackers"]?["urls"]?.removingPercentEncoding == a)
    #expect(sent["addTrackers"]?["urls"] == a + "\n" + b)
    #expect(sent["editWebSeed"]?["origUrl"] == a)
    #expect(throws: OptionError.unavailable) { try EndpointEdit.add(b).validated(webSeed: true) }
    let ids: Set<String> = [testHash, String(repeating: "2", count: 40)]
    try await api.changeEndpoints(.add(a), hashes: ids, webSeed: false)
    #expect(LocalResponse.posts.withLock { $0["addTrackers"]?["hash"] } == ids.sorted().joined(separator: "|"))
    await #expect(throws: ClientError.selection) { try await api.changeEndpoints(.add(a), hashes: ids, webSeed: true) }
    await #expect(throws: ClientError.selection) {
        try await api.changeEndpoints(.edit(old: a, new: b, tier: 0), hashes: ids, webSeed: false)
    }
    await #expect(throws: ClientError.selection) {
        try await api.changeEndpoints(.remove([a]), hash: "all", webSeed: false)
    }
}

@Test func rssFeedHierarchyAndReading() async throws {
    let api = try client()
    let items = try await api.rssItems()
    #expect(items.map(\.path) == ["Folder", "Folder\\News"])
    let feed = try #require(items.last)
    #expect(feed.unread == 1 && feed.articles.first?.source != nil)
    try await api.changeFeed(.read(feed.path, "guid/1"))
    let fields = LocalResponse.posts.withLock { $0["markAsRead"] }
    #expect(fields?["itemPath"] == "Folder\\News" && fields?["articleId"] == "guid/1")
}

@Test func rssRuleUpdatesPreserveStateAndTorrentParams() throws {
    let bytes = Data(
        #"{"Example":{"previouslyMatchedEpisodes":["1x03"],"affectedFeeds":["https://feed.invalid"],"enabled":false,"torrentParams":{"download_limit":25,"stopped":true,"tags":["sample"]},"futureProperty":123}}"#
            .utf8)
    var rule = try #require(try RSSRule.parse(bytes).first)
    rule.stopped = nil
    rule.category = "Mac"
    let fields = try #require(JSONSerialization.jsonObject(with: Data(rule.definition().utf8)) as? [String: Any])
    #expect(fields["previouslyMatchedEpisodes"] as? [String] == ["1x03"])
    #expect(fields["futureProperty"] as? Int == 123)
    let params = try #require(fields["torrentParams"] as? [String: Any])
    #expect(params["stopped"] == nil && params["category"] as? String == "Mac" && params["download_limit"] as? Int == 25)
}

@Test func rssRuleCreationAndMatches() async throws {
    let api = try client()
    var rule = RSSRule()
    rule.name = "Rule + 1"
    rule.feeds = ["https://feed.invalid/private?a=b"]
    rule.include = "Release"
    rule.regex = true
    try await api.saveRule(rule, previous: nil)
    let sent = LocalResponse.posts.withLock { $0["setRule"] }
    #expect(sent?["ruleName"] == rule.name)
    let def = try #require(sent?["ruleDef"])
    let fields = try #require(JSONSerialization.jsonObject(with: Data(def.utf8)) as? [String: Any])
    #expect(fields["enabled"] as? Bool == false && fields["useRegex"] as? Bool == true)
    #expect(try await api.matching(rule.name)["News"] == ["Test"])
}

@Test func statisticsMergeIncrementalUpdates() throws {
    var library = Library()
    for raw in [
        #"{"rid":1,"full_update":true,"server_state":{"queued_io_jobs":2,"read_cache_hits":"5.4","request_latency":84,"total_buffers_size":1024}}"#,
        #"{"rid":2,"server_state":{"total_peer_connections":123,"queued_io_jobs":0}}"#,
    ] {
        library.apply(try JSONDecoder().decode(Changes.self, from: Data(raw.utf8)))
    }
    #expect(library.stats.readHits == 5.4 && library.stats.latency == 84)
    #expect(library.stats.buffers == 1024 && library.stats.ioJobs == 0 && library.stats.peers == 123)
}

@Test func speedHistoryRetainsAnHourAndBreaksAtGaps() {
    var history = SpeedHistory()
    for s in [0, 1, 2, 12, 100, 3602] {
        history.record(at: Date(timeIntervalSince1970: Double(s)), down: Int64(s), up: 0)
    }
    #expect(history.samples.map(\.down) == [2, 12, 100, 3602])
    #expect(history.samples.map(\.segment) == [0, 0, 1, 2])
}
