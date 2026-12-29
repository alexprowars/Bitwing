import Foundation

private final class FileProgressDelegate: NSObject, URLSessionDownloadDelegate {
    let report: @Sendable (Int64) -> Void
    init(_ report: @escaping @Sendable (Int64) -> Void) { self.report = report }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) { completionHandler(nil) }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        report(totalBytesWritten)
    }

    // download(for:delegate:) delivers the temporary file to the async caller.
    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {}
}

extension ContentFile {
    package var readyForMac: Bool { progress >= 1 && index >= 0 && size >= 0 }
    package var suggestedName: String {
        let leaf = name.split(separator: "/").last.map(String.init) ?? ""
        let cleaned = leaf.components(separatedBy: CharacterSet.controlCharacters.union(.init(charactersIn: ":\\")))
            .joined(separator: "_")
        return TransferCommand.validComponent(cleaned) && !cleaned.hasPrefix(".") ? cleaned : "Download-\(index)"
    }
}

extension API {
    func fileRequest(_ file: ContentFile, hash: String) throws -> URLRequest {
        guard Self.validHash(hash), file.readyForMac else { throw ClientError.files }
        var request = request("torrents/downloadFile", query: [
            .init(name: "hash", value: hash),
            .init(name: "file", value: String(file.index))
        ])
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue(nil, forHTTPHeaderField: "Range")
        return request
    }

    @concurrent package func downloadFile(
        _ file: ContentFile, hash: String, to target: URL,
        replace: Bool, report: @escaping @Sendable (Int64) -> Void
    ) async throws {
        guard target.isFileURL, !target.hasDirectoryPath else {
            throw ClientError.files
        }
        let request = try fileRequest(file, hash: hash)
        // A media transfer can take hours. Keep the short timeout for ordinary API calls.
        let config = session.configuration
        config.timeoutIntervalForResource = 7 * 86400
        config.timeoutIntervalForRequest = 90
        let stream = URLSession(configuration: config)
        defer { stream.finishTasksAndInvalidate() }
        let (temp, response) = try await stream.download(for: routed(request), delegate: FileProgressDelegate(report))
        let fs = FileManager.default
        defer { try? fs.removeItem(at: temp) }
        guard let http = response as? HTTPURLResponse else { throw ClientError.response }
        switch http.statusCode {
        case 200: break
        case 300...399: throw ClientError.redirect
        case 401, 403: throw ClientError.unauthorized
        case 409: throw OptionError.incomplete
        default: throw ClientError.http(http.statusCode)
        }
        let length = try fs.attributesOfItem(atPath: temp.path)[.size] as? NSNumber
        guard length?.int64Value == file.size else { throw OptionError.incomplete }
        guard http.mimeType != "text/html" || http.value(forHTTPHeaderField: "Content-Disposition") != nil else {
            throw ClientError.response
        }
        try Task.checkCancellation()
        // Stage on the destination volume. Do not expose partial files, use remote paths
        // or replace existing files in a folder selected for multiple downloads.
        let folder = try fs.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fs.removeItem(at: folder) }
        let staged = folder.appending(component: "payload")
        try fs.moveItem(at: temp, to: staged)
        try Task.checkCancellation()
        if replace && fs.fileExists(atPath: target.path) {
            _ = try fs.replaceItemAt(target, withItemAt: staged)
        } else {
            try fs.moveItem(at: staged, to: target)
        }
    }
}
