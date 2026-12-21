import SwiftUI
import TorrentKit

@MainActor
enum MacFolder {
    static func choose(starting: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = starting
        return panel.runModal() == .OK ? panel.url : nil
    }
}

struct FolderField: View {
    let api: API?
    @Binding var path: String
    var initial = ""
    var placeholder = L("По умолчанию в qBittorrent")
    @State private var browse = false
    var body: some View {
        HStack(spacing: 5) {
            TextField(placeholder, text: $path)
            let label = api?.isLocal == true ? L("Папка на этом Mac") : L("Выбрать папку на сервере")
            Button(label, systemImage: "folder") {
                if api?.isLocal == true {
                    let current = path.isEmpty ? initial : path
                    if let folder = MacFolder.choose(starting: current.hasPrefix("/") ? URL(filePath: current) : .downloadsDirectory) {
                        path = folder.path
                    }
                } else { browse = true }
            }.labelStyle(.iconOnly).disabled(api == nil).help(label)
        }
        .sheet(isPresented: $browse) {
            if let api {
                ServerFolders(api: api, starting: path.isEmpty ? initial : path) { path = $0 }
            }
        }
    }
}

private struct ServerFolders: View {
    let api: API
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var path: String
    @State private var input: String
    @State private var folders = [String]()
    @State private var error: String?
    @State private var ready = false
    @State private var request = UUID()

    init(api: API, starting: String, choose: @escaping (String) -> Void) {
        self.api = api
        self.choose = choose
        let first = starting.isEmpty ? "/" : starting
        _path = State(initialValue: first)
        _input = State(initialValue: first)
    }

    private func open(_ location: String) {
        input = location
        path = location
        ready = false
        error = nil
        folders = []
        request = UUID()
    }

    private var parent: String {
        let clean = path.replacingOccurrences(of: "\\", with: "/")
        if clean.hasSuffix(":/") { return clean }
        let parent = (clean as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent.hasSuffix(":") ? parent + "/" : parent
    }

    var body: some View {
        VStack(spacing: 14) {
            SheetHeader(title: L("Папка на сервере"), icon: "folder")
            HStack {
                Button(L("На уровень выше"), systemImage: "arrow.up") { open(parent) }.labelStyle(.iconOnly).disabled(
                    parent == path)
                TextField(L("Путь"), text: $input).onSubmit { open(input) }
                Button(L("Перейти")) { open(input) }
            }
            List(folders, id: \.self) { folder in
                Button {
                    open(folder)
                } label: {
                    HStack {
                        Image(systemName: "folder.fill").foregroundStyle(.tint)
                        Text((folder as NSString).lastPathComponent)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.overlay {
                if let error {
                    ErrorText(message: error).padding()
                } else if !ready {
                    ProgressView()
                } else if folders.isEmpty {
                    Text(L("Нет подпапок")).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button(L("Отмена")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Выбрать")) {
                    choose(path)
                    dismiss()
                }.buttonStyle(.glassProminent)
                    .disabled(!ready || input != path)
            }
        }.padding(20).frame(width: 480, height: 418)
            .task(id: request) {
                do {
                    let list = try await api.folders(at: path)
                    try Task.checkCancellation()
                    folders = list
                    ready = true
                } catch { if !Task.isCancelled { self.error = Store.describe(error) } }
            }
    }
}

struct ClassificationFields: View {
    let categories: [String]
    let tags: [String]
    @Binding var category: String
    @Binding var tagText: String

    var body: some View {
        Picker(L("Категория"), selection: $category) {
            Text(L("Без категории")).tag("")
            ForEach(Set(categories + [category]).subtracting([""]).sorted(), id: \.self) { Text($0).tag($0) }
        }
        HStack {
            TextField(L("Метки через запятую"), text: $tagText)
            if !tags.isEmpty {
                Menu(L("Метки"), systemImage: "tag") {
                    ForEach(tags, id: \.self) { tag in
                        Toggle(
                            tag,
                            isOn: Binding(
                                get: { (try? tagList(tagText).contains(tag)) == true },
                                set: { add in
                                    var list = (try? tagList(tagText)) ?? []
                                    list.removeAll { $0 == tag }
                                    if add { list.append(tag) }
                                    tagText = list.joined(separator: ", ")
                                }))
                    }
                }.labelStyle(.iconOnly).fixedSize()
            }
        }
    }
}

struct TemporaryFolderFields: View {
    let api: API?
    @Binding var mode: TemporaryPath
    @Binding var path: String
    let initial: String
    var body: some View {
        Picker(L("Неполные файлы"), selection: $mode) {
            Text(L("По настройкам сервера")).tag(TemporaryPath.standard)
            Text(L("В основной папке")).tag(TemporaryPath.disabled)
            Text(L("В отдельной папке")).tag(TemporaryPath.custom)
        }
        if mode == .custom { FolderField(api: api, path: $path, initial: initial, placeholder: L("Временная папка")) }
    }
}

struct LimitFields: View {
    @Binding var limits: LimitDraft
    var body: some View {
        TextField(L("Предел рейтинга"), text: $limits.ratio)
        TextField(L("Время раздачи, мин"), text: $limits.seeding)
        TextField(L("Бездействие, мин"), text: $limits.inactive)
        Text(L("Пустое поле наследует настройки сервера. Введите −1, чтобы снять лимит."))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Picker(L("Условия"), selection: $limits.mode) {
            Text(L("По настройкам сервера")).tag("Default")
            Text(L("Любое")).tag("MatchAny")
            Text(L("Все")).tag("MatchAll")
        }
        Picker(L("Действие"), selection: $limits.action) {
            Text(L("По настройкам сервера")).tag("Default")
            Text(L("Остановить")).tag("Stop")
            Text(L("Включить суперсид")).tag("EnableSuperSeeding")
            Text(L("Удалить раздачу")).tag("Remove")
            Text(L("Удалить с файлами")).tag("RemoveWithContent")
        }
        if limits.isDestructive {
            Label(L("При достижении лимита сервер выполнит удаление."), systemImage: "exclamationmark.triangle")
                .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }
}
