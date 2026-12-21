import CryptoKit
import Foundation
import TorrentKit

enum EngineError: LocalizedError {
    case download, integrity, install, startup, busy, folder

    var errorDescription: String? {
        switch self {
        case .download: L("Не удалось скачать qbittorrent-nox. Проверьте подключение к интернету и повторите попытку.")
        case .integrity: L("Не удалось проверить подлинность qbittorrent-nox. Запуск отменён.")
        case .install: L("Не удалось установить qbittorrent-nox. Проверьте свободное место и права доступа.")
        case .startup: L("Локальный qBittorrent не запустился. Повторите попытку.")
        case .busy: L("Этот локальный профиль уже используется другим процессом.")
        case .folder: L("Выберите доступную для записи папку на этом Mac.")
        }
    }
}

private final class EngineDownload: NSObject, URLSessionDownloadDelegate {
    let size: Int64
    let progress: Progress?
    init(size: Int64, progress: Progress?) {
        self.size = size
        self.progress = progress
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme == "https" ? request : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > size || totalBytesExpectedToWrite > size { downloadTask.cancel() }
        progress?.completedUnitCount = totalBytesWritten
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

// The signed Bitwing bundle pins both the archive and the executable containing
// the code signature. No checksums or commands are accepted from the download site.
struct EnginePackage: Sendable {
    static let version = "5.3.1"
    static let filename = "BitwingEngine-\(version)-arm64.zip"
    static let executablePath = "Contents/MacOS/qbittorrent-nox"

    let source: URL
    let size: Int64
    let archiveHash: String
    let executableHash: String
    var upstreamImage = false

    static func current() throws -> Self {
        let bundle = Bundle.main
        if let info = bundle.object(forInfoDictionaryKey: "BitwingEngine") as? [String: Any],
           let archive = info["archive"] as? String, let binary = info["executable"] as? String,
           let size = info["size"] as? Int, let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String,
           let url = URL(string: "https://github.com/alexprowars/Bitwing/releases/download/v\(version)/\(filename)") {
            var source = url
            #if !BITWING_UPDATES
            // A local make engine + make app can be exercised before publishing a release.
            let sibling = bundle.bundleURL.deletingLastPathComponent().appending(component: filename)
            if FileManager.default.fileExists(atPath: sibling.path) { source = sibling }
            #endif
            return EnginePackage(source: source, size: Int64(size), archiveHash: archive, executableHash: binary)
        }
        #if BITWING_UPDATES
        throw EngineError.integrity
        #else
        // Offline SwiftPM builds have no release manifest. Pin the upstream macOS
        // GUI=OFF artifact from the release-5.3.1 commit, never a moving nightly.
        return EnginePackage(
            source: URL(string: "https://nightly.link/qbittorrent/qBittorrent/actions/artifacts/14903587117.zip")!,
            size: 46_435_946, archiveHash: "3c511685fd3501627fb5b04cee93dd2480281c70150bf32fed25072aafb742e9",
            executableHash: "9a6aed0eb1ce2c3bb004aa5662e64374cefc0de9cc69ccfb63111f85d23e8eb0",
            upstreamImage: true)
        #endif
    }

    private func digest(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func verify(_ app: URL) throws {
        let binary = app.appending(path: Self.executablePath)
        guard FileManager.default.isExecutableFile(atPath: binary.path),
              try digest(binary) == executableHash else { throw EngineError.integrity }
        do { try Self.run("/usr/bin/codesign", ["--verify", "--strict", "--deep", app.path]) }
        catch { throw EngineError.integrity }
    }

    private func fetch(to archive: URL, progress: Progress?) async throws {
        if source.isFileURL {
            try FileManager.default.copyItem(at: source, to: archive)
        } else {
            guard source.scheme == "https" else { throw EngineError.download }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCredentialStorage = nil
            configuration.httpCookieStorage = nil
            configuration.timeoutIntervalForResource = 600
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            do {
                let delegate = EngineDownload(size: size, progress: progress)
                let (location, response) = try await session.download(from: source, delegate: delegate)
                defer { try? FileManager.default.removeItem(at: location) }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw EngineError.download }
                try FileManager.default.moveItem(at: location, to: archive)
            } catch {
                try Task.checkCancellation()
                throw EngineError.download
            }
        }
        let length = try archive.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let length, length == size, try digest(archive) == archiveHash else { throw EngineError.integrity }
    }

    private static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw EngineError.install }
    }

    @concurrent func install(in root: URL, progress: Progress?) async throws -> URL {
        let fs = FileManager.default
        let destination = root.appending(component: executableHash + ".app")
        try fs.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if fs.fileExists(atPath: destination.path), (try? verify(destination)) != nil {
            return destination.appending(path: Self.executablePath)
        }
        let stage = root.appending(component: UUID().uuidString)
        try fs.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fs.removeItem(at: stage) }
        let archive = stage.appending(component: "engine.zip")
        try await fetch(to: archive, progress: progress)
        try Task.checkCancellation()
        try Self.run("/usr/bin/ditto", ["-x", "-k", archive.path, stage.path])
        let app = stage.appending(component: "qbittorrent-nox.app")
        #if !BITWING_UPDATES
        if upstreamImage {
            let mount = stage.appending(component: "mount")
            try fs.createDirectory(at: mount, withIntermediateDirectories: false)
            try Self.run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen",
                "-mountpoint", mount.path, stage.appending(component: "qbittorrent-nox.dmg").path])
            defer { try? Self.run("/usr/bin/hdiutil", ["detach", mount.path]) }
            try fs.copyItem(at: mount.appending(component: app.lastPathComponent), to: app)
        }
        #endif
        try verify(app)
        try Task.checkCancellation()
        if fs.fileExists(atPath: destination.path) { _ = try fs.replaceItemAt(destination, withItemAt: app) }
        else { try fs.moveItem(at: app, to: destination) }
        return destination.appending(path: Self.executablePath)
    }
}
