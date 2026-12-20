import SwiftUI
import TorrentKit

struct FleetRow: Identifiable {
    struct ID: Hashable { let server: UUID; let hash: String }
    let id: ID
    let server: String
    let item: Transfer
    let online: Bool
    var name: String { item.name }
    var state: String { online ? item.statusText : L("Данные устарели") }
    var size: Int64 { item.size }
    var progress: Double { item.progress }
    var download: Int64 { online ? item.downloadRate : 0 }
    var upload: Int64 { online ? item.uploadRate : 0 }
    var added: Int { item.added }
    var ratio: Double { item.ratio }
}

struct FleetView: View {
    let store: Store
    @State private var sort = [KeyPathComparator(\FleetRow.added, order: .reverse)]
    @State private var selection: FleetRow.ID?

    private var rows: [FleetRow] {
        let term = store.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows: [FleetRow] = store.sources.flatMap { source -> [FleetRow] in
            guard let profile = source.connection else { return [] }
            let title = source.serverName
            return source.library.items.values.compactMap { item in
                guard store.filter.accepts(item),
                      term.isEmpty || item.name.localizedStandardContains(term) || title.localizedStandardContains(term)
                else { return nil }
                return FleetRow(id: .init(server: profile.id, hash: item.id), server: title,
                                item: item, online: source.online)
            }
        }
        return rows.sorted(using: sort + [KeyPathComparator(\.server), KeyPathComparator(\.name)])
    }

    var body: some View {
        let items = rows
        VStack(spacing: 0) {
            ForEach(store.sources.filter { !$0.online }, id: \.sessionID) { source in
                HStack {
                    if source.refreshing { ProgressView().controlSize(.small) }
                    else { Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange) }
                    Text(source.serverName).bold()
                    Text(source.connectionError ?? L("Подключение…")).lineLimit(1)
                    Spacer()
                    Button(L("Повторить")) { source.refresh() }.disabled(source.refreshing)
                }.padding(8)
            }
            Table(items, selection: $selection, sortOrder: $sort) {
                TableColumn(L("Сервер"), value: \.server) { row in
                    Label(row.server, systemImage: row.online ? "server.rack" : "wifi.slash")
                        .foregroundStyle(row.online ? Color.accentColor : .orange)
                }.width(min: 95, ideal: 150)
                TableColumn(L("Название"), value: \.name) { row in
                    Text(row.name).truncationMode(.middle).help(row.name)
                }.width(min: 180, ideal: 360)
                TableColumn(L("Размер"), value: \.size) { Text(Display.bytes($0.size)) }.width(84)
                TableColumn(L("Прогресс"), value: \.progress) { row in
                    HStack {
                        ProgressView(value: min(1, max(0, row.progress))).controlSize(.small)
                        Text(Display.percent(row.progress)).monospacedDigit()
                    }
                }.width(min: 100, ideal: 135)
                TableColumn(L("Состояние"), value: \.state).width(min: 100, ideal: 145)
                TableColumn(L("Загрузка"), value: \.download) { Text(Display.rate($0.download)) }.width(92)
                TableColumn(L("Отдача"), value: \.upload) { Text(Display.rate($0.upload)) }.width(92)
                TableColumn(L("Рейтинг"), value: \.ratio) { Text(Display.ratio($0.ratio)) }.width(75)
                TableColumn(L("Добавлена"), value: \.added) { Text(Display.date($0.added)) }.width(105)
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .contextMenu(forSelectionType: FleetRow.ID.self) { ids in
                if let id = ids.first {
                    Button(L("Открыть на сервере"), systemImage: "arrow.up.forward.app") { open(id) }
                }
            } primaryAction: { ids in if let id = ids.first { open(id) } }
            .overlay {
                if items.isEmpty, store.sources.contains(where: \.online) {
                    ContentUnavailableView(L("Нет совпадений"), systemImage: "magnifyingglass")
                }
            }
        }
    }

    private func open(_ id: FleetRow.ID) {
        guard let profile = store.servers.profiles.first(where: { $0.id == id.server }) else { return }
        store.openTransfer(on: profile, hash: id.hash)
    }
}
