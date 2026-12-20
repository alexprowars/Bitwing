import AppKit
import SwiftUI
import TorrentKit

struct MenuRates: Equatable {
    let count: Int
    let down: Int64
    let up: Int64

    @MainActor init(_ store: Store) {
        let sources = store.sources.filter(\.online)
        count = sources.count
        down = sources.reduce(0) { $0 + $1.library.downloadRate }
        up = sources.reduce(0) { $0 + $1.library.uploadRate }
    }

    var label: String {
        guard count > 0 else { return "↓ —  ↑ —" }
        return "↓ " + Display.rate(down) + "  ↑ " + Display.rate(up)
    }
}

extension Store {
    var menuDownloads: [FleetRow] {
        let rows: [FleetRow] = sources.flatMap { source -> [FleetRow] in
            guard source.online, let profile = source.connection else { return [] }
            let title = source.serverName
            return source.library.items.values.filter(\.isActiveDownload).map {
                FleetRow(id: .init(server: profile.id, hash: $0.id), server: title, item: $0, online: true)
            }
        }
        // Keep targets stationary while rates change.
        return rows.sorted {
            if $0.added != $1.added { return $0.added > $1.added }
            if $0.server != $1.server { return $0.server.localizedStandardCompare($1.server) == .orderedAscending }
            if $0.name != $1.name { return $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return $0.item.id < $1.item.id
        }
    }
}

struct StatusMenu: View {
    let store: Store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let rates = MenuRates(store)
        let rows = store.menuDownloads
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: rates.count == 0 ? "wifi.slash" : "server.rack")
                    .foregroundStyle(rates.count == store.sources.count ? Color.accentColor : .orange)
                Text(store.scopeTitle).font(.headline).lineLimit(1)
                if store.allServers {
                    Text("\(rates.count)/\(store.sources.count)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !store.allServers {
                    Button(store.library.alternate ? L("Вернуть обычную скорость") : L("Включить альтернативные лимиты"),
                           systemImage: "speedometer") { store.toggleSpeedMode() }
                        .foregroundStyle(store.library.alternate ? Color.accentColor : .secondary)
                        .disabled(!store.canManage)
                        .help(store.library.alternate ? L("Вернуть обычную скорость") : L("Включить альтернативные лимиты"))
                }
                Button(L("Обновить список"), systemImage: "arrow.clockwise") { store.refresh() }
                    .disabled(store.api == nil || store.working || store.refreshing).help(L("Обновить список"))
            }.buttonStyle(.borderless).labelStyle(.iconOnly)
                .padding(.horizontal, 16).padding(.top, 14)
            HStack(spacing: 12) {
                rate(L("Загрузка"), icon: "arrow.down.circle.fill", bytes: rates.count == 0 ? nil : rates.down)
                Divider().frame(height: 32)
                rate(L("Отдача"), icon: "arrow.up.circle.fill", bytes: rates.count == 0 ? nil : rates.up)
            }.padding(.horizontal, 16).padding(.vertical, 14)
            Divider()
            if rows.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: rates.count == 0 ? "wifi.exclamationmark" : "tray")
                        .font(.system(size: 24)).foregroundStyle(.tertiary)
                    Text(rates.count == 0 ? L("Нет связи") : L("Нет активных загрузок"))
                        .font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).frame(height: 92)
            } else {
                HStack {
                    Text(L("Активных загрузок — %@", rows.count)).font(.subheadline.weight(.medium))
                    Spacer()
                }.padding(.horizontal, 16).padding(.top, 10)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            Button {
                                guard let server = store.servers.profiles.first(where: { $0.id == row.id.server }) else { return }
                                store.openTransfer(on: server, hash: row.id.hash)
                                show()
                            } label: {
                                DownloadLine(row: row, showServer: store.allServers)
                            }
                            .buttonStyle(.plain)
                            .disabled(store.sheet != nil || store.working)
                            .help(row.name)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: CGFloat(min(rows.count, 5)) * 67)
                .padding(.vertical, 5).padding(.horizontal, 7)
            }
            Divider()
            HStack(spacing: 10) {
                Button(L("Открыть Bitwing")) { show() }
                    .buttonStyle(.borderless).foregroundStyle(.tint).fontWeight(.medium)
                Spacer()
                Group {
                    Button(L("Добавить раздачу…"), systemImage: "plus") {
                        show()
                        store.sheet = .add
                    }.disabled(!store.canAdd).help(L("Добавить раздачу…"))
                    Button(L("Настройки…"), systemImage: "gearshape") {
                        dismiss()
                        NSApp.activate()
                        openSettings()
                    }.help(L("Настройки…"))
                    Button(L("Завершить Bitwing"), systemImage: "power") { NSApp.terminate(nil) }
                        .keyboardShortcut("q").help(L("Завершить Bitwing"))
                }.labelStyle(.iconOnly).buttonStyle(.glass)
            }.padding(.horizontal, 14).padding(.vertical, 12)
        }
        .frame(width: 350)
    }

    private func rate(_ title: String, icon: String, bytes: Int64?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(.tint).font(.title2)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(bytes.map(Display.rate) ?? "—")
                    .font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity)
    }

    private func show() {
        dismiss()
        NSApp.activate()
        openWindow(id: "queue")
    }
}

private struct DownloadLine: View {
    let row: FleetRow
    let showServer: Bool
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Text(row.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(Display.percent(row.progress)).foregroundStyle(.secondary).monospacedDigit()
            }
            ProgressView(value: min(1, max(0, row.progress))).controlSize(.small)
            HStack(spacing: 5) {
                if showServer { Text(row.server).lineLimit(1); Text("·") }
                Text(row.download > 0 ? Display.rate(row.download) : row.item.statusText).lineLimit(1)
                Spacer(minLength: 2)
                if row.item.eta > 0 && row.item.eta < 8_640_000 {
                    Text(L("Осталось") + " " + Display.time(row.item.eta)).lineLimit(1)
                }
            }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 9).frame(height: 67)
        .contentShape(Rectangle())
        .background(hovered ? Color.primary.opacity(0.07) : .clear, in: .rect(cornerRadius: 9))
        .onHover { hovered = $0 }
    }
}
