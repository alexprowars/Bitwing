import Foundation
import Synchronization
import Testing
import TorrentKit
@testable import Bitwing

private let v1 = String(repeating: "a", count: 40)
private let v2 = String(repeating: "f", count: 64)

private final class DuplicateServer: URLProtocol, @unchecked Sendable {
    static let inspected = Mutex<[String]>([])
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let host = url.host!
        Self.inspected.withLock { $0.append(host + url.path) }
        var body = ""
        var headers = [String: String]()
        var status = 200
        switch (host, url.path) {
        case ("active.invalid", "/api/v2/app/version"), ("other.invalid", "/api/v2/app/version"): body = "v5.3.1"
        case ("active.invalid", "/api/v2/app/webapiVersion"), ("other.invalid", "/api/v2/app/webapiVersion"): body = "2.16.0"
        case ("active.invalid", "/api/v2/sync/maindata"):
            body = """
            {"rid":1,"full_update":true,"torrents":{"\(v1)":{"name":"Sample","state":"uploading","progress":1}}}
            """
        case ("other.invalid", "/api/v2/auth/login"):
            body = "Ok."
            headers["Set-Cookie"] = "SID=session; Path=/"
        case ("other.invalid", "/api/v2/torrents/info"):
            guard request.value(forHTTPHeaderField: "Cookie") == "SID=session", url.query == nil,
                  request.httpMethod == "GET", request.httpBody == nil else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            body = """
            [{"hash":"\(v1.uppercased())","infohash_v2":"\(v2)","name":"Different name"}]
            """
        default: status = 403
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test @MainActor func duplicateLookupUsesLiveAndSavedServersWithoutSendingTheSource() async throws {
    let profiles = try ["active", "other", "offline", "manual"].map { name in
        let auth: Authentication = name == "other" ? .standard(username: "test", password: "pass") : .anonymous
        return try Connection(name: "NAS", base: Connection.address("https://\(name).invalid"),
                              authentication: auth, autoConnect: name != "manual")
    }
    let stopped = try Connection.local(name: "Mac", autoConnect: false)
    var book = ServerBook()
    for profile in profiles + [stopped] { book.save(profile, select: profile == profiles[0]) }
    let store = Store(access: StoreAccess(load: { book }, save: { book = $0 }, api: { profile in
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DuplicateServer.self]
        return API(profile, session: URLSession(configuration: config))
    }))
    _ = try await store.connect(profiles[0], testOnly: false)
    let api = try #require(store.api)
    let found = await DuplicateIndex.load(store: store, target: profiles[0], client: api)
    let magnet = Source.magnet("magnet:?xt=urn:btih:\(v1)&tr=https://tracker.invalid/private")
    #expect(found.matches(magnet.torrentIDs) == ["NAS · active.invalid", "NAS · other.invalid"])
    #expect(found.matches([String(v2.prefix(40))]) == ["NAS · other.invalid"])
    #expect(found.unchecked == ["NAS · offline.invalid", "NAS · manual.invalid", "Mac"])
    #expect(found.warning([String(repeating: "1", count: 40)]) == nil)
    #expect(found.warning([]) == nil)
    let calls = DuplicateServer.inspected.withLock { $0 }
    #expect(!calls.contains { $0.hasPrefix("manual.invalid") || $0 == "active.invalid/api/v2/torrents/info" })
    #expect(!calls.contains { $0.hasSuffix("/add") || $0.hasSuffix("/fetchMetadata") })
    #expect(store.connection == profiles[0] && !store.allServers)
    try store.forget(profiles[0].id)
}

@Test func duplicateMagnetIdentitiesIncludeAllExactTopics() {
    let source = Source.magnet("magnet:?XT=URN%3ABTIH%3A\(v1.uppercased())&xt=urn:btmh:1220\(v2.uppercased())")
    #expect(source.torrentIDs == [v1, v2, String(v2.prefix(40))])
    #expect(Source.magnet("magnet:?xt=urn:btih:" + String(repeating: "A", count: 32)).torrentIDs ==
            [String(repeating: "0", count: 40)])
    #expect(Source.magnet("magnet:?xt=urn:btih:bad&dn=\(v1)").torrentIDs.isEmpty)
    #expect(Source.web("https://example.invalid/\(v1)").torrentIDs.isEmpty)
}
