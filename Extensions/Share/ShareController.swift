import AppKit
import UniformTypeIdentifiers

@objc(ShareController)
final class ShareController: NSViewController {
    private let label = NSTextField(wrappingLabelWithString: "Bitwing")
    private var started = false

    override func loadView() {
        let close = NSButton(title: NSLocalizedString("Закрыть", comment: ""), target: self, action: #selector(done))
        close.keyEquivalent = "\u{1b}"
        let stack = NSStackView(views: [label, close])
        stack.orientation = .vertical
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        stack.frame = NSRect(x: 0, y: 0, width: 350, height: 126)
        label.preferredMaxLayoutWidth = 310
        view = stack
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard !started else { return }
        started = true
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        guard providers.count == 1, let provider = providers.first else { fail(); return }
        let torrentTypes = ["org.bittorrent.torrent", "com.bittorrent.torrent"]
        let types = [UTType.fileURL.identifier, UTType.url.identifier, UTType.plainText.identifier] + torrentTypes
        guard let type = types.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) else { fail(); return }
        if torrentTypes.contains(type) {
            provider.loadDataRepresentation(forTypeIdentifier: type) { [weak self] data, _ in
                Task { @MainActor in
                    guard let data, !data.isEmpty else { self?.fail(); return }
                    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".torrent")
                    do { try data.write(to: file, options: [.atomic]); self?.open(file) }
                    catch { self?.fail() }
                }
            }
            return
        }
        provider.loadItem(forTypeIdentifier: type, options: nil) { [weak self] item, _ in
            let value: URL?
            if let url = item as? URL { value = url }
            else {
                let text = (item as? String) ?? (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
                value = text.flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
            Task { @MainActor in
                guard let value, (!value.isFileURL || type == UTType.fileURL.identifier) else { self?.fail(); return }
                self?.open(value)
            }
        }
    }

    private func open(_ url: URL) {
        let validFile = url.isFileURL && url.pathExtension.lowercased() == "torrent" &&
            ["", "localhost"].contains(url.host?.lowercased() ?? "")
        guard validFile || url.scheme?.lowercased() == "magnet" else { fail(); return }
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard app.pathExtension == "app", Bundle(url: app)?.bundleIdentifier == "local.torrent.mac" else { fail(); return }
        let config = NSWorkspace.OpenConfiguration()
        config.addsToRecentItems = false
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config) { [weak self] _, error in
            Task { @MainActor in
                if error == nil { self?.done() } else { self?.fail() }
            }
        }
    }

    private func fail() { label.stringValue = NSLocalizedString("Выберите файл .torrent или вставьте одну magnet-ссылку.", comment: "") }
    @objc private func done() { extensionContext?.completeRequest(returningItems: [], completionHandler: nil) }
}
