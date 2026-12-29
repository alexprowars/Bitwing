import Foundation

/// A single request for one capability URL. No player-supplied path, query or
/// header is forwarded to qBittorrent. Each response closes its connection.
struct StreamRequest {
    let head: Bool
    let partial: Bool
    let bytes: Range<Int64>

    enum Failure: String, Error {
        case malformed = "400 Bad Request"
        case forbidden = "404 Not Found"
        case method = "405 Method Not Allowed"
        case range = "416 Range Not Satisfiable"
        case upstream = "502 Bad Gateway"

        func response(size: Int64) -> Data {
            var fields = "HTTP/1.1 \(rawValue)\r\n"
            if self == .range { fields += "Content-Range: bytes */\(size)\r\n" }
            if self == .method { fields += "Allow: GET, HEAD\r\n" }
            return Data((fields + "Content-Length: 0\r\nConnection: close\r\n\r\n").utf8)
        }
    }

    init(_ header: String, path: String, port: UInt16, size: Int64) throws {
        let lines = header.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count == 3, ["HTTP/1.0", "HTTP/1.1"].contains(parts[2]) else { throw Failure.malformed }
        guard parts[1] == path else { throw Failure.forbidden }
        guard parts[0] == "GET" || parts[0] == "HEAD" else { throw Failure.method }
        head = parts[0] == "HEAD"
        var host: String?
        var range: String?
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { throw Failure.malformed }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch line[..<colon].lowercased() {
            case "host":
                guard host == nil else { throw Failure.malformed }
                host = value
            case "range":
                guard range == nil else { throw Failure.range }
                range = value
            case "origin", "transfer-encoding": throw Failure.forbidden
            case "content-length" where value != "0": throw Failure.malformed
            default: break
            }
        }
        guard host == "127.0.0.1:\(port)" else { throw Failure.forbidden }
        partial = range != nil
        bytes = try range.map { try Self.parse($0, size: size) } ?? 0..<size
    }

    private static func parse(_ range: String, size: Int64) throws -> Range<Int64> {
        guard size > 0, range.lowercased().hasPrefix("bytes=") else { throw Failure.range }
        let bounds = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2, bounds.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } })
        else { throw Failure.range }
        if bounds[0].isEmpty {
            guard let suffix = Int64(bounds[1]), suffix > 0 else { throw Failure.range }
            return max(0, size - suffix)..<size
        }
        guard let start = Int64(bounds[0]), start < size else { throw Failure.range }
        if bounds[1].isEmpty { return start..<size }
        guard let end = Int64(bounds[1]), end >= start else { throw Failure.range }
        return start..<(min(end, size - 1) + 1)
    }

    func response(size: Int64, mime: String) -> Data {
        var fields = partial ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n"
        if partial { fields += "Content-Range: bytes \(bytes.lowerBound)-\(bytes.upperBound - 1)/\(size)\r\n" }
        fields += "Content-Type: \(mime)\r\nContent-Length: \(bytes.count)\r\nAccept-Ranges: bytes\r\n"
        fields += "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        return Data(fields.utf8)
    }
}
