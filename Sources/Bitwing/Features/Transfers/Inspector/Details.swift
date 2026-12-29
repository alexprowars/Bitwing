import SwiftUI
import TorrentKit

private enum InspectorTab: String, CaseIterable {
    case main = "Главное", trackers = "Трекеры", peers = "Пиры", seeds = "Веб-сиды", files = "Содержимое"
}

struct Details: View {
    let store: Store
    @State private var tab = InspectorTab.main

    var body: some View {
        let items = store.selected
        VStack(spacing: 0) {
            Group {
                if items.count == 1 {
                    Picker(L("Сведения"), selection: $tab) {
                        ForEach(InspectorTab.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                } else {
                    Text(L("Выбрано раздач — %@", items.count)).fontWeight(.medium)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 26)
            .overlay(alignment: .trailing) {
                Button(L("Скрыть сведения"), systemImage: "xmark.circle.fill") { store.showDetails = false }
                    .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.secondary)
                    .help(L("Скрыть сведения (⌘I)"))
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            Divider()
            if items.count == 1, let item = items.first {
                if let api = store.api, store.online {
                    Inspector(store: store, item: item, api: api, tab: tab)
                        .id(item.id + tab.rawValue)
                } else {
                    Text(L("Нет связи с сервером")).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                HStack(spacing: 40) {
                    stat(L("Размер"), Display.bytes(items.reduce(0) { $0 + $1.size }))
                    stat(L("Загрузка"), Display.rate(items.reduce(0) { $0 + $1.downloadRate }))
                    stat(L("Отдача"), Display.rate(items.reduce(0) { $0 + $1.uploadRate }))
                    if let api = store.api {
                        GroupTrackers(api: api, server: store.serverName, hashes: Set(items.map(\.id)))
                            .disabled(!store.canManage)
                    }
                }.padding().frame(maxHeight: .infinity)
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).monospacedDigit().textSelection(.enabled)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Inspector: View {
    let store: Store
    let item: Transfer
    let api: API
    let tab: InspectorTab

    private enum DataSet {
        case main(Properties, [Int]), trackers([Tracker]), peers([Peer]), seeds([WebSeed]), files([ContentFile], Int)
    }
    @State private var data: DataSet?
    @State private var error: String?
    @State private var retry = 0

    var body: some View {
        let revision = tab == .files ? store.fileRevision : 0
        let session = store.sessionID
        Group {
            if let error {
                VStack(spacing: 8) {
                    Text(error).foregroundStyle(.secondary)
                    Button(L("Повторить")) { retry += 1 }
                }
            } else {
                switch data {
                case .main(let properties, let pieces):
                    Overview(item: item, info: properties, pieces: pieces)
                case .trackers(let rows): TrackerTable(rows: rows, api: api, hash: item.id, refresh: { retry += 1 })
                case .peers(let rows): PeerTable(rows: rows)
                case .seeds(let rows): WebSeedTable(rows: rows, api: api, hash: item.id, refresh: { retry += 1 })
                case .files(let files, let version):
                    ContentTable(files: files, enabled: store.canManage && revision == version, local: api.isLocal, play: { file, app in
                        guard session == store.sessionID, revision == version else { return }
                        store.playback.play(file, hash: item.id, store: store, application: app)
                    }, rename: { node in
                        guard session == store.sessionID, store.selection == [item.id], revision == version else { return }
                        store.prepareEdit(.path(node))
                    }, download: { selected in
                        guard session == store.sessionID, revision == version else { return }
                        if api.isLocal {
                            let urls = selected.compactMap { file -> URL? in
                                guard item.path.hasPrefix("/"), !file.name.hasPrefix("/"),
                                      file.name.split(separator: "/").allSatisfy({ $0 != ".." && $0 != "." }) else { return nil }
                                let url = URL(filePath: item.path).appending(path: file.name)
                                return FileManager.default.fileExists(atPath: url.path) ? url : nil
                            }
                            if urls.isEmpty { store.commandError = L("Файлы не найдены в папке загрузки.") }
                            else { NSWorkspace.shared.activateFileViewerSelecting(urls) }
                        } else {
                            store.localDownloads.start(selected, hash: item.id, store: store)
                        }
                    }) { ids, priority in
                        store.setPriority(priority, indices: ids, hash: item.id, session: session)
                    }
                case nil: ProgressView().controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: [revision, retry]) {
            error = nil
            while !Task.isCancelled {
                do {
                    let result: DataSet
                    switch tab {
                    case .main:
                        let info = try await api.properties(item.id)
                        let incomplete = (info.pieces_have ?? 0) < (info.pieces_num ?? 0)
                        let pieces = incomplete ? (try? await api.pieceStates(item.id)) ?? [] : []
                        result = .main(info, pieces)
                    case .trackers: result = .trackers(try await api.trackers(item.id))
                    case .peers: result = .peers(try await api.peers(item.id))
                    case .seeds: result = .seeds(try await api.webSeeds(item.id))
                    case .files: result = .files(try await api.files(item.id), revision)
                    }
                    try Task.checkCancellation()
                    data = result
                    error = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    self.error = Store.describe(error)
                }
                do { try await Task.sleep(for: .seconds(tab == .seeds || tab == .trackers ? 10 : 4)) }
                catch { return }
            }
        }
    }
}
