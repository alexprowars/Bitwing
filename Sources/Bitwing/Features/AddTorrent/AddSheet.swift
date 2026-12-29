import AppKit
import SwiftUI
import UniformTypeIdentifiers
import TorrentKit

struct AddSheet: View {
    let store: Store
    @State private var server: Connection
    @State private var client: API?
    @State private var snapshot: ServerPreferences?
    @State private var categories = [String:TorrentCategory]()
    @State private var tags = [String]()
    @State private var showLimits = false
    @State private var connecting = true
    @State private var submitting = false
    @State private var connectionID = UUID()
    @State private var space: Int64?
    @State private var spaceWarning: String?
    @State private var checkingSpace = false
    @State private var link = ""
    @FocusState private var enteringLink: Bool
    @State private var options = DownloadOptions()
    @State private var loadingDefaults = true
    @State private var defaultsUnavailable = false
    @State private var editedStart = false
    @State private var editedQueue = false
    @State private var source: Source?
    @State private var draft: TorrentDraft?
    @State private var previousDraft: TorrentDraft?
    @State private var filter = ""
    @State private var loading = false
    @State private var withoutPreview = false
    @State private var error: String?
    @State private var requestID = UUID()
    @State private var requestedURL: URL?
    @State private var incoming: URL?
    @State private var batch = TorrentBatch()
    @State private var duplicates: DuplicateIndex?
    @State private var media: MediaFlow?
    private var offerMedia: Bool { store.metadata.enabled && (batch.active || draft != nil) }

    private var mediaInputs: [MediaInput] {
        if batch.active {
            return batch.entries.compactMap { entry in
                guard entry.selected, let draft = entry.draft else { return nil }
                return MediaInput(id: entry.id, name: draft.name, files: draft.files)
            }
        }
        guard let draft else { return [] }
        return [MediaInput(id: requestID, name: draft.name, files: draft.files)]
    }
    private var selectedBytes: Int64? { batch.active ? batch.bytes : draft?.selectedBytes }
    private var duplicateRequest: UUID? {
        guard client != nil, source != nil || (batch.active && batch.authorized) else { return nil }
        return connectionID
    }

    private var torrentIDs: Set<String> {
        (draft?.torrentIDs ?? []).union(source?.torrentIDs ?? [])
    }

    private var ready: Bool {
        guard client != nil, duplicates != nil, !loadingDefaults, !loading, options.validationError == nil else { return false }
        if batch.active { return batch.canSubmit }
        return source != nil && (withoutPreview || (draft?.selectedCount ?? 0) > 0)
    }

    init(store: Store, server: Connection) {
        self.store = store
        _server = State(initialValue: server)
        if let input = store.searchImport, input.server == server {
            _source = State(initialValue: input.source)
            _loading = State(initialValue: true)
        }
    }

    // A plugin or RSS URL may contain a private token for this server.
    private var boundToSourceServer: Bool {
        if case .plugin = source { return true }
        if store.searchImport != nil && store.tool == .rss { return true }
        return false
    }

    private struct DiskRequest: Hashable {
        let connection: UUID
        let path: String
        let temporary: String
        let mode: TemporaryPath
        let ready: Bool
    }

    private var disk: DiskRequest {
        var path = options.path.trimmingCharacters(in: .whitespaces)
        var folder = options.temporaryPath.trimmingCharacters(in: .whitespaces)
        var mode = options.temporary
        let auto = options.management == .automatic ||
            (options.management == .standard && path.isEmpty && mode == .standard && snapshot?.autoManagement == true)
        if auto || (!options.category.isEmpty && path.isEmpty) {
            let category = categories[options.category]
            path = options.category.isEmpty ? "" : category?.path ?? ""
            if !options.category.isEmpty && path.isEmpty { path = options.category }
            if auto || mode == .standard {
                mode = category?.temporary ?? .standard
                folder = category?.temporaryPath ?? ""
            }
        }
        if !path.isEmpty && !path.hasPrefix("/") && !path.contains(":/") && !path.contains(":\\"),
           let root = snapshot?.defaultDirectory, !root.isEmpty {
            path = (root as NSString).appendingPathComponent(path)
        }
        return DiskRequest(connection: connectionID,path: path,temporary: folder,mode: mode,ready: client != nil && !loadingDefaults)
    }

    var body: some View {
        VStack(spacing: 17) {
            HStack {
                SheetHeader(title: batch.active ? L("Добавление раздач") : L("Новая раздача"), icon: "arrow.down.circle")
                Spacer()
                if !store.pendingImports.isEmpty { PendingImports(store: store) }
                Picker(L("Сервер"), selection: Binding(get: { server.id }, set: selectServer)) {
                    ForEach(store.servers.profiles) { profile in
                        Text(store.servers.displayName(profile)).tag(profile.id)
                    }
                }.frame(maxWidth: 305)
                    .disabled(boundToSourceServer || batch.attempted)
                    .help(boundToSourceServer ? L("Эта ссылка привязана к серверу источника.") : server.location)
            }
            Divider()
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 12) {
                    Picker(L("Параметры загрузки"), selection: $showLimits) {
                        Text(L("Параметры")).tag(false)
                        Text(L("Ограничения")).tag(true)
                    }.labelsHidden().pickerStyle(.segmented).padding(.trailing, 12)
                    ScrollView {
                        Group {
                            if showLimits { AddLimits(options: $options) }
                            else { preferences }
                        }.padding(.trailing, 12).padding(.vertical, 4)
                    }.id(showLimits)
                }.frame(width: 340)
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    if duplicateRequest != nil { duplicateNotice }
                    filePane.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(height: min(558, max(320, (NSScreen.main?.visibleFrame.height ?? 800) - 260)))
            Divider()
            HStack(spacing: 10) {
                if store.mediaProgress.total > 0 {
                    Text(L("Проверка и переименование файлов…")).foregroundStyle(.secondary)
                    ProgressView(value: Double(store.mediaProgress.count), total: Double(store.mediaProgress.total))
                        .frame(maxWidth: 140)
                    Text("\(store.mediaProgress.count) / \(store.mediaProgress.total)").monospacedDigit()
                } else if let message = options.validationError ?? error {
                    ErrorText(message: message)
                } else if batch.active && batch.reviewID == nil {
                    if let bytes = batch.bytes {
                        HStack(spacing: 8) {
                            if batch.attempted { Text(L("Добавлено — %@", batch.accepted)) }
                            Text(L("Выбрано %@ из %@  ·  %@", batch.count, batch.entries.count, Display.bytes(bytes)))
                        }.font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    } else { ErrorText(message: L("Слишком большой общий размер. Снимите часть отметок.")) }
                } else if let draft = batch.reviewDraft ?? self.draft {
                    Text(L("Выбрано %@ из %@  ·  %@", draft.selectedCount, draft.files.count, Display.bytes(draft.selectedBytes)))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 8)
                if !connecting, client == nil {
                    Button(L("Повторить")) { prepareConnection() }
                }
                if store.working || submitting { ProgressView().controlSize(.small) }
                if batch.reviewID != nil {
                    Button(L("Готово")) { batch.reviewID = nil; filter = "" }
                        .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                } else {
                    Button(batch.attempted ? L("Закрыть") : L("Отмена")) { store.sheet = nil }
                        .keyboardShortcut(.cancelAction).buttonStyle(.glass)
                    Button(offerMedia ? L("Далее · TMDB") : (batch.active ? L("Добавить (%@)", batch.count) : L("Добавить"))) { submit() }
                        .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                        .disabled(!ready)
                }
            }.controlSize(.large)
        }
        .padding(22).frame(width: min(1080, max(885, (NSScreen.main?.visibleFrame.width ?? 1200) - 70)))
        .disabled(store.working || submitting).interactiveDismissDisabled(store.working || submitting)
        .sheet(item: $media) { flow in
            MediaWizard(model: flow, adding: true, cancel: { media = nil }) { plans in
                media = nil
                guard flow.inputs.map(\.id) == mediaInputs.map(\.id),
                      flow.inputs.map(\.files) == mediaInputs.map(\.files) else {
                    error = MediaError.stale.localizedDescription
                    return
                }
                submit(confirmed: true, plans: plans)
            }
        }
        .alert(L("Проверка параметров"), isPresented: Binding(
            get: { spaceWarning != nil }, set: { if !$0 { spaceWarning = nil } }
        )) {
            Button(L("Отмена"), role: .cancel) {}
            Button(L("Всё равно добавить")) { submit(confirmed: true) }
        } message: { Text(spaceWarning ?? "") }
        .textFieldStyle(.roundedBorder)
        .torrentDropTarget(store)
        .task(id: store.pendingImports) {
            guard media == nil, !store.pendingImports.isEmpty, source == nil, incoming == nil, !loading,
                  link.isEmpty, error == nil, !batch.attempted else { return }
            // Finder can deliver one onOpenURL per selected document in a burst.
            if store.pendingImports.first?.isFileURL == true {
                do { try await Task.sleep(for: .milliseconds(230)) } catch { return }
            }
            guard !Task.isCancelled, source == nil, incoming == nil, !loading, link.isEmpty,
                  error == nil, !submitting, !batch.attempted else { return }
            let files = store.takeFileBatch()
            if !files.isEmpty {
                batch.append(files, authorized: batch.authorized || store.servers.profiles.count == 1)
            } else if batch.active {
                if store.pendingImports.first?.isFileURL == true, let file = store.takeImport() {
                    batch.append([file], authorized: batch.authorized)
                }
            } else if let url = store.takeImport() {
                if store.servers.profiles.count > 1 { incoming = url }
                else { open(url) }
            }
        }
        .task(id: client == nil ? nil : batch.revision) {
            if let client, batch.active { await batch.prepare(using: client) }
        }
        .task(id: connectionID) { [connectionID] in await connect(connectionID) }
        .task(id: duplicateRequest) { [duplicateRequest] in
            duplicates = nil
            guard let duplicateRequest, let client else { return }
            let result = await DuplicateIndex.load(store: store, target: server, client: client)
            guard !Task.isCancelled, self.duplicateRequest == duplicateRequest else { return }
            duplicates = result
        }
        .task(id: requestID) { [requestID] in await loadPreview(requestID) }
        .task(id: disk) { [disk] in
            guard let client, !loadingDefaults else { return }
            checkingSpace = true
            guard (try? await Task.sleep(for: .milliseconds(350))) != nil else { return }
            let bytes = await client.availableSpace(path: disk.path, preferences: snapshot, temporary: disk.mode, folder: disk.temporary)
            guard !Task.isCancelled else { return }
            space = bytes
            checkingSpace = false
        }
    }

    private func selectServer(_ id: UUID) {
        guard !boundToSourceServer, !batch.attempted, id != server.id, let next = store.servers.profiles.first(where: { $0.id == id }) else { return }
        batch.switchServer()
        server = next
        options = DownloadOptions()
        showLimits = false
        editedStart = false
        editedQueue = false
        prepareConnection()
    }

    private func prepareConnection() {
        client = nil
        duplicates = nil
        snapshot = nil
        categories = [:]
        tags = []
        space = nil
        checkingSpace = false
        connecting = true
        defaultsUnavailable = false
        loadingDefaults = true
        if let draft { previousDraft = draft }
        draft = nil
        loading = source != nil || requestedURL != nil
        withoutPreview = false
        error = nil
        connectionID = UUID()
        requestID = UUID()
    }

    private func connect(_ id: UUID) async {
        let existing = store.sources.first { $0.connection == server && $0.online }?.api
        let api = existing ?? store.access.api(server)
        do {
            if existing == nil { _ = try await api.version() }
            async let groups = try? api.categories()
            async let labels = try? api.tags()
            let prefs = try? await api.preferences()
            let lists = await (groups,labels)
            guard !Task.isCancelled, id == connectionID else { return }
            categories = lists.0 ?? [:]
            tags = lists.1?.sorted() ?? []
            snapshot = prefs
            defaultsUnavailable = prefs == nil
            let defaults = prefs?.downloadDefaults ?? DownloadOptions()
            if !editedStart { options.start = defaults.start }
            if !editedQueue { options.queueTop = defaults.queueTop }
            client = api
            requestID = UUID()
        } catch {
            guard !Task.isCancelled, id == connectionID else { return }
            self.error = Store.describe(error)
        }
        connecting = false
        loadingDefaults = false
    }

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(server.isLocal ? L("Папка на этом Mac") : L("Папка на сервере"), systemImage: "folder").font(.headline)
            Picker(L("Управление"), selection: $options.management) {
                Text(L("По настройкам сервера")).tag(ManagementMode.standard)
                Text(L("Ручное")).tag(ManagementMode.manual)
                Text(L("Автоматическое")).tag(ManagementMode.automatic)
            }
            if options.management != .automatic {
                FolderField(api: client,path:$options.path,initial:snapshot?.defaultDirectory ?? "")
                TemporaryFolderFields(api:client,mode:$options.temporary,path:$options.temporaryPath,initial:snapshot?.defaultDirectory ?? "")
            } else {
                Text(disk.path.isEmpty ? snapshot?.defaultDirectory ?? "" : disk.path)
                    .foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
            }
            if checkingSpace || loadingDefaults {
                Text(L("Проверяю свободное место…")).font(.callout).foregroundStyle(.secondary)
            } else if let space {
                let low = space < (selectedBytes ?? 0)
                Label(L("Свободно %@", Display.bytes(space)), systemImage: low ? "exclamationmark.triangle" : "internaldrive")
                    .font(.callout).foregroundStyle(low ? Color.orange : .secondary)
            } else {
                Text(L("Свободное место неизвестно")).font(.callout).foregroundStyle(.secondary)
            }
            Divider().padding(.vertical, 4)
            Label(L("Параметры загрузки"), systemImage: "slider.horizontal.3").font(.headline)
            if loadingDefaults {
                Text(L("Проверяю параметры добавления…")).font(.caption).foregroundStyle(.secondary)
            } else if defaultsUnavailable {
                Text(L("Сервер не вернул параметры добавления. Проверьте выбор ниже."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !batch.active { TextField(L("Новое имя (необязательно)"), text:$options.rename) }
            ClassificationFields(categories:categories.keys.sorted(), tags:tags, category:$options.category, tagText:$options.tags)
            Toggle(L("Запустить торрент"), isOn: Binding(
                get: { options.start }, set: { editedStart = true; options.start = $0 }
            ))
            Toggle(L("Добавить в начало очереди"), isOn: Binding(
                get: { options.queueTop }, set: { editedQueue = true; options.queueTop = $0 }
            ))
                .help(L("Действует, если на сервере включена очередь торрентов."))
            Toggle(DownloadMode.sequential.title, isOn: $options.sequential)
            Toggle(DownloadMode.firstLast.title, isOn: $options.firstLast)
            ExtraDownloadOptions(options: $options)
        }.toggleStyle(.checkbox)
    }

    @ViewBuilder private var duplicateNotice: some View {
        if let duplicates {
            if !batch.active || batch.reviewID != nil {
                if let warning = duplicates.warning(batch.reviewDraft?.torrentIDs ?? torrentIDs) {
                    Label(warning, systemImage: "doc.on.doc.fill")
                        .font(.callout).foregroundStyle(.orange).lineLimit(2).help(warning)
                }
            } else if batch.waiting == 0 {
                let selected = batch.duplicateSelections(in: duplicates)
                if !selected.isEmpty {
                    HStack {
                        Label(L("Выбрано дубликатов — %@", selected.count), systemImage: "doc.on.doc.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button(L("Снять отметки с дубликатов")) {
                            batch.deselect(Set(selected))
                        }
                    }.font(.callout)
                }
            }
            if !duplicates.unchecked.isEmpty {
                let message = L("Не проверены подключения — %@", duplicates.unchecked.joined(separator: ", "))
                Label(message, systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).help(message)
            }
        } else {
            HStack {
                ProgressView().controlSize(.small)
                Text(L("Проверяю дубликаты…")).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var filePane: some View {
        if client == nil {
            if connecting { ProgressView(L("Подключение к серверу…")) }
            else { ContentUnavailableView(L("Нет подключения"), systemImage: "wifi.slash") }
        } else if let incoming {
            VStack(spacing: 14) {
                Image(systemName: incoming.isFileURL ? "doc" : "link").font(.largeTitle).foregroundStyle(.tint)
                Text(incoming.isFileURL ? incoming.lastPathComponent : L("Magnet-ссылка")).font(.headline)
                    .lineLimit(2).truncationMode(.middle)
                Text(L("Список файлов запросит сервер «%@».", store.servers.displayName(server)))
                    .foregroundStyle(.secondary)
                Button(L("Получить файлы")) {
                    self.incoming = nil
                    open(incoming)
                }.controlSize(.large).buttonStyle(.glassProminent)
            }
        } else if batch.active && batch.reviewID == nil {
            BatchList(batch: batch, duplicates: duplicates, serverName: store.servers.displayName(server), choose: choose) { id in
                filter = ""
                batch.reviewID = id
            }
        } else if let draft = batch.reviewDraft ?? self.draft {
            let visible = filter.isEmpty ? draft.files : draft.files.filter { $0.name.localizedStandardContains(filter) }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(draft.name, systemImage: "doc").lineLimit(1).truncationMode(.middle)
                        .font(.headline).help(draft.name)
                    Spacer()
                    if !batch.active { Button(L("Сменить")) { resetSource() }.buttonStyle(.link) }
                }
                HStack {
                    Button(L("Выбрать все")) {
                        change(Set(visible.filter { $0.priority == 0 }.map(\.index)), .normal)
                    }.disabled(!visible.contains { $0.priority == 0 })
                    Button(L("Снять выбор")) {
                        change(Set(visible.map(\.index)), .skip)
                    }.disabled(!visible.contains { $0.priority != 0 })
                    Spacer()
                    TextField(L("Фильтр файлов"), text: $filter)
                        .frame(maxWidth: 200)
                    if !filter.isEmpty {
                        Button(L("Очистить"), systemImage: "xmark.circle.fill") { filter = "" }
                            .buttonStyle(.plain).labelStyle(.iconOnly)
                    }
                }
                ContentTable(files: visible, enabled: !store.working, preview: true, setPriority: change)
                    .overlay { if visible.isEmpty { Text(L("Нет совпадений")).foregroundStyle(.secondary) } }
                    .clipShape(.rect(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.quaternary) }
                if error != nil && !batch.active {
                    Button(L("Обновить список файлов")) { begin(source) }.buttonStyle(.link)
                }
            }
        } else if loading || withoutPreview || source != nil {
            VStack(spacing: 14) {
                if loading { ProgressView().controlSize(.regular) }
                else { Image(systemName: withoutPreview ? "link" : "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.secondary) }
                if withoutPreview {
                    Text(L("Будут загружены все файлы")).font(.headline)
                    if store.metadata.enabled {
                        Text(L("Когда появится список файлов, откройте мастер TMDB в меню раздачи."))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                } else if loading {
                    Text(L("Получение списка файлов…")).font(.headline)
                    if case .magnet = source {
                        Text(L("Ожидаем метаданные от пиров.")).foregroundStyle(.secondary)
                    }
                } else { Text(L("Список файлов недоступен")).font(.headline) }
                HStack {
                    Button(L("Сменить источник")) { resetSource() }
                    if !loading { Button(L("Повторить")) { begin(source) } }
                    if case .magnet = source, !withoutPreview, previousDraft == nil {
                        Button(L("Выбрать все без просмотра")) {
                            withoutPreview = true
                            error = nil
                            loading = false
                            requestID = UUID()
                        }
                    }
                }
            }
        } else {
            VStack(spacing: 14) {
                Image(systemName: "doc.badge.plus").font(.system(size: 38)).foregroundStyle(.tint)
                Button(L("Выбрать файлы .torrent…")) { choose() }.controlSize(.large)
                Text(L("или вставьте magnet-ссылку или URL файла .torrent")).foregroundStyle(.secondary)
                HStack {
                    TextField("magnet:?xt=…  /  https://…", text: $link)
                        .focused($enteringLink)
                        .onAppear { enteringLink = true }
                        .onChange(of: link) { error = nil }
                        .onSubmit { beginLink() }
                    Button(L("Получить файлы")) { beginLink() }
                        .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.frame(maxWidth: 450).controlSize(.large)
                Text(L("Можно перетащить файл .torrent прямо в окно Bitwing."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func change(_ indices: Set<Int>, _ priority: FilePriority) {
        if batch.active { batch.setPriority(priority, indices: indices) }
        else { draft?.setPriority(priority, indices: indices) }
    }

    private func beginLink() {
        do { begin(try Source.link(link)) }
        catch { self.error = L("Проверьте magnet-ссылку или URL файла .torrent.") }
    }

    private func resetSource() {
        options.rename = ""
        begin(nil)
        previousDraft = nil
        link = ""
    }

    private func begin(_ input: Source?) {
        requestedURL = nil
        source = input
        loading = input != nil
        withoutPreview = false
        if let draft { previousDraft = draft }
        draft = nil
        filter = ""
        error = nil
        requestID = UUID()
    }

    private func open(_ url: URL) {
        begin(nil)
        requestedURL = url
        loading = true
    }

    private func loadPreview(_ id: UUID) async {
        guard loading, id == requestID, let api = client else { return }
        do {
            if let url = requestedURL {
                let input = try await Source.open(url)
                guard !Task.isCancelled, id == requestID else { return }
                requestedURL = nil
                source = input
            }
            guard let source else { throw ClientError.invalidSource }
            for _ in 0..<45 {
                try Task.checkCancellation()
                let result = try await api.preview(source)
                guard !Task.isCancelled, id == requestID else { return }
                if var result {
                    if let previousDraft { result.restoreSelection(from: previousDraft) }
                    previousDraft = nil
                    draft = result
                    loading = false
                    return
                }
                try await Task.sleep(for: .seconds(2))
            }
            error = L("Не удалось дождаться метаданных от пиров. Повторите запрос позже.")
        } catch {
            guard !Task.isCancelled, id == requestID else { return }
            if error as? ClientError == .invalidSource { self.source = nil }
            self.error = Store.describe(error)
        }
        loading = false
    }

    private func choose() {
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        picker.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data]
        guard picker.runModal() == .OK, let first = picker.urls.first else { return }
        error = nil
        if picker.urls.count > 1 || batch.active {
            batch.append(picker.urls, authorized: !batch.active || batch.authorized)
        } else { open(first) }
    }

    private func submit(confirmed: Bool = false, plans: [UUID: MediaPlan]? = nil) {
        guard let client, ready, !submitting, batch.reviewID == nil else { return }
        submitting = true
        error = nil
        Task {
            defer { submitting = false }
            if !confirmed {
                var warnings = [String]()
                if let duplicates {
                    if batch.active {
                        let count = batch.duplicateSelections(in: duplicates).count
                        if count > 0 { warnings.append(L("Выбрано дубликатов — %@", count)) }
                    } else if let warning = duplicates.warning(torrentIDs) {
                        warnings.append(warning)
                    }
                }
                if options.limits.isDestructive {
                    warnings.append(L("При достижении лимита сервер выполнит удаление."))
                }
                let available = await client.availableSpace(path: disk.path, preferences: snapshot, temporary: disk.mode, folder: disk.temporary)
                space = available
                if let selectedBytes, let available {
                    if available < selectedBytes {
                        warnings.append(L("Для выбранных файлов нужно %@. На сервере «%@» свободно %@.",
                                          Display.bytes(selectedBytes), store.servers.displayName(server), Display.bytes(available)))
                    }
                } else {
                    warnings.append(L("Не удалось проверить размер файлов или свободное место на сервере «%@».", store.servers.displayName(server)))
                }
                if !warnings.isEmpty { spaceWarning = warnings.joined(separator: "\n"); return }
            }
            if plans == nil, offerMedia, let tmdb = store.metadata.client {
                media = MediaFlow(inputs: mediaInputs, client: tmdb, naming: store.metadata.naming)
                return
            }
            do {
                if batch.active {
                    var common = options
                    common.rename = ""
                    try await store.addBatch(batch, options: common, using: client, server: server, plans: plans ?? [:])
                } else if let source {
                    try await store.add(source, draft: draft, options: options, using: client, server: server, plan: plans?[requestID])
                }
            } catch { self.error = Store.describe(error) }
        }
    }
}
