import SwiftUI
import TorrentKit

struct ExistingMediaSheet: View {
    let store: Store
    let item: Transfer
    let api: API
    let client: TMDBClient
    let session: UUID
    @State private var flow: MediaFlow?
    @State private var error: String?
    @State private var revision = UUID()
    @State private var progress = MediaProgress()
    @State private var applying = false

    var body: some View {
        Group {
            if applying {
                VStack(spacing: 14) {
                    Text(L("Проверка и переименование файлов…")).font(.headline)
                    ProgressView(value: Double(progress.count), total: Double(max(1, progress.total)))
                    Text("\(progress.count) / \(progress.total)").monospacedDigit()
                }.padding(28).frame(width: 440)
            } else if let flow {
                MediaWizard(model: flow, adding: false, cancel: { store.sheet = nil }) { plans in
                    guard let plan = plans[revision] else { return }
                    applying = true
                    progress.update(0, plan.changes.count)
                    Task { [progress] in
                        defer { applying = false }
                        do {
                            try await store.organize(plan, hash: item.id, session: session) { done, total in
                                await progress.update(done, total)
                            }
                        } catch {
                            self.flow = nil
                            self.error = Store.describe(error) + "\n" + L("Подтверждено изменений — %@", progress.count)
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    if let error {
                        ErrorText(message: error)
                        Button(L("Обновить список файлов")) { revision = UUID() }
                    } else {
                        ProgressView(L("Получение списка файлов…"))
                    }
                    Button(L("Отмена")) { store.sheet = nil }.keyboardShortcut(.cancelAction)
                }.padding(24).frame(width: 480)
            }
        }
        .interactiveDismissDisabled(applying)
        .task(id: revision) { [revision] in
            error = nil
            do {
                guard session == store.sessionID else { throw MediaError.stale }
                let files = try await api.files(item.id)
                try Task.checkCancellation()
                guard !files.isEmpty else { throw ClientError.metadata }
                flow = MediaFlow(inputs: [MediaInput(id: revision, name: item.name, files: files)], client: client,
                                 naming: store.metadata.naming)
            } catch {
                if !Task.isCancelled { self.error = Store.describe(error) }
            }
        }
    }
}
