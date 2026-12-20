import SwiftUI
import TorrentKit

struct SearchView: View {
    let store: Store
    @Bindable var workspace: SearchWorkspace
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(spacing: 0) {
            if let tab = workspace.active {
                tabs
                Divider()
                SearchPane(store: store, tab: tab, manage: manage)
                    .id(tab.id)
            } else {
                ContentUnavailableView {
                    Label(L("Поиск раздач"), systemImage: "magnifyingglass")
                } actions: {
                    if store.servers.profiles.isEmpty {
                        Button(L("Подключение…")) { store.sheet = .connection }.buttonStyle(.glassProminent)
                    } else {
                        Button(L("Новая вкладка поиска")) { workspace.newTab(on: store.connection?.id) }
                    }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor).ignoresSafeArea())
        .navigationTitle(L("Поиск"))
        .toolbar {
            if let tab = workspace.active {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(store.servers.profiles) { profile in
                            Button {
                                if let next = workspace.catalogs[profile.id] { tab.choose(next) }
                            } label: {
                                if profile.id == tab.catalog.server.id {
                                    Label(store.servers.displayName(profile), systemImage: "checkmark")
                                } else { Text(store.servers.displayName(profile)) }
                                Text(profile.base.absoluteString)
                            }
                        }
                    } label: {
                        Label(store.servers.displayName(tab.catalog.server), systemImage: "server.rack")
                            .labelStyle(.titleAndIcon).lineLimit(1)
                    }
                    .help(L("Сервер для поиска и добавления"))
                    .disabled(tab.running)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(L("Обновить источники"), systemImage: "arrow.clockwise") {
                        Task { await tab.catalog.load(force: true) }
                    }.disabled(tab.catalog.busy || tab.running)
                    Button(L("Поисковые плагины"), systemImage: "puzzlepiece.extension", action: manage)
                        .help(L("Поисковые плагины"))
                }
            }
        }
        .onChange(of: workspace.tabs.count, initial: true) { _, count in
            if count == 0 { workspace.newTab(on: store.connection?.id ?? store.servers.selectedID) }
        }
    }

    private func manage() {
        guard let tab = workspace.active else { return }
        workspace.requestSettings(for: tab.catalog.server.id)
        openSettings()
    }

    private var tabs: some View {
        HStack(spacing: 5) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 5) {
                        ForEach(workspace.tabs) { tab in
                            let active = tab.id == workspace.selectedID
                            HStack(spacing: 6) {
                                Button {
                                    workspace.selectedID = tab.id
                                } label: {
                                    HStack(spacing: 6) {
                                        if tab.running { ProgressView().controlSize(.mini) }
                                        else { Image(systemName: "magnifyingglass").foregroundStyle(.secondary) }
                                        Text(tab.submitted.isEmpty ? L("Новый поиск") : tab.submitted)
                                            .fontWeight(active ? .medium : .regular).lineLimit(1)
                                        if !tab.submitted.isEmpty {
                                            Text(String(tab.hits.count)).monospacedDigit().foregroundStyle(.secondary)
                                        }
                                    }.contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Button(L("Закрыть вкладку"), systemImage: "xmark") { workspace.close(tab) }
                                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).font(.caption)
                            }
                            .padding(.horizontal, 10).frame(maxWidth: 235, minHeight: 28)
                            .background(active ? Color.primary.opacity(0.09) : .clear, in: .rect(cornerRadius: 8))
                            .help(store.servers.displayName(tab.catalog.server) + " · " + tab.submitted).id(tab.id)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .onChange(of: workspace.selectedID) { _, id in if let id { reader.scrollTo(id) } }
            }
            Button(L("Новая вкладка поиска"), systemImage: "plus") { workspace.newTab(on: nil) }
                .labelStyle(.iconOnly).buttonStyle(.borderless).help(L("Новая вкладка поиска"))
        }
        .padding(.horizontal, 10).frame(height: 39).background(.bar)
    }
}

private struct SearchPane: View {
    let store: Store
    @Bindable var tab: SearchTab
    let manage: () -> Void
    @FocusState private var focused: Bool
    @State private var choosing = false
    @State private var showFilters = false

    var body: some View {
        let options = tab.options
        let categories = tab.categories(options)
        let chosen = tab.enabled
        let busy = tab.catalog.busy
        let ready = !busy && !chosen.isEmpty && !tab.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L("Название раздачи"), text: $tab.pattern)
                        .textFieldStyle(.plain).focused($focused)
                        .onSubmit { if ready { tab.start() } }
                    if !tab.pattern.isEmpty {
                        Button(L("Очистить"), systemImage: "xmark.circle.fill") { tab.pattern = ""; focused = true }
                            .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, 11).frame(height: 32)
                    .background(.quaternary.opacity(0.5), in: .capsule)
                    .overlay { Capsule().strokeBorder(focused ? Color.accentColor.opacity(0.8) : Color.secondary.opacity(0.2)) }
                    .disabled(tab.running)
                Picker(L("Категория"), selection: $tab.category) {
                    ForEach(categories) { category in Text(category.title).tag(category.id) }
                }.labelsHidden().frame(width: 132).disabled(tab.running)
                Button {
                    choosing.toggle()
                } label: {
                    Label(L("Источники · %@", chosen.count), systemImage: "slider.horizontal.3")
                }
                .disabled(tab.running || busy)
                .popover(isPresented: $choosing, arrowEdge: .bottom) {
                    SourcesPicker(tab: tab, options: options) { choosing = false; manage() }
                }
                if tab.running {
                    Button(L("Стоп"), systemImage: "stop.fill") { tab.stop() }.disabled(tab.stopped)
                } else {
                    Button(L("Найти")) { tab.start() }.buttonStyle(.glassProminent).disabled(!ready)
                }
            }.controlSize(.large).padding(.horizontal, 14).padding(.vertical, 12)
            Divider()
            filterBar
            if let error = tab.catalog.error { warning("qBittorrent · " + error) }
            if !tab.errors.isEmpty { warning(tab.errors.joined(separator: "\n")) }
            Divider()
            SearchResultsTable(store: store, tab: tab, busy: busy, hasSources: !chosen.isEmpty, manage: manage)
        }
        .task(id: tab.catalog.id) {
            focused = true
            await tab.catalog.load()
        }
        .onChange(of: categories.map(\.id)) { _, ids in
            if !ids.contains(tab.category) { tab.category = "all" }
        }
        .background { Button(L("Поиск")) { focused = true }.keyboardShortcut("f").hidden() }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.callout).lineLimit(2).foregroundStyle(.orange).help(text)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 7)
    }

    private var filterBar: some View {
        let restricted = !tab.filter.minimum.isEmpty || !tab.filter.maximum.isEmpty || !tab.filter.minimumSeeds.isEmpty
        return HStack(spacing: 14) {
            TextField(L("Фильтр по названию"), text: $tab.filter.text)
                .textFieldStyle(.roundedBorder).frame(minWidth: 110, maxWidth: 240)
            Button(L("Размер и сиды"), systemImage: restricted ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") {
                showFilters = true
            }
            .buttonStyle(.borderless)
            .popover(isPresented: $showFilters, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("Фильтры результатов")).font(.headline)
                    Form {
                        TextField(L("От, МБ"), text: $tab.filter.minimum)
                        TextField(L("До, МБ"), text: $tab.filter.maximum)
                        TextField(L("Минимум сидов"), text: $tab.filter.minimumSeeds)
                    }.textFieldStyle(.roundedBorder)
                    if !tab.filter.valid { ErrorText(message: L("Проверьте границы размера и число сидов.")) }
                    HStack {
                        Button(L("Сбросить фильтры")) {
                            tab.filter.minimum = ""; tab.filter.maximum = ""; tab.filter.minimumSeeds = ""
                        }
                        Spacer()
                        Button(L("Готово")) { showFilters = false }.disabled(!tab.filter.valid)
                            .keyboardShortcut(.defaultAction)
                    }
                }.frame(width: 275).padding(16)
            }
            Spacer(minLength: 0)
            Toggle(L("Группировать дубликаты"), isOn: $tab.filter.grouped).toggleStyle(.checkbox)
        }.padding(.horizontal, 14).padding(.vertical, 8)
    }
}

private struct SourcesPicker: View {
    @Bindable var tab: SearchTab
    let options: [SearchPlugin]
    let manage: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Источники поиска")).font(.headline)
                Spacer()
                Button(L("Все")) { tab.customSources = Set(options.map(\.id)) }.buttonStyle(.link)
                Button(L("Снять выбор")) { tab.customSources = [] }.buttonStyle(.link)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    pluginList
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: min(335, 65 + CGFloat(options.count * 27)))
            Divider()
            HStack {
                Button(L("По умолчанию")) { tab.customSources = nil }
                Spacer()
                Button(L("Поисковые плагины…"), action: manage)
            }
        }.frame(width: 330).padding(14)
    }

    private var pluginList: some View {
        ForEach(options) { item in
            Toggle(item.title, isOn: Binding(get: { tab.selected.contains(item.id) }, set: { enabled in
                var selected = tab.selected
                if enabled { selected.insert(item.id) } else { selected.remove(item.id) }
                tab.customSources = selected
            }))
            .toggleStyle(.checkbox).disabled(!tab.supports(item))
            .lineLimit(1).help(item.supportedCategories.map(\.title).joined(separator: ", "))
        }
    }
}
