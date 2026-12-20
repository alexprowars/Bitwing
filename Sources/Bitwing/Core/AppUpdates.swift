#if BITWING_UPDATES
import Sparkle
import SwiftUI
import TorrentKit

@MainActor
final class AppUpdates: ObservableObject {
    static let shared = AppUpdates()
    private let controller: SPUStandardUpdaterController
    @Published private(set) var canCheck = false
    @Published private(set) var automatic = false

    private init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
        )
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automatic)
    }

    func setAutomatic(_ enabled: Bool) { controller.updater.automaticallyChecksForUpdates = enabled }
    func check() { controller.checkForUpdates(nil) }
}

struct CheckForUpdatesButton: View {
    @ObservedObject private var updates = AppUpdates.shared

    var body: some View {
        Button(L("Проверить обновления…"), action: updates.check)
            .disabled(!updates.canCheck)
    }
}

struct UpdateSettings: View {
    @ObservedObject private var updates = AppUpdates.shared

    var body: some View {
        Toggle(L("Проверять обновления Bitwing автоматически"), isOn: Binding(
            get: { updates.automatic }, set: updates.setAutomatic
        ))
        CheckForUpdatesButton()
    }
}
#endif
