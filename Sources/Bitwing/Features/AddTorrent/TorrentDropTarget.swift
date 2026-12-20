import AppKit
import SwiftUI
import TorrentKit

enum TorrentDrop {
    static func supported(_ url: URL) -> Bool {
        url.isFileURL ? url.pathExtension.lowercased() == "torrent" : url.scheme?.lowercased() == "magnet"
    }

    static func urls(from pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        return urls.filter(supported)
    }
}

struct PendingImports: View {
    let store: Store

    var body: some View {
        HStack(spacing: 8) {
            Label(L("Ожидают добавления — %@", store.pendingImports.count), systemImage: "tray.and.arrow.down")
                .foregroundStyle(.secondary)
            Button(L("Очистить очередь добавления"), systemImage: "xmark.circle.fill") {
                store.cancelPendingImports()
            }
            .labelStyle(.iconOnly).buttonStyle(.plain)
            .help(L("Очистить очередь добавления"))
        }.font(.callout)
    }
}

private struct TorrentDropTarget: ViewModifier {
    let store: Store
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                hovering = false
                store.enqueue(urls.filter(TorrentDrop.supported))
            }
            .onDropSessionUpdated { session in
                switch session.phase {
                case .entering, .active: hovering = true
                default: hovering = false
                }
            }
            .overlay {
                if hovering {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(.tint.opacity(0.10))
                        .strokeBorder(.tint, style: StrokeStyle(lineWidth: 2, dash: [8, 4]))
                        .padding(9)
                        .overlay {
                            Label(L("Отпустите, чтобы добавить раздачу"), systemImage: "arrow.down.doc")
                                .font(.headline).padding(.horizontal, 22).padding(.vertical, 14)
                                .glassEffect(.regular, in: .capsule)
                        }
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func torrentDropTarget(_ store: Store) -> some View {
        modifier(TorrentDropTarget(store: store))
    }
}
