import Foundation
import Synchronization
import Testing
@testable import TorrentKit

private let fixtureHash = String(repeating: "a", count: 40)
private func moviePath(_ host: String) -> String {
    let name = "Film (2001) [tmdbid-34]"
    return host.hasPrefix("flat-") ? name + ".mkv" : name + "/" + name + ".mkv"
}

private final class MediaServer: URLProtocol, @unchecked Sendable {
    struct State {
        var requests = [String]()
        var added = false
        var renamed = false
        var checked = false
    }

    static let history = Mutex<[String: State]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func body() -> String {
        if let data = request.httpBody { return String(decoding: data, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var storage = [UInt8](repeating: 0, count: 8192)
        var data = Data()
        while stream.hasBytesAvailable {
            let count = stream.read(&storage, maxLength: storage.count)
            guard count > 0 else { break }
            data.append(contentsOf: storage.prefix(count))
        }
        return String(decoding: data, as: UTF8.self)
    }

    override func startLoading() {
        let url = request.url!
        let host = url.host!
        let endpoint = url.lastPathComponent
        let target = moviePath(host)
        let post = body()
        var code = 200
        var body = ""
        Self.history.withLock { history in
            var state = history[host] ?? State()
            state.requests.append(endpoint)
            defer { history[host] = state }
            switch endpoint {
            case "info":
                body = state.added || host == "duplicate.invalid" || host.hasSuffix("existing.invalid")
                    ? #"[{"hash":"\#(fixtureHash)","save_path":"/video"}]"# : "[]"
            case "add":
                guard post.contains("name=\"stopped\"\r\n\r\ntrue\r\n"),
                      post.contains("name=\"filePriorities\"\r\n\r\n1,0\r\n"),
                      !post.contains("name=\"forced\"") else { code = 400; return }
                state.added = true
                let identifier = host == "wrong.invalid" ? String(repeating: "c", count: 40) : fixtureHash
                body = #"{"success_count":1,"pending_count":0,"added_torrent_ids":["\#(identifier)"]}"#
                if host == "pending.invalid" { body = #"{"success_count":0,"pending_count":1}"# }
                if host == "legacy.invalid" { body = "Ok." }
            case "files":
                let leaf = state.renamed ? target : "Film.2001.mkv"
                let video = #"{"index":0,"name":"\#(leaf)","progress":0.5,"size":10,"priority":1}"#
                if url.query?.contains("indexes=0") == true {
                    state.checked = state.renamed
                    body = "[\(video)]"
                } else {
                    body = #"[{"index":1,"name":"B.mkv","progress":0,"size":20,"priority":0},\#(video)]"#
                }
            case "getDirectoryContent":
                if host.hasPrefix("flat-") {
                    let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                    guard query?.first(where: { $0.name == "dirPath" })?.value == "/video" else { code = 400; return }
                }
                body = host.hasSuffix("occupied.invalid") ? #"["/video/\#(target)"]"# : "[]"
            case "renameFile":
                guard post.removingPercentEncoding == "hash=\(fixtureHash)&oldPath=Film.2001.mkv&newPath=\(target)"
                else { code = 400; return }
                state.renamed = true
            case "start", "setForceStart":
                guard state.checked, post.contains("hashes=" + fixtureHash) else { code = 409; return }
                if host == "start-failed.invalid" { code = 409 }
            default: code = 404
            }
        }
        if host == "lost.invalid", endpoint == "add" {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func context(_ host: String) throws -> (API, TorrentDraft, MediaPlan) {
    let json = #"{"infohash_v1":"\#(fixtureHash)","info":{"name":"film","files":[{"path":"Film.2001.mkv","length":10},{"path":"B.mkv","length":20,"priority":0}]}}"#
    let draft = try TorrentDraft(metadata: JSONDecoder().decode(Metadata.self, from: Data(json.utf8)), magnet: nil)
    let change = MediaChange(file: draft.files[0], path: moviePath(host), titleID: 34, seasonID: nil, episodeIDs: [])
    let plan = try MediaPlan(files: draft.files, changes: [change])
    let connection = try Connection(base: Connection.address("https://" + host), authentication: .anonymous)
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MediaServer.self]
    return (API(connection, session: URLSession(configuration: config)), draft, plan)
}

@Test func stoppedAddVerifiesRenamesBeforeStarting() async throws {
    for mode in ["normal.invalid", "force.invalid", "stopped.invalid", "flat-normal.invalid"] {
        let (api, draft, plan) = try context(mode)
        var options = DownloadOptions()
        options.start = mode != "stopped.invalid"
        options.forced = mode == "force.invalid"
        try await api.addMedia(draft, options: options, plan: plan)
        let sequence = ["info", "add", "files", "info", "getDirectoryContent", "renameFile", "files", "files"]
        let start = options.start ? [options.forced ? "setForceStart" : "start"] : []
        #expect(MediaServer.history.withLock { $0[mode]?.requests } == sequence + start)
    }
}

@Test func neverStartOrReplayOnAmbiguousAdds() async throws {
    for host in ["duplicate.invalid", "pending.invalid", "legacy.invalid", "wrong.invalid", "lost.invalid", "occupied.invalid",
                 "flat-occupied.invalid"] {
        let (api, draft, plan) = try context(host)
        do {
            try await api.addMedia(draft, options: DownloadOptions(), plan: plan)
            Issue.record("Expected failure for \(host)")
        } catch { }
        let requests = MediaServer.history.withLock { $0[host]?.requests ?? [] }
        #expect(!requests.contains("start") && !requests.contains("renameFile"))
        #expect(requests.count { $0 == "add" } == (host == "duplicate.invalid" ? 0 : 1))
    }
}

@Test func stoppedAddReportsConfirmedChangesEvenIfStartFails() async throws {
    let (api, draft, plan) = try context("start-failed.invalid")
    let counters = Mutex<[Int]>([])
    do {
        try await api.addMedia(draft, options: DownloadOptions(), plan: plan) { done, total in
            counters.withLock { $0 = [done, total] }
        }
        Issue.record("Expected an unconfirmed start")
    } catch MediaSubmissionError.start { }
    #expect(counters.withLock { $0 } == [1, 1])
    let requests = MediaServer.history.withLock { $0["start-failed.invalid"]?.requests ?? [] }
    #expect(requests.count { $0 == "add" } == 1 && requests.last == "start")
}

@Test(arguments: ["existing.invalid", "flat-existing.invalid"])
func organizeExistingWithoutChangingRunState(host: String) async throws {
    let (api, _, plan) = try context(host)
    try await api.applyMedia(plan, hash: fixtureHash)
    await #expect(throws: MediaError.self) { try await api.applyMedia(plan, hash: fixtureHash) }
    let requests = MediaServer.history.withLock { $0[host]?.requests ?? [] }
    #expect(requests.count { $0 == "renameFile" } == 1)
    #expect(Set(requests).isDisjoint(with: ["start", "stop", "add", "setForceStart"]))
}
