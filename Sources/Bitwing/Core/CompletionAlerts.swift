import Foundation
import UserNotifications
import TorrentKit

@MainActor
final class CompletionAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = CompletionAlerts()
    static let enabledKey = "notifyOnCompletion"
    static let soundKey = "completionSound"
    static let namesKey = "completionNames"

    private(set) var center: UNUserNotificationCenter?

    private override init() {
        super.init()
        // The command-line SwiftPM binary has no app identity for the notification service.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        center = .current()
        center?.delegate = self
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                             willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.content.sound == nil ? [.banner, .list] : [.banner, .list, .sound]
    }

    nonisolated static func request(name: String, server: String, sound: Bool, names: Bool) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = L("Загрузка завершена")
        content.body = names ? name : L("Файлы готовы")
        if names { content.subtitle = server }
        if sound { content.sound = .default }
        return UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
    }

    func post(_ items: [Transfer], server: String) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Self.enabledKey), let center else { return }
        let sound = defaults.object(forKey: Self.soundKey) as? Bool ?? true
        let names = defaults.object(forKey: Self.namesKey) as? Bool ?? true
        for item in items {
            let notification = Self.request(name: item.name, server: server, sound: sound, names: names)
            center.add(notification) { error in
                if error != nil { NSLog("Bitwing: Could not schedule a completion notification.") }
            }
        }
    }
}
