import SwiftUI
import TorrentKit

extension Filter {
    var title: String {
        switch self {
        case .all: L("Все раздачи")
        case .active: L("Активные")
        case .complete: L("Завершённые")
        case .category(let value): value.isEmpty ? L("Без категории") : value
        case .tag(let value): value.isEmpty ? L("Без метки") : value
        case .status(let status):
            switch status {
            case .downloading: L("Загрузки")
            case .uploading: L("На раздаче")
            case .stopped: L("Остановлены")
            case .queued: L("В очереди")
            case .checking: L("Проверяются")
            case .failed: L("Ошибки")
            case .stalled: L("Ожидание")
            case .moving: L("Переносятся")
            default: L("Другие")
            }
        }
    }
}

private enum SidebarChoice: Hashable {
    case tool(LibraryTool)
    case filter(Filter)
}

struct Sidebar: View {
    @Bindable var store: Store
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let categories = Set(store.sources.flatMap { $0.library.availableCategories }).sorted()
        let tags = Set(store.sources.flatMap { $0.library.availableTags }).sorted()
        List(selection: Binding<SidebarChoice?>(
            get: { store.tool.map(SidebarChoice.tool) ?? .filter(store.filter) },
            set: { choice in
                switch choice {
                case .tool(.search): store.showSearch()
                case .tool(let tool): store.openTool(tool)
                case .filter(let filter): store.showingSearch = false; store.filter = filter
                case nil: break
                }
            }
        )) {
            ForEach(LibraryTool.allCases, id: \.self) { tool in
                Label(tool.title, systemImage: tool.symbol)
                    .fontWeight(store.tool == tool ? .semibold : .regular)
                    .badge(tool == .downloads ? store.localDownloads.running :
                            (tool == .search ? store.searches.tabs.count { $0.running } : 0))
                    .tag(SidebarChoice.tool(tool))
            }
            Section(L("Состояние")) {
                row(.all, "square.grid.2x2")
                row(.status(.downloading), "arrow.down.circle")
                row(.status(.uploading), "arrow.up.circle")
                row(.active, "waveform.path.ecg")
                row(.complete, "checkmark.circle")
                row(.status(.stopped), "pause.circle")
                row(.status(.queued), "clock")
                row(.status(.stalled), "hourglass")
                row(.status(.checking), "checkmark.shield")
                row(.status(.failed), "exclamationmark.triangle")
            }
            Section(L("Категории")) {
                ForEach(categories, id: \.self) { row(.category($0), "folder") }
                row(.category(""), "folder.badge.minus")
            }
            Section(L("Метки")) {
                ForEach(tags, id: \.self) { row(.tag($0), "tag") }
                row(.tag(""), "tag.slash")
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Menu {
                if store.servers.profiles.count > 1 {
                    Button(L("Все серверы"), systemImage: store.allServers ? "checkmark" : "square.stack.3d.up") {
                        store.showAllServers()
                    }
                    Divider()
                }
                ForEach(store.servers.profiles) { server in
                    Button {
                        store.switchServer(server)
                    } label: {
                        if !store.allServers, store.connection?.id == server.id { Label(store.servers.displayName(server), systemImage: "checkmark") }
                        else { Text(store.servers.displayName(server)) }
                        Text(server.location)
                    }
                }
                if !store.servers.profiles.isEmpty { Divider() }
                SettingsLink { Label(L("Настройки…"), systemImage: "gearshape") }
                Button(L("Новое подключение…"), systemImage: "plus") { store.sheet = .newServer }
                Button(L("Серверы…"), systemImage: "server.rack") { store.sheet = .connection }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: !store.allServers && store.connection?.isLocal == true ? "desktopcomputer" : "server.rack")
                        .font(.title3).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.scopeTitle).lineLimit(1).truncationMode(.middle)
                            .font(.system(size: 12, weight: .medium))
                        HStack(spacing: 5) {
                            Circle().fill(store.allServers ? (store.sources.allSatisfy(\.online) ? Color.green : .orange) :
                                (store.online ? .green : (store.connectionError == nil ? .secondary : .orange)))
                                .frame(width: 7, height: 7)
                            Text(store.allServers ? L("В сети %@ из %@", store.sources.count { $0.online }, store.sources.count) : store.online ? L("Подключено") : (store.refreshing ? L("Подключение…") : L("Нет связи")))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
            .help(L("Сменить сервер или настроить подключения (⇧⌘,)"))
            .disabled(store.working)
        }
        .background {
            // Keep the side column distinct from the document in both system appearances.
            if colorScheme == .dark {
                Color(nsColor: .textBackgroundColor).overlay(.black.opacity(0.30)).ignoresSafeArea()
            } else {
                Color(nsColor: .underPageBackgroundColor).ignoresSafeArea()
            }
        }
    }

    private func row(_ filter: Filter, _ icon: String) -> some View {
        let count = store.sources.reduce(0) { $0 + $1.library.items.values.count(where: filter.accepts) }
        return Label(filter.title, systemImage: icon)
            .fontWeight(store.tool == nil && store.filter == filter ? .semibold : .regular)
            .lineLimit(1).badge(count).tag(SidebarChoice.filter(filter))
    }
}
