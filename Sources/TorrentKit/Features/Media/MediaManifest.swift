import Foundation
import MediaNameParser

package struct MediaVideo: Identifiable, Sendable {
    package struct Subtitle: Sendable {
        let file: ContentFile
        let suffix: String
    }
    package let file: ContentFile
    package let subtitles: [Subtitle]
    package let part: Int?
    package let absolute: Int?
    package let uncertain: Bool
    package var included: Bool
    package var season: Int?
    package var episode: Int?
    package var episodeEnd: Int?
    package var id: Int { file.index }
    package var directory: String { (file.name as NSString).deletingLastPathComponent }
}

/// One search per work, including all its seasons. Positions returned by the parser
/// must be translated back to the file indices supplied by this particular server.
package struct MediaGroup: Identifiable, Sendable {
    package let id: Int
    package let query: String
    package let year: Int?
    package let kind: MediaKind
    package var videos: [MediaVideo]

    private struct Key: Hashable {
        let kind: MediaKind
        let title: String
        let year: Int?
        let separate: Int?
    }

    // A season folder and its episode files may carry their own IDs. Only the
    // series ID is valid as a direct TV search, even if the series root is absent.
    private static func titleID(in path: String, kind: MediaKind) -> String? {
        guard let range = path.range(of: #"\[tmdbid-[0-9]+\]"#, options: [.caseInsensitive, .regularExpression])
        else { return nil }
        if kind == .tv {
            guard path[range.upperBound...].contains("/") else { return nil }
            let folder = (String(path[..<range.lowerBound]) as NSString).lastPathComponent
            if folder.range(of: #"(?i)^\s*(?:season|сезон|s)[ ._-]*\d+\s*$"#, options: .regularExpression) != nil {
                return nil
            }
        }
        return path[range].filter(\.isNumber)
    }

    package static func parse(_ files: [ContentFile]) throws -> [MediaGroup] {
        guard Set(files.map(\.index)).count == files.count, files.allSatisfy({ $0.index >= 0 }) else {
            throw ClientError.files
        }
        let parsed = MediaNameParser.parse(files.map(\.name))
        var links = [Int: [MediaVideo.Subtitle]]()
        for (offset, item) in parsed.enumerated() where item.role == .subtitle && files[offset].priority > 0 {
            guard let video = item.videoIndex else { continue }
            let flags = [item.language, item.forced == true ? "forced" : nil,
                         item.path.range(of: #"[. _-]sdh[. _-]"#, options: [.regularExpression, .caseInsensitive]) != nil ? "sdh" : nil]
            let suffix = flags.compactMap { $0 }.map { "." + $0 }.joined()
            links[video, default: []].append(.init(file: files[offset], suffix: suffix))
        }

        var groups = [MediaGroup]()
        var slots = [Key: Int]()
        for (offset, item) in parsed.enumerated() where files[offset].priority > 0 {
            guard [.movie, .part, .episode, .review].contains(item.role) else { continue }
            let kind: MediaKind = item.role == .movie || item.role == .part ? .movie : .tv
            let file = files[offset]
            var query = titleID(in: file.name, kind: kind).map { "#" + $0 } ?? item.title ?? ""
            // Never use a raw torrent name, URL or unbounded token as an automatic query.
            if query.count > 150 || query.range(of: #"(?i)https?:|magnet:|[/\\?&=]|[a-z0-9_-]{40,}"#,
                                                options: .regularExpression) != nil { query = "" }
            let year = kind == .movie ? item.year ?? item.folderYear : nil
            let key = Key(kind: kind, title: query.lowercased(), year: year,
                          separate: item.role == .movie ? file.index : nil)
            let slot = slots[key] ?? groups.count
            if slot == groups.count {
                slots[key] = slot
                groups.append(MediaGroup(id: file.index, query: query, year: year, kind: kind, videos: []))
            }
            let unsafe = item.issues.contains { ![.missingSeason, .missingYear, .multipleEpisodes].contains($0) }
            let video = MediaVideo(file: file, subtitles: links[offset] ?? [], part: item.part,
                                   absolute: item.absolute, uncertain: item.review, included: !unsafe,
                                   season: item.season, episode: item.episode ?? item.unresolvedNumber.flatMap(Int.init),
                                   episodeEnd: item.episodeEnd)
            groups[slot].videos.append(video)
        }
        for i in groups.indices {
            groups[i].videos.sort { $0.file.name.localizedStandardCompare($1.file.name) == .orderedAscending }
        }
        return groups
    }
}

package enum MediaError: LocalizedError {
    case unsafePath, collision(String), mapping, stale, unconfirmed

    package var errorDescription: String? {
        switch self {
        case .unsafePath: L("Недопустимый или слишком длинный путь. Проверьте имена.")
        case .collision(let path): L("Путь уже занят или выбран дважды — %@", path)
        case .mapping: L("Выберите сезон и существующие серии для всех отмеченных файлов.")
        case .stale: L("Состав раздачи изменился. Откройте мастер заново.")
        case .unconfirmed: L("Сервер не подтвердил новые пути. Обновите список файлов.")
        }
    }
}

/// From this point on the UI must not retry the original add operation.
package enum MediaSubmissionError: LocalizedError {
    case unknown, rename(String), start(String)

    package var errorDescription: String? {
        switch self {
        case .unknown: L("Добавление уже отправлено. Проверьте раздачу на сервере и продолжите через мастер TMDB.")
        case .rename(let reason):
            L("Раздача добавлена с остановкой. %@ Продолжите через мастер TMDB в меню раздачи.", reason)
        case .start(let reason):
            L("Пути проверены, но запуск не подтверждён. Проверьте состояние раздачи. %@", reason)
        }
    }
}

package struct MediaNamingOptions: Sendable {
    package let createMovieFolder: Bool
    package let includeSeasonAndEpisodeIDs: Bool

    package init(createMovieFolder: Bool = true, includeSeasonAndEpisodeIDs: Bool = false) {
        self.createMovieFolder = createMovieFolder
        self.includeSeasonAndEpisodeIDs = includeSeasonAndEpisodeIDs
    }
}

package struct MediaChange: Identifiable, Sendable {
    package let file: ContentFile
    package let path: String
    package let titleID: Int
    package let seasonID: Int?
    package let episodeIDs: [Int]
    package var id: Int { file.index }
    package var changed: Bool { file.name != path }

    private static func clean(_ name: String, limit: Int) throws -> String {
        let unsafe = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let trim = CharacterSet(charactersIn: " .-").union(.whitespacesAndNewlines)
        let text = name.components(separatedBy: unsafe).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var value = ""
        for character in text {
            guard value.utf8.count + character.utf8.count <= limit else { break }
            value.append(character)
        }
        value = value.trimmingCharacters(in: trim)
        guard !value.isEmpty else { throw MediaError.unsafePath }
        return value
    }

    private static func fileTitle(_ title: TMDBTitle) throws -> String {
        let limit = 128
        let localized = try clean(title.title, limit: limit)
        guard let alternate = title.originalForNaming,
              let original = try? clean(alternate, limit: limit),
              localized.caseInsensitiveCompare(original) != .orderedSame else { return localized }

        // Share the existing UTF-8 budget, leaving room for the space and both parentheses.
        let available = limit - 3
        let primary = try clean(localized, limit: max(80, available - original.utf8.count))
        guard let secondary = try? clean(original, limit: available - primary.utf8.count) else { return localized }
        return "\(primary) (\(secondary))"
    }

    package static func make(video: MediaVideo, title: TMDBTitle, season: TMDBSeason?,
                             naming: MediaNamingOptions = .init()) throws -> [Self] {
        let name = try fileTitle(title)
        let root = name + (title.year.map { " (\($0))" } ?? "") + " [tmdbid-\(title.id)]"
        let base: String
        var episodeIDs = [Int]()
        if title.kind == .movie {
            let directory = naming.createMovieFolder ? root + "/" : ""
            base = directory + root + (video.part.map { " - part\($0)" } ?? "")
        } else {
            guard let season, season.seasonNumber == video.season, let first = video.episode,
                  first > 0 else { throw MediaError.mapping }
            let last = video.episodeEnd ?? first
            guard last >= first, last - first < season.episodes.count else { throw MediaError.mapping }
            let episodes = season.episodes.filter { (first...last).contains($0.episodeNumber) }
                .sorted { $0.episodeNumber < $1.episodeNumber }
            guard episodes.count == last - first + 1 else { throw MediaError.mapping }
            episodeIDs = episodes.map(\.id)
            let s = String(format: "%02ld", season.seasonNumber)
            var code = "S\(s)E" + String(format: "%02ld", first)
            if last > first { code += "-E" + String(format: "%02ld", last) }
            let label = episodes.count == 1 ? try? clean(episodes[0].name, limit: 68) : nil
            let seasonTag = naming.includeSeasonAndEpisodeIDs ? " [tmdbid-\(season.id)]" : ""
            // A range represents several distinct episode IDs, not one episode.
            let episodeTag = naming.includeSeasonAndEpisodeIDs && episodes.count == 1
                ? " [tmdbid-\(episodes[0].id)]" : ""
            base = "\(root)/Season \(s)\(seasonTag)/\(name) \(code)" + (label.map { " - " + $0 } ?? "") + episodeTag
        }
        func change(_ file: ContentFile, suffix: String) -> Self {
            let ext = (file.name as NSString).pathExtension
            return MediaChange(file: file, path: base + suffix + "." + ext, titleID: title.id,
                               seasonID: title.kind == .tv ? season?.id : nil, episodeIDs: episodeIDs)
        }
        return [change(video.file, suffix: "")] + video.subtitles.map { change($0.file, suffix: $0.suffix) }
    }
}
