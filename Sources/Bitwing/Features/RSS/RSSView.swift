import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TorrentKit

private enum RSSDialog: Identifiable {
    case feed(FeedItem?, folder: Bool), rule(RSSRule?), rename(String, clone: Bool), settings
    var id: String {
        switch self {
        case .feed: "feed"
        case .rule: "rule"
        case .rename: "rename"
        case .settings: "settings"
        }
    }
}

struct RSSView: View {
    let store: Store
    let source: Store
    let server: Connection
    let api: API
    @State private var rulesMode = false
    @State private var feeds = [FeedItem]()
    @State private var rules = [RSSRule]()
    @State private var preferences: ServerPreferences?
    @State private var feedPath: String?
    @State private var ruleName: String?
    @State private var search = ""
    @State private var unread = false
    @State private var revision = 0
    @State private var loading = false
    @State private var working = false
    @State private var error: String?
    @State private var dialog: RSSDialog?
    @State private var deleteTarget: String?
    @State private var importURL: URL?

    private var feed: FeedItem? { feeds.first { $0.path == feedPath } }
    private var rule: RSSRule? { rules.first { $0.name == ruleName } }
    private var busy: Bool { working || loading || !source.online }
    private var status: String {
        guard let preferences else { return L("Настройки RSS недоступны") }
        if !preferences.rssProcessing { return L("RSS выключен") }
        return preferences.rssDownloading ? L("Автозагрузка включена") : L("Автозагрузка выключена")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("RSS", selection: $rulesMode) {
                    Text(L("Ленты")).tag(false)
                    Text(L("Правила")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                if loading || working { ProgressView().controlSize(.small) }
                Spacer()
                Button(status, systemImage: "slider.horizontal.3") { dialog = .settings }
                    .disabled(preferences == nil).buttonStyle(.borderless)
                if rulesMode {
                    Button(L("Новое правило"), systemImage: "plus") { dialog = .rule(nil) }
                    Menu(L("Ещё"), systemImage: "ellipsis.circle") {
                        Button(L("Экспорт правил…")) { exportRules() }
                        Button(L("Импорт правил…")) { chooseImport() }
                    }.labelStyle(.iconOnly).fixedSize()
                } else {
                    Menu(L("Добавить"), systemImage: "plus") {
                        Button(L("Лента RSS…")) { dialog = .feed(nil, folder: false) }
                        Button(L("Папка…")) { dialog = .feed(nil, folder: true) }
                    }.fixedSize()
                }
            }.disabled(busy).padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            if let error { ErrorText(message: error).padding(10) }
            HSplitView {
                Group {
                    if rulesMode {
                        List(rules, selection: $ruleName) { item in
                            Label(item.name, systemImage: item.enabled ? "checkmark.circle.fill" : "pause.circle")
                                .lineLimit(1).help(item.name)
                                .foregroundStyle(item.enabled ? Color.primary : .secondary).tag(item.name)
                        }
                    } else {
                        List(feeds, selection: $feedPath) { item in
                            Label(
                                item.name,
                                systemImage: item.url == nil
                                    ? "folder"
                                    : item.failed ? "exclamationmark.triangle" : "dot.radiowaves.left.and.right"
                            )
                            .lineLimit(1).help(item.path)
                            .padding(.leading, CGFloat(min(5, item.path.count { $0 == "\\" })) * 12)
                            .badge(item.unread).tag(item.path)
                        }
                    }
                }.listStyle(.inset).frame(minWidth: 150, idealWidth: 215, maxWidth: 310)
                Group {
                    if rulesMode, let rule {
                        RSSRuleDetail(
                            rule: rule, feeds: feeds, api: api, revision: revision, edit: { dialog = .rule(rule) },
                            rename: { dialog = .rename(rule.name, clone: $0) },
                            remove: { deleteTarget = rule.name })
                    } else if !rulesMode, let feed {
                        feedDetail(feed)
                    } else if !loading {
                        ContentUnavailableView {
                            Label(
                                rulesMode ? L("Правила автозагрузки") : L("Ленты RSS"),
                                systemImage: "dot.radiowaves.left.and.right")
                        } actions: {
                            Button(rulesMode ? L("Новое правило") : L("Добавить ленту")) {
                                dialog = rulesMode ? .rule(nil) : .feed(nil, folder: false)
                            }.buttonStyle(.glassProminent)
                        }
                    } else {
                        ProgressView()
                    }
                }.frame(minWidth: 350, maxWidth: .infinity, maxHeight: .infinity)
                    .disabled(busy)
            }
        }
        .toolbar { Button(L("Обновить"), systemImage: "arrow.clockwise") { revision += 1 }.disabled(working || loading) }
        .task(id: revision) {
            await reload(showProgress: true)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                if !working && dialog == nil && deleteTarget == nil && source.online {
                    await reload(showProgress: false)
                }
            }
        }
        .sheet(item: $dialog) { choice in
            switch choice {
            case .feed(let existing, let folder):
                FeedEditor(
                    api: api, existing: existing, folder: folder, folders: feeds.filter { $0.url == nil }.map(\.path),
                    parent: feed?.url == nil ? feed?.path ?? "" : ""
                ) { path in
                    feedPath = path
                    saved()
                }
            case .rule(let existing):
                RSSRuleEditor(api: api, source: source, previous: existing, feeds: feeds, initialFeed: feed?.url) {
                    name in
                    ruleName = name
                    rulesMode = true
                    saved()
                }
            case .rename(let name, let clone):
                RuleNameEditor(api: api, original: name, clone: clone) { name in
                    ruleName = name
                    saved()
                }
            case .settings:
                if let preferences {
                    RSSSettings(api: api, server: source.serverName, preferences: preferences) { saved() }
                }
            }
        }
        .alert(
            L("Удалить «%@»?", deleteTarget ?? ""),
            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
            presenting: deleteTarget
        ) { name in
            Button(L("Отмена"), role: .cancel) {}
            Button(L("Удалить"), role: .destructive) {
                let isRule = rulesMode
                run {
                    if isRule { try await api.removeRule(name) } else { try await api.changeFeed(.remove(name)) }
                }
            }
        } message: { _ in
            Text(rulesMode ? L("Правило будет удалено с сервера.") : L("Будут удалены и все вложенные ленты."))
        }
        .alert(
            L("Импортировать правила на сервер?"),
            isPresented: Binding(
                get: { importURL != nil }, set: { if !$0 { importURL = nil } }
            ), presenting: importURL
        ) { url in
            Button(L("Отмена"), role: .cancel) {}
            Button(L("Импортировать")) {
                run { try await api.importRules(Data(contentsOf: url)) }
            }
        } message: { _ in
            Text(L("Правила с совпадающими именами могут измениться. Включённые правила могут начать загрузки."))
        }
    }

    private func feedDetail(_ feed: FeedItem) -> some View {
        let articles = feed.articles.filter {
            (!unread || $0.isRead != true) && (search.isEmpty || ($0.title ?? "").localizedStandardContains(search))
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(feed.name).font(.title3.bold()).lineLimit(1)
                Spacer()
                if feed.loading { ProgressView().controlSize(.small) }
                Button(L("Обновить ленту"), systemImage: "arrow.clockwise") {
                    run { try await api.changeFeed(.refresh(feed.path)) }
                }.labelStyle(.iconOnly).help(L("Обновить ленту"))
                Menu(L("Ещё"), systemImage: "ellipsis.circle") {
                    Button(L("Изменить…")) { dialog = .feed(feed, folder: feed.url == nil) }
                    if feed.url != nil { Button(L("Новое правило")) { dialog = .rule(nil) } }
                    Button(L("Отметить все прочитанными")) { run { try await api.changeFeed(.read(feed.path, nil)) } }
                    Divider()
                    Button(L("Удалить…"), role: .destructive) { deleteTarget = feed.path }
                }.labelStyle(.iconOnly).fixedSize()
            }.padding(.horizontal).padding(.top, 14)
            if feed.failed { ErrorText(message: L("Сервер не смог обновить ленту.")).padding(.horizontal) }
            if feed.url == nil {
                List(feeds.filter { $0.path.hasPrefix(feed.path + "\\") }) { item in
                    Button(item.name, systemImage: item.url == nil ? "folder" : "dot.radiowaves.left.and.right") {
                        feedPath = item.path
                    }.buttonStyle(.plain)
                }
            } else {
                HStack {
                    TextField(L("Поиск по названию"), text: $search).textFieldStyle(.roundedBorder)
                    Toggle(L("Непрочитанные"), isOn: $unread)
                }.padding(.horizontal)
                List(articles) { article in
                    HStack(spacing: 10) {
                        Button(L("Отметить прочитанным"), systemImage: article.isRead == true ? "circle" : "circle.fill")
                        {
                            run { try await api.changeFeed(.read(feed.path, article.id)) }
                        }.labelStyle(.iconOnly).buttonStyle(.borderless).disabled(article.isRead == true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(article.title ?? "—").fontWeight(article.isRead == true ? .regular : .semibold)
                                .lineLimit(3).textSelection(.enabled)
                            Text([article.date, article.author].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let url = article.page {
                            Link(destination: url) { Image(systemName: "arrow.up.right.square") }.help(
                                L("Открыть страницу"))
                        }
                        if let input = article.source {
                            Button(L("Добавить…"), systemImage: "plus") { store.previewArticle(input, server: server) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).help(L("Добавить…"))
                        }
                    }.padding(.vertical, 5)
                }
                .overlay {
                    if articles.isEmpty { Text(L("Нет записей")).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func saved() {
        dialog = nil
        revision += 1
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        Task {
            defer { working = false }
            do {
                try await action()
                revision += 1
            } catch { self.error = Store.describe(error) }
        }
    }

    private func reload(showProgress: Bool) async {
        if showProgress { loading = true }
        do {
            async let items = api.rssItems()
            async let definitions = api.rssRules()
            async let settings = try? api.preferences()
            let data = try await (items, definitions, settings)
            try Task.checkCancellation()
            feeds = data.0
            rules = data.1
            preferences = data.2
            if feed == nil { feedPath = feeds.first(where: { $0.url != nil })?.path ?? feeds.first?.path }
            if rule == nil { ruleName = rules.first?.name }
            error = nil
        } catch {
            if Task.isCancelled { return }
            self.error = Store.describe(error)
        }
        loading = false
    }

    private func exportRules() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "rss-rules.json"
        panel.message = L("Правила могут содержать приватные адреса лент.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run { try await api.exportRules().write(to: url, options: .atomic) }
    }

    private func chooseImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK else { return }
        importURL = panel.url
    }
}
