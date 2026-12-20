import AppKit
import SwiftUI
import UniformTypeIdentifiers
import TorrentKit

struct DefaultHandlers: View {
    private enum Kind: CaseIterable {
        case torrent, magnet

        var title: String {
            switch self {
            case .torrent: L("Файлы .torrent")
            case .magnet: L("Magnet-ссылки")
            }
        }

        private var torrentType: UTType {
            UTType(filenameExtension: "torrent") ?? UTType(importedAs: "org.bittorrent.torrent")
        }

        @MainActor var isDefault: Bool {
            let handler: URL?
            switch self {
            case .torrent: handler = NSWorkspace.shared.urlForApplication(toOpen: torrentType)
            case .magnet: handler = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "magnet:?")!)
            }
            return handler?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
        }

        @MainActor func setDefault() async throws {
            let app = Bundle.main.bundleURL
            switch self {
            case .torrent: try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: torrentType)
            case .magnet: try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "magnet")
            }
        }
    }

    @State private var assigned = Set<Kind>()
    @State private var setting: Kind?
    @State private var failed = false

    var body: some View {
        Section {
            ForEach(Kind.allCases, id: \.self) { kind in
                LabeledContent(kind.title) {
                    if assigned.contains(kind) {
                        Label("Bitwing", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    } else if setting == kind {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(L("Открывать в Bitwing")) { assign(kind) }
                            .disabled(setting != nil || Bundle.main.bundleURL.pathExtension != "app")
                            .accessibilityLabel(L("Открывать в Bitwing — %@", kind.title))
                    }
                }
            }
        } header: {
            Label(L("Приложение по умолчанию"), systemImage: "doc.badge.gearshape")
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .alert(L("Не удалось назначить Bitwing приложением по умолчанию."), isPresented: $failed) {
            Button(L("Закрыть")) {}
        }
    }

    private func refresh() {
        assigned = Set(Kind.allCases.filter { $0.isDefault })
    }

    private func assign(_ kind: Kind) {
        setting = kind
        Task {
            defer { setting = nil; refresh() }
            do { try await kind.setDefault() }
            catch { failed = !kind.isDefault && (error as NSError).code != NSUserCancelledError }
        }
    }
}
