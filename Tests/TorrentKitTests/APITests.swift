import Foundation
import Testing
import Synchronization
@testable import TorrentKit

private let testKey = "qbt_" + String(repeating: "A", count: 28)
private let first = String(repeating: "a", count: 40)
private let second = String(repeating: "b", count: 64)

private final class Fixture: URLProtocol, @unchecked Sendable {
    static let edits = Mutex<[String: [String]]>([:])
    static let preferencePosts = Mutex<[String: Int]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    // URLSession can present a body as an InputStream even for a request built from Data.
    private func body() -> String {
        if let data = request.httpBody { return String(decoding: data, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var storage = [UInt8](repeating: 0, count: 4096)
        var data = Data()
        while true {
            let count = stream.read(&storage, maxLength: storage.count)
            if count <= 0 { break }
            data.append(contentsOf: storage.prefix(count))
        }
        return String(decoding: data, as: UTF8.self)
    }

    override func startLoading() {
        guard let url = request.url else { return }
        let auth = request.value(forHTTPHeaderField: "Authorization")
        let path = url.path
        var code = 200
        var result = ""
        var type = "text/plain"
        let content = body()
        var headers = [String: String]()
        if path.hasPrefix("/modes/") {
            let mode = url.pathComponents[2]
            if request.value(forHTTPHeaderField: "X-Test") != mode || url.host != "test.invalid"
                || request.value(forHTTPHeaderField: "Referer") != "https://test.invalid/modes/\(mode)/" {
                code = 400
            } else if path.hasSuffix("/auth/login"), mode == "standard", request.httpMethod == "POST",
                      content == "username=a%2Bb&password=one%26two%3D%20%25", auth == nil {
                headers["Set-Cookie"] = "QBT_SID_9091=example; Path=/; Secure; HttpOnly"
                result = "Ok."
            } else if mode == "basic" && auth != "Basic " + Data("a+b:one&two= %".utf8).base64EncodedString() {
                code = 403
            } else if mode != "basic" && auth != nil {
                code = 403
            } else if mode == "standard" && request.value(forHTTPHeaderField: "Cookie") != "QBT_SID_9091=example" {
                code = 403
            } else if mode != "standard" && request.value(forHTTPHeaderField: "Cookie") != nil {
                code = 403
            } else if path.hasSuffix("/app/version") {
                result = "v5.3.1"
            } else if path.hasSuffix("/app/webapiVersion") {
                result = "2.16.2"
            } else { code = 404 }
        } else if auth != "Bearer " + testKey || url.scheme != "https" || url.host != "test.invalid"
            || url.absoluteString.contains(testKey) || content.contains(testKey) {
            code = 400
        } else if path == "/export/api/v2/torrents/export" && request.httpMethod == "GET" {
            if url.query == "hash=" + first { type = "application/x-bittorrent"; result = "d4:infod4:name3:ISOee" }
            else if url.query == "hash=" + second { code = 409 }
            else { result = "Ok." }
        } else if path == "/queueoff/api/v2/torrents/topPrio" {
            code = 409
        } else if path.hasPrefix("/manage/") {
            let mode = url.pathComponents[2]
            let target = url.lastPathComponent
            if request.httpMethod == "POST", request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded" {
                Self.edits.withLock { $0[mode, default: []].append(target + "?" + content) }
            } else if target == "getFreeSpaceAtPath" && mode == "disk" {
                if url.query == "path=/data/A%2BB%20%26%20C" { result = "5000" }
                else if url.query == "path=/partial" { result = "3000" }
                else { result = "-1" }
            } else if target == "maindata" {
                type = "application/json"
                result = #"{"rid":1,"full_update":true,"server_state":{"free_space_on_disk":8800}}"#
            } else { code = 404 }
        } else if path.hasPrefix("/prefs/") {
            let mode = url.pathComponents[2]
            let previous = Self.preferencePosts.withLock { $0[mode, default: 0] }
            type = "application/json"
            switch (request.httpMethod, path) {
            case ("GET", "/prefs/\(mode)/api/v2/app/preferences"):
                if mode == "lost", previous > 0 { code = 503 }
                if previous > 0 && mode != "ignored" {
                    result = #"{"dl_limit":1536,"app_instance_name":"A+B & C","dht":false}"#
                } else if mode == "conflict" {
                    result = #"{"dl_limit":256,"app_instance_name":"App","dht":true}"#
                } else {
                    result = #"{"dl_limit":0,"app_instance_name":"App","dht":true,"web_ui_api_key":"secret"}"#
                }
            case ("GET", "/prefs/\(mode)/api/v2/app/networkInterfaceList"):
                result = #"[{"name":"Local","value":"en0"}]"#
            case ("GET", "/prefs/\(mode)/api/v2/app/networkInterfaceAddressList"):
                if url.query != "iface=en0" { code = 400 }
                result = #"["127.0.0.1","::1"]"#
            case ("POST", "/prefs/\(mode)/api/v2/app/setPreferences"):
                Self.preferencePosts.withLock { $0[mode, default: 0] += 1 }
                type = "text/plain"
                let decoded = String(content.dropFirst(5)).removingPercentEncoding ?? ""
                let values = try? JSONDecoder().decode([String: PreferenceValue].self, from: Data(decoded.utf8))
                if request.value(forHTTPHeaderField: "Content-Type") != "application/x-www-form-urlencoded" ||
                    url.query != nil || !content.hasPrefix("json=") || content.contains("&") || content.contains("+") ||
                    values != ["dl_limit": .integer(1536), "app_instance_name": .string("A+B & C")] {
                    code = 400
                }
            default: code = 404
            }
        } else if path.hasPrefix("/draft/"), request.httpMethod == "POST" {
            let mode = url.pathComponents[2]
            type = "application/json"
            let info = #"{"infohash_v1":"\#(first)","infohash_v2":"\#(second)","info":{"name":"Set","files":[{"path":"Set/z.txt","length":20},{"path":"Set/a.txt","length":7,"priority":0},{"path":"Set/video/m.webm","length":300},{"path":"Set/video/b.webm","length":250}]}}"#
            let magnet = "magnet:?xt=urn:btih:" + first + "&dn=A+B"
            switch url.lastPathComponent {
            case "parseMetadata":
                if !content.contains("name=\"torrents\"; filename=\"upload.torrent\"") ||
                    !content.contains("fixture-bytes") || content.contains("filePriorities") { code = 400 }
                result = "[\(info)]"
            case "fetchMetadata":
                if mode.hasPrefix("plugin") {
                    let expected = "source=https%3A%2F%2Ftracker.invalid%2Fa%252Fb%3Fid%3D5%26name%3DA%2BB&downloader=example"
                    if content != expected || url.query != nil { code = 400 }
                    else if mode == "plugin-pending" { code = 202; result = "{}"; break }
                } else if content != "source=magnet%3A%3Fxt%3Durn%3Abtih%3A" + first + "%26dn%3DA%2BB" { code = 400 }
                if mode == "pending" {
                    code = 202
                    result = #"{"infohash_v1":"\#(first)"}"#
                } else { result = info }
            case "add":
                let fields = ["urls": mode == "magnet" ? magnet : second, "filePriorities": "7,0,6,6",
                              "firstLastPiecePrio": "true", "sequentialDownload": "true",
                              "addToTopOfQueue": "true", "stopped": "false", "savepath": "/test"]
                if mode == "expired" || content.contains("filename=") || !fields.allSatisfy({
                    content.contains("name=\"\($0.key)\"\r\n\r\n\($0.value)\r\n")
                }) { code = 400 }
                result = #"{"success_count":1,"pending_count":0,"failure_count":0}"#
            default: code = 404
            }
        } else if path.hasPrefix("/priority/") {
            let level = url.pathComponents[2]
            if path != "/priority/\(level)/api/v2/torrents/filePrio" || request.httpMethod != "POST" ||
                request.value(forHTTPHeaderField: "Content-Type") != "application/x-www-form-urlencoded" ||
                content != "hash=\(second)&id=4%7C27&priority=\(level)" { code = 400 }
        } else if path.hasPrefix("/inspect/") && request.httpMethod == "GET" {
            type = "application/json"
            if url.query != "hash=\(first)" + (path.hasSuffix("/torrentPeers") ? "&rid=0" : "") { code = 400 }
            switch path {
            case "/inspect/api/v2/torrents/properties":
                result = #"{"time_elapsed":3600,"pieces_num":17,"total_size":5000000000,"comment":"testing"}"#
            case "/inspect/api/v2/torrents/pieceStates": result = "[2,1,0]"
            case "/inspect/api/v2/torrents/webseeds": result = #"[{"url":"https://seed.invalid/iso"}]"#
            case "/inspect/api/v2/torrents/files":
                result = #"[{"name":"a","index":27,"priority":6,"size":42,"progress":0.5,"availability":0.1}]"#
            case "/inspect/api/v2/torrents/trackers":
                result = #"[{"url":"https://tracker.invalid/announce?passkey=secret","tier":1,"status":2,"num_peers":1,"num_seeds":2,"num_leeches":3,"num_downloaded":4,"msg":"OK"}]"#
            case "/inspect/api/v2/sync/torrentPeers":
                result = #"{"rid":55,"full_update":true,"peers":{"[::1]:45":{"ip":"::1","port":45,"files":"file1\nfile2","progress":0.3,"relevance":0.7,"client":"client","dl_speed":2048}}}"#
            default: code = 404
            }
        } else if path.contains("/denied/") {
            code = 403
        } else if path.contains("/redirect/") {
            code = 302
        } else if path.contains("/login/") {
            result = "<html>Login</html>"
        } else if path.hasSuffix("/api/v2/app/version") {
            result = "v5.3.1"
        } else if path.hasSuffix("/api/v2/app/webapiVersion") {
            result = "2.16.2"
        } else if path == "/home/qbt/api/v2/sync/maindata" && request.httpMethod == "GET" {
            type = "application/json"
            if url.query == "rid=0" {
                result = #"{"rid":99,"full_update":true,"torrents":{"a":{"name":"Linux"}}}"#
            } else if url.query == "rid=99" {
                result = #"{"rid":100,"torrents":{"a":{"progress":0.5}}}"#
            } else { code = 400 }
        } else if path == "/home/qbt/api/v2/torrents/add" && request.httpMethod == "POST" {
            let multipart = request.value(forHTTPHeaderField: "Content-Type")?.contains("multipart/form-data; boundary=") == true
            let destination = content.contains("name=\"savepath\"\r\n\r\n/data/Тест")
            let stopped = content.contains("name=\"stopped\"\r\n\r\ntrue")
            let file = content.contains("name=\"torrents\"; filename=\"upload.torrent\"") && content.contains("data-fixture")
            let link = content.contains("name=\"urls\"\r\n\r\nmagnet:?xt=urn:btih:") && content.contains("&dn=A+B")
            if multipart && destination && stopped && (file || link) {
                type = "application/json"
                code = 202
                result = #"{"success_count":0,"pending_count":1,"failure_count":0}"#
            } else { code = 400 }
        } else if request.httpMethod == "POST",
                  request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded",
                  path.hasPrefix("/home/qbt/api/v2/torrents/") {
            let parameters = "hashes=" + first + "%7C" + second
            switch url.lastPathComponent {
            case "delete":
                if !["true", "false"].contains(where: { content == parameters + "&deleteFiles=" + $0 }) { code = 400 }
            case "start", "stop", "recheck", "reannounce":
                if content != parameters { code = 400 }
            default: code = 404
            }
        } else { code = 404 }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1",
                                       headerFields: headers.merging(["Content-Type": type]) { a, _ in a })!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(result.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func fixture(_ path: String = "home/qbt/") throws -> API {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Fixture.self]
    let connection = try Connection(address: "https://test.invalid/" + path, key: testKey)
    return API(connection, session: URLSession(configuration: config))
}

@Test func validatesCredentials() throws {
    for unsafe in ["http://test.invalid", "https://name:password@test.invalid", "https://test.invalid/?key=abc",
                   "https://test.invalid/#fragment", "https://test.invalid/qbt/../redirect", ""] {
        #expect(throws: ClientError.address) { try Connection(address: unsafe, key: testKey) }
    }
    #expect(throws: ClientError.key) { try Connection(address: "https://test.invalid", key: "short") }
    let url = try Connection.address(" https://test.invalid/proxy/ ")
    #expect(url.absoluteString == "https://test.invalid/proxy")
}

@Test func proxyPrefixBearerAndSync() async throws {
    let api = try fixture()
    let version = try await api.version()
    #expect(version.app == "v5.3.1")
    #expect(version.api == "2.16.2")
    var library = Library()
    try await library.apply(api.sync(rid: 0))
    try await library.apply(api.sync(rid: library.rid))
    #expect(library.rid == 100)
    #expect(library.items["a"]?.name == "Linux")
    #expect(library.items["a"]?.progress == 0.5)
}

@Test func rejectsLoginPagesAndDeniedRequests() async throws {
    await #expect(throws: ClientError.unauthorized) { try await fixture("denied").version() }
    await #expect(throws: ClientError.response) { try await fixture("login").version() }
    await #expect(throws: ClientError.redirect) { try await fixture("redirect").version() }
}

@Test func managementUsesExplicitSelections() async throws {
    let api = try fixture()
    for action: Action in [.start, .stop, .recheck, .reannounce, .remove(files: false), .remove(files: true)] {
        try await api.perform(action, ids: [second, first])
        await #expect(throws: ClientError.selection) { try await api.perform(action, ids: []) }
        await #expect(throws: ClientError.selection) { try await api.perform(action, ids: ["all"]) }
        await #expect(throws: ClientError.selection) { try await api.perform(action, ids: [first + "&deleteFiles=true"]) }
    }
}

@Test func addingTorrentOrMagnet() async throws {
    let api = try fixture()
    let link = "magnet:?xt=urn:btih:" + first + "&dn=A+B"
    var options = DownloadOptions()
    options.path = "/data/Тест"
    options.start = false
    try await api.add(.magnet(link), options: options)
    try await api.add(.file(Data("data-fixture".utf8)), options: options)
    await #expect(throws: ClientError.invalidSource) {
        try await api.add(.magnet(link + "\n" + link), options: DownloadOptions())
    }
    await #expect(throws: ClientError.invalidSource) {
        try await api.add(.file(Data()), options: DownloadOptions())
    }
}

@Test func priorityPostsExplicitServerFileIDs() async throws {
    #expect(FilePriority.allCases.map(\.rawValue) == [0, 1, 6, 7])
    for priority in FilePriority.allCases {
        let api = try fixture("priority/\(priority.rawValue)")
        try await api.setPriority(priority, hash: second, indices: [27, 4])
        await #expect(throws: ClientError.files) { try await api.setPriority(priority, hash: second, indices: []) }
        await #expect(throws: ClientError.files) { try await api.setPriority(priority, hash: second, indices: [-1]) }
        await #expect(throws: ClientError.files) { try await api.setPriority(priority, hash: "all", indices: [4]) }
    }
}

@Test func fetchesAllInspectorTabs() async throws {
    let api = try fixture("inspect")
    let info = try await api.properties(first)
    #expect(info.total_size == 5_000_000_000 && info.pieces_num == 17)
    #expect(try await api.pieceStates(first) == [2, 1, 0])
    #expect(try await api.files(first).first?.priority == 6)
    #expect(try await api.webSeeds(first).first?.address == "https://seed.invalid/iso")
    let trackers = try await api.trackers(first)
    #expect(trackers.first?.num_leeches == 3)
    #expect(trackers.first?.address == "https://tracker.invalid/announce?…")
    let peers = try await api.peers(first)
    #expect(peers.first?.info.files == "file1\nfile2")
    #expect(peers.first?.info.dl_speed == 2048)
}

@Test func authenticatesEachProfileIndependently() async throws {
    let modes: [(String, Authentication)] = [
        ("standard", .standard(username: "a+b", password: "one&two= %")),
        ("basic", .basic(username: "a+b", password: "one&two= %")),
        ("anonymous", .anonymous)
    ]
    for (mode, authentication) in modes {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Fixture.self]
        let connection = try Connection(base: Connection.address("https://test.invalid/modes/" + mode),
                                        authentication: authentication, headers: ["X-Test": mode])
        let api = API(connection, session: URLSession(configuration: config))
        #expect(try await api.version().app == "v5.3.1")
    }
}

@Test(arguments: ["file", "magnet", "plugin"])
func addsAfterPreviewWithPrioritiesInMetadataOrder(_ mode: String) async throws {
    let api = try fixture("draft/" + mode)
    let source: Source = switch mode {
    case "magnet": .magnet("magnet:?xt=urn:btih:" + first + "&dn=A+B")
    case "plugin": .plugin(url: "https://tracker.invalid/a%2Fb?id=5&name=A+B", name: "example")
    default: .file(Data("fixture-bytes".utf8))
    }
    let result = try await api.preview(source)
    var draft = try #require(result)
    #expect(draft.selectedCount == 3 && draft.selectedBytes == 570)
    #expect(draft.priorities == "1,0,1,1")
    let tree = FileNode.tree(draft.files, sortedBy: [KeyPathComparator(\FileNode.name)])
    let video = FileNode.indices(in: tree, selected: ["folder:Set/video"])
    draft.setPriority(.high, indices: video)
    draft.setPriority(.maximum, indices: [0])
    #expect(draft.priorities == "7,0,6,6")
    var renewed = try #require(result)
    renewed.restoreSelection(from: draft)
    #expect(renewed.priorities == "7,0,6,6")
    var options = DownloadOptions()
    options.path = "/test"
    options.firstLast = true
    options.sequential = true
    options.queueTop = true
    try await api.add(draft, options: options)
    await #expect(throws: ClientError.expired) {
        try await fixture("draft/expired").add(draft, options: options)
    }
    draft.setPriority(.skip, indices: [0, 1, 2, 3])
    #expect(draft.selectedCount == 0 && draft.selectedBytes == 0)
    await #expect(throws: ClientError.emptySelection) { try await api.add(draft, options: options) }
}

@Test func pendingMagnetDoesNotAddOrFabricateFiles() async throws {
    let api = try fixture("draft/pending")
    let draft = try await api.preview(.magnet("magnet:?xt=urn:btih:" + first + "&dn=A+B"))
    #expect(draft == nil)
    await #expect(throws: ClientError.invalidSource) { try await api.preview(.magnet("magnet:?dn=X")) }
    await #expect(throws: ClientError.invalidSource) { try await api.preview(.file(Data())) }
}

@Test(arguments: ["valid", "lost", "ignored", "conflict"])
func savesOnlyChangedPreferencesAndChecksServerResponse(_ mode: String) async throws {
    let api = try fixture("prefs/" + mode)
    let baseline = try JSONDecoder().decode(ServerPreferences.self,
        from: Data(#"{"dl_limit":0,"app_instance_name":"App","dht":true,"web_ui_api_key":"secret"}"#.utf8))
    var draft = PreferenceDraft(baseline)
    draft.set("dl_limit", "1.5")
    draft.set("app_instance_name", "A+B & C")
    do {
        let saved = try await api.apply(draft)
        #expect(mode == "valid")
        #expect(saved.values["dht"] == .bool(false))
        #expect(saved.values["dl_limit"] == .integer(1536))
    } catch PreferenceSaveError.conflict(let keys) {
        #expect(mode == "conflict")
        #expect(keys == ["dl_limit"])
    } catch PreferenceSaveError.different(let keys, _) {
        #expect(mode == "ignored")
        #expect(keys == ["dl_limit", "app_instance_name"])
    } catch PreferenceSaveError.unverified {
        #expect(mode == "lost")
    }
    let count = Fixture.preferencePosts.withLock { $0[mode, default: 0] }
    #expect(count == (mode == "conflict" ? 0 : 1))
}

@Test func retrievesInterfacesAndAvoidsPostingUnchangedPreferences() async throws {
    let api = try fixture("prefs/read")
    #expect(try await api.networkInterfaces().map(\.value) == ["en0"])
    #expect(try await api.interfaceAddresses("en0") == ["127.0.0.1", "::1"])
    let draft = try await PreferenceDraft(api.preferences())
    _ = try await api.apply(draft)
    let count = Fixture.preferencePosts.withLock { $0["read", default: 0] }
    #expect(count == 0)
}

@Test func groupedCommandsKeepTargetsAndTagsExplicit() async throws {
    let api = try fixture("manage/group")
    let ids: Set<String> = [second, first]
    try await api.manage(.category("A+B", create: true), ids: ids)
    try await api.manage(.category("", create: false), ids: ids)
    try await api.manage(.tags(add: ["C", "A & B"], remove: ["X"]), ids: ids)
    try await api.manage(.tags(add: [], remove: []), ids: ids)
    try await api.manage(.force(true), ids: ids)
    try await api.manage(.force(false), ids: [second])
    try await api.manage(.toggle(.sequential), ids: ids)
    try await api.manage(.toggle(.firstLast), ids: [second])
    try await api.useAlternateLimits(true)
    try await api.useAlternateLimits(false)
    let target = "hashes=" + first + "%7C" + second
    let requests = Fixture.edits.withLock { $0["group"] }
    #expect(requests == [
        "createCategory?category=A%2BB", "setCategory?\(target)&category=A%2BB", "setCategory?\(target)&category=",
        "addTags?\(target)&tags=A%20%26%20B%2CC", "removeTags?\(target)&tags=X",
        "setForceStart?\(target)&value=true", "setForceStart?hashes=\(second)&value=false",
        "toggleSequentialDownload?\(target)", "toggleFirstLastPiecePrio?hashes=\(second)",
        "setSpeedLimitsMode?mode=1", "setSpeedLimitsMode?mode=0"
    ])
}

@Test func unsafeCommandsNeverReachTheServer() async throws {
    let api = try fixture("manage/unsafe")
    for ids: Set<String> in [[], ["all"], [first, "all"], ["a|b"]] {
        await #expect(throws: ClientError.selection) { try await api.manage(.force(true), ids: ids) }
        await #expect(throws: ClientError.selection) { try await api.manage(.toggle(.sequential), ids: ids) }
    }
    await #expect(throws: ClientError.selection) {
        try await api.manage(.rename("new"), ids: [first, second])
    }
    await #expect(throws: ClientError.selection) {
        try await api.manage(.tags(add: [], remove: ["  "]), ids: [first])
    }
    await #expect(throws: ClientError.selection) {
        try await api.manage(.limits(download: 2048, upload: nil, ratio: .infinity, preserving: .init()), ids: [first])
    }
    for (old, new) in [("../a", "b"), ("/a", "b"), ("a", ".."), ("a", "a/b"), ("a", "a\\b"), ("a", "")] {
        await #expect(throws: ClientError.files) {
            try await api.manage(.path(old: old, name: new, folder: false), ids: [first])
        }
    }
    #expect(Fixture.edits.withLock { $0["unsafe"] } == nil)
}

@Test func renamePreservesParentAndEscapesFileNames() async throws {
    let api = try fixture("manage/names")
    try await api.manage(.rename("A+B"), ids: [first])
    try await api.manage(.path(old: "root/a.dat", name: "b & c.dat", folder: false), ids: [first])
    try await api.manage(.path(old: "root/sub", name: "next", folder: true), ids: [second])
    let requests = Fixture.edits.withLock { $0["names"] }
    #expect(requests == [
        "rename?hash=\(first)&name=A%2BB",
        "renameFile?hash=\(first)&oldPath=root%2Fa.dat&newPath=root%2Fb%20%26%20c.dat",
        "renameFolder?hash=\(second)&oldPath=root%2Fsub&newPath=root%2Fnext"
    ])
}

@Test func ratioKeepsSeedingTimesModeAndAction() async throws {
    let api = try fixture("manage/limits")
    let fields = #"{"rid":1,"torrents":{"a":{"ratio_limit":-2,"seeding_time_limit":380,"inactive_seeding_time_limit":12,"share_limit_action":"Stop","share_limits_mode":"All"}}}"#
    var library = Library()
    try library.apply(JSONDecoder().decode(Changes.self, from: Data(fields.utf8)))
    let limits = try #require(library.items["a"]?.shareLimits)
    try await api.manage(.limits(download: 0, upload: 2048, ratio: 1.25, preserving: limits), ids: [first])
    try await api.manage(.limits(download: 111, upload: nil, ratio: nil, preserving: limits), ids: [first])
    let requests = Fixture.edits.withLock { $0["limits"] }
    #expect(requests == [
        "setDownloadLimit?hashes=\(first)&limit=0", "setUploadLimit?hashes=\(first)&limit=2048",
        "setShareLimits?hashes=\(first)&ratioLimit=1.25&seedingTimeLimit=380&inactiveSeedingTimeLimit=12&shareLimitAction=Stop&shareLimitsMode=All",
        "setDownloadLimit?hashes=\(first)&limit=111"
    ])
}

@Test func checksBothServerVolumesAndUsesDefaultFallbackOnlyForDefaultPath() async throws {
    let path = "/data/A+B & C"
    let raw = #"{"save_path":"/data/A+B & C","temp_path_enabled":true,"temp_path":"/partial"}"#
    let prefs = try JSONDecoder().decode(ServerPreferences.self, from: Data(raw.utf8))
    let api = try fixture("manage/disk")
    #expect(try await api.freeSpace(at: path) == 5000)
    #expect(await api.availableSpace(path: "", preferences: prefs) == 3000)
    #expect(await api.availableSpace(path: "/missing", preferences: prefs) == nil)
    let old = try fixture("manage/legacy")
    #expect(await old.availableSpace(path: "/other", preferences: nil) == nil)
    #expect(await old.availableSpace(path: "", preferences: nil) == 8800)
    #expect(await old.availableSpace(path: "", preferences: prefs) == nil)
}

@Test func linkFromPluginRequiresServerMetadataBeforeAdding() async throws {
    let source = Source.plugin(url: "https://tracker.invalid/a%2Fb?id=5&name=A+B", name: "example")
    let api = try fixture("draft/plugin-pending")
    #expect(try await api.preview(source) == nil)
    await #expect(throws: ClientError.metadata) { try await api.add(source, options: .init()) }
    await #expect(throws: ClientError.invalidSource) {
        try await api.preview(.plugin(url: "file:///test", name: "example"))
    }
}

@Test func pluginManagementUsesOnlyExplicitQBitCommands() async throws {
    let api = try fixture("manage/plugins")
    try await api.changePlugin(.enable("example", false))
    try await api.changePlugin(.enable("example", true))
    try await api.changePlugin(.install("https://test.invalid/extra.py"))
    try await api.changePlugin(.update)
    try await api.changePlugin(.remove("extra"))
    try await api.stopSearch(id: 91)
    try await api.deleteSearch(id: 91)
    await #expect(throws: SearchFailure.expired) { try await api.deleteSearch(id: -1) }
    await #expect(throws: SearchFailure.plugin) { try await api.changePlugin(.install("file:///plugin.py")) }
    await #expect(throws: SearchFailure.unavailable) { try await api.changePlugin(.remove("one|two")) }
    await #expect(throws: SearchFailure.unavailable) {
        try await api.startSearch("ubuntu", plugins: ["all"], category: "all")
    }
    await #expect(throws: SearchFailure.unavailable) {
        try await api.startSearch(" ", plugins: ["example"], category: "books")
    }
    #expect(Fixture.edits.withLock { $0["plugins"] } == [
        "enablePlugin?names=example&enable=false", "enablePlugin?names=example&enable=true",
        "installPlugin?sources=https%3A%2F%2Ftest.invalid%2Fextra.py", "updatePlugins?",
        "uninstallPlugin?names=extra", "stop?id=91", "delete?id=91"
    ])
}

@Test func queueManagementTargetsOnlySelectedTorrents() async throws {
    let api = try fixture("manage/queue")
    for action in QueueMove.allCases { try await api.manage(.queue(action), ids: [second, first]) }
    let body = "?hashes=" + first + "%7C" + second
    await #expect(throws: ClientError.selection) { try await api.manage(.queue(.top), ids: ["all"]) }
    await #expect(throws: ClientError.selection) { try await api.manage(.queue(.bottom), ids: []) }
    #expect(Fixture.edits.withLock { $0["queue"] } == ["topPrio", "increasePrio", "decreasePrio", "bottomPrio"].map { $0 + body })
    await #expect(throws: TransferFailure.queueDisabled) {
        try await fixture("queueoff").manage(.queue(.top), ids: [first])
    }
}

@Test func exportChecksForBinaryTorrentAndMetadata() async throws {
    let api = try fixture("export")
    #expect(try await api.exportTorrent(first) == Data("d4:infod4:name3:ISOee".utf8))
    await #expect(throws: TransferFailure.exportUnavailable) { try await api.exportTorrent(second) }
    await #expect(throws: TransferFailure.exportUnavailable) { try await api.exportTorrent(String(repeating: "d", count: 40)) }
    await #expect(throws: ClientError.selection) { try await api.exportTorrent("all") }
}
