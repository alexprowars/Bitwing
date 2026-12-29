import SwiftUI
import TorrentKit

extension SettingsSession {
    var draftBinding: Binding<PreferenceDraft>? {
        editor.map { Bindable($0).draft }
    }
}

struct SettingsView: View {
    let store: Store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppLanguage.key) private var language: AppLanguage = .system
    @State private var session = SettingsSession()
    @State private var page = Self.general
    @State private var search = ""
    @State private var confirmation: Confirmation?
    @FocusState private var searching: Bool

    private enum Confirmation { case discard, reload, apply }
    private struct Availability: Equatable {
        let session: UUID
        let online: Bool
    }

    private static let general = "Основные"
    private static let plugins = "Поисковые плагины"
    private var pluginPage: Bool { query.isEmpty && page == Self.plugins }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var current: Bool { session.sessionID == store.sessionID }
    private var busy: Bool { session.loading || session.saving }
    private var pages: [PreferencePage] {
        guard current, let draft = session.draft else { return PreferencePage.all }
        return PreferencePage.all.filter { page in
            page.groups.contains { $0.fields.contains(where: draft.supports) }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 214)
            Divider()
            VStack(spacing: 0) {
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                if !pluginPage, current, session.draft != nil, page != Self.general || session.dirty || !query.isEmpty {
                    Divider()
                    footer
                }
            }
        }
        // Rebuild translated controls, keeping the page, search and server draft in this window.
        .id(language)
        .frame(width: 870, height: 565)
        .navigationTitle(L("Настройки Bitwing"))
        .windowDismissBehavior(session.saving ? .disabled : .automatic)
        .dismissalConfirmationDialog(L("Не сохранять настройки qBittorrent?"), shouldPresent: session.hasUnsavedChanges) {
            Button(L("Не сохранять"), role: .destructive) { session.close() }
            Button(L("Отмена"), role: .cancel) {}
        } message: { Text(L("Несохранённые изменения серверов будут потеряны. Настройки Bitwing уже сохранены на этом Mac.")) }
        .onExitCommand { if !session.saving { dismiss() } }
        .onDisappear {
            session.close()
            page = Self.general
            search = ""
        }
        .task(id: Availability(session: store.sessionID, online: store.online)) {
            if !current {
                confirmation = nil
                session.select(store.connection, session: store.sessionID)
                session.forgetRemovedProfiles(store.servers.profiles)
            }
            if store.online, session.draft == nil { await reload() }
        }
        .onChange(of: store.searches.settingsRequest, initial: true) { _, request in
            guard request != nil else { return }
            search = ""
            searching = false
            page = Self.plugins
            store.searches.settingsRequest = nil
        }
        .onChange(of: store.servers.profiles) { _, profiles in
            session.forgetRemovedProfiles(profiles)
        }
        .alert(confirmation == .apply ? L("Изменить настройки сервера?") : L("Отменить изменения?"),
               isPresented: Binding(get: { confirmation != nil },
                                    set: { if !$0 { confirmation = nil } }),
               presenting: confirmation) { action in
            Button(L("Отмена"), role: .cancel) {}
            switch action {
            case .apply: Button(L("Применить")) { Task { await session.save(to: store) } }
            case .reload: Button(L("Обновить"), role: .destructive) { Task { await reload() } }
            case .discard: Button(L("Отменить правки"), role: .destructive) { session.discard() }
            }
        } message: { action in
            if action == .apply {
                Text(confirmationMessage)
            } else {
                Text(L("Несохранённые изменения на сервере «%@» будут потеряны.", store.serverName))
            }
        }
    }

    private func reload() async {
        await session.load(from: store)
        if current, page != Self.general, page != Self.plugins, !pages.contains(where: { $0.id == page }) {
            page = pages.first?.id ?? Self.general
        }
    }

    private var confirmationMessage: String {
        var lines = [L("Сервер %@", store.serverName)]
        if session.draft?.changesAccess == true {
            lines.append(L("Изменения могут повлиять на защиту сервера или прервать подключение. Проверьте адрес и параметры прокси."))
        }
        if session.draft?.willDeleteContent == true {
            lines.append(L("При достижении лимита сервер удалит раздачу вместе с файлами. Это может затронуть уже добавленные раздачи."))
        } else if session.draft?.affectsFiles == true {
            lines.append(L("Проверьте пути и правила удаления. Новые настройки могут затронуть существующие раздачи и файлы на сервере."))
        }
        return lines.joined(separator: "\n\n")
    }

    private var sidebar: some View {
        let changes = session.draft?.changedKeys ?? []
        let issues = session.draft?.issues ?? [:]
        return VStack(spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("Поиск настроек"), text: $search)
                    .textFieldStyle(.plain).focused($searching)
                if !search.isEmpty {
                    Button(L("Очистить"), systemImage: "xmark.circle.fill") { search = "" }
                        .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(.quaternary.opacity(0.55), in: .capsule)
            .padding(.horizontal, 12).padding(.top, 14)
            .background {
                Button(L("Поиск настроек")) { searching = true }.keyboardShortcut("f").hidden()
            }
            List(selection: Binding<String?>(
                get: { query.isEmpty ? page : nil },
                set: { if let id = $0 { page = id; search = ""; searching = false } }
            )) {
                Label(L(Self.general), systemImage: "gearshape")
                    .frame(minHeight: 24).tag(Self.general)
                Section("qBittorrent") {
                    Label(L(Self.plugins), systemImage: "puzzlepiece.extension")
                        .frame(minHeight: 24).tag(Self.plugins)
                    ForEach(pages) { section in
                        let keys = section.groups.flatMap(\.fields).map(\.id)
                        HStack {
                            Label(sectionTitle(section), systemImage: section.icon)
                            Spacer()
                            if keys.contains(where: { issues[$0] != nil }) {
                                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                            } else if !changes.isDisjoint(with: keys) {
                                Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                            }
                        }
                        .frame(minHeight: 24).tag(section.id)
                    }
                }
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden)
            Divider()
            if pluginPage {
                Label(L("Изменения плагинов применяются сразу."), systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.bottom, 12)
            } else {
                serverInfo.padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 12)
            }
        }
        .background(.bar)
    }

    private func sectionTitle(_ section: PreferencePage) -> String {
        if section.title == "Загрузки" { return L("Раздел загрузок") }
        return L(section.title)
    }

    private var serverInfo: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Image(systemName: "server.rack").font(.title3).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.connection?.title ?? L("Нет подключения"))
                        .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 5) {
                        Circle().fill(store.online ? Color.green : Color.secondary).frame(width: 6, height: 6)
                        if let version = store.version, store.online {
                            Text(verbatim: "\(version.app) · API \(version.api)")
                        } else {
                            Text(store.refreshing ? L("Подключение…") : L("Нет связи"))
                        }
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }
            if session.hasOtherDrafts {
                Text(L("В других профилях есть несохранённые правки."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        let local = page == Self.general || !query.isEmpty ? GeneralSection.matching(query) : []
        let groups = current ? session.draft.map(visibleGroups) ?? [] : []
        let pluginMatch = !query.isEmpty && (PreferenceField.matches(Self.plugins, query: query) ||
            "plugins".localizedStandardContains(query))
        if pluginPage {
            PluginSettings(store: store, workspace: store.searches)
        } else if local.isEmpty && groups.isEmpty && !pluginMatch {
            if query.isEmpty || session.loading {
                unavailable
            } else {
                ContentUnavailableView.search(text: query)
            }
        } else {
            Form {
                if pluginMatch {
                    Button(L(Self.plugins), systemImage: "puzzlepiece.extension") { search = ""; page = Self.plugins }
                }
                if !local.isEmpty {
                    GeneralSettings(store: store, sections: local)
                }
                if current, let binding = session.draftBinding {
                    serverSections(groups, binding: binding)
                }
            }
            .formStyle(.grouped).toggleStyle(.switch)
            .id(query.isEmpty ? page : "search")
        }
    }

    @ViewBuilder private var unavailable: some View {
        if session.loading || (store.refreshing && !store.online) {
            ProgressView(L("Получение настроек…"))
        } else {
            ContentUnavailableView {
                Label(L("Настройки недоступны"), systemImage: "server.rack")
            } description: {
                Text(session.error ?? store.connectionError ?? L("Подключите сервер в главном окне Bitwing."))
            } actions: {
                if store.api != nil {
                    Button(L("Повторить")) {
                        if store.online { Task { await reload() } } else { store.refresh() }
                    }.buttonStyle(.glass)
                }
            }
        }
    }

    private func serverSections(_ groups: [VisibleGroup], binding: Binding<PreferenceDraft>) -> some View {
        let changes = binding.wrappedValue.changedKeys
        let issues = binding.wrappedValue.issues
        return ForEach(groups) { entry in
            Section {
                ForEach(entry.fields) { field in
                    ServerSettingRow(field: field, draft: binding, changed: changes.contains(field.id),
                                     issue: issues[field.id], api: store.api)
                }
            } header: {
                Text(entry.heading)
            } footer: {
                if let note = entry.group.note { Text(L(note)) }
            }
            .disabled(busy)
        }
    }

    private struct VisibleGroup: Identifiable {
        let group: PreferenceGroup
        let heading: String
        let fields: [PreferenceField]
        var id: String { heading }
    }

    private func visibleGroups(_ draft: PreferenceDraft) -> [VisibleGroup] {
        let term = query
        var results = [VisibleGroup]()
        for section in pages where !term.isEmpty || section.id == page {
            for group in section.groups {
                let fields = group.fields.filter(draft.supports)
                let heading = term.isEmpty ? L(group.title) : sectionTitle(section) + " · " + L(group.title)
                var visible = fields
                if !term.isEmpty, !PreferenceField.matches(section.title, query: term),
                   !PreferenceField.matches(group.title, query: term) {
                    var keys = Set<String>()
                    for field in fields where PreferenceField.matches(field.title, query: term)
                        || field.id.localizedStandardContains(term) {
                        keys.insert(field.id)
                        // Include switches that enable matched controls directly in search results.
                        var parent = field.requires
                        while let key = parent {
                            keys.insert(key)
                            parent = PreferenceField.byKey[key]?.requires
                        }
                    }
                    visible = fields.filter { keys.contains($0.id) }
                }
                if !visible.isEmpty { results.append(.init(group: group, heading: heading, fields: visible)) }
            }
        }
        return results
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button(L("Обновить"), systemImage: "arrow.clockwise") {
                if session.dirty { confirmation = .reload } else { Task { await reload() } }
            }
            .labelStyle(.iconOnly).buttonStyle(.glass)
            .help(L("Заново прочитать настройки сервера")).disabled(busy || !store.online)
            status
            Spacer(minLength: 4)
            if session.dirty {
                Button(L("Отменить правки")) { confirmation = .discard }
                    .buttonStyle(.glass).disabled(busy)
            }
            Button(L("Применить к серверу")) {
                if session.draft?.affectsFiles == true || session.draft?.changesAccess == true {
                    confirmation = .apply
                } else {
                    Task { await session.save(to: store) }
                }
            }
            .keyboardShortcut("s").buttonStyle(.glassProminent)
            .disabled(!session.canSave(to: store))
        }
        .controlSize(.large).padding(.horizontal, 18).frame(height: 66)
    }

    @ViewBuilder private var status: some View {
        if busy {
            ProgressView().controlSize(.small)
            Text(session.saving ? L("Сохранение…") : L("Получение настроек…")).foregroundStyle(.secondary)
        } else if let error = session.error {
            ErrorText(message: error).lineLimit(3).help(error)
        } else if !store.online {
            ErrorText(message: L("Нет подключения"))
        } else if let issue = session.draft?.issues.keys.sorted().first, let field = PreferenceField.byKey[issue] {
            Button(L("Проверьте поле «%@»", L(field.title))) { search = field.id }
                .buttonStyle(.link).foregroundStyle(.red)
        } else if session.dirty {
            Text(L("Изменено параметров — %@", session.draft?.changedKeys.count ?? 0))
                .monospacedDigit().foregroundStyle(.secondary)
        } else if session.applied {
            if session.sentPassword {
                Text(L("Изменения отправлены. Сохранённые пароли не проверяются."))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Label(L("Изменения применены"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        }
    }
}
