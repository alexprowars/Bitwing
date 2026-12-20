import SwiftUI
import TorrentKit

struct TransferEdit {
    enum Kind {
        case category, tags, rename, path(FileNode), limits
        var multiple: Bool {
            switch self { case .category, .tags: true; default: false }
        }
        var header: SheetHeader {
            switch self {
            case .category: SheetHeader(title: L("Изменить категорию"), icon: "folder")
            case .tags: SheetHeader(title: L("Изменить метки"), icon: "tag")
            case .limits: SheetHeader(title: L("Скорость и рейтинг"), icon: "speedometer")
            case .rename: SheetHeader(title: L("Переименовать раздачу"), icon: "pencil")
            case .path(let node): SheetHeader(title: node.index == nil ? L("Переименовать папку") : L("Переименовать файл"), icon: "pencil")
            }
        }
    }
    let kind: Kind
    let session: UUID
    let first: Transfer
    let ids: Set<String>
}

struct TransferEditor: View {
    let store: Store
    let edit: TransferEdit
    @State private var name: String
    @State private var categoryChosen = false
    @State private var replaceAll = false
    @State private var changes = [String: Int]()
    @State private var download: String
    @State private var upload: String
    @State private var ratioMode: Int
    @State private var ratio: String
    @State private var confirmRatio = false

    init(store: Store, edit: TransferEdit) {
        self.store = store
        self.edit = edit
        let first = edit.first
        switch edit.kind {
        case .category:
            let same = edit.ids.allSatisfy { store.library.items[$0]?.category == first.category }
            _name = State(initialValue: same ? first.category : "")
            _categoryChosen = State(initialValue: same)
        case .rename: _name = State(initialValue: first.name)
        case .path(let node): _name = State(initialValue: node.name)
        default: _name = State(initialValue: "")
        }
        _download = State(initialValue: Self.limit(first.downloadLimit))
        _upload = State(initialValue: Self.limit(first.uploadLimit))
        let value = first.shareLimits.ratio
        _ratioMode = State(initialValue: value == -2 ? -2 : value == -1 ? -1 : 0)
        _ratio = State(initialValue: value >= 0 ? String(value) : "")
    }

    private static func limit(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0" }
        return bytes % 1024 == 0 ? String(bytes / 1024) : String(Double(bytes) / 1024)
    }

    private func speed(_ input: String) -> Int64? {
        guard let value = Double(input.replacingOccurrences(of: ",", with: ".")), value.isFinite,
              value >= 0, value * 1024 <= Double(Int32.max), value == 0 || value * 1024 >= 1 else { return nil }
        return Int64((value * 1024).rounded())
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var newCategory: Bool { !trimmed.isEmpty && !store.library.availableCategories.contains(trimmed) }
    private var command: TransferCommand? {
        let item = edit.first
        switch edit.kind {
        case .category:
            guard categoryChosen, trimmed.isEmpty || TransferCommand.validName(trimmed),
                  edit.ids.contains(where: { store.library.items[$0]?.category != trimmed }) else { return nil }
            return .category(trimmed, create: newCategory)
        case .tags:
            if replaceAll {
                guard let list = try? tagList(trimmed) else { return nil }
                return .replaceTags(Set(list))
            }
            let new = trimmed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let add = Set(changes.filter { $0.value == 1 }.keys).union(new)
            let remove = Set(changes.filter { $0.value == -1 }.keys)
            guard !add.isEmpty || !remove.isEmpty, add.isDisjoint(with: remove) else { return nil }
            return .tags(add: add, remove: remove)
        case .rename:
            guard trimmed != item.name, TransferCommand.validName(trimmed) else { return nil }
            return .rename(trimmed)
        case .path(let node):
            guard trimmed != node.name, TransferCommand.validComponent(trimmed) else { return nil }
            return .path(old: node.path, name: trimmed, folder: node.index == nil)
        case .limits:
            guard let dl = speed(download), let ul = speed(upload),
                  let value = ratioMode < 0 ? Double(ratioMode) : Double(ratio.replacingOccurrences(of: ",", with: ".")),
                  value.isFinite, ratioMode < 0 || value >= 0 else { return nil }
            let down: Int64? = dl == max(0, item.downloadLimit) ? nil : dl
            let up: Int64? = ul == max(0, item.uploadLimit) ? nil : ul
            let limit = value == item.shareLimits.ratio ? nil : value
            guard down != nil || up != nil || limit != nil else { return nil }
            return .limits(download: down, upload: up, ratio: limit, preserving: item.shareLimits)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            edit.kind.header
            Text(store.serverName + "  ·  " + (edit.ids.count == 1 ? edit.first.name : L("Выбрано раздач — %@", edit.ids.count)))
                .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            Divider()
            fields
            Divider()
            HStack {
                Spacer()
                Button(L("Отмена")) { store.sheet = nil }.keyboardShortcut(.cancelAction)
                Button(L("Применить")) {
                    guard let command else { return }
                    if case .limits(_, _, .some, _) = command { confirmRatio = true }
                    else { store.commit(edit, command: command) }
                }.keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
                    .disabled(command == nil || !store.online || store.working)
            }.controlSize(.large)
        }
        .padding(22).frame(width: 470).textFieldStyle(.roundedBorder)
        .alert(L("Изменить предел рейтинга?"), isPresented: $confirmRatio) {
            Button(L("Отмена"), role: .cancel) {}
            Button(L("Применить")) { if let command { store.commit(edit, command: command) } }
        } message: {
            Text(L("При достижении предела qBittorrent выполнит настроенное действие. Оно может включать удаление раздачи и файлов."))
        }
    }

    @ViewBuilder private var fields: some View {
        switch edit.kind {
        case .rename, .path:
            if case .path(let node) = edit.kind {
                Text(node.path).font(.callout).lineLimit(2).truncationMode(.middle)
            }
            TextField(L("Новое имя"), text: $name).controlSize(.large)
        case .category:
            HStack {
                TextField(categoryChosen ? L("Без категории") : L("Не менять"), text: Binding(
                    get: { name }, set: { categoryChosen = true; name = $0 }
                ))
                Menu(L("Выбрать")) {
                    Button(L("Без категории")) { categoryChosen = true; name = "" }
                    ForEach(store.library.availableCategories, id: \.self) { value in
                        Button(value) { categoryChosen = true; name = value }
                    }
                }.fixedSize()
            }.controlSize(.large)
            if newCategory { Text(L("На сервере будет создана категория «%@».", trimmed)).foregroundStyle(.secondary) }
            Text(L("При автоматическом управлении qBittorrent может переместить файлы.")).font(.callout).foregroundStyle(.secondary)
        case .tags:
            Toggle(L("Заменить все метки"),isOn:$replaceAll)
            if replaceAll {
                Text(L("Пустое поле снимет все метки с выбранных раздач.")).font(.caption).foregroundStyle(.secondary)
            } else if !store.library.availableTags.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(store.library.availableTags, id: \.self) { tag in
                            let count = edit.ids.count { store.library.items[$0]?.tags.contains(tag) == true }
                            HStack {
                                Text(tag).lineLimit(1).help(tag)
                                Spacer()
                                Text("\(count)/\(edit.ids.count)").foregroundStyle(.secondary).monospacedDigit()
                                Picker(tag, selection: Binding(get: { changes[tag] ?? 0 }, set: { changes[tag] = $0 })) {
                                    Text(L("Не менять")).tag(0)
                                    Text(L("Добавить")).tag(1)
                                    Text(L("Снять")).tag(-1)
                                }.labelsHidden().frame(width: 135)
                            }
                        }
                    }
                }.frame(height: min(220, CGFloat(store.library.availableTags.count * 36)))
            }
            TextField(replaceAll ? L("Метки через запятую") : L("Добавить метки через запятую"), text: $name).controlSize(.large)
        case .limits:
            Form {
                TextField(L("Загрузка, КБ/с"), text: $download)
                TextField(L("Отдача, КБ/с"), text: $upload)
                Text(L("0 — без ограничения скорости")).font(.caption).foregroundStyle(.secondary)
                Picker(L("Рейтинг"), selection: $ratioMode) {
                    Text(L("По настройкам сервера")).tag(-2)
                    Text(L("Без ограничения")).tag(-1)
                    Text(L("До значения")).tag(0)
                }
                if ratioMode == 0 { TextField(L("Предел рейтинга"), text: $ratio) }
            }
        }
    }
}
