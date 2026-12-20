import AppKit
import SwiftUI
import UniformTypeIdentifiers
import TorrentKit

extension QueueMove {
    var title: String {
        switch self {
        case .top: L("В начало очереди")
        case .up: L("Повысить приоритет")
        case .down: L("Понизить приоритет")
        case .bottom: L("В конец очереди")
        }
    }

    var symbol: String {
        switch self {
        case .top: "arrow.up.to.line"
        case .up: "arrow.up"
        case .down: "arrow.down"
        case .bottom: "arrow.down.to.line"
        }
    }
}

struct QueueMenu: View {
    let store: Store

    var body: some View {
        Menu(L("Приоритет в очереди"), systemImage: "list.number") {
            if let issue = store.queueIssue { Text(issue); Divider() }
            ForEach(QueueMove.allCases, id: \.self) { action in
                Button(action.title, systemImage: action.symbol) { store.move(action) }
                    .disabled(!store.canMove)
            }
        }.disabled(!store.canShare)
    }
}

extension Store {
    private var orderedSelection: [Transfer] { sortedRows.filter { selection.contains($0.id) } }

    func copyMagnets(to pasteboard: NSPasteboard = .general) {
        guard canShare else { return }
        do {
            let links = try Transfer.magnets(for: orderedSelection)
            pasteboard.clearContents()
            pasteboard.setString(links, forType: .string)
        } catch { commandError = Self.describe(error) }
    }

    func chooseExportDestination() {
        guard canShare else { return }
        let items = orderedSelection
        let session = sessionID
        guard let first = items.first else { return }
        let panel: NSSavePanel
        if items.count == 1 {
            panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data]
            panel.nameFieldStringValue = first.exportName
            panel.isExtensionHidden = false
        } else {
            let folder = NSOpenPanel()
            folder.canChooseDirectories = true
            folder.canChooseFiles = false
            folder.allowsMultipleSelection = false
            folder.prompt = L("Экспортировать")
            panel = folder
        }
        panel.canCreateDirectories = true
        panel.message = L("Файлы .torrent могут содержать личные ключи трекеров.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exportSelected(to: url, items: items, session: session)
    }
}

enum TorrentExport {
    @concurrent static func write(_ data: Data, named name: String, to destination: URL, multiple: Bool) async throws {
        if !multiple {
            // NSSavePanel has already handled the replace confirmation.
            try data.write(to: destination, options: .atomic)
            return
        }
        guard TransferCommand.validComponent(name), name.hasSuffix(".torrent") else { throw ClientError.files }
        let stem = String(name.dropLast(8))
        var number = 1
        while true {
            try Task.checkCancellation()
            let file = number == 1 ? name : "\(stem) (\(number)).torrent"
            do {
                try data.write(to: destination.appending(component: file), options: .withoutOverwriting)
                return
            } catch CocoaError.fileWriteFileExists {
                number += 1
            }
        }
    }
}
