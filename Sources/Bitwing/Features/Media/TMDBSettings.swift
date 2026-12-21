import AppKit
import SwiftUI
import TorrentKit

enum TMDBLanguage: String {
    case app
    case ru = "ru-RU"
    case en = "en-US"

    func code(for appLanguage: AppLanguage) -> String {
        self == .app ? appLanguage.metadataLanguage : rawValue
    }
}

@MainActor @Observable
final class MediaSettings {
    private var token: String?
    private(set) var error: String?
    private var loaded = false
    private static let movieFolderKey = "tmdbCreateMovieFolder"
    private static let languageKey = "tmdbMetadataLanguage"
    private static let seasonEpisodeIDsKey = "tmdbSeasonAndEpisodeIDs"
    private let defaults: UserDefaults
    var metadataLanguage: TMDBLanguage {
        didSet { defaults.set(metadataLanguage.rawValue, forKey: Self.languageKey) }
    }
    var createMovieFolder: Bool {
        didSet { defaults.set(createMovieFolder, forKey: Self.movieFolderKey) }
    }

    var includeSeasonAndEpisodeIDs: Bool {
        didSet { defaults.set(includeSeasonAndEpisodeIDs, forKey: Self.seasonEpisodeIDsKey) }
    }

    var naming: MediaNamingOptions {
        MediaNamingOptions(createMovieFolder: createMovieFolder, includeSeasonAndEpisodeIDs: includeSeasonAndEpisodeIDs)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        metadataLanguage = defaults.string(forKey: Self.languageKey).flatMap(TMDBLanguage.init(rawValue:)) ?? .app
        createMovieFolder = defaults.object(forKey: Self.movieFolderKey) as? Bool ?? true
        includeSeasonAndEpisodeIDs = defaults.bool(forKey: Self.seasonEpisodeIDsKey)
    }

    var enabled: Bool { token != nil }
    var client: TMDBClient? { token.map { client(for: $0) } }

    func client(for token: String) -> TMDBClient {
        TMDBClient(token: token, language: metadataLanguage.code(for: .current))
    }

    func load() {
        guard !loaded else { return }
        do {
            token = try Keychain.tmdbToken()
            loaded = true
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func save(_ value: String?) throws {
        try Keychain.setTMDBToken(value)
        token = value
        loaded = true
        error = nil
    }
}

struct TMDBSettings: View {
    let store: Store
    @State private var input = ""
    @State private var checking = false
    @State private var error: String?
    @State private var verified = false
    @State private var removing = false
    private var value: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        @Bindable var settings = store.metadata
        Section {
            SecureField(L("Токен доступа"), text: $input,
                        prompt: Text(settings.enabled ? L("Сохранён в Связке ключей") : "API Read Access Token"))
                .onChange(of: input) { if !input.isEmpty { error = nil; verified = false } }
            HStack {
                if checking { ProgressView().controlSize(.small) }
                if let message = error ?? settings.error {
                    ErrorText(message: message)
                } else if settings.enabled {
                    Label(verified ? L("Токен проверен") : L("Мастер включён"), systemImage: "checkmark.circle")
                        .foregroundStyle(.green)
                }
                Spacer()
                if settings.enabled {
                    Button(L("Удалить токен"), role: .destructive) { removing = true }
                }
                Button(value.isEmpty ? L("Проверить") : L("Проверить и сохранить")) {
                    let replacement = value
                    checking = true
                    Task {
                        defer { checking = false }
                        do {
                            let client = replacement.isEmpty ? settings.client : settings.client(for: replacement)
                            guard let client else { throw TMDBError.token }
                            try await client.verify()
                            if !replacement.isEmpty {
                                try settings.save(replacement)
                                input = ""
                            }
                            error = nil
                            verified = true
                        } catch { self.error = error.localizedDescription }
                    }
                }.disabled(value.isEmpty && !settings.enabled)
            }
            .confirmationDialog(L("Удалить токен TMDB?"), isPresented: $removing) {
                Button(L("Удалить токен"), role: .destructive) {
                    do { try settings.save(nil); input = ""; error = nil; verified = false }
                    catch { self.error = error.localizedDescription }
                }
            }
            Picker(L("Язык метаданных"), selection: $settings.metadataLanguage) {
                Text(L("Как в приложении")).tag(TMDBLanguage.app)
                Text(L("Русский")).tag(TMDBLanguage.ru)
                Text(L("Английский")).tag(TMDBLanguage.en)
            }
            Toggle(L("Создавать отдельную папку для фильма"), isOn: $settings.createMovieFolder)
            Toggle(L("Добавлять ID TMDB к сезонам и сериям"), isOn: $settings.includeSeasonAndEpisodeIDs)
                .help(L("Если в файле несколько серий, в имени останется диапазон без ID серии."))
        } header: {
            Label(L("Фильмы и сериалы") + " · TMDB", systemImage: "film")
        } footer: {
            VStack(alignment: .leading, spacing: 7) {
                Text(L("С токеном Bitwing предложит имена для Jellyfin перед добавлением. Для поиска в TMDB передаётся предполагаемое название. Токен хранится на этом Mac."))
                HStack {
                    Link(destination: URL(string: "https://www.themoviedb.org")!) {
                        if let url = Bundle.main.url(forResource: "TMDB", withExtension: "svg"),
                           let logo = NSImage(contentsOf: url) {
                            Image(nsImage: logo).resizable().scaledToFit().frame(width: 86).accessibilityLabel("TMDB")
                        } else { Text(verbatim: "TMDB") }
                    }
                    Text(verbatim: "This product uses the TMDB API but is not endorsed or certified by TMDB.")
                }
            }
        }
        .disabled(checking || store.working || store.sheet != nil)
        .onAppear { settings.load() }
    }
}
