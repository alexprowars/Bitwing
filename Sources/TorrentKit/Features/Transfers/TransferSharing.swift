import Foundation

package enum TransferFailure: LocalizedError, Equatable, Sendable {
    case queueDisabled, exportUnavailable, noMagnet

    package var errorDescription: String? {
        switch self {
        case .queueDisabled: L("Очередь отключена. В настройках сервера откройте BitTorrent и включите «Использовать очередь торрентов».")
        case .exportUnavailable: L("Не удалось экспортировать .torrent. Проверьте, получены ли метаданные раздачи.")
        case .noMagnet: L("Сервер не вернул magnet-ссылку для одной из выбранных раздач.")
        }
    }
}

extension Transfer {
    package static func magnets(for items: [Transfer]) throws -> String {
        guard !items.isEmpty else { throw ClientError.selection }
        return try items.map { item in
            guard let magnet = try? Source.validatedMagnet(item.magnetURI) else { throw TransferFailure.noMagnet }
            return magnet
        }.joined(separator: "\n")
    }

    // Keep an untrusted torrent name to one visible filename component, with room for a suffix.
    package var exportName: String {
        let invalid = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:\\"))
        let clean = name.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let stem = clean.lowercased().hasSuffix(".torrent") ? String(clean.dropLast(8)) : clean
        var short = ""
        for character in stem {
            if short.utf8.count + character.utf8.count > 210 { break }
            short.append(character)
        }
        return (short.isEmpty ? (API.validHash(id) ? id : "Bitwing") : short) + ".torrent"
    }
}
