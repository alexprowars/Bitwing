import SwiftUI
import TorrentKit

struct PluginSettings: View {
    let store: Store
    @Bindable var workspace: SearchWorkspace

    var body: some View {
        let target = workspace.settingsTarget ?? store.connection?.id ?? store.servers.profiles.first?.id
        if let target, let catalog = workspace.catalogs[target] {
            VStack(spacing: 0) {
                HStack {
                    Text(L("Поисковые плагины")).font(.title2.bold())
                    Spacer()
                    Picker(L("Сервер"), selection: Binding(get: { target }, set: { workspace.settingsTarget = $0 })) {
                        ForEach(store.servers.profiles) { server in
                            Text(store.servers.displayName(server)).tag(server.id)
                        }
                    }.frame(maxWidth: 265).disabled(catalog.busy)
                }.padding(.horizontal, 18).frame(height: 60)
                PluginList(catalog: catalog, serverName: store.servers.displayName(catalog.server))
                    .id(catalog.id)
            }
        } else {
            ContentUnavailableView(L("Подключите сервер"), systemImage: "server.rack")
        }
    }
}

private struct PluginList: View {
    let catalog: SearchCatalog
    let serverName: String
    @State private var install = false
    @State private var remove: SearchPlugin?
    @State private var update = false

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            if catalog.plugins.isEmpty {
                Group {
                    if catalog.busy {
                        ProgressView(L("Получение источников…"))
                    } else {
                        ContentUnavailableView {
                            Label(catalog.loaded ? L("Нет поисковых плагинов") : L("Плагины недоступны"),
                                  systemImage: "puzzlepiece.extension")
                        } actions: {
                            if !catalog.loaded { Button(L("Повторить")) { refresh() } }
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(catalog.plugins) { plugin in
                    HStack(spacing: 12) {
                        Image(systemName: "puzzlepiece.extension.fill").font(.title3)
                            .foregroundStyle(plugin.enabled ? Color.accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(plugin.title).fontWeight(.medium).lineLimit(1)
                                Text("v" + plugin.version).foregroundStyle(.secondary).font(.caption)
                            }
                            Text(plugin.supportedCategories.map(\.title).joined(separator: " · "))
                                .lineLimit(1).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle(plugin.title, isOn: Binding(get: { plugin.enabled }, set: { value in
                            apply(.enable(plugin.id, value))
                        })).toggleStyle(.switch).labelsHidden().controlSize(.small)
                        Button(L("Удалить…"), systemImage: "trash") { remove = plugin }
                            .buttonStyle(.borderless).labelStyle(.iconOnly).foregroundStyle(.secondary)
                            .help(L("Удалить плагин «%@»", plugin.title))
                    }.padding(.vertical, 4).help(plugin.supportedCategories.map(\.title).joined(separator: ", "))
                }.listStyle(.inset(alternatesRowBackgrounds: true))
                    .disabled(catalog.busy || catalog.error != nil && !catalog.loaded)
            }
            Divider()
            HStack(spacing: 10) {
                if catalog.busy { ProgressView().controlSize(.small) }
                if let error = catalog.error {
                    ErrorText(message: error).help(error)
                } else if let notice = catalog.notice {
                    Text(notice).font(.callout).foregroundStyle(.secondary)
                } else if catalog.loaded {
                    Text(L("Включено %@ из %@", catalog.plugins.count { $0.enabled }, catalog.plugins.count))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(.horizontal, 18).frame(minHeight: 38)
            HStack(spacing: 12) {
                Button(L("Обновить список"), systemImage: "arrow.clockwise") { refresh() }
                    .buttonStyle(.glass).labelStyle(.iconOnly).help(L("Обновить список"))
                Spacer()
                Button(L("Проверить и обновить…")) { update = true }
                    .buttonStyle(.glass).disabled(!catalog.loaded || catalog.plugins.isEmpty)
                Button(L("Установить по URL…"), systemImage: "plus") { install = true }
                    .buttonStyle(.glassProminent).disabled(!catalog.loaded)
            }.disabled(catalog.busy).controlSize(.large).padding(.horizontal, 18).padding(.bottom, 14)
        }
        .task(id: catalog.id) { await catalog.load(force: true) }
        .sheet(isPresented: $install) {
            PluginInstallation(server: serverName) { apply(.install($0)) }
        }
        .alert(L("Удалить плагин?"), isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
               presenting: remove) { plugin in
            Button(L("Отмена"), role: .cancel) {}
            Button(L("Удалить"), role: .destructive) { apply(.remove(plugin.id)) }
        } message: { plugin in
            Text(L("Плагин «%@» будет удалён с сервера «%@» для всех клиентов.", plugin.title, serverName))
        }
        .alert(L("Обновить плагины?"), isPresented: $update) {
            Button(L("Отмена"), role: .cancel) {}
            Button(L("Проверить и обновить")) { apply(.update) }
        } message: {
            Text(L("qBittorrent на сервере «%@» проверит версии и сразу установит доступные обновления плагинов.", serverName))
        }
    }

    private func refresh() { Task { await catalog.load(force: true) } }
    private func apply(_ action: PluginCommand) { Task { await catalog.apply(action) } }
}

private struct PluginInstallation: View {
    let server: String
    let install: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    private var address: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            SheetHeader(title: L("Установить поисковый плагин"), icon: "puzzlepiece.extension")
            Text(L("Сервер %@", server)).foregroundStyle(.secondary).lineLimit(1)
            TextField("https://…/plugin.py", text: $url).textFieldStyle(.roundedBorder).controlSize(.large)
            if !address.isEmpty && SearchPlugin.installURL(address) == nil {
                ErrorText(message: SearchFailure.plugin.localizedDescription)
            }
            Label(L("Плагин выполняет код Python на сервере. Используйте только проверенный источник."),
                  systemImage: "exclamationmark.triangle")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("Отмена")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Установить")) {
                    install(address)
                    dismiss()
                }.buttonStyle(.glassProminent).disabled(SearchPlugin.installURL(address) == nil)
            }.controlSize(.large)
        }.padding(22).frame(width: 485)
    }
}
