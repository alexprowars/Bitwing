import Foundation
import Testing
@testable import TorrentKit

@Test func opensFilesIncludingNonASCIINames() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "Набор №1 + test.TORRENT")
    let bytes = Data("d4:infodee".utf8)
    try bytes.write(to: file)
    guard case .file(let opened) = try await Source.open(file) else {
        Issue.record("Expected a torrent file")
        return
    }
    #expect(opened == bytes)
    let symbolic = directory.appending(path: "link.torrent")
    try FileManager.default.createSymbolicLink(at: symbolic, withDestinationURL: file)
    await #expect(throws: ClientError.invalidSource) { try await Source.open(symbolic) }
    try Data().write(to: file)
    await #expect(throws: ClientError.invalidSource) { try await Source.open(file) }
    await #expect(throws: ClientError.invalidSource) { try await Source.open(file.appendingPathExtension("txt")) }
}

@Test func acceptsOnlyTorrentSourcesAndPreservesEscaping() async throws {
    for topic in ["btih:" + String(repeating: "b", count: 40), "btmh:1220" + String(repeating: "a", count: 64)] {
        let query = "?xt=urn:" + topic + "&dn=A+B%20name&tr=https%3A%2F%2Fexample.invalid%2Fa%3Fx%3D1%26y%3D2"
        let url = try #require(URL(string: "MAGNET:" + query))
        guard case .magnet(let link) = try await Source.open(url) else {
            Issue.record("Expected a magnet link")
            return
        }
        #expect(link == "magnet:" + query)
    }
    for text in ["https://example.invalid/a.torrent", "file://example.invalid/a.torrent",
                 "magnet:?dn=test", "magnet:?xt=urn:btih:", "other:?xt=urn:btih:1"] {
        let url = try #require(URL(string: text))
        await #expect(throws: ClientError.invalidSource) { try await Source.open(url) }
    }
}
