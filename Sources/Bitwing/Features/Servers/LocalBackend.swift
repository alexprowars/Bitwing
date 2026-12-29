import Darwin
import Foundation
import TorrentKit

/// One owner across the main window, search tabs and temporary All Servers stores.
/// Switching UI profiles never stops a running torrent session.
actor LocalBackend {
    static let shared = LocalBackend()
    private struct Running {
        let process: Process
        let port: UInt16
    }

    private let root: URL
    private let package: EnginePackage?
    private var installation: Task<URL, Error>?
    private var starting = [UUID: Task<UInt16, Error>]()
    private var running = [UUID: Running]()
    private var forgotten = Set<UUID>()
    private var quitting = false

    init(root: URL = URL.applicationSupportDirectory.appending(path: "Bitwing/Local"),
         package: EnginePackage? = nil) {
        self.root = root
        self.package = package
    }

    private func executable(progress: Progress?) async throws -> URL {
        if let installation { return try await installation.value }
        let package = try package ?? EnginePackage.current()
        progress?.totalUnitCount = package.size
        let task = Task { try await package.install(in: root.appending(component: "Engines"), progress: progress) }
        installation = task
        defer { installation = nil }
        return try await task.value
    }

    // Read-only background checks must not install or launch an inactive engine.
    func runningPort(for server: Connection) throws -> UInt16 {
        guard !quitting, starting[server.id] == nil, let current = running[server.id],
              current.process.isRunning else { throw CancellationError() }
        return current.port
    }

    func port(for server: Connection, progress: Progress? = nil) async throws -> UInt16 {
        try Task.checkCancellation()
        guard server.isLocal, !quitting, !forgotten.contains(server.id) else { throw CancellationError() }
        if let task = starting[server.id] { return try await task.value }
        if let current = running[server.id], current.process.isRunning { return current.port }
        let task = Task { try await launch(server, progress: progress) }
        starting[server.id] = task
        defer { starting[server.id] = nil }
        return try await task.value
    }

    private func launch(_ server: Connection, progress: Progress?) async throws -> UInt16 {
        guard case .apiKey(let key) = server.authentication else { throw ClientError.credentials }
        let executable = try await executable(progress: progress)
        if let progress { progress.completedUnitCount = progress.totalUnitCount }
        try Task.checkCancellation()
        let folder = profile(server.id)
        try Self.configure(folder, key: key)
        let port = try Self.freePort()
        let process = Process()
        process.executableURL = executable
        process.currentDirectoryURL = folder
        process.arguments = ["--profile=" + folder.path, "--webui-port=\(port)", "--confirm-legal-notice"]
        // qBittorrent prints its temporary admin password to stdout. Never log it.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        process.environment = ProcessInfo.processInfo.environment.filter {
            ["HOME", "USER", "LOGNAME", "TMPDIR", "PATH", "LANG", "LC_ALL"].contains($0.key)
        }
        process.environment?["BITWING_PARENT_PID"] = String(getpid())
        try process.run()
        let instance = Running(process: process, port: port)
        running[server.id] = instance
        do {
            let deadline = ContinuousClock.now + .seconds(45)
            while process.isRunning, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(150))
                // A vacant port can be taken between bind and launch. Never probe
                // another listener with a bearer key, even on the loopback interface.
                if try Self.listening(instance), process.isRunning { return port }
            }
            throw EngineError.startup
        } catch {
            if running.removeValue(forKey: server.id) != nil, process.isRunning { process.terminate() }
            throw error
        }
    }

    private func profile(_ id: UUID) -> URL {
        root.appending(path: "Profiles").appending(component: id.uuidString)
    }

    static func configure(_ profile: URL, key: String?) throws {
        let fs = FileManager.default
        let folder = profile.appending(path: "qBittorrent/config")
        try fs.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = folder.appending(component: "lockfile")
        if let contents = try? String(contentsOf: lock, encoding: .utf8),
           let line = contents.split(separator: "\n").first, let pid = Int32(line), pid > 0,
           kill(pid, 0) == 0 { throw EngineError.busy }
        // Qt 6 writes INI on macOS with --profile. After an interrupted write,
        // qBittorrent gives qBittorrent_new.ini precedence over the normal file.
        for file in ["qBittorrent.ini", "qBittorrent_new.ini"] {
            let url = folder.appending(component: file)
            var settings = "[Meta]\nMigrationVersion=12\n"
            if fs.fileExists(atPath: url.path) {
                settings = try String(contentsOf: url, encoding: .utf8)
                if settings.isEmpty && file.contains("_new") { continue }
                var skip = false
                settings = settings.components(separatedBy: .newlines).filter { line in
                    let value = line.trimmingCharacters(in: .whitespaces)
                    if value.hasPrefix("[") { skip = value == "[WebUI]" }
                    return !skip
                }.joined(separator: "\n")
            } else if file.contains("_new") || key == nil { continue }
            // Replace the entire managed section, preserving BitTorrent, RSS and
            // other user settings. Restrict HTTP before the very first launch.
            settings += """

            [WebUI]
            Enabled=true
            Address=127.0.0.1
            ServerDomains=127.0.0.1
            LocalHostAuth=true
            AuthSubnetWhitelistEnabled=false
            UseUPnP=false
            CSRFProtection=true
            HostHeaderValidation=true
            APIKey=\(key ?? "")

            """
            try settings.write(to: url, atomically: true, encoding: .utf8)
            try fs.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    private static func freePort() throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw EngineError.startup }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        var size = socklen_t(address.sin_len)
        let ok = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, size) == 0 && getsockname(fd, $0, &size) == 0
            }
        }
        guard ok else { throw EngineError.startup }
        return UInt16(bigEndian: address.sin_port)
    }

    private static func listening(_ instance: Running) throws -> Bool {
        let probe = Process()
        probe.executableURL = URL(filePath: "/usr/sbin/lsof")
        probe.arguments = ["-nP", "-a", "-p", String(instance.process.processIdentifier),
                           "-iTCP:\(instance.port)", "-sTCP:LISTEN", "-Fn"]
        let pipe = Pipe()
        probe.standardOutput = pipe
        probe.standardError = FileHandle.nullDevice
        try probe.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        probe.waitUntilExit()
        let names = String(decoding: data, as: UTF8.self).split(separator: "\n").filter { $0.hasPrefix("n") }
        guard !names.isEmpty else { return false }
        guard names == ["n127.0.0.1:\(instance.port)"] else { throw EngineError.startup }
        return true
    }

    func forget(_ id: UUID) async {
        guard forgotten.insert(id).inserted else { return }
        starting[id]?.cancel()
        if starting.count == 1, starting[id] != nil { installation?.cancel() }
        if let instance = running.removeValue(forKey: id) { await Self.stop([instance]) }
        if FileManager.default.fileExists(atPath: profile(id).path) {
            try? Self.configure(profile(id), key: nil)
        }
    }

    func shutdown() async {
        quitting = true
        for task in starting.values { task.cancel() }
        installation?.cancel()
        let instances = running
        running.removeAll()
        await Self.stop(Array(instances.values))
        for (id, instance) in instances where !instance.process.isRunning {
            try? Self.configure(profile(id), key: nil)
        }
    }

    private static func stop(_ instances: [Running]) async {
        // qBittorrent handles SIGTERM through its normal Qt exit path, including
        // saving resume data. Only signal child processes that we started.
        for instance in instances where instance.process.isRunning { instance.process.terminate() }
        let deadline = ContinuousClock.now + .seconds(15)
        while instances.contains(where: { $0.process.isRunning }), ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
        }
    }
}
