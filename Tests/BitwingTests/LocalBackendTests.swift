import AppKit
import CryptoKit
import Foundation
import Testing
import TorrentKit
@testable import Bitwing

@Test func localSettingsKeepQueueAndRestrictBothQtFiles() throws {
    let fs = FileManager.default
    let root = fs.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? fs.removeItem(at: root) }
    try LocalBackend.configure(root, key: "first")
    let folder = root.appending(path: "qBittorrent/config")
    let normal = folder.appending(component: "qBittorrent.ini")
    let recovery = folder.appending(component: "qBittorrent_new.ini")
    try "[WebUI]\nAddress=*\nUseUPnP=true\n[BitTorrent]\nSession\\DHTEnabled=false\n"
        .write(to: recovery, atomically: true, encoding: .utf8)
    try LocalBackend.configure(root, key: "second")
    for url in [normal, recovery] {
        let config = try String(contentsOf: url, encoding: .utf8)
        #expect(config.contains("[WebUI]\nEnabled=true\nAddress=127.0.0.1"))
        #expect(config.contains("LocalHostAuth=true"))
        #expect(config.contains("APIKey=second"))
        #expect(!config.contains("Address=*") && !config.contains("first"))
        #expect(config.components(separatedBy: "[WebUI]").count == 2)
        #expect(try fs.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o600)
    }
    try LocalBackend.configure(root, key: nil)
    #expect(try String(contentsOf: recovery, encoding: .utf8).contains("Session\\DHTEnabled=false"))
    #expect(try !String(contentsOf: normal, encoding: .utf8).contains("second"))
}

@Test @MainActor func invalidEngineArchiveNeverInstallsOrSavesAProfile() async throws {
    let fs = FileManager.default
    let root = fs.temporaryDirectory.appending(component: UUID().uuidString)
    try fs.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fs.removeItem(at: root) }
    let file = root.appending(component: "tampered.zip")
    try Data("bad".utf8).write(to: file)
    let package = EnginePackage(source: file, size: 3, archiveHash: "invalid", executableHash: "invalid")
    let backend = LocalBackend(root: root, package: package)
    let profile = try Connection.local(name: "", autoConnect: true)
    let store = Store(access: StoreAccess(load: { ServerBook() }, save: { _ in Issue.record("Unexpected save") }, backend: backend))
    do {
        try await store.createLocal(profile, downloads: root)
        Issue.record("An unverified archive was installed")
    } catch EngineError.integrity {}
    #expect(store.servers.profiles.isEmpty && store.connection == nil)
    #expect(try fs.contentsOfDirectory(atPath: root.appending(component: "Engines").path).isEmpty)
    #expect(!fs.fileExists(atPath: root.appending(component: "Profiles").path))
}

@Test @MainActor func cancellingLocalSetupLeavesTheExistingSelectionIntact() async throws {
    let remote = try Connection(base: #require(URL(string: "https://server.invalid")), authentication: .anonymous)
    var book = ServerBook()
    book.save(remote, select: true)
    let server = try Connection.local(name: "Mac", autoConnect: true)
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let backend = LocalBackend(root: root)
    let store = Store(access: StoreAccess(load: { book }, save: { _ in Issue.record("Saved a cancelled profile") },
                                          backend: backend))
    try store.loadProfiles()
    let task = Task { try await store.createLocal(server, downloads: FileManager.default.temporaryDirectory) }
    task.cancel()
    do { try await task.value; Issue.record("Creation ignored cancellation") } catch is CancellationError {}
    #expect(store.servers.selected == remote)
    #expect(store.servers.profiles == [remote])
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

// Opt in with make test-engine. No user Keychain, normal qBittorrent data or peers.
@Test(.enabled(if: ProcessInfo.processInfo.environment["BITWING_TEST_ENGINE"] == "1"))
@MainActor func localEngineEndToEnd() async throws {
    let fs = FileManager.default
    let root = fs.temporaryDirectory.appending(component: "Bitwing test " + UUID().uuidString)
    defer { try? fs.removeItem(at: root) }
    let build = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(component: "build")
    let file = build.appending(component: EnginePackage.filename)
    let data = try Data(contentsOf: file, options: .mappedIfSafe)
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    let known = try String(contentsOf: build.appending(component: "BitwingEngine.sha256"), encoding: .utf8)
    try #require(known.contains(digest + "  " + EnginePackage.filename))
    let bin = Process()
    bin.executableURL = URL(filePath: "/usr/bin/unzip")
    bin.arguments = ["-p", file.path, "qbittorrent-nox.app/" + EnginePackage.executablePath]
    let pipe = Pipe()
    bin.standardOutput = pipe
    try bin.run()
    let hash = SHA256.hash(data: pipe.fileHandleForReading.readDataToEndOfFile()).map { String(format: "%02x", $0) }.joined()
    bin.waitUntilExit()
    try #require(bin.terminationStatus == 0)
    let package = EnginePackage(source: file, size: Int64(data.count), archiveHash: digest, executableHash: hash)
    let server = try Connection.local(name: "Этот Mac", autoConnect: true)
    let folder = root.appending(path: "Profiles/\(server.id.uuidString)/qBittorrent/config")
    try fs.createDirectory(at: folder, withIntermediateDirectories: true)
    let settings = folder.appending(component: "qBittorrent.ini")
    try #"""
    [Meta]
    MigrationVersion=12
    [Network]
    PortForwardingEnabled=false
    [BitTorrent]
    Session\DHTEnabled=false
    Session\LSDEnabled=false
    Session\PeXEnabled=false
    Session\Interface=lo0
    Session\InterfaceAddress=127.0.0.1
    """#.write(to: settings, atomically: true, encoding: .utf8)
    let downloads = root.appending(component: "Загрузки 1")
    try fs.createDirectory(at: downloads, withIntermediateDirectories: true)
    var book = ServerBook()
    let backend = LocalBackend(root: root, package: package)
    let store = Store(access: StoreAccess(load: { book }, save: { book = $0 }, backend: backend))
    let unavailable = EnginePackage(source: root.appending(component: "missing.zip"),
                                    size: package.size, archiveHash: digest, executableHash: hash)
    let second = LocalBackend(root: root, package: unavailable)
    func stoppedItem(_ api: API) async throws -> Transfer? {
        var library = Library()
        for _ in 0..<30 {
            _ = try library.apply(await api.sync(rid: 0))
            if let item = library.items.values.first, item.isStopped { return item }
            try await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }
    do {
        let progress = Progress(totalUnitCount: 1)
        try await store.createLocal(server, downloads: downloads, progress: progress)
        #expect(progress.isFinished)
        #expect(book.startup == server && store.online && store.version?.app == "v5.3.1")
        let port = try await backend.port(for: server)
        let anonymous = try Connection(base: #require(URL(string: "http://127.0.0.1:\(port)")),
                                       authentication: .anonymous, allowHTTP: true)
        do {
            _ = try await API(anonymous).version()
            Issue.record("Local authentication was bypassed")
        } catch ClientError.unauthorized {}
        let client = try #require(store.api)
        // A private, trackerless, stopped five-byte torrent. Never contact a peer.
        let torrent = Data("d4:infod6:lengthi5e4:name10:sample.bin12:piece lengthi16384e6:pieces20:012345678901234567897:privatei1eee".utf8)
        var options = DownloadOptions()
        options.start = false
        _ = try await client.add(.file(torrent), options: options)
        let item = try await stoppedItem(client)
        try #require(item?.name == "sample.bin")
        let id = try #require(item?.id)
        func waitForRefresh() async throws {
            for _ in 0..<100 where store.working || store.refreshing {
                try await Task.sleep(for: .milliseconds(50))
            }
            try #require(store.online && !store.working && !store.refreshing && store.commandError == nil)
        }
        store.refresh()
        try await waitForRefresh()
        store.selection = [id]
        _ = NSApplication.shared
        let coordinator = TransferTable.Coordinator(store)
        for mode in DownloadMode.allCases {
            for enabled in [true, false] {
                let menu = coordinator.menu()
                let toggle = try #require(menu.item(withTitle: mode.title))
                try #require(toggle.isEnabled && toggle.state == (enabled ? .off : .on))
                menu.performActionForItem(at: menu.index(of: toggle))
                try #require(store.working, "Expected \(mode) command to start")
                try await waitForRefresh()
                let updated = try #require(store.library.items[id])
                #expect(updated.isStopped)
                try #require(mode.value(in: updated) == enabled, "Expected \(mode) to be \(enabled)")
            }
        }
        await backend.shutdown()
        #expect(try !String(contentsOf: settings, encoding: .utf8).contains("qbt_"))
        // Simulate an offline relaunch with no source archive and concurrent consumers.
        let restored = try ServerBook.decode(JSONEncoder().encode(book))
        let connection = try #require(restored.startup)
        async let a = second.port(for: connection)
        async let b = second.port(for: connection)
        let (p1, p2) = try await (a, b)
        #expect(p1 == p2)
        let api = API(connection, localPort: { try await second.port(for: $0) })
        let prefs = try await api.preferences()
        #expect(prefs.defaultDirectory == downloads.path)
        #expect(PreferenceDraft(prefs).text("web_ui_port").isEmpty)
        let restoredItem = try await stoppedItem(api)
        #expect(restoredItem?.id == item?.id)
        // Use the remote profile code path against the isolated, loopback-only engine.
        let nas = try Connection(base: #require(URL(string: "http://127.0.0.1:\(p1)")),
                                 authentication: connection.authentication, allowHTTP: true)
        try await verifyRemotePlayback(API(nas), downloads: downloads)
        await second.forget(server.id)
        #expect(try !String(contentsOf: settings, encoding: .utf8).contains("qbt_"))
        do { _ = try await api.version(); Issue.record("Forgotten backend restarted") }
        catch is CancellationError {}
        try store.forget(server.id)
        #expect(book.profiles.isEmpty && !store.online)
    } catch {
        await backend.shutdown()
        await second.shutdown()
        throw error
    }
}
