import AppKit
import Foundation
import SwiftUI
import Synchronization
import Testing
import TorrentKit
@testable import Bitwing

private let identical = String(repeating: "d", count: 40)

private final class FleetServer: URLProtocol, @unchecked Sendable {
    static let mutations = Mutex<[String]>([])
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let host = url.host!
        var status = 200
        var output = ""
        if request.value(forHTTPHeaderField: "X-Profile") != host || host == "offline.invalid" { status = 403 }
        else if request.httpMethod == "POST" {
            Self.mutations.withLock { $0.append(host + "/" + url.lastPathComponent) }
            output = "Ok."
        } else {
            switch url.lastPathComponent {
            case "version": output = "v5.3.1"
            case "webapiVersion": output = "2.16.2"
            case "maindata" where host == "panel.invalid":
                let extra = String(repeating: "a", count: 40)
                let done = String(repeating: "b", count: 40)
                output = """
                {"rid":41,"full_update":true,"server_state":{"dl_info_speed":11471512,"up_info_speed":450000,"queueing":true},
                  "torrents":{
                    "\(identical)":{"name":"Linux Desktop 26.04 ARM64","state":"downloading","progress":0.54,"priority":2,
                      "seq_dl":true,"f_l_piece_prio":false,
                      "eta":345,"dlspeed":8254112,"added_on":11,"magnet_uri":"magnet:?xt=urn:btih:\(identical)&dn=Desktop%20ARM64"},
                    "\(extra)":{"name":"Server ISO · 64-bit","state":"forcedDL","progress":0.28,"priority":1,"dlspeed":3217400,
                      "seq_dl":false,"f_l_piece_prio":false,
                      "eta":4270,"added_on":10,"magnet_uri":"magnet:?xt=urn:btih:\(extra)"},
                    "\(done)":{"name":"Completed ISO","state":"uploading","progress":1,"priority":-1,"added_on":12,
                      "seq_dl":false,"f_l_piece_prio":true}}}
                """
            case "maindata":
                output = """
                {"rid":42,"full_update":true,"server_state":{"dl_info_speed":1024,"up_info_speed":128},"torrents":{"\(identical)":{"name":"\(host)","state":"downloading"}}}
                """
            default: status = 404
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(output.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test @MainActor func simultaneousServersKeepIDsAndCommandsSeparate() async throws {
    let profiles = try ["one.invalid", "two.invalid", "offline.invalid"].map { host in
        try Connection(name: "Same name", base: Connection.address("https://" + host), authentication: .anonymous,
                       headers: ["X-Profile": host])
    }
    var book = ServerBook()
    for profile in profiles { book.save(profile, select: profile == profiles[0]) }
    let store = Store(access: StoreAccess(load: { book }, save: { book = $0 }, api: { profile in
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FleetServer.self]
        return API(profile, session: URLSession(configuration: config))
    }))
    store.launch()
    store.showAllServers()
    for _ in 0..<100 where store.sources.contains(where: \.refreshing) { try await Task.sleep(for: .milliseconds(10)) }
    #expect(store.sources.count == 3)
    #expect(store.sources.filter(\.online).count == 2)
    #expect(store.sources.last?.connectionError != nil)
    #expect(MenuRates(store).count == 2 && MenuRates(store).down == 2048 && MenuRates(store).up == 256)
    #expect(Set(store.menuDownloads.map(\.id.server)) == Set(profiles.prefix(2).map(\.id)))
    #expect(Set(store.menuDownloads.map(\.item.id)) == [identical])
    #expect(Set(store.sources.map(\.serverName)).count == 3)
    #expect(store.sources.compactMap { $0.library.items[identical]?.name } == ["one.invalid", "two.invalid"])
    let ids = Set(store.sources.filter(\.online).compactMap { source in
        source.connection.map { FleetRow.ID(server: $0.id, hash: identical) }
    })
    #expect(ids.count == 2)
    store.perform(.stop, ids: [identical])
    #expect(!store.working && FleetServer.mutations.withLock { $0.isEmpty })
    store.sheet = .add
    let secondClient = try #require(store.sources[1].api)
    await #expect(throws: URLError.self) {
        try await store.add(.magnet("magnet:?xt=urn:btih:" + identical), draft: nil, options: .init(),
                            using: secondClient, server: profiles[0])
    }
    try await store.add(.magnet("magnet:?xt=urn:btih:" + identical), draft: nil, options: .init(),
                        using: secondClient, server: profiles[1])
    #expect(store.connection == profiles[0] && store.allServers)
    #expect(FleetServer.mutations.withLock { $0 } == ["two.invalid/add"])
    store.didDismissSheet()
    store.openTransfer(on: profiles[1], hash: identical)
    for _ in 0..<100 where store.refreshing { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!store.allServers && store.sources.count == 1)
    #expect(store.selection == [identical] && store.selected.first?.name == "two.invalid")
    #expect(book.selectedID == profiles[1].id)
    try store.forget(profiles[1].id)
}

@Test func widgetDataContainsOnlyStatistics() throws {
    let value = ActivitySnapshot(date: .now, servers: 1, downloads: 5, uploads: 1, down: 2048,
                                 up: 0, free: 500, language: "en")
    let bytes = try JSONEncoder().encode(value)
    let object = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(Set(object.keys) == ["date", "servers", "downloads", "uploads", "down", "up", "free", "language"])
    #expect(try JSONDecoder().decode(ActivitySnapshot.self, from: bytes) == value)
}

@MainActor private func panelStore() throws -> Store {
    let host = "panel.invalid"
    let profile = try Connection(name: "Vault", base: Connection.address("https://" + host), authentication: .anonymous,
                                 headers: ["X-Profile": host])
    var book = ServerBook()
    book.save(profile, select: true)
    return Store(access: StoreAccess(load: { book }, save: { book = $0 }, api: { profile in
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FleetServer.self]
        return API(profile, session: URLSession(configuration: config))
    }))
}

@Test @MainActor func downloadModeMenuTargetsOnlyUnfinishedTransfersNeedingAChange() async throws {
    let store = try panelStore()
    store.launch()
    for _ in 0..<100 where store.refreshing { try await Task.sleep(for: .milliseconds(10)) }
    let coordinator = TransferTable.Coordinator(store)
    let extra = String(repeating: "a", count: 40)
    let done = String(repeating: "b", count: 40)
    store.selection = [done]
    #expect(store.downloadModes.isEmpty)
    store.selection = [identical, extra, done]
    let menu = coordinator.menu()
    let sequential = try #require(menu.item(withTitle: L("Загружать последовательно")))
    let firstLast = try #require(menu.item(withTitle: L("Скачать сперва крайние части")))
    #expect(sequential.isEnabled && sequential.state == .mixed)
    #expect(firstLast.isEnabled && firstLast.state == .off)
    let item = try #require(sequential.representedObject as? DownloadModeItem)
    #expect(item.targets(in: store.library, enabled: true) == [extra])
    #expect(item.targets(in: store.library, enabled: false) == [identical])
    store.selection = [extra]
    coordinator.toggleDownloadMode(sequential)
    #expect(!store.working)
    store.sheet = .add
    #expect(coordinator.menu().item(withTitle: sequential.title)?.isEnabled == false)
}

@Test @MainActor func compactPanelShowsCurrentTransfersAndJumpsToTheSelectedOne() async throws {
    let store = try panelStore()
    #expect(MenuRates(store).label == "↓ —  ↑ —")
    store.launch()
    for _ in 0..<100 where store.refreshing { try await Task.sleep(for: .milliseconds(10)) }
    let rates = MenuRates(store)
    #expect(rates.label == "↓ " + Display.rate(11471512) + "  ↑ " + Display.rate(450000))
    #expect(store.menuDownloads.map(\.progress) == [0.54, 0.28])
    let panel = NSHostingView(rootView: StatusMenu(store: store).background(Color(nsColor: .windowBackgroundColor)))
    let size = panel.fittingSize
    #expect(size.width == 350 && size.height > 200 && size.height < 500)
    store.showSearch()
    let row = try #require(store.menuDownloads.first)
    let profile = try #require(store.connection)
    store.openTransfer(on: profile, hash: row.id.hash)
    #expect(!store.showingSearch && store.selection == [identical] && store.canMove)
    store.sort = RowSort(column: .queue, ascending: true)
    #expect(store.sortedRows.map(\.queuePosition) == [1, 2, nil])
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    store.selection = Set(store.menuDownloads.map(\.id.hash))
    store.copyMagnets(to: board)
    let extra = String(repeating: "a", count: 40)
    #expect(board.string(forType: .string) == "magnet:?xt=urn:btih:\(extra)\nmagnet:?xt=urn:btih:\(identical)&dn=Desktop%20ARM64")
    store.selection = Set(store.sortedRows.map(\.id))
    #expect(!store.canMove)
}
