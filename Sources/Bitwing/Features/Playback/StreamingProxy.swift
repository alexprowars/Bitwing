import Foundation
import Network
import TorrentKit

@MainActor
final class StreamingProxy {
    private let api: API
    private let hash: String
    let file: ContentFile
    private let path: String
    private let mime: String
    private let blockSize: Int64
    private var running: Task<Void, Never>?
    private var connections = 0
    private(set) var lastUse = ContinuousClock.now
    var onError: ((any Error) -> Void)?

    func isBound(to server: Connection) -> Bool { api.isBound(to: server) }

    init(api: API, hash: String, file: ContentFile, bufferMiB: Int = 2) throws {
        guard file.readyForMac, file.size > 0, let mime = file.videoMIME else { throw ClientError.files }
        self.api = api
        self.hash = hash
        self.file = file
        self.mime = mime
        let size = Int64(max(1, min(8, bufferMiB))) * 1024 * 1024
        blockSize = min(size, API.maxStreamBlockSize)
        // Never put credentials, remote URLs, hashes or untrusted filenames into player history.
        path = "/\(UUID().uuidString)/video.\(file.videoExtension)"
    }

    func start() async throws -> URL {
        _ = try await api.fileBlock(file, hash: hash, bytes: 0..<1)
        try Task.checkCancellation()
        let listener = try NetworkListener(using: .parameters { TCP() }
            .localEndpoint(.hostPort(host: .ipv4(.loopback), port: .any))
            .requiredInterfaceType(.loopback))
        let (ports, ready) = AsyncThrowingStream<UInt16, Error>.makeStream()
        listener.onStateUpdate { listener, state in
            switch state {
            case .ready:
                if let port = listener.port { ready.yield(port.rawValue) }
                ready.finish()
            case .failed(let error), .waiting(let error): ready.finish(throwing: error)
            case .cancelled: ready.finish()
            default: break
            }
        }
        running = Task { [weak self] in
            defer { ready.finish() }
            do {
                try await listener.run { connection in
                    guard let self, self.running != nil, self.connections < 6,
                          let port = listener.port else { return }
                    self.connections += 1
                    defer { self.connections -= 1 }
                    await self.serve(connection, port: port.rawValue)
                }
            } catch {
                ready.finish(throwing: error)
                if !Task.isCancelled { self?.onError?(error) }
            }
        }
        do {
            for try await port in ports {
                try Task.checkCancellation()
                if let url = URL(string: "http://127.0.0.1:\(port)" + path) { return url }
            }
            throw ClientError.port
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        running?.cancel()
        running = nil
        onError = nil
    }

    deinit { running?.cancel() }

    private func serve(_ connection: NetworkConnection<TCP>, port: UInt16) async {
        do {
            let header = try await Self.readHeader(connection)
            let request = try StreamRequest(header, path: path, port: port, size: file.size)
            lastUse = .now
            let response = request.response(size: file.size, mime: mime)
            if request.head {
                try await connection.send(response, endOfStream: true)
                return
            }
            var offset = request.bytes.lowerBound
            while offset < request.bytes.upperBound {
                try Task.checkCancellation()
                guard running != nil else { return }
                let end = offset + min(blockSize, request.bytes.upperBound - offset)
                let data: Data
                do {
                    data = try await api.fileBlock(file, hash: hash, bytes: offset..<end)
                } catch {
                    if !Task.isCancelled && running != nil { onError?(error) }
                    if offset == request.bytes.lowerBound { throw StreamRequest.Failure.upstream }
                    return
                }
                try Task.checkCancellation()
                if offset == request.bytes.lowerBound { try await connection.send(response) }
                try await connection.send(data, endOfStream: end == request.bytes.upperBound)
                lastUse = .now
                offset = end
            }
        } catch let failure as StreamRequest.Failure {
            try? await connection.send(failure.response(size: file.size), endOfStream: true)
        } catch {
            // Players close an in-flight connection on every seek.
        }
    }

    private nonisolated static func readHeader(_ connection: NetworkConnection<TCP>) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                let separator = Data("\r\n\r\n".utf8)
                var buffer = Data()
                while buffer.count < 16384 {
                    let part = try await connection.receive(atMost: 16384 - buffer.count)
                    buffer.append(part.content)
                    if let boundary = buffer.range(of: separator) {
                        return String(decoding: buffer[..<boundary.lowerBound], as: UTF8.self)
                    }
                    if part.metadata.endOfStream || part.content.isEmpty { break }
                }
                throw StreamRequest.Failure.malformed
            }
            group.addTask {
                try await Task.sleep(for: .seconds(10))
                throw StreamRequest.Failure.malformed
            }
            defer { group.cancelAll() }
            guard let header = try await group.next() else { throw CancellationError() }
            return header
        }
    }
}

extension ContentFile {
    var videoExtension: String { (name as NSString).pathExtension.lowercased() }
    var videoMIME: String? {
        switch videoExtension {
        case "mkv": "video/x-matroska"
        case "mp4", "m4v": "video/mp4"
        case "mov": "video/quicktime"
        case "webm": "video/webm"
        case "avi": "video/x-msvideo"
        case "ts", "m2ts", "mts": "video/mp2t"
        case "mpeg", "mpg", "vob": "video/mpeg"
        case "wmv": "video/x-ms-wmv"
        case "flv": "video/x-flv"
        case "ogv": "video/ogg"
        default: nil
        }
    }
}
