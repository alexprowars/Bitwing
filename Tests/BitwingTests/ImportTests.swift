import Foundation
import AppKit
import Testing
import TorrentKit
@testable import Bitwing

@Test @MainActor func pendingImportsWaitForTheAddSheet() throws {
    let store = Store()
    let one = URL(filePath: "/tmp/One.torrent")
    let two = try #require(URL(string: "magnet:?xt=urn:btih:" + String(repeating: "a", count: 40)))
    store.enqueue([one, two])
    #expect(!store.canPresentImport)
    #expect(store.takeImport() == nil)
    store.sheet = .connection
    #expect(store.takeImport() == nil)
    store.sheet = nil
    store.didDismissSheet()
    store.sheet = .add
    #expect(store.takeImport() == one)
    store.enqueue([one])
    #expect(store.pendingImports == [two, one])
    store.sheet = nil
    #expect(store.takeImport() == nil)
    store.didDismissSheet()
    store.sheet = .add
    #expect(store.takeImport() == two)
    store.cancelPendingImports()
    #expect(store.takeImport() == nil)
}

@Test func bundleDeclaresTorrentAndMagnet() throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: root.appending(path: "Resources/Info.plist"))
    let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
    let app = try #require(plist as? [String: Any])
    let documents = try #require(app["CFBundleDocumentTypes"] as? [[String: Any]])
    let urls = try #require(app["CFBundleURLTypes"] as? [[String: Any]])
    let types = try #require(app["UTImportedTypeDeclarations"] as? [[String: Any]])
    let first = try #require(types.first)
    let tags = try #require(first["UTTypeTagSpecification"] as? [String: Any])
    let identifier = try #require(first["UTTypeIdentifier"] as? String)
    #expect(tags["public.filename-extension"] as? [String] == ["torrent"])
    #expect((documents.first?["LSItemContentTypes"] as? [String])?.contains(identifier) == true)
    #expect(urls.first?["CFBundleURLSchemes"] as? [String] == ["magnet"])
}

@Test @MainActor func readsFinderDropsWithoutChangingTheClipboard() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let first = URL(filePath: "/tmp/Набор 1.TORRENT")
    let other = URL(filePath: "/tmp/unrelated.txt")
    let second = URL(filePath: "/tmp/b.torrent")
    #expect(board.writeObjects([first as NSURL, other as NSURL, second as NSURL]))
    #expect(TorrentDrop.urls(from: board) == [first, second])
    board.clearContents()
    let magnet = try #require(URL(string: "magnet:?xt=urn:btih:" + String(repeating: "b", count: 40)))
    #expect(board.writeObjects([magnet as NSURL]))
    #expect(TorrentDrop.urls(from: board) == [magnet])
}

// The data source consumes the same file-URL pasteboard objects that Finder supplies.
@MainActor private final class TestDrop: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    nonisolated var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

@Test @MainActor func tableDropReachesTheAddSheet() async throws {
    let event = TestDrop()
    defer { event.draggingPasteboard.releaseGlobally() }
    let table = NSTableView(frame: .init(x: 0, y: 0, width: 400, height: 200))
    let store = Store()
    let coordinator = TransferTable.Coordinator(store)
    table.dataSource = coordinator
    store.selection = ["untouched"]
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "Local.torrent")
    let data = Data("d4:infodee".utf8)
    try data.write(to: file)
    let link = try #require(URL(string: "magnet:?xt=urn:btih:" + String(repeating: "a", count: 40)))
    #expect(event.draggingPasteboard.writeObjects([file as NSURL, link as NSURL]))
    #expect(table.dataSource?.tableView?(table, validateDrop: event, proposedRow: 0, proposedDropOperation: .above) == .copy)
    #expect(table.dataSource?.tableView?(table, acceptDrop: event, row: -1, dropOperation: .on) == true)
    #expect(store.selection == ["untouched"])
    store.sheet = .add
    let droppedFile = try #require(store.takeImport())
    guard case .file(let opened) = try await Source.open(droppedFile) else {
        Issue.record("Expected a torrent")
        return
    }
    #expect(opened == data)
    #expect(store.takeImport() == link)
    #expect(store.takeImport() == nil)
    event.draggingPasteboard.clearContents()
    #expect(event.draggingPasteboard.writeObjects([directory.appending(path: "unrelated.txt") as NSURL]))
    #expect(table.dataSource?.tableView?(table, validateDrop: event, proposedRow: 0, proposedDropOperation: .above) == [])
    #expect(table.dataSource?.tableView?(table, acceptDrop: event, row: -1, dropOperation: .on) == false)
    #expect(store.pendingImports.isEmpty)
}
