import SwiftUI
import TorrentKit

struct GroupTrackers: View {
    let api: API
    let server: String
    let hashes: Set<String>
    @State private var selection: SheetValue<Set<String>>?
    @State private var removing = false
    @State private var confirm = false
    @State private var urls = ""
    @State private var error: String?
    @State private var busy = false

    private var change: EndpointEdit {
        let lines = urls.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        return removing ? .remove(lines) : .add(urls)
    }

    var body: some View {
        Button(L("Трекеры…"), systemImage: "network") {
            selection = SheetValue(value: hashes)
            urls = ""
            removing = false
            error = nil
        }.fixedSize()
            .sheet(item: $selection) { snapshot in
                let targets = snapshot.value
                VStack(alignment: .leading, spacing: 14) {
                    SheetHeader(title: L("Трекеры"), icon: "network")
                    Text(L("Сервер %@   ·   Выбрано %@", server, targets.count)).foregroundStyle(.secondary)
                    Picker("", selection: $removing) {
                        Text(L("Добавить")).tag(false)
                        Text(L("Удалить")).tag(true)
                    }.labelsHidden().pickerStyle(.segmented)
                    Text(L("Введите по одному адресу в строке.")).foregroundStyle(.secondary)
                    TextEditor(text: $urls).font(.system(.body, design: .monospaced))
                        .frame(height: 145).border(.quaternary)
                    if let error { ErrorText(message: error) }
                    HStack {
                        if busy { ProgressView().controlSize(.small) }
                        Spacer()
                        Button(L("Отмена")) { selection = nil }.keyboardShortcut(.cancelAction)
                        Button(L("Применить")) {
                            if removing { confirm = true } else { apply(targets) }
                        }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                            .disabled((try? change.validated(webSeed: false)) == nil || targets != hashes)
                    }
                }.padding(22).frame(width: 480)
                    .disabled(busy).interactiveDismissDisabled(busy)
                    .alert(L("Удалить трекеры?"), isPresented: $confirm) {
                        Button(L("Отмена"), role: .cancel) {}
                        Button(L("Удалить"), role: .destructive) { apply(targets) }
                    } message: {
                        Text(L("Сервер %@   ·   Выбрано %@", server, targets.count))
                    }
            }
    }

    private func apply(_ targets: Set<String>) {
        guard targets == hashes else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await api.changeEndpoints(change, hashes: targets, webSeed: false)
                selection = nil
            } catch { self.error = Store.describe(error) }
        }
    }
}
