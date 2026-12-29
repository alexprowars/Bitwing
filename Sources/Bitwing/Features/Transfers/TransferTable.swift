import AppKit
import SwiftUI
import TorrentKit

private final class TransferCell: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let symbol = NSImageView()
    private var column: Column = .name
    private var tint: NSColor = .labelColor
    private var fraction = 0.0
    private var secondary = false
    private var emphasized: Bool { backgroundStyle == .emphasized }

    override init(frame: NSRect) {
        super.init(frame: frame)
        textField = title
        imageView = symbol
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        addSubview(title)
        addSubview(symbol)
    }

    required init?(coder: NSCoder) { nil }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { colors() }
    }

    func configure(_ column: Column, transfer t: Transfer) {
        self.column = column
        fraction = min(1, max(0, t.progress))
        let string = column.text(for: t)
        title.stringValue = string
        title.alignment = column.isText ? .left : .right
        title.font = column.isText ? .systemFont(ofSize: 13) : .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        symbol.isHidden = column != .state && column != .name
        secondary = string == "—" || column == .added
        switch column {
        case .state:
            let icon: String
            switch t.status {
            case .uploading: (icon, tint) = ("arrow.up.circle", .controlAccentColor)
            case .downloading: (icon, tint) = ("arrow.down.circle", .controlAccentColor)
            case .checking: (icon, tint) = ("arrow.triangle.2.circlepath", .controlAccentColor)
            case .stopped: (icon, tint) = ("pause.circle", .secondaryLabelColor)
            case .queued: (icon, tint) = ("clock", .secondaryLabelColor)
            case .failed: (icon, tint) = ("exclamationmark.triangle.fill", .systemRed)
            default: (icon, tint) = ("circle.dotted", .secondaryLabelColor)
            }
            symbol.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        case .name:
            let suffix = ((t.contentPath.isEmpty ? t.name : t.contentPath) as NSString).pathExtension.lowercased()
            let icon = switch suffix {
            case "mp4", "mkv", "webm", "mov", "avi", "m4v": "film"
            case "mp3", "m4a", "flac", "wav": "music.note"
            case "iso", "dmg": "opticaldisc"
            case "rar", "zip", "7z": "archivebox"
            case "pdf", "txt", "epub": "doc.text"
            default: "folder"
            }
            symbol.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            tint = .controlAccentColor
        default: break
        }
        toolTip = column == .name ? t.name : nil
        colors()
        needsLayout = true
    }

    private func colors() {
        title.textColor = emphasized ? .alternateSelectedControlTextColor : (secondary ? .tertiaryLabelColor : .labelColor)
        symbol.contentTintColor = emphasized ? .alternateSelectedControlTextColor : tint
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let left: CGFloat = symbol.isHidden ? 3 : 25
        symbol.frame = NSRect(x: 4, y: (bounds.height - 16) / 2, width: 16, height: 16)
        let x = column == .progress ? max(0, bounds.width - 53) : left
        let height = title.intrinsicContentSize.height
        title.frame = NSRect(x: x, y: round((bounds.height - height) / 2), width: max(0, bounds.width - x - 4), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard column == .progress, bounds.width > 64 else { return }
        var rect = NSRect(x: 5, y: round(bounds.midY) - 3, width: bounds.width - 62, height: 6)
        let track = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
        (emphasized ? NSColor.white.withAlphaComponent(0.25) : .quaternaryLabelColor).setFill()
        track.fill()
        rect.size.width *= fraction
        let color: NSColor = fraction >= 1 ? .secondaryLabelColor : .controlAccentColor
        (emphasized ? NSColor.white : color).setFill()
        NSGraphicsContext.saveGraphicsState()
        track.addClip()
        rect.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

private final class TransferRow: NSTableRowView {
    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        NSColor.separatorColor.setFill()
        let pixel = 1 / (window?.backingScaleFactor ?? 1)
        NSRect(x: 12, y: bounds.maxY - pixel, width: max(0, bounds.width - 24), height: pixel).fill()
    }
}

private final class QueueTable: NSTableView {
    var contextMenu: (() -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0 else { return nil }
        if !selectedRowIndexes.contains(row) {
            selectRowIndexes([row], byExtendingSelection: false)
        }
        return contextMenu?()
    }
}

private final class QueueScroll: NSScrollView {
    // When the inspector opens, keep the selected torrent above the divider.
    override func setFrameSize(_ newSize: NSSize) {
        guard newSize.height < frame.height, let table = documentView as? NSTableView,
              table.numberOfSelectedRows == 1, table.selectedRow >= 0,
              table.visibleRect.intersects(table.rect(ofRow: table.selectedRow)) else {
            super.setFrameSize(newSize)
            return
        }
        let row = table.selectedRow
        super.setFrameSize(newSize)
        table.scrollRowToVisible(row)
    }
}

struct TransferTable: NSViewRepresentable {
    let store: Store
    let rows: [Transfer]
    let selection: Set<String>
    let sort: RowSort

    func makeCoordinator() -> Coordinator { Coordinator(store) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = QueueScroll()
        let table = QueueTable()
        let coordinator = context.coordinator
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = table
        table.style = .fullWidth
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .textBackgroundColor
        scroll.backgroundColor = .textBackgroundColor
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.allowsColumnReordering = true
        table.allowsColumnResizing = true
        table.rowHeight = 32
        table.intercellSpacing = NSSize(width: 4, height: 0)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.setAccessibilityLabel(L("Раздачи"))
        let menu = NSMenu()
        for column in Column.allCases {
            let item = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
            item.title = L(column.rawValue)
            item.minWidth = column == .name ? 190 : min(80, column.width)
            item.width = column.width
            item.isHidden = column.optional
            item.headerCell.alignment = column.isText || column == .progress ? .left : .right
            item.sortDescriptorPrototype = NSSortDescriptor(key: column.rawValue, ascending: column.isText || column == .queue)
            table.addTableColumn(item)
            if column != .name {
                let toggle = NSMenuItem(title: L(column.rawValue), action: #selector(Coordinator.toggleColumn(_:)), keyEquivalent: "")
                toggle.representedObject = item
                toggle.target = coordinator
                menu.addItem(toggle)
            }
        }
        table.autosaveName = "Torrent.TransferTable.v1"
        table.autosaveTableColumns = true
        table.sortDescriptors = [NSSortDescriptor(key: sort.column.rawValue, ascending: sort.ascending)]
        table.headerView?.menu = menu
        menu.delegate = coordinator
        table.dataSource = coordinator
        table.delegate = coordinator
        table.registerForDraggedTypes([.fileURL, .URL])
        table.target = coordinator
        table.doubleAction = #selector(Coordinator.showDetails)
        table.contextMenu = { [weak coordinator] in coordinator?.menu() }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        let coordinator = context.coordinator
        coordinator.updating = true
        defer { coordinator.updating = false }
        let previous = coordinator.rows
        if previous != rows {
            coordinator.rows = rows
            if previous.count == rows.count && zip(previous, rows).allSatisfy({ $0.id == $1.id }) {
                let changed = IndexSet(rows.indices.filter { rows[$0] != previous[$0] })
                table.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
            } else {
                table.reloadData()
            }
        }
        let indexes = IndexSet(rows.indices.filter { selection.contains(rows[$0].id) })
        if indexes != table.selectedRowIndexes {
            table.selectRowIndexes(indexes, byExtendingSelection: false)
            if let row = indexes.first, indexes.count == 1, !table.visibleRect.intersects(table.rect(ofRow: row)) { table.scrollRowToVisible(row) }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource, NSMenuDelegate {
        let store: Store
        var rows: [Transfer] = []
        var updating = false
        init(_ store: Store) { self.store = store }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let id = NSUserInterfaceItemIdentifier("transferRow")
            let view = tableView.makeView(withIdentifier: id, owner: self) as? TransferRow ?? TransferRow(frame: .zero)
            view.identifier = id
            return view
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let id = tableColumn?.identifier, let column = Column(rawValue: id.rawValue), rows.indices.contains(row)
            else { return nil }
            let cell = tableView.makeView(withIdentifier: id, owner: self) as? TransferCell ?? TransferCell(frame: .zero)
            cell.identifier = id
            cell.configure(column, transfer: rows[row])
            return cell
        }

        // NSTableView handles row drops itself. Target the whole list so the
        // operation never moves or modifies the transfer underneath the pointer.
        func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo,
                       proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
            guard !TorrentDrop.urls(from: info.draggingPasteboard).isEmpty else { return [] }
            tableView.setDropRow(-1, dropOperation: .on)
            return .copy
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo,
                       row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            let urls = TorrentDrop.urls(from: info.draggingPasteboard)
            guard !urls.isEmpty else { return false }
            store.enqueue(urls)
            return true
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table = notification.object as? NSTableView else { return }
            store.selection = Set(table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].id : nil })
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let descriptor = tableView.sortDescriptors.first,
                  let key = descriptor.key, let column = Column(rawValue: key) else { return }
            store.sort = RowSort(column: column, ascending: descriptor.ascending)
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            for item in menu.items {
                if let column = item.representedObject as? NSTableColumn { item.state = column.isHidden ? .off : .on }
            }
        }

        @objc func toggleColumn(_ sender: NSMenuItem) {
            guard let column = sender.representedObject as? NSTableColumn else { return }
            column.isHidden.toggle()
        }

        func menu() -> NSMenu {
            let menu = NSMenu()
            menu.autoenablesItems = false
            func add(_ name: String, _ symbol: String, _ action: Selector, _ enabled: Bool = true) {
                let item = NSMenuItem(title: name, action: action, keyEquivalent: "")
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                item.target = self
                item.isEnabled = enabled
                menu.addItem(item)
            }
            add(L("Запустить"), "play.fill", #selector(start), store.canStart)
            add(L("Остановить"), "pause.fill", #selector(stop), store.canStop)
            menu.addItem(.separator())
            add(L("Принудительный запуск"), "bolt.fill", #selector(force), store.canForce)
            add(L("Обычный режим"), "bolt.slash", #selector(unforce), store.canUnforce)
            let priority = NSMenuItem(title: L("Приоритет в очереди"), action: nil, keyEquivalent: "")
            priority.image = NSImage(systemSymbolName: "list.number", accessibilityDescription: nil)
            let moves = NSMenu()
            moves.autoenablesItems = false
            if let issue = store.queueIssue {
                let info = NSMenuItem(title: issue, action: nil, keyEquivalent: "")
                info.isEnabled = false
                moves.addItem(info)
                moves.addItem(.separator())
            }
            for move in QueueMove.allCases {
                let item = NSMenuItem(title: move.title, action: #selector(moveQueue(_:)), keyEquivalent: "")
                item.image = NSImage(systemSymbolName: move.symbol, accessibilityDescription: nil)
                item.target = self
                item.representedObject = move.rawValue
                item.isEnabled = store.canMove
                moves.addItem(item)
            }
            priority.submenu = moves
            menu.addItem(priority)
            menu.addItem(.separator())
            add(L("Изменить категорию…"), "folder", #selector(category), store.canManage)
            add(L("Изменить метки…"), "tag", #selector(tags), store.canManage)
            if store.metadata.enabled {
                add(L("Организовать через TMDB…"), "film.stack", #selector(organize), store.canOrganize)
            }
            add(L("Переименовать…"), "pencil", #selector(rename), store.canManage && store.selection.count == 1)
            add(L("Ограничения раздачи…"), "speedometer", #selector(limits), store.canManage && store.selection.count == 1)
            let modes = store.downloadModes
            if !modes.isEmpty { menu.addItem(.separator()) }
            for option in modes {
                let item = NSMenuItem(title: option.mode.title, action: #selector(toggleDownloadMode(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = option
                item.state = option.state
                item.isEnabled = store.canChangeDownloadModes
                menu.addItem(item)
            }
            menu.addItem(.separator())
            add(L("Перепроверить"), "checkmark.shield", #selector(recheck), store.canManage)
            add(L("Обновить трекеры"), "arrow.clockwise", #selector(reannounce), store.canManage)
            menu.addItem(.separator())
            add(L("Показать сведения"), "info.circle", #selector(showDetails))
            add(L("Скопировать magnet-ссылки"), "link", #selector(copyMagnets), store.canShare)
            add(L("Экспортировать .torrent…"), "square.and.arrow.up", #selector(exportFiles), store.canShare)
            add(L("Скопировать имя"), "doc.on.doc", #selector(copyNames))
            add(L("Скопировать путь на сервере"), "folder", #selector(copyPath))
            menu.addItem(.separator())
            add(L("Удалить…"), "trash", #selector(remove), store.canManage)
            return menu
        }

        @objc func moveQueue(_ sender: NSMenuItem) {
            if let name = sender.representedObject as? String, let move = QueueMove(rawValue: name) { store.move(move) }
        }
        @objc func toggleDownloadMode(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? DownloadModeItem else { return }
            store.setDownloadMode(item, enabled: item.state != .on)
        }
        @objc func copyMagnets() { store.copyMagnets() }
        @objc func exportFiles() { store.chooseExportDestination() }
        @objc func force() { store.force(true) }
        @objc func unforce() { store.force(false) }
        @objc func category() { store.prepareEdit(.category) }
        @objc func tags() { store.prepareEdit(.tags) }
        @objc func organize() { store.prepareMedia() }
        @objc func rename() { store.prepareEdit(.rename) }
        @objc func limits() { store.prepareEdit(.limits) }
        @objc func start() { store.perform(.start) }
        @objc func stop() { store.perform(.stop) }
        @objc func recheck() { store.perform(.recheck) }
        @objc func reannounce() { store.perform(.reannounce) }
        @objc func remove() { store.prepareRemoval() }
        @objc func showDetails() { store.showDetails = true }
        @objc func copyNames() { copy(store.selected.map(\.name)) }
        @objc func copyPath() { copy(store.selected.map { $0.contentPath.isEmpty ? $0.path : $0.contentPath }) }
        private func copy(_ values: [String]) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(values.joined(separator: "\n"), forType: .string)
        }
    }
}
