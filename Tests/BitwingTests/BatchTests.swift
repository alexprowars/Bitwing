import AppKit
import Foundation
import Synchronization
import Testing
import TorrentKit
@testable import Bitwing

private final class BatchServer: URLProtocol, @unchecked Sendable {
    static let submissions = Mutex<[String: [String]]>([:])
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
        let fields = body()
        let first = String(repeating: "a", count: 40)
        let second = String(repeating: "b", count: 40)
        var code = 200
        var output = ""
        switch url.path {
        case "/api/v2/torrents/parseMetadata":
            if fields.contains("invalid-file") { code = 415; break }
            let hash = fields.contains("sample-a") ? first : second
            output = """
            [{"infohash_v1":"\(hash)","info":{"name":"Sample","files":[{"path":"A","length":80},{"path":"B","length":20}]}}]
            """
        case "/api/v2/torrents/add":
            let name = fields.contains(first) ? "a" : "b"
            let priorities = fields.contains("name=\"filePriorities\"\r\n\r\n7,0\r\n") ? "7,0" : "1,1"
            let top = fields.contains("name=\"addToTopOfQueue\"\r\n\r\ntrue\r\n")
            Self.submissions.withLock { $0[host, default: []].append("\(name)/\(priorities)/\(top)") }
            if host == "timeout.invalid" {
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
            if host == "partial.invalid" && name == "b" { code = 400 }
            else { output = #"{"success_count":1,"pending_count":0,"failure_count":0}"# }
        default: code = 404
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(output.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private struct Files {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let urls: [URL]

    init() throws {
        let dir = directory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        urls = try ["sample-a", "sample-b", "sample-a", "invalid-file"].enumerated().map { index, text in
            let url = dir.appending(component: "\(index).torrent")
            try Data(text.utf8).write(to: url)
            return url
        }
    }

    func api(_ host: String) throws -> API {
        let profile = try Connection(base: Connection.address("https://" + host), authentication: .anonymous)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BatchServer.self]
        return API(profile, session: URLSession(configuration: config))
    }
}

@Test @MainActor func batchRespectsServerConfirmationSelectionsAndOrder() async throws {
    let files = try Files()
    defer { try? FileManager.default.removeItem(at: files.directory) }
    let store = Store()
    let magnet = try #require(URL(string: "magnet:?xt=urn:btih:" + String(repeating: "f", count: 40)))
    store.enqueue(files.urls + [magnet])
    #expect(store.takeFileBatch().isEmpty)
    store.sheet = .add
    let batch = TorrentBatch()
    batch.append(store.takeFileBatch(), authorized: false)
    #expect(store.pendingImports == [magnet] && batch.entries.count == 4)
    let api = try files.api("ordered.invalid")
    await batch.prepare(using: api)
    #expect(batch.waiting == 4 && !batch.canSubmit)
    batch.authorize()
    await batch.prepare(using: api)
    #expect(batch.count == 2 && batch.bytes == 200 && batch.entries[2].phase == .duplicate)
    #expect(batch.hasProblems && batch.entries[3].retryable)
    batch.reviewID = batch.entries[0].id
    batch.setPriority(.maximum, indices: [0])
    batch.setPriority(.skip, indices: [1])
    #expect(batch.bytes == 180)
    batch.select(batch.entries[1].id, included: false)
    #expect(batch.bytes == 80 && batch.count == 1)
    batch.switchServer()
    #expect(batch.reviewID == nil && !batch.canSubmit && batch.waiting == 4)
    batch.authorize()
    await batch.prepare(using: api)
    #expect(batch.bytes == 80)
    batch.select(nil, included: true)
    var options = DownloadOptions()
    options.queueTop = true
    await batch.send(using: api, options: options)
    #expect(batch.accepted == 2 && !batch.canSubmit)
    #expect(BatchServer.submissions.withLock { $0["ordered.invalid"] } == ["b/1,1/true", "a/7,0/true"])
}

@Test @MainActor func duplicatesCanBeDeselectedWithoutLosingTheRestOfTheBatch() async throws {
    let files = try Files()
    defer { try? FileManager.default.removeItem(at: files.directory) }
    let batch = TorrentBatch()
    batch.append(Array(files.urls.prefix(3)), authorized: true)
    try await batch.prepare(using: files.api("duplicates.invalid"))
    let index = DuplicateIndex(servers: [.init(name: "NAS", ids: [String(repeating: "a", count: 40)])])
    let matches = batch.duplicateSelections(in: index)
    #expect(matches == [batch.entries[0].id])
    #expect(batch.entries[2].phase == .duplicate)
    batch.deselect(Set(matches))
    #expect(batch.duplicateSelections(in: index).isEmpty)
    #expect(batch.canSubmit && batch.count == 1 && batch.entries[1].selected)
}

@Test @MainActor func batchNeverReplaysAcceptedOrUnconfirmedAdds() async throws {
    let files = try Files()
    defer { try? FileManager.default.removeItem(at: files.directory) }
    for host in ["partial.invalid", "timeout.invalid"] {
        let batch = TorrentBatch()
        batch.append(Array(files.urls.prefix(2)), authorized: true)
        let api = try files.api(host)
        await batch.prepare(using: api)
        await batch.send(using: api, options: .init())
        #expect(batch.hasProblems)
        if host == "partial.invalid" {
            #expect(batch.accepted == 1 && batch.entries[1].retryable)
            batch.retry(batch.entries[1].id)
            await batch.prepare(using: api)
            await batch.send(using: api, options: .init())
            #expect(BatchServer.submissions.withLock { $0[host] } == ["a/1,1/false", "b/1,1/false", "b/1,1/false"])
        } else {
            #expect(batch.entries[0].phase == .uncertain && batch.entries[1].phase == .ready)
            batch.retry(batch.entries[0].id)
            #expect(batch.entries[0].phase == .uncertain)
            #expect(BatchServer.submissions.withLock { $0[host] } == ["a/1,1/false"])
        }
    }
}

@Test func folderExportPreservesExistingFilesAndRejectsTraversal() async throws {
    let files = try Files()
    defer { try? FileManager.default.removeItem(at: files.directory) }
    let data = Data([0, 255, 13, 10])
    try await TorrentExport.write(data, named: "0.torrent", to: files.directory, multiple: true)
    #expect(try Data(contentsOf: files.urls[0]) == Data("sample-a".utf8))
    #expect(try Data(contentsOf: files.directory.appending(component: "0 (2).torrent")) == data)
    await #expect(throws: ClientError.files) {
        try await TorrentExport.write(data, named: "../bad.torrent", to: files.directory, multiple: true)
    }
}
