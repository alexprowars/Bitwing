import Testing
import Foundation
@testable import TorrentKit

private let key = "qbt_" + String(repeating: "Z", count: 28)

@Test func importsLegacyConnectionAndKeepsProfilesSeparate() throws {
    let legacy = try JSONEncoder().encode(["address": "https://home.invalid/qbt", "key": key])
    var book = try ServerBook.decode(legacy)
    let home = try #require(book.startup)
    #expect(home.title == "home.invalid")
    #expect(home.authentication == .apiKey(key))
    let work = try Connection(name: "Другой", base: #require(URL(string: "https://other.invalid")),
                              authentication: .standard(username: "login", password: "example"),
                              headers: ["X-Example": "value"], autoConnect: false)
    book.save(work, select: false)
    #expect(book.selected == home)
    book.save(work, select: true)
    var restored = try ServerBook.decode(JSONEncoder().encode(book))
    #expect(restored.profiles == [home, work])
    #expect(restored.selected == work)
    #expect(restored.startup == nil)
    restored.remove(work.id)
    #expect(restored.selected == nil)
    #expect(restored.profiles == [home])
    restored.save(home, select: true)
    #expect(restored.startup == home)
}

@Test func editingCredentialsRequiresSameEndpointAndLogin() throws {
    let base = try Connection.address("https://proxy.invalid:9443/path")
    let server = try Connection(base: base, authentication: .standard(username: "name", password: "sample"),
                                headers: ["X-Proxy": "sample-header"])
    var draft = ServerDraft(server)
    #expect(draft.secret.isEmpty)
    #expect(draft.headers.first?.value.isEmpty == true)
    #expect(try draft.connection() == server)
    draft.username = "other"
    #expect(!draft.hasSavedSecret)
    #expect(throws: ClientError.credentials) { try draft.connection() }
    draft = ServerDraft(server)
    draft.host = "different.invalid"
    #expect(!draft.hasSavedSecret)
    #expect(!draft.hasSavedHeader("X-Proxy"))
    draft.secret = "new-password"
    #expect(throws: ClientError.header) { try draft.connection() }
    draft = ServerDraft(server)
    draft.https = false
    #expect(!draft.hasSavedSecret)
    draft = ServerDraft(server)
    draft.path = "/different"
    #expect(!draft.hasSavedSecret)
    draft = ServerDraft(server)
    draft.mode = .basic
    #expect(!draft.hasSavedSecret)
}

@Test func wizardHandlesURLAndRejectsBadHeadersAndPorts() throws {
    var draft = ServerDraft()
    draft.secret = key
    draft.host = "https://PROXY.invalid:9443/qbt/"
    draft.parsePastedAddress()
    #expect(draft.host == "proxy.invalid")
    #expect(draft.port == "9443")
    #expect(draft.path == "/qbt")
    #expect(try draft.connection().base.absoluteString == "https://proxy.invalid:9443/qbt")
    for port in ["0", "99999", "abc", "-5"] {
        draft.port = port
        #expect(throws: ClientError.port) { try draft.connection() }
    }
    draft.port = ""
    for name in ["Host", "Authorization", "content-length", "Referer", "CoOkie", "A B", "X:Foo"] {
        draft.headers = [HeaderDraft(name: name, value: "invalid")]
        #expect(throws: ClientError.header) { try draft.connection() }
    }
    draft.headers = [HeaderDraft(name: "X-Test", value: "a\r\nBad: field")]
    #expect(throws: ClientError.header) { try draft.connection() }
    draft.headers = [HeaderDraft(name: "X-Test", value: "1"), HeaderDraft(name: "x-test", value: "2")]
    #expect(throws: ClientError.header) { try draft.connection() }
    draft.headers = []
    draft.host = "::1"
    draft.https = false
    draft.mode = .anonymous
    #expect(try draft.connection().base.absoluteString == "http://[::1]/qbt")
}

@Test func fileTreeUsesStableIndicesAfterSortingAndGrouping() throws {
    let data = Data(#"""
    [
      {"name":"album/a/disc","size":1000,"index":18,"priority":0,"progress":0.2,"availability":0.5},
      {"name":"album/b","size":3000,"index":5,"priority":7,"progress":1,"availability":1},
      {"name":"z","size":1000,"index":9,"priority":6,"progress":0.1,"availability":-1}
    ]
    """#.utf8)
    let files = try JSONDecoder().decode([ContentFile].self, from: data)
    let tree = FileNode.tree(files, sortedBy: [KeyPathComparator(\.name, order: .reverse)])
    let album = try #require(tree.last)
    #expect(album.name == "album")
    #expect(album.progress == 0.8)
    #expect(album.remaining == 800)
    #expect(album.availability == 0.875)
    #expect(album.enabled == 1 && album.count == 2 && album.priority == -1)
    #expect(FileNode.indices(in: tree, selected: [album.id, "file:18"]) == [5, 18])
    #expect(FileNode.indices(in: tree, selected: ["file:9", "folder:album/a"]) == [9, 18])
    #expect(FileNode.indices(in: tree, selected: ["file:0"]).isEmpty)
}
