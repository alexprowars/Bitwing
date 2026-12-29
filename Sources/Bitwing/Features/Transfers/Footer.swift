import SwiftUI
import TorrentKit

struct Footer: View {
    let store: Store
    @State private var showStatistics = false
    private var library: Library { store.library }

    var body: some View {
        HStack(spacing: 10) {
            if store.working || store.refreshing { ProgressView().controlSize(.small) }
            if store.allServers {
                let sources = store.sources.filter(\.online)
                Text(L("В сети %@ из %@", sources.count, store.sources.count))
                separator
                traffic(.green, "arrowtriangle.down.fill", sources.reduce(0) { $0 + $1.library.downloadRate })
                separator
                traffic(.red, "arrowtriangle.up.fill", sources.reduce(0) { $0 + $1.library.uploadRate })
                Spacer()
                Text(L("Все серверы"))
            } else if store.lastSync != nil {
                if !store.online { Image(systemName: "wifi.slash").foregroundStyle(.orange).help(L("Данные устарели")) }
                ViewThatFits(in: .horizontal) {
                    details(level: 3)
                    details(level: 2)
                    details(level: 1)
                    details(level: 0)
                }
            } else { Spacer() }
            if let stream = store.playback.stream {
                separator
                if store.playback.starting { ProgressView().controlSize(.small) }
                Button(L("Остановить трансляцию"), systemImage: "stop.circle.fill") { store.playback.stop() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.tint)
                    .help(L("Остановить трансляцию «%@»", stream.file.suggestedName))
            }
            if store.allServers || store.lastSync != nil {
                separator
                Button(L("Статистика"), systemImage: "rectangle.bottomthird.inset.filled") { showStatistics.toggle() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.tint)
                    .help(L("Статистика"))
                    .popover(isPresented: $showStatistics, arrowEdge: .top) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(store.sources, id: \.sessionID) { source in
                                    statistics(source)
                                }
                            }.padding(16)
                        }.frame(width: 336, height: store.allServers ? 415 : 325)
                    }
            }
        }
        .lineLimit(1).font(.system(size: 12)).monospacedDigit()
        .padding(.horizontal, 12).frame(height: 32)
        .background(.bar)
    }

    private var separator: some View { Divider().frame(height: 17) }

    private func details(level: Int) -> some View {
        HStack(spacing: 8) {
            if level > 0 {
                pair(L("Узлы DHT"), String(library.dhtNodes))
                separator
            }
            Image(systemName: "globe.americas.fill").foregroundStyle(connectionColor).help(connectionText)
            separator
            Button { store.toggleSpeedMode() } label: {
                Image(systemName: library.alternate ? "tortoise.fill" : "speedometer")
                    .foregroundStyle(library.alternate ? Color.orange : .cyan)
            }.buttonStyle(.plain).disabled(!store.canManage)
                .help(library.alternate ? L("Вернуть обычную скорость") : L("Включить альтернативные лимиты"))
                .accessibilityLabel(L("Альтернативные лимиты"))
            separator
            traffic(.green, "arrowtriangle.down.fill", library.downloadRate, level > 0 ? library.sessionDownload : nil)
                .help(limit(library.downloadLimit))
            separator
            traffic(.red, "arrowtriangle.up.fill", library.uploadRate, level > 0 ? library.sessionUpload : nil)
                .help(limit(library.uploadLimit))
            Spacer(minLength: 8)
            if level > 2 {
                pair(L("Загружено"), Display.bytes(library.allTimeDownload))
                separator
                pair(L("Отдано"), Display.bytes(library.allTimeUpload))
                separator
            }
            pair(L("Свободно"), Display.bytes(library.freeSpace ?? -1))
            if level > 1 {
                separator
                pair(L("Рейтинг"), ratio(library))
            }
        }
    }

    private func statistics(_ source: Store) -> some View {
        let value = source.library
        return VStack(alignment: .leading, spacing: 7) {
            Text(source.serverName).font(.headline)
            if let version = source.version { Text("qBittorrent \(version.app) · API \(version.api)").foregroundStyle(.secondary) }
            if !source.online { Text(L("Данные устарели")).foregroundStyle(.orange) }
            Text(source.selection.isEmpty ? L("Показано %@ из %@", source.filtered.count, value.items.count) :
                L("Выбрано %@ из %@", source.selection.count, source.filtered.count))
            Divider()
            LabeledContent(L("Узлы DHT"), value: String(value.dhtNodes))
            LabeledContent(L("Загрузка"), value: Display.rate(value.downloadRate) + "  (" + Display.bytes(value.sessionDownload) + ")")
            LabeledContent(L("Отдача"), value: Display.rate(value.uploadRate) + "  (" + Display.bytes(value.sessionUpload) + ")")
            LabeledContent(L("Загружено"), value: Display.bytes(value.allTimeDownload))
            LabeledContent(L("Отдано"), value: Display.bytes(value.allTimeUpload))
            LabeledContent(L("Свободно"), value: Display.bytes(value.freeSpace ?? -1))
            LabeledContent(L("Рейтинг"), value: ratio(value))
            Divider()
        }
    }

    private var connectionColor: Color {
        switch library.connectionStatus { case "connected": .green; case "firewalled": .orange; default: .red }
    }

    private var connectionText: String {
        switch library.connectionStatus {
        case "connected": L("Подключено")
        case "firewalled": L("Входящие соединения ограничены")
        default: L("Нет связи")
        }
    }

    private func ratio(_ value: Library) -> String {
        if let ratio = value.globalRatio { return Display.ratio(ratio) }
        guard value.allTimeDownload > 0 else { return value.allTimeUpload > 0 ? "∞" : "—" }
        return Display.ratio(Double(value.allTimeUpload) / Double(value.allTimeDownload))
    }

    private func limit(_ value: Int64) -> String { value > 0 ? Display.rate(value) : L("Без ограничения") }
    private func pair(_ name: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(name + ":").foregroundStyle(.secondary)
            Text(value)
        }.fixedSize()
    }

    private func traffic(_ color: Color, _ icon: String, _ speed: Int64, _ total: Int64? = nil) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(color).font(.caption)
            Text(Display.rate(speed))
            if let total { Text("(" + Display.bytes(total) + ")").foregroundStyle(.secondary) }
        }.fixedSize()
    }
}
