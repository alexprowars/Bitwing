import AppKit
import WidgetKit
import TorrentKit

@MainActor
enum SystemActivity {
    static let dockKey = "showDownloadBadge"
    static let widgetKind = "BitwingActivity"
    private static var previous: ActivitySnapshot?
    private static var reloadDate = Date.distantPast

    static func update(_ online: [Store]) {
        let libraries = online.map(\.library)
        let count = libraries.reduce(0) { $0 + $1.activeDownloads }
        let badge = UserDefaults.standard.object(forKey: dockKey) as? Bool ?? true
        NSApp?.dockTile.badgeLabel = badge && count > 0 ? String(count) : nil
        let now = Date()
        let current = ActivitySnapshot(date: now, servers: online.count, downloads: count,
            uploads: libraries.reduce(0) { $0 + $1.items.values.count { $0.status == .uploading } },
            down: libraries.reduce(0) { $0 + $1.downloadRate }, up: libraries.reduce(0) { $0 + $1.uploadRate },
            free: libraries.count == 1 ? libraries.first?.freeSpace : nil, language: AppLanguage.current.rawValue)
        let changed = previous?.servers != current.servers || previous?.downloads != count ||
            previous?.uploads != current.uploads || previous?.language != current.language
        guard changed || now.timeIntervalSince(previous?.date ?? .distantPast) >= 30 else { return }
        guard ActivitySnapshot.file != nil, (try? current.write()) != nil else { return }
        previous = current
        if changed || now.timeIntervalSince(reloadDate) >= 300 {
            reloadDate = now
            WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
        }
    }
}
