import SwiftUI
import TorrentKit

struct RSSForm<Content: View>: View {
    let title: String
    var valid = true
    let submit: @MainActor () async throws -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeader(title: title, icon: "dot.radiowaves.left.and.right")
            content()
            if let error { ErrorText(message: error) }
            Divider()
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(L("Отмена")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Сохранить")) {
                    busy = true
                    error = nil
                    Task {
                        defer { busy = false }
                        do { try await submit() } catch { self.error = Store.describe(error) }
                    }
                }.keyboardShortcut(.defaultAction).buttonStyle(.glassProminent).disabled(!valid)
            }.controlSize(.large)
        }.padding(22).textFieldStyle(.roundedBorder)
            .disabled(busy).interactiveDismissDisabled(busy)
    }
}

struct FeedEditor: View {
    let api: API
    let existing: FeedItem?
    let folder: Bool
    let folders: [String]
    let saved: (String) -> Void
    @State private var name: String
    @State private var parent: String
    @State private var url: String
    @State private var interval: String
    @State private var reveal = false

    init(
        api: API, existing: FeedItem?, folder: Bool, folders: [String], parent: String, saved: @escaping (String) -> Void
    ) {
        self.api = api
        self.existing = existing
        self.folder = folder
        self.folders = folders
        self.saved = saved
        _name = State(initialValue: existing?.name ?? "")
        _url = State(initialValue: existing?.url ?? "")
        _interval = State(initialValue: String(existing?.interval ?? 0))
        let prefix = existing?.path.components(separatedBy: "\\").dropLast().joined(separator: "\\")
        _parent = State(initialValue: prefix ?? parent)
    }

    private var valid: Bool {
        guard TransferCommand.validName(name), !name.contains("\\") else { return false }
        if folder { return true }
        return SearchLink.web(url) != nil && (Int32(interval) ?? -1) >= 0
    }

    var body: some View {
        RSSForm(title: folder ? L("Папка RSS") : L("Лента RSS"), valid: valid, submit: submit) {
            Form {
                TextField(L("Имя"), text: $name)
                Picker(L("Папка"), selection: $parent) {
                    Text(L("Корневой раздел")).tag("")
                    ForEach(
                        folders.filter { path in
                            guard let own = existing?.path else { return true }
                            return path != own && !path.hasPrefix(own + "\\")
                        }, id: \.self
                    ) { Text($0).tag($0) }
                }
                if !folder {
                    HStack {
                        if existing == nil || reveal {
                            TextField("URL", text: $url)
                        } else {
                            SecureField("URL", text: $url)
                        }
                        if existing != nil {
                            Button(L("Показать адрес"), systemImage: reveal ? "eye.slash" : "eye") { reveal.toggle() }
                                .labelStyle(.iconOnly)
                        }
                    }
                    TextField(L("Обновление, с"), text: $interval)
                    Text(L("0 — использовать интервал сервера")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.frame(width: 480)
    }

    private func submit() async throws {
        let path = (parent.isEmpty ? "" : parent + "\\") + name.trimmingCharacters(in: .whitespaces)
        let seconds = Int(interval) ?? 0
        if let existing {
            if !folder, url != existing.url { try await api.changeFeed(.url(existing.path, url)) }
            if !folder, seconds != existing.interval { try await api.changeFeed(.interval(existing.path, seconds)) }
            if path != existing.path { try await api.changeFeed(.move(existing.path, path)) }
        } else {
            try await api.changeFeed(folder ? .folder(path) : .feed(path, url, seconds))
        }
        saved(path)
    }
}

struct RSSSettings: View {
    let api: API
    let server: String
    let preferences: ServerPreferences
    let saved: () -> Void
    @State private var process: Bool
    @State private var automatic: Bool
    init(api: API, server: String, preferences: ServerPreferences, saved: @escaping () -> Void) {
        self.api = api
        self.server = server
        self.preferences = preferences
        self.saved = saved
        _process = State(initialValue: preferences.rssProcessing)
        _automatic = State(initialValue: preferences.rssDownloading)
    }
    var body: some View {
        RSSForm(
            title: server,
            submit: {
                _ = try await api.setRSS(processing: process, downloading: automatic, previous: preferences)
                saved()
            }
        ) {
            Toggle(L("Обрабатывать ленты RSS"), isOn: $process)
            Toggle(L("Автоматически загружать торренты из RSS"), isOn: $automatic)
            Text(L("Настройки действуют на весь сервер. Включённые правила могут сразу добавить раздачи."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(width: 465)
    }
}

struct RuleNameEditor: View {
    let api: API
    let original: String
    let clone: Bool
    let saved: (String) -> Void
    @State private var name = ""

    var body: some View {
        RSSForm(
            title: clone ? L("Копировать правило") : L("Переименовать правило"),
            valid: TransferCommand.validName(name) && name != original,
            submit: {
                try await api.nameRule(original, new: name, clone: clone)
                saved(name)
            }
        ) {
            Text(original).foregroundStyle(.secondary)
            TextField(L("Новое имя"), text: $name)
        }.frame(width: 450)
    }
}
