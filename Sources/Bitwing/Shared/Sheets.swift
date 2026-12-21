import AppKit
import SwiftUI
import TorrentKit

/// Capture the value shown for confirmation together with the presentation event.
struct SheetValue<Value>: Identifiable {
    let id = UUID()
    let value: Value
}

struct SheetHeader: View {
    let title: String
    let icon: String
    var destructive = false

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(destructive ? Color.red : Color.accentColor)
                .frame(width: 38, height: 38)
                .background((destructive ? Color.red : Color.accentColor).opacity(0.11), in: .rect(cornerRadius: 10))
            Text(title).font(.title2).bold()
        }
    }
}

struct ErrorText: View {
    let message: String
    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.callout).foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct RemoveSheet: View {
    let store: Store
    @State private var removeFiles = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            SheetHeader(title: L("Удалить из qBittorrent?"), icon: "trash", destructive: true)
            Text(L("Сервер %@   ·   Выбрано %@", store.serverName, store.removal.count))
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(store.removal) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).lineLimit(2).fontWeight(.medium)
                            Text(item.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: min(185, CGFloat(store.removal.count) * 56))
            let local = store.connection?.isLocal == true
            Toggle(local ? L("Также удалить файлы с этого Mac") : L("Также удалить файлы с сервера"), isOn: $removeFiles)
            Text(removeFiles ? L("Файлы могут быть удалены без возможности восстановления.") :
                    local ? L("Все загруженные файлы останутся на этом Mac.") : L("Все загруженные файлы останутся на сервере."))
                .foregroundStyle(removeFiles ? Color.red : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("Отмена")) { store.sheet = nil }.keyboardShortcut(.cancelAction)
                Button(removeFiles ? L("Удалить вместе с файлами") : L("Удалить раздачи"), role: .destructive) {
                    store.remove(files: removeFiles)
                }
                .disabled(!store.online)
            }
        }
        .frame(width: 450, alignment: .leading).padding(24)
    }
}
