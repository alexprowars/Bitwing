import AppKit
import SwiftUI
import TorrentKit

struct ConnectionSheet: View {
    let store: Store
    var startNew = false
    @State private var draft: ServerDraft?
    @State private var removal: Connection?
    @State private var failure: String?
    @State private var initialized = false

    var body: some View {
        Group {
            if let draft {
                ServerEditor(store: store, draft: draft) {
                    if store.servers.profiles.isEmpty || startNew { store.sheet = nil }
                    else { self.draft = nil }
                } saved: {
                    self.draft = nil
                }
            } else {
                serverList
            }
        }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            do {
                try store.loadProfiles()
                if startNew || store.servers.profiles.isEmpty { draft = ServerDraft() }
            } catch { failure = Store.describe(error) }
        }
    }

    private var serverList: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: L("Серверы"), icon: "server.rack")
            if let failure { ErrorText(message: failure) }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(store.servers.profiles) { server in
                        serverRow(server)
                        if server.id != store.servers.profiles.last?.id { Divider() }
                    }
                    if store.servers.profiles.isEmpty {
                        Text(L("Нет сохранённых серверов")).foregroundStyle(.secondary).padding()
                    }
                }
            }
            .frame(height: min(310, CGFloat(max(store.servers.profiles.count, 1)) * 70))
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
            HStack {
                Button(L("Новое подключение…"), systemImage: "plus") { draft = ServerDraft() }
                    .disabled(failure != nil && store.servers.profiles.isEmpty)
                Spacer()
                Button(L("Готово")) { store.sheet = nil }.keyboardShortcut(.cancelAction)
            }.controlSize(.large).buttonStyle(.glass)
        }
        .padding(22).frame(width: 535)
        .alert(L("Забыть сервер?"), isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
               presenting: removal) { server in
            Button(L("Отмена"), role: .cancel) {}
            Button(L("Забыть"), role: .destructive) {
                do { try store.forget(server.id) } catch { failure = Store.describe(error) }
            }
        } message: { server in
            if server.isLocal {
                Text(L("Bitwing остановит «%@» и удалит подключение. Загруженные файлы и данные очереди останутся на этом Mac.", server.title))
            } else {
                Text(L("Профиль «%@» и его данные входа будут удалены с этого Mac. Раздачи останутся на сервере.", server.title))
            }
        }
    }

    private func serverRow(_ server: Connection) -> some View {
        let active = store.connection?.id == server.id
        return HStack(spacing: 10) {
            Image(systemName: server.isLocal ? "desktopcomputer" : server.base.scheme == "https" ? "lock.shield" : "globe")
                .font(.title2).foregroundStyle(active && store.online ? Color.green : .secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(store.servers.displayName(server)).fontWeight(.semibold)
                Text(server.location).font(.callout).foregroundStyle(.secondary).help(server.location)
            }.lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            if active && store.online {
                Label(L("Подключено"), systemImage: "checkmark").font(.callout).foregroundStyle(.secondary)
            } else {
                Button(active ? L("Повторить") : L("Подключиться")) { store.switchServer(server) }
                    .disabled(active && store.refreshing)
            }
            Menu {
                Button(L("Изменить…"), systemImage: "pencil") { draft = ServerDraft(server) }
                Button(L("Забыть сервер…"), systemImage: "trash", role: .destructive) { removal = server }
            } label: { Label(L("Настройки %@", server.title), systemImage: "ellipsis.circle") }
                .labelStyle(.iconOnly).menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
        }
        .padding(.horizontal, 12).frame(height: 68)
    }
}

private struct ServerEditor: View {
    let store: Store
    @State var draft: ServerDraft
    let cancel: () -> Void
    let saved: () -> Void
    @State private var showHeaders = false
    @State private var showSecret = false
    @State private var task: Task<Void, Never>?
    @State private var failure: String?
    @State private var verified: String?
    @State private var local = false
    @State private var downloads = URL.downloadsDirectory
    @State private var localName = ""
    @State private var autoStart = true
    @State private var progress = Progress(totalUnitCount: 1)
    @FocusState private var nameFocused: Bool
    private var useLocal: Bool { draft.editing ? draft.isLocal : local }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(draft.editing ? L("Изменить подключение") : L("Новое подключение"),
                  systemImage: useLocal ? "desktopcomputer" : "globe")
                .font(.title2.bold())
            if !draft.editing {
                Picker(L("Тип подключения"), selection: $local) {
                    Text(L("Удалённый сервер")).tag(false)
                    Text(L("Этот Mac")).tag(true)
                }.pickerStyle(.segmented).labelsHidden().buttonSizing(.flexible)
                    .disabled(task != nil)
                    .onChange(of: local) { failure = nil; verified = nil; nameFocused = true }
            }
            if useLocal {
                localFields.disabled(task != nil)
            } else {
                remoteFields.disabled(task != nil)
            }
            if let failure { ErrorText(message: failure) }
            if let verified { Label(verified, systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout) }
            HStack(spacing: 8) {
                if task != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button(L("Отмена")) { task?.cancel(); cancel() }.keyboardShortcut(.cancelAction).buttonStyle(.glass)
                if useLocal {
                    Button(draft.editing ? L("Сохранить") : L("Создать")) { saveLocal() }
                        .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(task != nil)
                } else {
                    ConnectButton(busy: task != nil, connect: { submit(testOnly: false) },
                                  test: { submit(testOnly: true) }) {
                        do { try store.saveOnly(draft.connection()); saved() }
                        catch { failure = Store.describe(error) }
                    }
                    .disabled(!draft.ready || task != nil)
                }
            }.controlSize(.large).padding(.top, 5)
        }
        .frame(width: 360, alignment: .leading).padding(22)
        .onAppear { nameFocused = true }
        .onDisappear { task?.cancel() }
        .interactiveDismissDisabled(task != nil)
        .onChange(of: draft) { failure = nil; verified = nil }
        .sheet(isPresented: $showHeaders) { HeaderEditor(draft: draft) { draft.headers = $0 } }
    }

    private var localFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                entry(L("Имя")) {
                    TextField(L("Этот Mac"), text: draft.editing ? $draft.name : $localName)
                        .focused($nameFocused).textFieldStyle(.roundedBorder).accessibilityLabel(L("Имя сервера"))
                }
                if !draft.editing {
                    entry(L("Загрузки")) {
                        Button {
                            if let folder = MacFolder.choose(starting: downloads) { downloads = folder; failure = nil }
                        } label: {
                            HStack {
                                Image(systemName: "folder")
                                Text(downloads.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down").font(.caption)
                            }
                        }.help(downloads.path).buttonSizing(.flexible)
                    }
                }
            }
            Toggle(L("Запускать вместе с Bitwing"), isOn: draft.editing ? $draft.autoConnect : $autoStart)
            if !draft.editing {
                if task != nil {
                    Label(L("Устанавливаю и запускаю qbittorrent-nox…"), systemImage: "arrow.down.circle")
                    ProgressView(progress).progressViewStyle(.linear)
                } else {
                    Text(L("При первом запуске Bitwing скачает и проверит qbittorrent-nox %@. Загрузки продолжатся после закрытия окна и остановятся при выходе из Bitwing.", EnginePackage.version))
                }
                Text(L("При запуске торрента qBittorrent передаёт его данные другим участникам. Вы несёте ответственность за распространяемые файлы."))
                    .foregroundStyle(.secondary)
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
    }

    private func saveLocal() {
        if draft.editing {
            do { try store.saveOnly(draft.connection()); saved() }
            catch { failure = Store.describe(error) }
            return
        }
        failure = nil
        progress = Progress(totalUnitCount: 1)
        task = Task {
            defer { task = nil }
            do { try await store.createLocal(.local(name: localName, autoConnect: autoStart), downloads: downloads, progress: progress) }
            catch { if !Task.isCancelled { failure = Store.describe(error) } }
        }
    }

    private var remoteFields: some View {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                entry("") { Text(L("Сервер")).font(.headline) }
                entry(L("Имя")) {
                    TextField(L("Необязательно"), text: $draft.name).focused($nameFocused)
                        .accessibilityLabel(L("Имя сервера"))
                }
                entry(L("Хост")) {
                    TextField(L("server.example или IP-адрес"), text: $draft.host)
                        .accessibilityLabel(L("Хост"))
                        .onChange(of: draft.host) { old, new in
                            if new.count > old.count + 1 || !new.hasPrefix(old) {
                                draft.parsePastedAddress()
                            }
                        }
                        .onSubmit { draft.parsePastedAddress() }
                }
                entry(L("Порт")) {
                    TextField(draft.https ? "443" : "80", text: $draft.port).accessibilityLabel(L("Порт"))
                }
                entry(L("Путь")) {
                    TextField(L("Необязательно, например /qbt"), text: $draft.path).accessibilityLabel(L("Путь"))
                }
                entry("") { Toggle(L("Использовать HTTPS"), isOn: $draft.https) }
                if !draft.https {
                    entry("") {
                        Text(L("HTTP передаёт данные без шифрования. Используйте только в доверенной локальной сети."))
                            .foregroundStyle(.orange).font(.caption).fixedSize(horizontal: false, vertical: true)
                    }
                }
                entry("") {
                    Menu {
                        Button(L("Изменить…"), systemImage: "pencil") { showHeaders = true }
                        Button(L("Удалить все"), systemImage: "trash", role: .destructive) { draft.headers = [] }
                            .disabled(draft.headers.isEmpty)
                    } label: {
                        Label(draft.headers.isEmpty ? L("HTTP-заголовки") : L("HTTP-заголовки (%@)", draft.headers.count),
                              systemImage: "list.bullet.rectangle")
                    }.buttonSizing(.flexible).frame(maxWidth: .infinity, alignment: .leading)
                }
                entry("") {
                    HStack {
                        Text(L("Аутентификация")).font(.headline)
                        Image(systemName: "info.circle").foregroundStyle(.secondary)
                            .help(L("Ключ API для qBittorrent 5.2+, стандартный вход по логину и паролю, Basic Auth для прокси или подключение без пароля."))
                    }.padding(.top, 6)
                }
                entry("") {
                    Picker(L("Аутентификация"), selection: $draft.mode) {
                        ForEach(LoginMode.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) }
                    }
                    .labelsHidden().buttonSizing(.flexible).frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: draft.mode) { draft.secret = ""; showSecret = false }
                }
                if draft.needsUsername {
                    entry(L("Логин")) { TextField(L("Обязательно"), text: $draft.username).accessibilityLabel(L("Логин")) }
                }
                if draft.mode != .anonymous {
                    entry(draft.mode == .key ? L("Ключ API") : L("Пароль")) { secretField }
                }
                entry("") { Toggle(L("Входить автоматически"), isOn: $draft.autoConnect) }
            }
            .textFieldStyle(.roundedBorder)
    }

    private func entry<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        GridRow {
            Text(label).gridColumnAlignment(.trailing)
            content()
        }
    }

    private var secretField: some View {
        let prompt = draft.hasSavedSecret ? L("Сохранён в связке ключей") : L("Обязательно")
        return HStack(spacing: 6) {
            Group {
                if showSecret { TextField(prompt, text: $draft.secret) }
                else { SecureField(prompt, text: $draft.secret) }
            }.accessibilityLabel(draft.mode == .key ? L("Ключ API") : L("Пароль"))
            Button(showSecret ? L("Скрыть") : L("Показать"), systemImage: showSecret ? "eye.slash" : "eye") {
                showSecret.toggle()
            }
            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).disabled(draft.secret.isEmpty)
        }
    }

    private func submit(testOnly: Bool) {
        guard task == nil else { return }
        verified = nil
        failure = nil
        task = Task {
            defer { task = nil }
            do {
                let info = try await store.connect(draft.connection(), testOnly: testOnly)
                if testOnly { verified = "qBittorrent \(info.app) · API \(info.api)" }
            } catch {
                if !Task.isCancelled { failure = Store.describe(error) }
            }
        }
    }
}

private struct ConnectButton: View {
    let busy: Bool
    let connect: () -> Void
    let test: () -> Void
    let save: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 0) {
            Button(action: connect) {
                Text(busy ? L("Проверка…") : L("Подключиться"))
                    .frame(width: 120, height: 28).contentShape(Rectangle())
            }
            .keyboardShortcut(.defaultAction)
            Rectangle().fill(.primary.opacity(0.35)).frame(width: 1, height: 15)
            Menu {
                Button(L("Проверить подключение"), action: test)
                Button(L("Сохранить без подключения"), action: save)
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                    .padding(.trailing, 3).frame(width: 31, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button).menuIndicator(.hidden)
            .accessibilityLabel(L("Варианты подключения"))
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Color.white : .secondary)
        .glassEffect(.regular.tint(enabled ? Color.accentColor : nil).interactive(), in: .capsule)
    }
}

private struct HeaderEditor: View {
    let draft: ServerDraft
    let save: ([HeaderDraft]) -> Void
    @State private var rows: [HeaderDraft]
    @Environment(\.dismiss) private var dismiss

    init(draft: ServerDraft, save: @escaping ([HeaderDraft]) -> Void) {
        self.draft = draft
        self.save = save
        _rows = State(initialValue: draft.headers.isEmpty ? [HeaderDraft()] : draft.headers)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(L("HTTP-заголовки")).font(.title2.bold())
            Text(L("Заголовки отправляются с каждым запросом к этому серверу. Значения хранятся в связке ключей."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                ForEach($rows) { $field in
                    HStack {
                        TextField(L("Имя заголовка"), text: $field.name)
                        SecureField(draft.hasSavedHeader(field.name) ? L("Сохранено") : L("Значение"), text: $field.value)
                        Button(L("Убрать"), systemImage: "minus.circle") { rows.removeAll { $0.id == field.id } }
                            .buttonStyle(.plain).labelStyle(.iconOnly)
                    }.padding(.horizontal, 3)
                }.padding(.vertical, 4)
            }.frame(height: 142).textFieldStyle(.roundedBorder)
            HStack {
                Button(L("Добавить"), systemImage: "plus") { rows.append(HeaderDraft()) }
                Spacer()
                Button(L("Отмена")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Готово")) {
                    save(rows.filter { !$0.name.isEmpty || !$0.value.isEmpty })
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.frame(width: 400).padding(20)
    }
}
