import SwiftUI
import TorrentKit

struct EndpointItem {
    let url: String
    let tier: Int?
}

struct EndpointControls: View {
    let api: API
    let hash: String
    let webSeed: Bool
    let items: [EndpointItem]
    let refresh: () -> Void
    @State private var draft = ""
    @State private var editing: SheetValue<EndpointItem?>?
    @State private var tier = 0
    @State private var remove: [String]?
    @State private var busy = false
    @State private var error: String?
    @State private var reveal = false

    private func change(_ original: EndpointItem?) -> EndpointEdit {
        if let original {
            return .edit(old: original.url, new: draft, tier: webSeed ? nil : tier)
        }
        return .add(draft)
    }

    private func open(_ item: EndpointItem?) {
        draft = item?.url ?? ""
        tier = item?.tier ?? 0
        reveal = false
        error = nil
        editing = SheetValue(value: item)
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Button(L("Добавить…"), systemImage: "plus") { open(nil) }
                Button(L("Изменить…"), systemImage: "pencil") { open(items.first) }.disabled(items.count != 1)
                Button(L("Удалить…"), systemImage: "minus") {
                    remove = Array(Set(items.map(\.url)))
                }.disabled(items.isEmpty)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if editing == nil, let error { Text(error).lineLimit(1).help(error).foregroundStyle(.red) }
                Button(L("Обновить"), systemImage: "arrow.clockwise", action: refresh).labelStyle(.iconOnly)
            }.padding(.horizontal, 12).padding(.vertical, 6).disabled(busy)
        }.background(.background)
            .alert(
                webSeed ? L("Удалить веб-сиды?") : L("Удалить трекеры?"),
                isPresented: Binding(
                    get: { remove != nil }, set: { if !$0 { remove = nil } }
                ), presenting: remove
            ) { remove in
                Button(L("Отмена"), role: .cancel) {}
                Button(L("Удалить"), role: .destructive) { submit(.remove(remove)) }
            } message: { remove in
                Text(L("Выбрано адресов — %@", remove.count))
            }
            .sheet(item: $editing) { snapshot in
                let original = snapshot.value
                let change = change(original)
                VStack(alignment: .leading, spacing: 14) {
                    SheetHeader(title: webSeed ? L("Веб-сиды") : L("Трекеры"), icon: "network")
                    if original == nil {
                        Text(L("Введите по одному адресу в строке.")).foregroundStyle(.secondary)
                        TextEditor(text: $draft).font(.system(.body, design: .monospaced))
                            .frame(height: 130).border(.quaternary)
                    } else {
                        HStack {
                            if reveal { TextField("URL", text: $draft) } else { SecureField("URL", text: $draft) }
                            Button(L("Показать адрес"), systemImage: reveal ? "eye.slash" : "eye") { reveal.toggle() }
                                .labelStyle(.iconOnly)
                        }
                        if !webSeed { Stepper(L("Уровень — %@", tier), value: $tier, in: 0...255) }
                    }
                    if let error { ErrorText(message: error) }
                    HStack {
                        if busy { ProgressView().controlSize(.small) }
                        Spacer()
                        Button(L("Отмена")) {
                            error = nil
                            editing = nil
                        }.keyboardShortcut(.cancelAction)
                        Button(L("Сохранить")) { submit(change) }.buttonStyle(.glassProminent)
                            .keyboardShortcut(.defaultAction)
                            .disabled((try? change.validated(webSeed: webSeed)) == nil)
                    }
                }.textFieldStyle(.roundedBorder).padding(22).frame(width: 490)
                    .disabled(busy).interactiveDismissDisabled(busy)
            }
    }

    private func submit(_ change: EndpointEdit) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await api.changeEndpoints(change, hash: hash, webSeed: webSeed)
                editing = nil
                refresh()
            } catch { self.error = Store.describe(error) }
        }
    }
}
