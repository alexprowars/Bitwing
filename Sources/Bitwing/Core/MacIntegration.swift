import AppKit
import SwiftUI
import ServiceManagement
import TorrentKit

@MainActor
final class BitwingDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if BITWING_UPDATES
        _ = AppUpdates.shared
        #endif
        Store.shared.launch()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Store.shared.playback.stop()
        Task {
            await Store.shared.access.backend.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) { SystemActivity.update([]) }
}

struct SystemOptions: View {
    let store: Store
    @AppStorage("showMenuBar") private var showMenuBar = true
    @AppStorage("showMenuSpeeds") private var showMenuSpeeds = true
    @AppStorage(SystemActivity.dockKey) private var badge = true
    @State private var login = SMAppService.mainApp.status
    @State private var updating = false
    @State private var error: String?

    var body: some View {
        Toggle(L("Значок в строке меню"), isOn: $showMenuBar)
        Toggle(L("Показывать скорость в строке меню"), isOn: $showMenuSpeeds).disabled(!showMenuBar)
        Toggle(L("Количество загрузок в Dock"), isOn: $badge)
            .onChange(of: badge) { store.publishActivity() }
        Toggle(L("Запускать при входе в систему"), isOn: Binding(
            get: { login == .enabled || login == .requiresApproval }, set: setLogin
        )).disabled(updating).onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login = SMAppService.mainApp.status
        }
        if login == .requiresApproval {
            Button(L("Разрешить в настройках macOS…")) { SMAppService.openSystemSettingsLoginItems() }
        }
        if let error { ErrorText(message: error) }
    }

    private func setLogin(_ enabled: Bool) {
        guard !updating else { return }
        error = nil
        updating = true
        Task {
            defer { updating = false; login = SMAppService.mainApp.status }
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try await SMAppService.mainApp.unregister() }
            } catch { self.error = error.localizedDescription }
        }
    }
}
