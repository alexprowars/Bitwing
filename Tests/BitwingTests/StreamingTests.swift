import Foundation
import Synchronization
import Testing
import TorrentKit
@testable import Bitwing

private let streamHash = String(repeating: "b", count: 40)
private let streamKey = "qbt_" + String(repeating: "z", count: 28)
private let streamSize: Int64 = 2 * 1024 * 1024 + 17

private func video(_ name: String = "Sample/Private.MKV", progress: Double = 1) throws -> ContentFile {
    try JSONDecoder().decode(ContentFile.self, from: Data("""
    {"index":7,"name":"\(name)","size":\(streamSize),"priority":1,"progress":\(progress)}
    """.utf8))
}

private final class StreamServer: URLProtocol, @unchecked Sendable {
    static let ranges = Mutex<[String]>([])
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let header = request.value(forHTTPHeaderField: "Range") ?? ""
        let bounds = header.dropFirst(6).split(separator: "-").compactMap { Int64($0) }
        guard url.path == "/prefix/api/v2/torrents/downloadFile", url.query == "hash=\(streamHash)&file=7",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer " + streamKey,
              request.value(forHTTPHeaderField: "X-NAS") == "private",
              request.value(forHTTPHeaderField: "Accept-Encoding") == "identity",
              bounds.count == 2, bounds[1] - bounds[0] < API.maxStreamBlockSize else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let count = Int(bounds[1] - bounds[0]) + 1
        var headers = ["Content-Type": "video/x-matroska", "Content-Length": String(count),
                       "Content-Range": "bytes \(bounds[0])-\(bounds[1])/\(streamSize)"]
        var status = 206
        switch url.host {
        case "ignore.invalid": status = 200
        case "wrong.invalid": headers["Content-Range"] = "bytes 0-5/6"
        case "html.invalid": headers["Content-Type"] = "text/html"
        case "partial.invalid": status = 409
        case "denied.invalid": status = 403
        case "stream.invalid": Self.ranges.withLock { $0.append(header) }
        default: break
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let size = url.host == "short.invalid" ? count - 1 : count
        client?.urlProtocol(self, didLoad: Data(repeating: UInt8(truncatingIfNeeded: bounds[0]), count: size))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func streamAPI(_ host: String) throws -> API {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StreamServer.self]
    let profile = try Connection(base: Connection.address("https://\(host)/prefix"), authentication: .apiKey(streamKey),
                                 headers: ["X-NAS": "private"])
    return API(profile, session: URLSession(configuration: config))
}

@Test func streamRejectsUnexpectedResponsesAndIncompleteFiles() async throws {
    let file = try video()
    for host in ["ignore", "wrong", "short", "html"] {
        let api = try streamAPI(host + ".invalid")
        await #expect(throws: StreamError.range) { try await api.fileBlock(file, hash: streamHash, bytes: 1..<5) }
    }
    let partial = try streamAPI("partial.invalid")
    await #expect(throws: StreamError.unavailable) { try await partial.fileBlock(file, hash: streamHash, bytes: 0..<1) }
    let denied = try streamAPI("denied.invalid")
    await #expect(throws: ClientError.unauthorized) { try await denied.fileBlock(file, hash: streamHash, bytes: 0..<1) }
    await #expect(throws: ClientError.files) { try await partial.fileBlock(video(progress: 0.9), hash: streamHash, bytes: 0..<1) }
    await #expect(throws: ClientError.files) { try await partial.fileBlock(file, hash: "all", bytes: 0..<1) }
    await #expect(throws: ClientError.files) { try await partial.fileBlock(file, hash: streamHash, bytes: 0..<(streamSize + 1)) }
    #expect(try video("sample.exe").videoMIME == nil)
}

@Test func playerRequestsRespectFileAndBounds() throws {
    func parse(_ value: String, host: String = "127.0.0.1:1234") throws -> StreamRequest {
        try StreamRequest("GET /file HTTP/1.1\r\nHost: \(host)\r\nRange: \(value)", path: "/file", port: 1234, size: 100)
    }
    #expect(try parse("bytes=75-").bytes == 75..<100)
    #expect(try parse("bytes=-12").bytes == 88..<100)
    #expect(try parse("bytes=85-9223372036854775807").bytes == 85..<100)
    #expect(try parse("bytes=-200").bytes == 0..<100)
    for range in ["bytes=-0", "bytes=-", "bytes=3-2", "bytes=100-", "bytes=0-8,20-30",
                  "bytes=+1-3", "bytes=--1", "bytes=1-2\r\nRange: bytes=0-1"] {
        #expect(throws: StreamRequest.Failure.range) { try parse(range) }
    }
    #expect(throws: StreamRequest.Failure.forbidden) { try parse("bytes=0-1", host: "other.invalid:1234") }
}

@Test func playerLinksContainOnlyTheLoopbackAddress() throws {
    let url = try #require(URL(string: "http://127.0.0.1:1234/abc/video.mp4"))
    let iina = VideoPlayer.playbackURL(url, bundleID: VideoPlayer.iina.rawValue)
    let components = try #require(URLComponents(url: iina, resolvingAgainstBaseURL: false))
    #expect(components.scheme == "iina" && components.host == "open")
    #expect(components.queryItems == [URLQueryItem(name: "url", value: url.absoluteString)])
    #expect(VideoPlayer.playbackURL(url, bundleID: VideoPlayer.vlc.rawValue) == url)
    #expect(GeneralSection.matching("IINA") == [.playback])
}

@Test @MainActor func loopbackPlayerReadsOnlySelectedFileAndSeeks() async throws {
    let proxy = try StreamingProxy(api: streamAPI("stream.invalid"), hash: streamHash, file: video())
    let url = try await proxy.start()
    defer { proxy.stop() }
    #expect(url.host == "127.0.0.1" && url.pathExtension == "mkv")
    for secret in [streamHash, streamKey, "stream.invalid", "Private"] {
        #expect(!url.absoluteString.contains(secret))
    }
    let config = URLSessionConfiguration.ephemeral
    config.connectionProxyDictionary = [:]
    config.timeoutIntervalForResource = 6
    let player = URLSession(configuration: config)
    defer { player.invalidateAndCancel() }
    func read(_ method: String = "GET", _ range: String? = nil, from address: URL? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: address ?? url)
        request.httpMethod = method
        request.setValue(range, forHTTPHeaderField: "Range")
        let (body, response) = try await player.data(for: request)
        return (body, try #require(response as? HTTPURLResponse))
    }
    let (empty, head) = try await read("HEAD")
    #expect(head.statusCode == 200 && head.expectedContentLength == streamSize && empty.isEmpty)
    #expect(head.value(forHTTPHeaderField: "Accept-Ranges") == "bytes")
    #expect(try await read("GET", from: url.deletingLastPathComponent().appending(component: "other")).1.statusCode == 404)
    #expect(try await read("POST").1.statusCode == 405)
    #expect(try await read("GET", "bytes=\(streamSize)-").1.statusCode == 416)
    #expect(StreamServer.ranges.withLock { $0 } == ["bytes=0-0"])
    let (tail, partial) = try await read("GET", "bytes=-4")
    #expect(partial.statusCode == 206 && tail == Data(repeating: 13, count: 4))
    #expect(partial.value(forHTTPHeaderField: "Content-Range") == "bytes \(streamSize-4)-\(streamSize-1)/\(streamSize)")
    let (body, full) = try await read()
    #expect(full.statusCode == 200 && body.count == streamSize)
    #expect(StreamServer.ranges.withLock { Array($0.suffix(2)) } == ["bytes=0-2097151", "bytes=2097152-2097168"])
    proxy.stop()
    await #expect(throws: URLError.self) { try await read("GET", "bytes=0-1") }
}
