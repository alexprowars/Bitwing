import SwiftUI
import TorrentKit

struct CatalogView: View {
    let source: Store
    let api: API
    @State private var categories = [String: TorrentCategory]()
    @State private var tags = [String]()
    @State private var tagMode = false
    @State private var selection = Set<String>()
    @State private var query = ""
    @State private var revision = 0
    @State private var loading = false
    @State private var error: String?
    @State private var editing: SheetValue<TorrentCategory?>?
    @State private var removing: Set<String>?
    @State private var busy = false

    private var names: [String] {
        let list = tagMode ? tags : Array(categories.keys)
        return list.filter { query.isEmpty || $0.localizedStandardContains(query) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var counts: [String: Int] {
        var result = [String: Int]()
        for item in source.library.items.values {
            for name in (tagMode ? item.tags : [item.category]) { result[name, default: 0] += 1 }
        }
        return result
    }

    private func edit(_ category: TorrentCategory?) {
        editing = SheetValue(value: category)
    }

    var body: some View {
        let count = counts
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $tagMode) {
                    Text(L("Категории")).tag(false)
                    Text(L("Метки")).tag(true)
                }.pickerStyle(.segmented).fixedSize()
                Spacer()
                if loading || busy { ProgressView().controlSize(.small) }
                Button(L("Добавить"), systemImage: "plus") { edit(nil) }
                if !tagMode {
                    Button(L("Изменить"), systemImage: "pencil") {
                        if let name = selection.first { edit(categories[name]) }
                    }.disabled(selection.count != 1)
                }
                Button(L("Удалить"), systemImage: "trash") { removing = selection }
                    .disabled(selection.isEmpty)
            }.padding(.horizontal, 16).padding(.vertical, 10)
                .disabled(loading || busy || !source.online)
            Divider()
            if let error { ErrorText(message: error).padding(10) }
            List(names, id: \.self, selection: $selection) { name in
                HStack(spacing: 12) {
                    Image(systemName: tagMode ? "tag" : "folder").foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name).fontWeight(.medium)
                        if !tagMode, let category = categories[name] {
                            Text(category.path.isEmpty ? L("По умолчанию в qBittorrent") : category.path)
                                .foregroundStyle(.secondary).font(.callout).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer()
                    Text(L("Раздач — %@", count[name] ?? 0)).monospacedDigit().foregroundStyle(.secondary)
                }.padding(.vertical, 5).tag(name)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if !tagMode, ids.count == 1, let id = ids.first {
                    Button(L("Изменить…")) { edit(categories[id]) }
                }
                if !ids.isEmpty {
                    Button(L("Удалить…"), role: .destructive) {
                        selection = ids
                        removing = ids
                    }
                }
            } primaryAction: { ids in
                if !tagMode, ids.count == 1, let id = ids.first { edit(categories[id]) }
            }
            .overlay {
                if !loading && names.isEmpty && error == nil {
                    ContentUnavailableView(
                        query.isEmpty ? (tagMode ? L("Нет меток") : L("Нет категорий")) : L("Нет совпадений"),
                        systemImage: tagMode ? "tag" : "folder")
                }
            }
            .disabled(loading || busy || !source.online)
        }
        .onChange(of: tagMode) {
            selection = []
            query = ""
        }
        .onChange(of: query) { selection.formIntersection(names) }
        .toolbar { Button(L("Обновить"), systemImage: "arrow.clockwise") { revision += 1 }.disabled(loading || busy) }
        .searchable(text: $query, prompt: L("Поиск по имени"))
        .task(id: revision) {
            loading = true
            do {
                async let cats = api.categories()
                async let labels = api.tags()
                let result = try await (cats, labels)
                try Task.checkCancellation()
                categories = result.0
                tags = result.1
                selection.formIntersection(names)
                error = nil
            } catch {
                if Task.isCancelled { return }
                self.error = Store.describe(error)
            }
            loading = false
        }
        .sheet(item: $editing) { snapshot in
            CatalogEditor(api: api, server: source.serverName, tagMode: tagMode, previous: snapshot.value) {
                editing = nil
                revision += 1
                source.refresh()
            }
        }
        .alert(
            tagMode ? L("Удалить выбранные метки?") : L("Удалить выбранные категории?"),
            isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), presenting: removing
        ) { targets in
            Button(L("Отмена"), role: .cancel) {}
            Button(L("Удалить"), role: .destructive) { remove(targets) }
        } message: { targets in
            Text(
                source.serverName + " · " + targets.sorted().joined(separator: ", ") + "\n"
                    + (tagMode
                        ? L("Метки будут сняты со всех раздач.")
                        : L(
                            "Будут удалены и вложенные категории. При автоматическом управлении файлы могут переместиться."
                        )))
        }
    }

    private func remove(_ targets: Set<String>) {
        let removeTags = tagMode
        busy = true
        Task {
            defer {
                busy = false
                source.refresh()
            }
            do {
                if removeTags {
                    try await api.changeTags(targets, remove: true)
                } else {
                    try await api.removeCategories(targets)
                }
                selection = []
                revision += 1
            } catch { self.error = Store.describe(error) }
        }
    }
}

private struct CatalogEditor: View {
    let api: API
    let server: String
    let tagMode: Bool
    let previous: TorrentCategory?
    let saved: () -> Void
    @State private var item: TorrentCategory
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var busy = false
    @State private var confirm = false

    init(api: API, server: String, tagMode: Bool, previous: TorrentCategory?, saved: @escaping () -> Void) {
        self.api = api
        self.server = server
        self.tagMode = tagMode
        self.previous = previous
        self.saved = saved
        _item = State(initialValue: previous ?? TorrentCategory())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeader(
                title: tagMode ? L("Новые метки") : (previous == nil ? L("Новая категория") : L("Изменить категорию")),
                icon: tagMode ? "tag" : "folder")
            Text(server).foregroundStyle(.secondary)
            TextField(tagMode ? L("Метки через запятую") : L("Имя"), text: $item.name).disabled(previous != nil)
            if !tagMode {
                FolderField(api: api, path: $item.path)
                TemporaryFolderFields(api: api, mode: $item.temporary, path: $item.temporaryPath, initial: item.path)
                Divider()
                Text(L("Ограничения раздачи")).font(.headline)
                Form { LimitFields(limits: $item.limits) }
                if previous != nil {
                    Text(L("При автоматическом управлении qBittorrent может переместить файлы.")).foregroundStyle(
                        .secondary
                    ).font(.callout)
                }
            }
            if let error { ErrorText(message: error) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(L("Отмена")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Сохранить")) {
                    if item.limits.isDestructive { confirm = true } else { save() }
                }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                    .disabled(!TransferCommand.validName(item.name) || !item.limits.valid || item == previous)
            }
        }.textFieldStyle(.roundedBorder).padding(22).frame(width: 490)
            .disabled(busy).interactiveDismissDisabled(busy)
            .alert(L("При достижении лимита сервер выполнит удаление."), isPresented: $confirm) {
                Button(L("Отмена"), role: .cancel) {}
                Button(L("Сохранить"), role: .destructive) { save() }
            }
    }

    private func save() {
        busy = true
        Task {
            defer { busy = false }
            do {
                if tagMode {
                    try await api.changeTags(Set(tagList(item.name)), remove: false)
                } else {
                    try await api.saveCategory(item, previous: previous)
                }
                saved()
            } catch { self.error = Store.describe(error) }
        }
    }
}
