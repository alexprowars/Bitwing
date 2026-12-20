import AppKit
import SwiftUI
import TorrentKit

@MainActor @Observable
final class LocalDownloads {
    @MainActor @Observable final class Job: Identifiable {
        let id = UUID()
        let file: ContentFile
        let server: String
        let destination: URL
        var bytes: Int64 = 0
        var error: String?
        var done = false
        var task: Task<Void, Never>?
        init(file: ContentFile, server: String, destination: URL) {
            self.file = file
            self.server = server
            self.destination = destination
        }
    }

    var jobs = [Job]()
    var running: Int { jobs.count { !$0.done } }

    func start(_ files: [ContentFile], hash: String, store: Store) {
        guard let api = store.api, let first = files.first, files.allSatisfy(\.readyForMac),
            store.canManage, store.selection == [hash]
        else { return }
        let session = store.sessionID
        let single = files.count == 1
        let panel: NSSavePanel
        if single {
            panel = NSSavePanel()
            panel.nameFieldStringValue = first.suggestedName
            panel.isExtensionHidden = false
        } else {
            let folder = NSOpenPanel()
            folder.canChooseDirectories = true
            folder.canChooseFiles = false
            folder.prompt = L("Сохранить")
            panel = folder
            panel.message = L("Выбрано файлов — %@", files.count)
        }
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let selected = panel.url, session == store.sessionID else { return }
        var occupied = Set(jobs.filter { !$0.done }.map { $0.destination.path.lowercased() })
        for file in files {
            var url = selected
            let replace = single && FileManager.default.fileExists(atPath: selected.path)
            if single {
                guard !occupied.contains(url.path.lowercased()) else {
                    store.commandError = L("Файл уже сохраняется в эту папку.")
                    return
                }
            } else {
                let name = file.suggestedName
                url = selected.appending(component: name)
                var n = 1
                while occupied.contains(url.path.lowercased()) || FileManager.default.fileExists(atPath: url.path) {
                    n += 1
                    url = selected.appending(component: "\(n) – " + name)
                }
            }
            occupied.insert(url.path.lowercased())
            let job = Job(file: file, server: store.serverName, destination: url)
            jobs.append(job)
            // Bound parallel disk writes even when a whole season is selected.
            job.task = Task { [weak self] in
                defer {
                    job.task = nil
                    job.done = true
                }
                do {
                    while let self, !self.jobs.lazy.filter({ !$0.done }).prefix(2).contains(where: { $0.id == job.id }) {
                        try await Task.sleep(for: .milliseconds(300))
                    }
                    try Task.checkCancellation()
                    try await api.downloadFile(file, hash: hash, to: job.destination, replace: replace) { bytes in
                        Task { @MainActor in
                            if !job.done { job.bytes = min(bytes, file.size) }
                        }
                    }
                    job.bytes = file.size
                } catch {
                    job.error = Task.isCancelled ? L("Отменено") : Store.describe(error)
                }
            }
        }
        store.openTool(.downloads)
    }
}

struct MacDownloadsView: View {
    let downloads: LocalDownloads
    var body: some View {
        List(downloads.jobs) { job in
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: job.destination.path))
                    .resizable().frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 5) {
                    Text(job.destination.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        .help(job.destination.path)
                    if !job.done {
                        ProgressView(value: Double(job.bytes), total: Double(max(1, job.file.size)))
                    }
                    if let message = job.error { Text(message).foregroundStyle(.orange).font(.callout) }
                    Text(job.server + "  ·  " + Display.bytes(job.bytes) + " / " + Display.bytes(job.file.size))
                        .monospacedDigit().foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                if !job.done {
                    Button(L("Отмена"), systemImage: "xmark.circle") { job.task?.cancel() }
                } else if job.error == nil {
                    Button(L("Показать в Finder"), systemImage: "magnifyingglass") {
                        NSWorkspace.shared.activateFileViewerSelecting([job.destination])
                    }
                } else {
                    Button(L("Убрать из списка"), systemImage: "minus.circle") {
                        downloads.jobs.removeAll { $0.id == job.id }
                    }
                }
            }.labelStyle(.iconOnly).buttonStyle(.borderless).padding(.vertical, 8)
        }
        .overlay {
            if downloads.jobs.isEmpty {
                ContentUnavailableView(
                    L("Загрузок на Mac пока нет"), systemImage: "arrow.down.to.line",
                    description:
                        Text(L("Выберите готовые файлы в разделе «Содержимое» и нажмите «Сохранить на Mac…».")))
            }
        }
        .navigationTitle(L("Загрузки на Mac"))
        .toolbar {
            Button(L("Очистить завершённые")) { downloads.jobs.removeAll { $0.done } }
                .disabled(!downloads.jobs.contains(where: \.done))
        }
    }
}
