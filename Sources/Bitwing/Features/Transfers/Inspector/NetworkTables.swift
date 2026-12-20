import SwiftUI
import TorrentKit

private struct Cell: View {
    let value: String
    var help: String?
    init(_ value: String?, help: String? = nil) {
        self.value = value ?? "—"
        self.help = help
    }
    var body: some View {
        Text(value).lineLimit(1).help(help ?? value)
    }
}

struct TrackerTable: View {
    let rows: [Tracker]
    let api: API
    let hash: String
    let refresh: () -> Void
    @State private var sort = [KeyPathComparator(\Tracker.tier)]
    @State private var selection = Set<String>()

    var body: some View {
        Table(rows.sorted(using: sort), selection: $selection, sortOrder: $sort) {
            TableColumn(L("Уровень"), value: \.tier) { row in
                Text(row.tier < 0 ? "" : String(row.tier))
            }.width(min: 68, ideal: 78)
            TableColumn(L("Адрес"), value: \.address) { row in
                Cell(row.address).foregroundStyle(row.tier < 0 ? .secondary : .primary)
            }.width(min: 185, ideal: 290)
            TableColumn(L("Состояние"), value: \.state) { row in
                Cell(row.state).foregroundStyle(row.status == 4 ? Color.orange : .primary)
            }.width(min: 94, ideal: 142)
            TableColumn(L("Пиры"), value: \.num_peers) { count($0.num_peers) }.width(min: 56, ideal: 68)
            TableColumn(L("Сиды"), value: \.num_seeds) { count($0.num_seeds) }.width(min: 56, ideal: 68)
            TableColumn(L("Личи"), value: \.num_leeches) { count($0.num_leeches) }.width(min: 56, ideal: 68)
            TableColumn(L("Число загрузок"), value: \.num_downloaded) { count($0.num_downloaded) }
                .width(min: 118, ideal: 126)
            TableColumn(L("Сообщение"), value: \.msg) { Cell($0.msg) }.width(min: 110, ideal: 185)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .safeAreaInset(edge:.bottom, spacing:0) {
            EndpointControls(api:api, hash:hash, webSeed:false,
                items:rows.filter { $0.tier >= 0 && !$0.url.hasPrefix("**") && selection.contains($0.id) }
                    .map { EndpointItem(url:$0.url,tier:$0.tier) }, refresh:refresh)
        }
        .overlay { if rows.isEmpty { Text(L("Нет трекеров")).foregroundStyle(.secondary) } }
    }

    private func count(_ n: Int) -> Text { Text(n < 0 ? L("н/д") : String(n)) }
}

struct WebSeedTable: View {
    let rows: [WebSeed]
    let api: API
    let hash: String
    let refresh: () -> Void
    @State private var sort = [KeyPathComparator(\WebSeed.address)]
    @State private var selection = Set<String>()

    var body: some View {
        Table(rows.sorted(using: sort), selection: $selection, sortOrder: $sort) {
            TableColumn(L("Адрес"), value: \.address) { Cell($0.address) }
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .safeAreaInset(edge:.bottom, spacing:0) {
            EndpointControls(api:api, hash:hash, webSeed:true,
                items:rows.filter { selection.contains($0.id) }.map { EndpointItem(url:$0.url,tier:nil) }, refresh:refresh)
        }
        .overlay { if rows.isEmpty { Text(L("Нет веб-сидов")).foregroundStyle(.secondary) } }
    }
}

private extension Peer {
    var port: Int { info.port ?? -1 }
    var connection: String { info.connection ?? "" }
    var flags: String { info.flags ?? "" }
    var client: String { info.client ?? "" }
    var progress: Double { info.progress ?? -1 }
    var dl_speed: Int64 { info.dl_speed ?? -1 }
    var up_speed: Int64 { info.up_speed ?? -1 }
    var downloaded: Int64 { info.downloaded ?? -1 }
    var uploaded: Int64 { info.uploaded ?? -1 }
    var relevance: Double { info.relevance ?? -1 }
    var files: String { info.files ?? "" }
}

struct PeerTable: View {
    let rows: [Peer]
    @State private var sort = [KeyPathComparator(\Peer.ip, comparator: .localizedStandard)]
    @State private var selection = Set<String>()

    var body: some View {
        Table(rows.sorted(using: sort), selection: $selection, sortOrder: $sort) {
            TableColumn("IP", value: \.ip) { Cell($0.ip, help: $0.info.country) }.width(min: 115, ideal: 130)
            TableColumn(L("Порт"), value: \.port) { Cell($0.info.port.map(String.init)) }.width(min: 58, ideal: 62)
            TableColumn(L("Соединение"), value: \.connection) { Cell($0.info.connection) }.width(min: 79, ideal: 103)
            TableColumn(L("Флаги"), value: \.flags) { Cell($0.info.flags, help: $0.info.flags_desc) }.width(min: 56, ideal: 68)
            TableColumn(L("Клиент"), value: \.client) { Cell($0.info.client) }.width(min: 90, ideal: 122)
            TableColumn(L("Прогресс"), value: \.progress) { Cell($0.info.progress.map(Display.percent)) }
                .width(min: 75, ideal: 84)
            transferColumns
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .overlay { if rows.isEmpty { Text(L("Нет подключённых пиров")).foregroundStyle(.secondary) } }
    }

    @TableColumnBuilder<Peer, KeyPathComparator<Peer>>
    private var transferColumns: some TableColumnContent<Peer, KeyPathComparator<Peer>> {
        TableColumn(L("Загрузка"), value: \.dl_speed) { Cell($0.info.dl_speed.map(Display.rate)) }
            .width(min: 74, ideal: 92)
        TableColumn(L("Отдача"), value: \.up_speed) { Cell($0.info.up_speed.map(Display.rate)) }
            .width(min: 70, ideal: 92)
        TableColumn(L("Загружено"), value: \.downloaded) { Cell($0.info.downloaded.map(Display.bytes)) }
            .width(min: 82, ideal: 95)
        TableColumn(L("Отдано"), value: \.uploaded) { Cell($0.info.uploaded.map(Display.bytes)) }
            .width(min: 74, ideal: 88)
        TableColumn(L("Годность"), value: \.relevance) { Cell($0.info.relevance.map(Display.percent)) }
            .width(min: 74, ideal: 80)
        TableColumn(L("Файлы"), value: \.files) { Cell($0.info.files) }.width(min: 85, ideal: 145)
    }
}
