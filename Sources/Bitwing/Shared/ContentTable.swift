import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TorrentKit

struct ContentTable: View {
    let files: [ContentFile]
    let enabled: Bool
    var preview = false
    var local = false
    var play: ((ContentFile, URL?) -> Void)?
    var rename: ((FileNode) -> Void)?
    var download: (([ContentFile]) -> Void)?
    let setPriority: (Set<Int>, FilePriority) -> Void
    @State private var selection = Set<String>()
    @State private var collapsed = Set<String>()
    @State private var sort = [KeyPathComparator(\FileNode.name, comparator: .localizedStandard)]

    var body: some View {
        let tree = FileNode.tree(files, sortedBy: sort)
        VStack(spacing: 0) {
            Group {
                if preview {
                    Table(of: FileNode.self, selection: $selection, sortOrder: $sort) {
                        identityColumns
                        priorityColumn
                    } rows: {
                        PreviewRows(nodes: tree, collapsed: $collapsed)
                    }
                } else {
                    Table(tree, children: \.children, selection: $selection, sortOrder: $sort) {
                        identityColumns
                        TableColumn(L("Прогресс"), value: \.progress) { node in
                            FileProgress(progress: node.progress)
                        }.width(min: 90, ideal: 138)
                        priorityColumn
                        TableColumn(L("Осталось"), value: \.remaining) { node in
                            Text(Display.bytes(node.remaining))
                        }.width(min: 82, ideal: 105)
                        TableColumn(L("Доступность"), value: \.availability) { node in
                            Text(node.availability < 0 ? L("н/д") : Display.percent(node.availability))
                        }.width(min: 100, ideal: 115)
                    }
                }
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .contextMenu(forSelectionType: String.self) { ids in
                if let file = video(ids) {
                    playButton(file)
                    Menu(L("Открыть в…")) {
                        ForEach(VideoPlayer.installed, id: \.self) { player in
                            Button(player.title) { play?(file, player.application) }
                        }
                        Divider()
                        Button(L("Другое приложение…")) {
                            let panel = NSOpenPanel()
                            panel.directoryURL = URL(filePath: "/Applications")
                            panel.allowedContentTypes = [.applicationBundle]
                            if panel.runModal() == .OK, let app = panel.url { play?(file, app) }
                        }
                    }.disabled(!enabled || !file.readyForMac)
                    Divider()
                }
                if !ids.isEmpty { priorities(ids, in: tree) }
                if let download, !ids.isEmpty { downloadButton(download, ids, tree) }
                if let rename, ids.count == 1, let id = ids.first, let node = find(id, in: tree) {
                    Divider()
                    Button(L("Переименовать…"), systemImage: "pencil") { rename(node) }.disabled(!enabled)
                }
            }
            .overlay {
                if files.isEmpty && !preview { Text(L("Нет файлов. Возможно, метаданные ещё загружаются.")).foregroundStyle(.secondary) }
            }
            .onChange(of: files.map(\.index)) {
                selection.removeAll()
                collapsed.removeAll()
            }
            if selection.count > 1 || (download != nil && !selection.isEmpty) {
                Divider()
                HStack {
                    Text(L("Выбрано файлов — %@", FileNode.indices(in: tree, selected: selection).count))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let file = video(selection) { playButton(file) }
                    if let download { downloadButton(download, selection, tree) }
                    Menu(L("Приоритет выбранных")) { priorities(selection, in: tree) }
                        .fixedSize().disabled(!enabled)
                }.padding(.horizontal, 12).padding(.vertical, 6)
            }
        }
    }

    @TableColumnBuilder<FileNode, KeyPathComparator<FileNode>>
    private var identityColumns: some TableColumnContent<FileNode, KeyPathComparator<FileNode>> {
        TableColumn(L("Имя"), value: \.name) { node in
            HStack(spacing: 6) {
                checkbox(node)
                FileIcon(node: node)
                Text(node.name).lineLimit(1).truncationMode(.middle).help(node.path)
                    .foregroundStyle(node.enabled == 0 ? .secondary : .primary)
            }
            .padding(.leading, 7)
        }.width(min: 180, ideal: preview ? 260 : 380)
        TableColumn(L("Размер"), value: \.size) { node in
            Text(Display.bytes(node.size)).monospacedDigit()
        }.width(min: 76, ideal: preview ? 84 : 105)
    }

    @TableColumnBuilder<FileNode, KeyPathComparator<FileNode>>
    private var priorityColumn: some TableColumnContent<FileNode, KeyPathComparator<FileNode>> {
        TableColumn(L("Приоритет"), value: \.priority) { node in
            Menu {
                priorities([node.id], in: [node], current: node.priority)
            } label: {
                Text(FilePriority(rawValue: node.priority)?.title ?? (node.priority < 0 ? L("Разный") : L("Обычный")))
                    .lineLimit(1)
            }
            .controlSize(.small).disabled(!enabled).accessibilityLabel(L("Приоритет — %@", node.name))
        }.width(min: 137, ideal: preview ? 140 : 158)
    }

    private func video(_ ids: Set<String>) -> ContentFile? {
        guard !local, play != nil, ids.count == 1, let id = ids.first,
              let file = files.first(where: { id == "file:\($0.index)" }),
              file.size > 0, file.videoMIME != nil else { return nil }
        return file
    }

    private func playButton(_ file: ContentFile) -> some View {
        Button(L("Воспроизвести"), systemImage: "play.fill") { play?(file, nil) }
            .disabled(!enabled || !file.readyForMac)
            .help(file.readyForMac ? L("Воспроизвести с сервера") : L("Выберите полностью загруженные файлы."))
    }

    private func downloadButton(_ save: @escaping ([ContentFile]) -> Void, _ ids: Set<String>, _ tree: [FileNode]) -> some View {
        let indices = FileNode.indices(in: tree, selected: ids)
        let selected = files.filter { indices.contains($0.index) }
        let ready = !selected.isEmpty && selected.allSatisfy(\.readyForMac)
        let label = local ? L("Показать в Finder") : L("Сохранить на Mac…")
        return Button(label, systemImage: local ? "magnifyingglass" : "arrow.down.to.line") { save(selected) }
            .disabled(!enabled || !ready).help(ready ? label : L("Выберите полностью загруженные файлы."))
    }

    private func find(_ id: String, in nodes: [FileNode]) -> FileNode? {
        for node in nodes {
            if node.id == id { return node }
            if let children = node.children, let match = find(id, in: children) { return match }
        }
        return nil
    }

    private func priorities(_ ids: Set<String>, in tree: [FileNode], current: Int? = nil) -> some View {
        ForEach(FilePriority.allCases, id: \.rawValue) { priority in
            Button {
                guard enabled, current != priority.rawValue else { return }
                setPriority(FileNode.indices(in: tree, selected: ids), priority)
            } label: {
                if priority.rawValue == current { Label(priority.title, systemImage: "checkmark") }
                else { Text(priority.title) }
            }
            .disabled(!enabled)
        }
    }

    @ViewBuilder private func checkbox(_ node: FileNode) -> some View {
        let change: @MainActor (Bool) -> Void = { include in
            guard enabled else { return }
            setPriority(FileNode.indices(in: [node], selected: [node.id]), include ? .normal : .skip)
        }
        Group {
            if node.enabled > 0, node.enabled < node.count {
                Button { change(true) } label: { Image(systemName: "minus.square.fill").foregroundStyle(.tint) }
                    .buttonStyle(.plain).accessibilityLabel(L("Загрузить всю папку %@", node.name))
                    .help(L("Выбрана часть файлов. Нажмите, чтобы загрузить всю папку."))
            } else {
                Toggle(L("Загружать %@", node.name), isOn: Binding(get: { node.enabled > 0 }, set: change))
                    .toggleStyle(.checkbox).labelsHidden()
            }
        }.disabled(!enabled)
    }
}

// Start with the files visible. Folder state survives edits and resorting.
private struct PreviewRows: TableRowContent {
    let nodes: [FileNode]
    @Binding var collapsed: Set<String>

    var tableRowBody: some TableRowContent<FileNode> {
        ForEach(nodes) { node in
            if let children = node.children {
                DisclosureTableRow(node, isExpanded: Binding(
                    get: { !collapsed.contains(node.id) },
                    set: { expand in
                        if expand { collapsed.remove(node.id) }
                        else { collapsed.insert(node.id) }
                    }
                )) {
                    PreviewRows(nodes: children, collapsed: $collapsed)
                }
            } else {
                TableRow(node)
            }
        }
    }
}

private struct FileIcon: View {
    let node: FileNode
    var body: some View {
        let ext = (node.name as NSString).pathExtension
        let type = node.children == nil ? (UTType(filenameExtension: ext) ?? .data) : .folder
        Image(nsImage: NSWorkspace.shared.icon(for: type))
            .resizable().scaledToFit().frame(width: 17, height: 17)
            .accessibilityHidden(true)
    }
}

private struct FileProgress: View {
    let progress: Double
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Color.secondary.opacity(0.16)
                (progress >= 1 ? Color.secondary.opacity(0.38) : Color.accentColor.opacity(0.38))
                    .frame(width: proxy.size.width * progress)
                Text(Display.percent(progress)).font(.callout).monospacedDigit()
                    .frame(maxWidth: .infinity)
            }
            .clipShape(.rect(cornerRadius: 4))
        }.frame(height: 19)
    }
}
