import SwiftUI
import TorrentKit

enum LibraryTool: String, CaseIterable {
    case search = "Поиск", rss = "RSS", statistics = "Статистика", catalog = "Категории и метки", downloads =
        "Загрузки на Mac"
    var title: String { L(rawValue) }
    var symbol: String {
        switch self {
        case .search: "magnifyingglass"
        case .rss: "dot.radiowaves.left.and.right"
        case .statistics: "chart.xyaxis.line"
        case .catalog: "tag"
        case .downloads: "arrow.down.to.line"
        }
    }
}

struct ServerToolView: View {
    let store: Store
    let tool: LibraryTool
    @State private var sourceID: UUID?

    var body: some View {
        let source = store.sources.first { $0.connection?.id == sourceID } ?? store
        Group {
            if let api = source.api, let server = source.connection, source.lastSync != nil {
                VStack(spacing: 0) {
                    if !source.online {
                        Label(source.connectionError ?? L("Нет связи с сервером"), systemImage: "wifi.slash")
                            .foregroundStyle(.orange).padding(6)
                    }
                    switch tool {
                    case .statistics: StatisticsView(source: source)
                    case .catalog: CatalogView(source: source, api: api)
                    case .rss: RSSView(store: store, source: source, server: server, api: api)
                    default: EmptyView()
                    }
                }.id(source.sessionID)
            } else if source.refreshing {
                ProgressView()
            } else {
                ContentUnavailableView {
                    Label(L("Нет подключения"), systemImage: "wifi.slash")
                } description: {
                    Text(source.connectionError ?? L("Подключите сервер"))
                } actions: {
                    Button(L("Подключение…")) { store.sheet = .connection }
                }
            }
        }
        .navigationTitle(tool.title)
        .navigationSubtitle(source.serverName)
        .toolbar {
            if store.allServers {
                Picker(L("Сервер"), selection: Binding(get: { source.connection?.id }, set: { sourceID = $0 })) {
                    ForEach(store.sources, id: \.sessionID) { connection in
                        Text(connection.serverName).tag(connection.connection?.id)
                    }
                }.frame(maxWidth: 240)
            }
        }
    }
}
