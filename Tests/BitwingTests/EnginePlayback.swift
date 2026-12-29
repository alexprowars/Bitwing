import CryptoKit
import Foundation
import Testing
import TorrentKit
@testable import Bitwing

// Called only by the opt-in local engine test, with no trackers or peers.
@MainActor func verifyRemotePlayback(_ api: API, downloads: URL) async throws {
    let path = downloads.appending(component: "stream.mp4")
    let bytes = Data(repeating: 7, count: 65536) + Data("last bytes".utf8)
    try bytes.write(to: path)
    let pieces = stride(from: 0, to: bytes.count, by: 16384).reduce(into: Data()) { data, offset in
        let piece = bytes[offset..<min(offset + 16384, bytes.count)]
        data.append(contentsOf: Insecure.SHA1.hash(data: piece))
    }
    var torrent = Data("d4:infod6:lengthi\(bytes.count)e4:name10:stream.mp412:piece lengthi16384e6:pieces\(pieces.count):".utf8)
    torrent.append(pieces)
    torrent.append(Data("7:privatei1eee".utf8))
    var options = DownloadOptions()
    options.start = false
    options.path = downloads.path
    let preview = try #require(await api.preview(.file(torrent)))
    try await api.add(preview, options: options)
    let hash = try #require(preview.torrentIDs.first)
    try await api.perform(.recheck, ids: [hash])
    var file: ContentFile?
    for _ in 0..<60 {
        file = try await api.files(hash).first
        if file?.readyForMac == true { break }
        try await Task.sleep(for: .milliseconds(100))
    }
    #expect(try await api.torrentIDs().contains(hash))
    let proxy = try StreamingProxy(api: api, hash: hash, file: #require(file))
    let url = try await proxy.start()
    defer { proxy.stop() }
    var request = URLRequest(url: url, timeoutInterval: 5)
    request.setValue("bytes=-10", forHTTPHeaderField: "Range")
    let (tail, response) = try await URLSession.shared.data(for: request)
    #expect((response as? HTTPURLResponse)?.statusCode == 206)
    #expect(tail == bytes.suffix(10))
}
