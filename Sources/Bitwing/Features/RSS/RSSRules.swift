import SwiftUI
import TorrentKit

struct RSSRuleDetail: View {
    let rule: RSSRule
    let feeds: [FeedItem]
    let api: API
    let revision: Int
    let edit: () -> Void
    let rename: (Bool) -> Void
    let remove: () -> Void
    @State private var matches = [String: [String]]()
    @State private var error: String?
    @State private var loading = false

    private struct Key: Hashable {
        let name: String
        let revision: Int
        let modified: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(rule.name, systemImage: rule.enabled ? "checkmark.circle.fill" : "pause.circle")
                    .font(.title3.bold()).lineLimit(1)
                Spacer()
                Button(L("Изменить…"), action: edit)
                Menu(L("Ещё"), systemImage: "ellipsis.circle") {
                    Button(L("Переименовать…")) { rename(false) }
                    Button(L("Копировать правило")) { rename(true) }
                    Divider()
                    Button(L("Удалить…"), role: .destructive, action: remove)
                }.labelStyle(.iconOnly).fixedSize()
            }
            Text(rule.enabled ? L("Правило включено") : L("Правило выключено"))
                .foregroundStyle(rule.enabled ? Color.green : .secondary)
            Group {
                LabeledContent(
                    L("Ленты"),
                    value: feeds.filter { rule.feeds.contains($0.url ?? "") }.map(\.path).joined(separator: ", "))
                if !rule.include.isEmpty { LabeledContent(L("Содержит"), value: rule.include) }
                if !rule.exclude.isEmpty { LabeledContent(L("Исключить"), value: rule.exclude) }
                if !rule.category.isEmpty { LabeledContent(L("Категория"), value: rule.category) }
                if !rule.path.isEmpty { LabeledContent(L("Папка на сервере"), value: rule.path) }
            }.lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            Divider()
            HStack {
                Text(L("Совпадения")).font(.headline)
                if loading { ProgressView().controlSize(.small) }
                Spacer()
                Text(String(matches.values.reduce(0) { $0 + $1.count })).foregroundStyle(.secondary)
            }
            if let error { ErrorText(message: error) }
            List {
                ForEach(matches.keys.sorted(), id: \.self) { feed in
                    Section(feed) {
                        let titles = matches[feed] ?? []
                        ForEach(titles.indices, id: \.self) { index in Text(titles[index]).textSelection(.enabled) }
                    }
                }
            }.listStyle(.inset)
                .overlay {
                    if !loading && matches.isEmpty && error == nil {
                        Text(L("Нет совпадений")).foregroundStyle(.secondary)
                    }
                }
        }.padding(16)
            .task(
                id: Key(
                    name: rule.name, revision: revision,
                    modified: feeds.map { "\($0.articles.count)" }.joined(separator: ","))
            ) {
                matches = [:]
                error = nil
                loading = true
                do {
                    let result = try await api.matching(rule.name)
                    try Task.checkCancellation()
                    matches = result
                } catch {
                    if Task.isCancelled { return }
                    self.error = Store.describe(error)
                }
                loading = false
            }
    }
}

struct RSSRuleEditor: View {
    let api: API
    let source: Store
    let previous: RSSRule?
    let feeds: [FeedItem]
    let saved: (String) -> Void
    @State private var rule: RSSRule

    init(
        api: API, source: Store, previous: RSSRule?, feeds: [FeedItem], initialFeed: String?,
        saved: @escaping (String) -> Void
    ) {
        self.api = api
        self.source = source
        self.previous = previous
        self.feeds = feeds.filter { $0.url != nil }
        self.saved = saved
        var item = previous ?? RSSRule()
        if previous == nil, let initialFeed { item.feeds = [initialFeed] }
        _rule = State(initialValue: item)
    }

    private var valid: Bool {
        TransferCommand.validName(rule.name) && !rule.feeds.isEmpty && rule != previous && rule.ignoreDays >= 0
            && rule.ignoreDays <= Int(Int32.max) && Int32(exactly: rule.priority) != nil
    }

    var body: some View {
        RSSForm(
            title: previous == nil ? L("Новое правило") : L("Правило автозагрузки"), valid: valid,
            submit: {
                try await api.saveRule(rule, previous: previous)
                saved(rule.name)
            }
        ) {
            HStack {
                TextField(L("Имя правила"), text: $rule.name).disabled(previous != nil)
                Toggle(L("Включено"), isOn: $rule.enabled).toggleStyle(.switch)
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Ленты")).font(.headline)
                    List(feeds) { feed in
                        if let url = feed.url {
                            Toggle(
                                feed.path,
                                isOn: Binding(
                                    get: { rule.feeds.contains(url) },
                                    set: { if $0 { rule.feeds.insert(url) } else { rule.feeds.remove(url) } }
                                )
                            ).toggleStyle(.checkbox).lineLimit(2)
                        }
                    }.frame(minHeight: 120)
                        .overlay {
                            if feeds.isEmpty {
                                Text(L("Сначала добавьте ленту RSS.")).foregroundStyle(.secondary).padding()
                            }
                        }
                    let missing = rule.feeds.subtracting(feeds.compactMap(\.url))
                    if !missing.isEmpty {
                        Button(L("Убрать недоступные ленты (%@)", missing.count)) { rule.feeds.subtract(missing) }
                    }
                }.frame(width: 202)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("Условия")).font(.headline)
                        TextField(L("Содержит"), text: $rule.include)
                        TextField(L("Исключить"), text: $rule.exclude)
                        Toggle(L("Регулярные выражения"), isOn: $rule.regex)
                        Toggle(L("Умный фильтр эпизодов"), isOn: $rule.smart)
                        TextField(L("Фильтр эпизодов"), text: $rule.episodes)
                        HStack {
                            LabeledContent(L("Пропускать дней")) {
                                TextField("", value: $rule.ignoreDays, format: .number.grouping(.never)).frame(width: 52)
                            }
                            LabeledContent(L("Приоритет")) {
                                TextField("", value: $rule.priority, format: .number.grouping(.never)).frame(width: 60)
                            }
                        }
                        Divider()
                        Text(L("Загрузка")).font(.headline)
                        ClassificationFields(
                            categories: source.library.availableCategories, tags: source.library.availableTags,
                            category: $rule.category, tagText: $rule.tags)
                        Picker(L("Управление"), selection: $rule.automatic) {
                            Text(L("По настройкам сервера")).tag(Bool?.none)
                            Text(L("Ручное")).tag(Bool?.some(false))
                            Text(L("Автоматическое")).tag(Bool?.some(true))
                        }
                        if rule.automatic != true {
                            FolderField(api: api, path: $rule.path).onChange(of: rule.path) {
                                if !rule.path.isEmpty { rule.automatic = false }
                            }
                        }
                        Picker(L("После добавления"), selection: $rule.stopped) {
                            Text(L("По настройкам сервера")).tag(Bool?.none)
                            Text(L("Запустить")).tag(Bool?.some(false))
                            Text(L("Остановить")).tag(Bool?.some(true))
                        }
                    }.padding(6)
                }
            }.frame(height: min(420, max(260, (NSScreen.main?.visibleFrame.height ?? 800) - 320)))
            Text(
                rule.enabled
                    ? L("Сервер может сразу начать загрузки по этому правилу.")
                    : L("Сохраните выключенное правило, чтобы проверить совпадения до запуска.")
            )
            .font(.callout).foregroundStyle(rule.enabled ? Color.orange : .secondary)
        }.frame(width: 744)
    }
}
