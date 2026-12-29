import SwiftUI
import TorrentKit

struct BatchList: View {
    let batch: TorrentBatch
    let duplicates: DuplicateIndex?
    let serverName: String
    let choose: () -> Void
    let review: (UUID) -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Label(L("Торрент-файлы · %@", batch.entries.count), systemImage: "doc.on.doc")
                    .font(.headline)
                Spacer()
                if batch.authorized && batch.waiting == 0 {
                    Button(L("Выбрать все")) { batch.select(nil, included: true) }
                    Button(L("Снять выбор")) { batch.select(nil, included: false) }
                }
                if !batch.attempted {
                    Button(L("Добавить файлы…"), systemImage: "plus", action: choose)
                        .labelStyle(.iconOnly).help(L("Добавить файлы…"))
                }
            }
            List(batch.entries) { entry in
                HStack(spacing: 9) {
                    leading(entry)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        caption(entry).font(.caption).lineLimit(2)
                        if entry.phase == .ready, let draft = entry.draft,
                           let warning = duplicates?.warning(draft.torrentIDs) {
                            Label(warning, systemImage: "doc.on.doc").font(.caption)
                                .foregroundStyle(.orange).lineLimit(1).help(warning)
                        }
                    }.help(entry.url.lastPathComponent)
                    Spacer(minLength: 4)
                    if entry.phase == .ready, let draft = entry.draft {
                        Text(Display.bytes(draft.selectedBytes)).monospacedDigit().foregroundStyle(.secondary)
                        Button(L("Файлы…")) { review(entry.id) }.buttonStyle(.bordered)
                    } else if entry.retryable {
                        Button(L("Повторить")) { batch.retry(entry.id) }.buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 4)
            }.listStyle(.inset(alternatesRowBackgrounds: true))
                .clipShape(.rect(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.quaternary) }
            if !batch.authorized {
                HStack {
                    Text(L("Список файлов запросит сервер «%@».", serverName))
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Получить файлы")) { batch.authorize() }.buttonStyle(.glassProminent)
                }
            } else if batch.waiting > 0 {
                HStack {
                    Text(L("Получение списка файлов…")).foregroundStyle(.secondary)
                    ProgressView(value: Double(batch.entries.count - batch.waiting), total: Double(batch.entries.count))
                        .controlSize(.small)
                }.font(.callout)
            } else if batch.hasProblems {
                Text(L("Проверьте отмеченные раздачи. Уже добавленные повторно не отправятся."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func leading(_ entry: TorrentBatch.Entry) -> some View {
        switch entry.phase {
        case .ready:
            Toggle(entry.url.lastPathComponent, isOn: Binding(get: { entry.selected }, set: {
                batch.select(entry.id, included: $0)
            })).labelsHidden().toggleStyle(.checkbox).disabled(entry.draft?.selectedCount == 0)
        case .sending: ProgressView().controlSize(.small)
        case .accepted: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed, .uncertain: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .waiting, .duplicate: Image(systemName: "doc").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func caption(_ entry: TorrentBatch.Entry) -> some View {
        switch entry.phase {
        case .ready:
            if let draft = entry.draft {
                Text(L("Выбрано %@ из %@", draft.selectedCount, draft.files.count)).foregroundStyle(.secondary)
            }
        case .accepted: Text(L("Добавлено")).foregroundStyle(.secondary)
        case .sending: Text(L("Добавление…")).foregroundStyle(.secondary)
        case .duplicate: Text(L("Повтор в пакете, будет пропущен")).foregroundStyle(.secondary)
        case .failed(let reason): Text(reason).foregroundStyle(.orange).help(reason)
        case .uncertain:
            let message = entry.submissionIssue ?? L("Нет подтверждения. Проверьте очередь на сервере.")
            Text(message).foregroundStyle(.orange).help(message)
        case .waiting: EmptyView()
        }
    }
}
