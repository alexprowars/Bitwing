import Foundation

package enum StreamError: LocalizedError, Equatable, Sendable {
    case unavailable, range

    package var errorDescription: String? {
        switch self {
        case .unavailable:
            L("Файл недоступен. Проверьте, что он скачан и на сервере установлен qBittorrent 5.3.1 или новее.")
        case .range:
            L("Сервер не вернул запрошенный фрагмент файла. Проверьте поддержку HTTP Range на сервере и прокси.")
        }
    }
}

extension API {
    // One bounded read per write to the player. A proxy ignoring Range must never
    // cause URLSession to buffer the entire file, even on the first one-byte probe.
    package static let maxStreamBlockSize: Int64 = 8 * 1024 * 1024

    @concurrent package func fileBlock(_ file: ContentFile, hash: String, bytes: Range<Int64>) async throws -> Data {
        guard bytes.lowerBound >= 0, bytes.upperBound <= file.size, !bytes.isEmpty,
              bytes.upperBound - bytes.lowerBound <= Self.maxStreamBlockSize else { throw ClientError.files }
        var request = try fileRequest(file, hash: hash)
        let range = "\(bytes.lowerBound)-\(bytes.upperBound - 1)"
        request.setValue("bytes=" + range, forHTTPHeaderField: "Range")
        let task = session.dataTask(with: try await routed(request))
        let (body, writer) = AsyncThrowingStream<Data, Error>.makeStream()
        task.delegate = BlockReceiver(contentRange: "bytes \(range)/\(file.size)", writer: writer)
        try Task.checkCancellation()
        task.resume()
        defer { task.cancel() }
        var result = Data()
        let count = bytes.count
        for try await part in body {
            guard part.count <= count - result.count else { throw StreamError.range }
            result.append(part)
        }
        try Task.checkCancellation()
        guard result.count == count else { throw StreamError.range }
        return result
    }
}

private final class BlockReceiver: NSObject, URLSessionDataDelegate {
    let contentRange: String
    let writer: AsyncThrowingStream<Data, Error>.Continuation

    init(contentRange: String, writer: AsyncThrowingStream<Data, Error>.Continuation) {
        self.contentRange = contentRange
        self.writer = writer
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let http = response as? HTTPURLResponse
        let error: any Error
        switch http?.statusCode ?? 0 {
        case 206 where http?.value(forHTTPHeaderField: "Content-Range") == contentRange &&
            (http?.value(forHTTPHeaderField: "Content-Encoding") ?? "identity") == "identity" &&
            http?.mimeType != "text/html":
            completionHandler(.allow)
            return
        case 200...299: error = StreamError.range
        case 300...399: error = ClientError.redirect
        case 401, 403: error = ClientError.unauthorized
        case 404, 409: error = StreamError.unavailable
        case 416: error = StreamError.range
        case 0: error = ClientError.response
        case let code: error = ClientError.http(code)
        }
        writer.finish(throwing: error)
        completionHandler(.cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        writer.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        writer.finish(throwing: error)
    }
}
