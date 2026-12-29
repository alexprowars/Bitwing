import AppKit
import SwiftUI
import TorrentKit

enum VideoPlayer: String, CaseIterable {
    case automatic, iina = "com.colliderli.iina", vlc = "org.videolan.vlc", quickTime = "com.apple.QuickTimePlayerX"
    static let key = "videoPlayer"
    static let bufferKey = "playbackBufferMiB"

    var title: String {
        switch self {
        case .automatic: L("Автоматически")
        case .iina: "IINA"
        case .vlc: "VLC"
        case .quickTime: "QuickTime Player"
        }
    }

    @MainActor var application: URL? {
        guard self != .automatic else { return Self.installed.first?.application }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: rawValue)
    }

    @MainActor static var installed: [Self] {
        allCases.filter { $0 != .automatic && $0.application != nil }
    }

    static func playbackURL(_ stream: URL, bundleID: String?) -> URL {
        guard bundleID == Self.iina.rawValue else { return stream }
        var link = URLComponents()
        link.scheme = "iina"
        link.host = "open"
        link.queryItems = [URLQueryItem(name: "url", value: stream.absoluteString)]
        return link.url ?? stream
    }
}

struct PlaybackSettings: View {
    @AppStorage(VideoPlayer.key) private var player: VideoPlayer = .automatic
    @AppStorage(VideoPlayer.bufferKey) private var bufferMiB = 2

    var body: some View {
        Section {
            Picker(L("Плеер по умолчанию"), selection: $player) {
                ForEach(VideoPlayer.allCases, id: \.self) { item in
                    Text(item.title).tag(item).disabled(item.application == nil)
                }
            }
            Picker(L("Размер буфера"), selection: $bufferMiB) {
                ForEach([1, 2, 4, 8], id: \.self) { size in
                    Text("\(size) " + L("МиБ")).tag(size)
                }
            }
        } header: {
            Label(L("Воспроизведение"), systemImage: "play.rectangle")
        } footer: {
            Text(L("Для просмотра с сервера оставьте Bitwing открытым. Автоматический выбор плеера — IINA, VLC, затем QuickTime Player. Для MKV рекомендуем IINA или VLC."))
        }
    }
}

@MainActor @Observable
final class PlaybackManager {
    private(set) var stream: StreamingProxy?
    private(set) var starting = false
    @ObservationIgnored private var task: Task<Void, Never>?

    func stop() {
        task?.cancel()
        task = nil
        stream?.stop()
        stream = nil
        starting = false
    }

    func play(_ file: ContentFile, hash: String, store: Store, application: URL?) {
        guard let api = store.api, !api.isLocal, store.canManage, store.selection == [hash] else { return }
        let preference = VideoPlayer(rawValue: UserDefaults.standard.string(forKey: VideoPlayer.key) ?? "") ?? .automatic
        guard let app = application ?? preference.application else {
            store.commandError = L("Плеер недоступен. Выберите другой в меню «Открыть в…».")
            return
        }
        let proxy: StreamingProxy
        let buffer = UserDefaults.standard.object(forKey: VideoPlayer.bufferKey) as? Int ?? 2
        do { proxy = try StreamingProxy(api: api, hash: hash, file: file, bufferMiB: buffer) }
        catch { store.commandError = Store.describe(error); return }
        stop()
        stream = proxy
        starting = true
        proxy.onError = { [weak self, weak store] error in
            self?.stop()
            store?.commandError = Store.describe(error)
        }
        task = Task { [weak self, weak store] in
            do {
                let url = try await proxy.start()
                try Task.checkCancellation()
                let link = VideoPlayer.playbackURL(url, bundleID: Bundle(url: app)?.bundleIdentifier)
                let player = try await NSWorkspace.shared.open([link], withApplicationAt: app, configuration: .init())
                try Task.checkCancellation()
                self?.starting = false
                while !player.isTerminated && proxy.lastUse.duration(to: .now) < .seconds(1800) {
                    try await Task.sleep(for: .seconds(10))
                }
                self?.stop()
            } catch {
                guard !Task.isCancelled else { return }
                self?.stop()
                store?.commandError = Store.describe(error)
            }
        }
    }

    deinit { task?.cancel() }
}
