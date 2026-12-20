import Foundation

extension Source {
    // All local file entry points share these checks. Never follow a web URL
    // provided by a drag or treat its contents as a path on the Mac.
    @concurrent
    package static func open(_ url: URL) async throws -> Source {
        if !url.isFileURL {
            return .magnet(try validatedMagnet(url.absoluteString))
        }
        guard url.pathExtension.lowercased() == "torrent",
              ["", "localhost"].contains(url.host?.lowercased() ?? "")
        else { throw ClientError.invalidSource }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw ClientError.invalidSource }
        try Task.checkCancellation()
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard !data.isEmpty else { throw ClientError.invalidSource }
        return .file(data)
    }

    package static func validatedMagnet(_ text: String) throws -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.lowercased().hasPrefix("magnet:?"), !value.contains(where: \.isNewline),
              let items = URLComponents(string: value)?.queryItems,
              items.contains(where: { item in
                  guard item.name.lowercased() == "xt", let target = item.value?.lowercased() else { return false }
                  return ["urn:btih:", "urn:btmh:"].contains { target.hasPrefix($0) && target.count > $0.count }
              }) else { throw ClientError.invalidSource }
        // Keep the original escaped tracker URLs, display name and '+' characters.
        return "magnet:" + value.dropFirst("magnet:".count)
    }
}
