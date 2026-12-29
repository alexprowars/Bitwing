import SwiftUI
import AppKit
import TorrentKit

#if !arch(arm64)
#error("Bitwing для macOS поддерживает только Apple Silicon (arm64).")
#endif

enum Appearance: String, CaseIterable {
    case system = "Как в системе"
    case light = "Светлое"
    case dark = "Тёмное"

    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

@main
struct BitwingApp: App {
    @NSApplicationDelegateAdaptor(BitwingDelegate.self) private var delegate
    @State private var store = Store.shared
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage("showMenuSpeeds") private var showMenuSpeeds = true
    @AppStorage(AppLanguage.key) private var language: AppLanguage = .system
    @AppStorage("appearance") private var appearance: Appearance = .system

    var body: some Scene {
        Window("Bitwing", id: "queue") {
            MainWindow(store: store)
                .environment(\.locale, language.locale)
                .id(language)
                .frame(minWidth: 850, minHeight: 510)
                .onChange(of: appearance, initial: true) { _, value in value.apply() }
                .task { store.metadata.load(); store.launch() }
                .onOpenURL { url in store.enqueue([url]) }
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                    store.refresh()
                }
        }
        .handlesExternalEvents(matching: ["*"])
        .defaultSize(width: 1390, height: 760)
        .windowToolbarStyle(.unified)
        .commands {
            #if BITWING_UPDATES
            CommandGroup(after: .appInfo) { CheckForUpdatesButton() }
            #endif
            CommandGroup(after: .appSettings) {
                Button(L("Серверы…")) { store.sheet = .connection }
                    .keyboardShortcut(",", modifiers: [.command, .shift])
                    .disabled(store.sheet != nil || store.working)
            }
            CommandGroup(replacing: .newItem) {
                Button(L("Добавить раздачу…")) { store.sheet = .add }
                    .keyboardShortcut("n")
                    .disabled(!store.canAdd)
            }
            SidebarCommands()
            CommandGroup(after: .newItem) {
                Button(L("Поиск раздач")) { store.showSearch() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(store.sheet != nil)
                ForEach(LibraryTool.allCases.filter { $0 != .search }, id: \.self) { tool in
                    Button(tool.title) { store.openTool(tool) }.disabled(store.sheet != nil)
                }
                Button(L("Новая вкладка поиска")) { store.showSearch(new: true) }
                    .keyboardShortcut("t").disabled(store.sheet != nil)
            }
            CommandGroup(after: .toolbar) {
                Menu(L("Оформление")) {
                    Picker(L("Оформление"), selection: $appearance) {
                        ForEach(Appearance.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) }
                    }.pickerStyle(.inline)
                }
            }
            CommandMenu(L("Раздачи")) {
                Button(L("Запустить")) { store.perform(.start) }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(!store.canStart)
                Button(L("Остановить")) { store.perform(.stop) }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(!store.canStop)
                Button(L("Принудительный запуск")) { store.force(true) }.disabled(!store.canForce)
                Button(L("Обычный режим")) { store.force(false) }.disabled(!store.canUnforce)
                QueueMenu(store: store)
                Divider()
                Button(L("Изменить категорию…")) { store.prepareEdit(.category) }.disabled(!store.canManage || store.selection.isEmpty)
                Button(L("Изменить метки…")) { store.prepareEdit(.tags) }.disabled(!store.canManage || store.selection.isEmpty)
                if store.metadata.enabled {
                    Button(L("Организовать через TMDB…")) { store.prepareMedia() }.disabled(!store.canOrganize)
                }
                Button(L("Переименовать…")) { store.prepareEdit(.rename) }.disabled(!store.canManage || store.selection.count != 1)
                Button(L("Ограничения раздачи…")) { store.prepareEdit(.limits) }.disabled(!store.canManage || store.selection.count != 1)
                DownloadModeToggles(store: store)
                Divider()
                Button(L("Перепроверить")) { store.perform(.recheck) }
                    .disabled(!store.canManage || store.selection.isEmpty)
                Button(L("Обновить трекеры")) { store.perform(.reannounce) }
                    .disabled(!store.canManage || store.selection.isEmpty)
                Divider()
                Button(L("Скопировать magnet-ссылки")) { store.copyMagnets() }
                    .disabled(!store.canShare)
                Button(L("Экспортировать .torrent…")) { store.chooseExportDestination() }
                    .disabled(!store.canShare)
                Divider()
                Button(L("Удалить…")) { store.prepareRemoval() }
                    .keyboardShortcut(.delete)
                    .disabled(!store.canManage || store.selection.isEmpty)
                Divider()
                Button(L("Обновить список")) { store.refresh() }
                    .keyboardShortcut("r")
                    .disabled(store.api == nil || store.refreshing || store.working)
                Toggle(L("Показывать сведения"), isOn: Bindable(store).showDetails)
                    .keyboardShortcut("i")
            }
        }
        MenuBarExtra(isInserted: $showMenuBar) {
            StatusMenu(store: store).environment(\.locale, language.locale)
        } label: {
            if showMenuSpeeds {
                Text(verbatim: MenuRates(store).label).monospacedDigit()
                    .accessibilityLabel("Bitwing · " + MenuRates(store).label)
            } else {
                Image(systemName: "arrow.down.circle").accessibilityLabel("Bitwing")
            }
        }.menuBarExtraStyle(.window)
        Settings {
            SettingsView(store: store)
                .environment(\.locale, language.locale)
        }
    }
}

struct MainWindow: View {
    @Bindable var store: Store
    @FocusState private var searching: Bool
    @AppStorage("inspectorHeight") private var inspectorHeight = 350.0
    @GestureState private var resizeOffset = 0.0

    var body: some View {
        NavigationSplitView {
            Sidebar(store: store)
                .navigationSplitViewColumnWidth(min: 186, ideal: 214, max: 315)
        } detail: {
            switch store.tool {
            case .search: SearchView(store: store, workspace: store.searches)
            case .downloads: MacDownloadsView(downloads: store.localDownloads)
            case .some(let tool): ServerToolView(store: store, tool: tool)
            case nil: transferList
            }
        }
        .onChange(of: store.filter) { store.limitSelection() }
        .onChange(of: store.query) { store.limitSelection() }
        .torrentDropTarget(store)
        .onChange(of: store.canPresentImport, initial: true) { _, ready in
            if ready { store.sheet = .add }
        }
        .sheet(item: $store.sheet, onDismiss: store.didDismissSheet) { sheet in
            switch sheet {
            case .connection: ConnectionSheet(store: store)
            case .newServer: ConnectionSheet(store: store, startNew: true)
            case .add:
                if let profile = store.searchImport?.server ?? store.connection ?? store.servers.profiles.first {
                    AddSheet(store: store, server: profile)
                } else { ConnectionSheet(store: store) }
            case .media:
                if let item = store.mediaTransfer, let api = store.api, let client = store.metadata.client {
                    ExistingMediaSheet(store: store, item: item, api: api, client: client, session: store.sessionID)
                }
            case .edit: if let edit = store.edit { TransferEditor(store: store, edit: edit) }
            case .remove: RemoveSheet(store: store)
            }
        }
        .alert(L("Не удалось выполнить команду"), isPresented: Binding(
            get: { store.commandError != nil }, set: { if !$0 { store.commandError = nil } }
        )) {
            Button(L("Закрыть")) { store.commandError = nil }
        } message: { Text(store.commandError ?? "") }
    }

    private var transferList: some View {
        VStack(spacing: 0) {
            if !store.pendingImports.isEmpty && store.sheet == nil {
                PendingImports(store: store).padding(10)
            }
            if let error = store.connectionError, !store.allServers, store.lastSync != nil {
                HStack {
                    Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
                    Text(error).lineLimit(2)
                    Spacer()
                    Button(L("Повторить")) { store.refresh() }.disabled(store.refreshing)
                }
                .font(.callout)
                .padding(10)
                .background(.orange.opacity(0.1))
            }
            GeometryReader { proxy in
                let maximum = max(135, proxy.size.height - 155)
                let initial = min(maximum, max(135, inspectorHeight))
                let height = min(maximum, max(135, initial - resizeOffset))
                VStack(spacing: 0) {
                    queue.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if store.showDetails, !store.selection.isEmpty {
                        inspectorDivider(initial: initial, maximum: maximum)
                        Details(store: store).id(store.sessionID).frame(height: height)
                    }
                }
            }
            Divider()
            Footer(store: store)
        }
        .background(Color(nsColor: .textBackgroundColor).ignoresSafeArea())
        .navigationTitle(store.filter.title)
        .toolbar { actions }
        .searchable(text: $store.query, placement: .toolbar, prompt: L("Поиск по имени"))
        .searchFocused($searching)
        .background {
            Button(L("Поиск")) { searching = true }.keyboardShortcut("f").hidden()
        }
    }

    private func inspectorDivider(initial: CGFloat, maximum: CGFloat) -> some View {
        Divider()
            .overlay {
                Color.clear.frame(height: 8).contentShape(Rectangle())
                    .onHover { inside in
                        if inside { NSCursor.resizeUpDown.set() } else { NSCursor.arrow.set() }
                    }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .updating($resizeOffset) { value, offset, _ in offset = value.translation.height }
                        .onEnded { value in
                            inspectorHeight = min(maximum, max(135, initial - value.translation.height))
                        })
                    .onTapGesture(count: 2) { inspectorHeight = 350 }
                    .help(L("Изменить высоту сведений. Двойной щелчок вернёт исходный размер."))
                    .accessibilityLabel(L("Высота сведений"))
                    .accessibilityAdjustableAction { direction in
                        inspectorHeight = min(maximum, max(135, initial + (direction == .increment ? 24 : -24)))
                    }
            }
            .zIndex(1)
    }

    @ViewBuilder private var queue: some View {
        if store.allServers {
            FleetView(store: store)
        } else if store.lastSync == nil {
            if store.refreshing {
                ProgressView(L("Подключение к серверу…")).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label(store.connectionError == nil ? L("Подключите сервер") : L("Нет подключения"),
                          systemImage: store.connectionError == nil ? "server.rack" : "wifi.exclamationmark")
                } description: {
                    Text(store.connectionError ?? L("Выберите сохранённый сервер или создайте подключение к qBittorrent."))
                } actions: {
                    if store.api != nil { Button(L("Повторить")) { store.refresh() }.buttonStyle(.glass) }
                    Button(L("Подключение…")) { store.sheet = .connection }.buttonStyle(.glassProminent)
                }
            }
        } else {
            let rows = store.sortedRows
            TransferTable(store: store, rows: rows, selection: store.selection, sort: store.sort)
                .overlay {
                    if rows.isEmpty {
                        ContentUnavailableView {
                            Label(store.library.items.isEmpty ? L("Раздач пока нет") : L("Нет совпадений"),
                                  systemImage: store.library.items.isEmpty ? "tray" : "magnifyingglass")
                        } actions: {
                            if !store.library.items.isEmpty {
                                Button(L("Сбросить фильтры")) { store.query = ""; store.filter = .all }
                                    .buttonStyle(.glass)
                            } else {
                                Button(L("Добавить…")) { store.sheet = .add }
                                    .buttonStyle(.glassProminent).disabled(!store.canAdd)
                            }
                        }
                    }
                }
        }
    }

    @ToolbarContentBuilder private var actions: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button(L("Добавить"), systemImage: "plus") { store.sheet = .add }
                .help(L("Добавить ссылку или торрент-файл (⌘N)"))
                .disabled(!store.canAdd)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            Button(L("Запустить"), systemImage: "play.fill") { store.perform(.start) }
                .help(L("Запустить выбранные раздачи")).disabled(!store.canStart)
            Button(L("Остановить"), systemImage: "pause.fill") { store.perform(.stop) }
                .help(L("Остановить выбранные раздачи")).disabled(!store.canStop)
            Button(L("Удалить"), systemImage: "trash") { store.prepareRemoval() }
                .help(L("Удалить выбранные раздачи…")).disabled(!store.canManage || store.selection.isEmpty)
        }
        ToolbarItem(placement: .primaryAction) {
            QueueMenu(store: store).help(L("Приоритет в очереди"))
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            Button(L("Обновить"), systemImage: "arrow.clockwise") { store.refresh() }
                .help(L("Обновить список (⌘R)"))
                .disabled(store.api == nil || store.refreshing || store.working)
            SettingsLink {
                Label(L("Настройки…"), systemImage: "gearshape")
            }
            .help(L("Настройки (⌘,)"))
            .keyboardShortcut(",", modifiers: [.command, .option])
            Toggle(isOn: $store.showDetails) {
                Label(L("Сведения"), systemImage: "rectangle.bottomthird.inset.filled")
            }
            .help(L("Сведения о выбранной раздаче (⌘I)"))
            .disabled(store.selection.isEmpty)
        }
    }
}
