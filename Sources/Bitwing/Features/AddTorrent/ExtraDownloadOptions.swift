import SwiftUI
import TorrentKit

struct ExtraDownloadOptions: View {
    @Binding var options: DownloadOptions

    var body: some View {
        Toggle(L("Принудительный запуск"), isOn: $options.forced)
            .disabled(!options.start)
        Toggle(L("Режим раздачи"), isOn: $options.seedMode)
            .help(L("Используйте, если все данные уже есть на сервере."))
        if options.seedMode {
            Text(L("Используйте, если все данные уже есть на сервере.")).font(.caption).foregroundStyle(.orange)
        }
        Picker(L("Структура папок"), selection: $options.layout) {
            Text(L("По настройкам сервера")).tag("")
            Text(L("Исходная")).tag("Original")
            Text(L("Создать подпапку")).tag("Subfolder")
            Text(L("Без подпапки")).tag("NoSubfolder")
        }
        Picker(L("Условие остановки"), selection: $options.stopCondition) {
            Text(L("По настройкам сервера")).tag("")
            Text(L("Нет")).tag("None")
            Text(L("Получены метаданные")).tag("MetadataReceived")
            Text(L("Файлы проверены")).tag("FilesChecked")
        }
    }
}

struct AddLimits: View {
    @Binding var options: DownloadOptions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(L("Скорость"), systemImage: "speedometer").font(.headline)
            Form {
                TextField(L("Загрузка, КБ/с"), text: $options.downloadLimit)
                TextField(L("Отдача, КБ/с"), text: $options.uploadLimit)
            }
            Text(L("0 — без ограничения скорости")).font(.caption).foregroundStyle(.secondary)
            Divider()
            Label(L("Ограничения раздачи"), systemImage: "arrow.up.circle").font(.headline)
            Form { LimitFields(limits: $options.limits) }
        }
    }
}
