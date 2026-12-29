import SwiftUI
import TorrentKit

extension DownloadMode {
    var title: String {
        switch self {
        case .sequential: L("Загружать последовательно")
        case .firstLast: L("Скачать сперва крайние части")
        }
    }
}

struct DownloadModeItem {
    let mode: DownloadMode
    let session: UUID
    let ids: Set<String>
    let values: Set<Bool>

    var state: NSControl.StateValue {
        if values.count > 1 { return .mixed }
        return values.contains(true) ? .on : .off
    }

    // A toggle must skip completed downloads and any flag already in the requested state.
    func targets(in library: Library, enabled: Bool) -> Set<String> {
        ids.filter { id in
            guard let transfer = library.items[id], !transfer.isComplete,
                  let current = mode.value(in: transfer) else { return false }
            return current != enabled
        }
    }
}

struct DownloadModeToggles: View {
    let store: Store

    var body: some View {
        ForEach(store.downloadModes, id: \.mode) { item in
            // One binding per distinct value gives SwiftUI a mixed state and a single change.
            let sources = item.values.map { value in
                Binding(get: { value }, set: { enabled in
                    if enabled != value { store.setDownloadMode(item, enabled: enabled) }
                })
            }
            Toggle(item.mode.title, sources: sources, isOn: \.self)
                .disabled(!store.canChangeDownloadModes)
        }
    }
}
