import SwiftUI
import TorrentKit

struct ServerSettingRow: View {
    let field: PreferenceField
    @Binding var draft: PreferenceDraft
    let changed: Bool
    let issue: String?
    let api: API?

    private var title: String { L(field.title) }
    private var input: Binding<String> {
        Binding(get: { draft.text(field.id) }, set: { draft.set(field.id, $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            control
                .disabled(!draft.isEnabled(field))
                .help(field.id)
            if let issue { ErrorText(message: issue) }
        }
        .overlay(alignment: .leading) {
            if changed {
                Circle().fill(issue == nil ? Color.accentColor : .red)
                    .frame(width: 5, height: 5).offset(x: -10)
                    .accessibilityLabel(L("Изменено"))
            }
        }
    }

    @ViewBuilder private var control: some View {
        switch field.control {
        case .toggle:
            Toggle(title, isOn: Binding(
                get: { input.wrappedValue == "true" },
                set: { input.wrappedValue = String($0) }
            ))
        case .choice(let options):
            Picker(title, selection: input) {
                if !options.contains(where: { $0.id == input.wrappedValue }) {
                    Text(verbatim: input.wrappedValue).tag(input.wrappedValue)
                }
                ForEach(options) { option in Text(L(option.title)).tag(option.id) }
            }.fixedSize(horizontal: false, vertical: true)
        case .number(_, let unit, _):
            numberInput(unit)
        case .ratio:
            numberInput("")
        case .clock:
            // Use a fixed calendar day in UTC solely to edit wall-clock components.
            DatePicker(title, selection: Binding(
                get: {
                    let time = draft.time(field.id) ?? (hour: 0, minute: 0)
                    return Date(timeIntervalSinceReferenceDate: Double(time.hour * 3600 + time.minute * 60))
                },
                set: { date in
                    let minutes = (Int(date.timeIntervalSinceReferenceDate / 60) % 1440 + 1440) % 1440
                    input.wrappedValue = String(format: "%02d:%02d", minutes / 60, minutes % 60)
                }
            ), displayedComponents: .hourAndMinute)
            .environment(\.timeZone, .gmt)
        case .text:
            LabeledContent(title) {
                TextField(title, text: input)
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    .frame(minWidth: 180, maxWidth: 306)
                    .autocorrectionDisabled()
            }
        case .lines:
            VStack(alignment: .leading, spacing: 7) {
                Text(title)
                TextEditor(text: input)
                    .font(.system(.callout, design: .monospaced))
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .padding(5).frame(height: 95)
                    .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 7))
                    .overlay { RoundedRectangle(cornerRadius: 7).stroke(.quaternary) }
                    .accessibilityLabel(title)
            }
        case .password:
            LabeledContent(title) {
                SecureField(L("Не менять"), text: input)
                    .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 230)
                    .accessibilityLabel(title)
            }
        case .folders:
            WatchFolders(folders: $draft.folders)
        case .interface, .address:
            ServerNetworkPicker(field: field, selection: input,
                                interface: draft.text("current_network_interface"), api: api)
        }
    }

    private func numberInput(_ unit: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(title, text: input).labelsHidden()
                    .multilineTextAlignment(.trailing).monospacedDigit()
                    .textFieldStyle(.roundedBorder).frame(width: 107)
                if !unit.isEmpty {
                    Text(L(unit)).foregroundStyle(.secondary).frame(minWidth: 46, alignment: .leading)
                }
            }
        }
    }
}

private struct ServerNetworkPicker: View {
    let field: PreferenceField
    @Binding var selection: String
    let interface: String
    let api: API?
    @State private var choices: [(key: String, name: String)] = []
    @State private var failed = false

    private var isAddress: Bool {
        if case .address = field.control { return true }
        return false
    }

    var body: some View {
        Picker(L(field.title), selection: $selection) {
            Text(isAddress ? L("Любой адрес") : L("Любой интерфейс")).tag("")
            if isAddress {
                Text(L("Все адреса IPv4")).tag("0.0.0.0")
                Text(L("Все адреса IPv6")).tag("::")
            }
            if !selection.isEmpty, !choices.contains(where: { $0.key == selection }),
               !isAddress || !["::", "0.0.0.0"].contains(selection) {
                Text(verbatim: selection).tag(selection)
            }
            ForEach(choices, id: \.key) { choice in
                Text(verbatim: choice.name).tag(choice.key)
            }
        }
        .task(id: isAddress ? interface : "") {
            guard let api else { return }
            failed = false
            choices = []
            do {
                let items: [(String, String)]
                if isAddress {
                    let addresses = try await api.interfaceAddresses(interface)
                    items = Set(addresses).subtracting(["", "::", "0.0.0.0"]).sorted().map { ($0, $0) }
                } else {
                    items = try await api.networkInterfaces().filter { !$0.value.isEmpty }.map { ($0.value, $0.name) }
                }
                guard !Task.isCancelled else { return }
                choices = items
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        if failed { ErrorText(message: L("Не удалось получить список с сервера.")) }
    }
}

private struct WatchFolders: View {
    @Binding var folders: [WatchedFolder]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach($folders) { $folder in
                HStack(alignment: .center, spacing: 8) {
                    TextField(L("Папка на сервере"), text: $folder.source)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Picker(L("Куда сохранять"), selection: $folder.destination) {
                        Text(L("В ту же папку")).tag(WatchedFolder.Destination.same)
                        Text(L("По умолчанию")).tag(WatchedFolder.Destination.standard)
                        Text(L("Другая папка")).tag(WatchedFolder.Destination.custom)
                    }.labelsHidden().frame(width: 165)
                    Button(L("Убрать папку"), systemImage: "minus.circle") {
                        let id = folder.id
                        folders.removeAll { $0.id == id }
                    }.buttonStyle(.borderless).labelStyle(.iconOnly)
                }
                if folder.destination == .custom {
                    TextField(L("Путь сохранения"), text: $folder.path)
                }
                Divider()
            }
            Button(L("Добавить папку"), systemImage: "plus.circle") {
                folders.append(WatchedFolder())
            }.buttonStyle(.borderless)
        }
        .textFieldStyle(.roundedBorder).autocorrectionDisabled()
    }
}
