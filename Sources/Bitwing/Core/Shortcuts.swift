import AppIntents
import AppKit
import TorrentKit

@MainActor
private enum ShortcutsSession {
    static func ready() async throws -> Store {
        let store = Store.shared
        store.launch()
        for _ in 0..<50 {
            if !store.sources.contains(where: { $0.lastSync == nil && $0.refreshing }) { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        return store
    }
}

struct BitwingStatusIntent: AppIntent {
    static var title: LocalizedStringResource { "Получить статистику Bitwing" }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let store = try await ShortcutsSession.ready()
        let status = store.sources.map { source in
            let stats = source.library
            guard source.online else { return source.serverName + " · " + L("Нет связи") }
            return source.serverName + " · " + L("Активных загрузок — %@", stats.activeDownloads) +
                " · ↓ " + Display.rate(stats.downloadRate) + " · ↑ " + Display.rate(stats.uploadRate) +
                " · " + L("Свободно %@", Display.bytes(stats.freeSpace ?? -1))
        }
        return .result(value: status.joined(separator: "\n"))
    }
}

struct BitwingAddIntent: AppIntent {
    static var title: LocalizedStringResource { "Открыть magnet-ссылку в Bitwing" }
    static var supportedModes: IntentModes { .foreground }
    @Parameter(title: "Magnet-ссылка") var magnet: String

    @MainActor
    func perform() async throws -> some IntentResult {
        let value = try Source.validatedMagnet(magnet)
        guard let url = URL(string: value) else { throw ClientError.invalidSource }
        // Go through the same preview sheet as a file received from Finder, even with no open window.
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: Bundle.main.bundleURL, configuration: .init())
        return .result()
    }
}

struct BitwingCountIntent: AppIntent {
    static var title: LocalizedStringResource { "Количество активных загрузок Bitwing" }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        let store = try await ShortcutsSession.ready()
        guard store.sources.allSatisfy(\.online) else { throw URLError(.notConnectedToInternet) }
        return .result(value: store.sources.reduce(0) { $0 + $1.library.activeDownloads })
    }
}
