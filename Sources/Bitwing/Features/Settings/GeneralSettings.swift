import AppKit
import SwiftUI
import UserNotifications
import TorrentKit

enum GeneralSection: CaseIterable {
    case interface, handlers, notifications, media, playback

    private var labels: [String] {
        switch self {
        case .interface: ["Интерфейс", "Язык интерфейса", "Оформление", "Светлое", "Тёмное", "Русский", "Английский", "English",
            "Значок в строке меню", "Показывать скорость в строке меню", "Количество загрузок в Dock", "Запускать при входе в систему"]
            + Self.updateLabels
        case .media: ["TMDB", "The Movie Database", "Jellyfin", "Фильмы и сериалы", "Токен доступа",
                      "Язык метаданных", "Как в приложении", "Русский", "Английский", "English",
                      "Создавать отдельную папку для фильма", "Добавлять ID TMDB к сезонам и сериям", "ID эпизода"]
        case .handlers: ["Приложение по умолчанию", "Файлы .torrent", "Magnet-ссылки", "Открывать в Bitwing"]
        case .playback: ["Воспроизведение", "Плеер по умолчанию", "Размер буфера", "IINA", "VLC", "QuickTime Player", "MKV"]
        case .notifications: ["Уведомления", "Уведомлять о завершении загрузки", "Воспроизводить звук",
                              "Показывать название раздачи и сервер", "Проверить уведомления"]
        }
    }

    #if BITWING_UPDATES
    private static let updateLabels = ["Проверять обновления Bitwing автоматически", "Проверить обновления…"]
    #else
    private static let updateLabels: [String] = []
    #endif

    static func matching(_ query: String) -> Set<Self> {
        if query.isEmpty || PreferenceField.matches("Основные", query: query) ||
            "Bitwing".localizedStandardContains(query) { return Set(allCases) }
        return Set(allCases.filter { section in
            section.labels.contains { PreferenceField.matches($0, query: query) }
        })
    }
}

struct GeneralSettings: View {
    let store: Store
    let sections: Set<GeneralSection>
    @AppStorage(AppLanguage.key) private var language: AppLanguage = .system
    @AppStorage("appearance") private var appearance: Appearance = .system
    @AppStorage(CompletionAlerts.enabledKey) private var enabled = false
    @AppStorage(CompletionAlerts.soundKey) private var sound = true
    @AppStorage(CompletionAlerts.namesKey) private var showNames = true
    @State private var denied = false
    @State private var requesting = false
    @State private var failed = false
    @State private var testFailed = false

    var body: some View {
        if sections.contains(.interface) {
            Section {
                Picker(L("Язык интерфейса"), selection: $language) {
                    Text(L("Как в системе")).tag(AppLanguage.system)
                    Text(verbatim: "Русский").tag(AppLanguage.ru)
                    Text(verbatim: "English").tag(AppLanguage.en)
                }
                .disabled(store.sheet != nil)
                Picker(L("Оформление"), selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) }
                }
                SystemOptions(store: store)
                #if BITWING_UPDATES
                UpdateSettings()
                #endif
            } header: {
                Label(L("Интерфейс"), systemImage: "macwindow")
            } footer: {
                if store.sheet != nil { Text(L("Закройте диалог в главном окне, чтобы сменить язык.")) }
            }
        }
        if sections.contains(.media) { TMDBSettings(store: store) }
        if sections.contains(.playback) { PlaybackSettings() }
        if sections.contains(.handlers) { DefaultHandlers() }
        if sections.contains(.notifications) {
            Section {
                Toggle(L("Уведомлять о завершении загрузки"), isOn: Binding(
                    get: { enabled }, set: setEnabled
                )).disabled(requesting || CompletionAlerts.shared.center == nil)
                Toggle(L("Воспроизводить звук"), isOn: $sound).disabled(!enabled)
                Toggle(L("Показывать название раздачи и сервер"), isOn: $showNames).disabled(!enabled)
                if enabled {
                    Button(L("Проверить уведомления")) {
                        Task {
                            let request = CompletionAlerts.request(name: L("Пробная раздача"), server: "Bitwing",
                                                                   sound: sound, names: showNames)
                            do {
                                try await CompletionAlerts.shared.center?.add(request)
                                testFailed = false
                            } catch { testFailed = true }
                        }
                    }
                } else if denied {
                    Button(L("Разрешить в Системных настройках…")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            } header: {
                Label(L("Уведомления"), systemImage: "bell")
            } footer: {
                if CompletionAlerts.shared.center == nil {
                    Text(L("Для уведомлений запустите Bitwing.app."))
                } else if testFailed && enabled {
                    Text(L("Не удалось отправить уведомление. Проверьте настройки macOS."))
                } else if failed {
                    Text(L("Не удалось запросить разрешение на уведомления."))
                } else if denied {
                    Text(L("В macOS отключены уведомления для Bitwing."))
                } else {
                    Text(L("Уведомления приходят для выбранного сервера, пока Bitwing запущен."))
                }
            }
            .task { await checkPermission() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await checkPermission() }
            }
        }
    }

    private func checkPermission() async {
        guard let center = CompletionAlerts.shared.center else { return }
        let status = await center.notificationSettings().authorizationStatus
        guard !requesting else { return }
        denied = status == .denied
        if denied || status == .notDetermined { enabled = false }
    }

    private func setEnabled(_ value: Bool) {
        guard value, let center = CompletionAlerts.shared.center else {
            enabled = false
            return
        }
        requesting = true
        failed = false
        testFailed = false
        Task {
            defer { requesting = false }
            do {
                let allowed = try await center.requestAuthorization(options: [.alert, .sound])
                denied = !allowed
                enabled = allowed
            } catch {
                failed = true
                enabled = false
            }
        }
    }
}
