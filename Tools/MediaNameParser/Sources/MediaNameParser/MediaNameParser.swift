import Foundation

/// Pure, release-scoped parser. No filesystem, catalogue, network or ordering assumptions.
public enum MediaNameParser {
    public static func parse(_ paths: [String]) -> [MediaName] {
        let entries = paths.map(Entry.init)
        let folders = Folder.contexts(entries)
        let videos = entries.indices.filter { entries[$0].isVideo }
        var result = entries.map { entry in
            var item = MediaName(path: entry.path, role: .other)
            if let disc = entry.discType {
                item.role = .disc
                item.discType = disc
            } else if Entry.subs.contains(entry.ext) {
                item.role = .subtitle
            }
            return item
        }
        for (path, group) in Dictionary(grouping: videos, by: { entries[$0].folder }) {
            let folder = folders[path] ?? Folder(path)
            let numbers = group.map { SequenceNumber(entries[$0].stem, folder: folder) }
            let candidates = numbers.compactMap { $0 }
            // Sequels often differ in both number and production year.
            let varyingYears = Set(group.compactMap { Pattern.year.first(entries[$0].stem)?.number(1) }).count > 1
            let supported = Dictionary(grouping: candidates, by: \.kind).mapValues { peers in
                (!varyingYears || folder.season != nil || peers.first?.kind == .range) &&
                    Set(peers.map(\.value)).count > 1 &&
                    (Set(peers.compactMap { $0.title?.key }).count <= 1 ||
                     (!path.isEmpty && peers.first?.kind == .prefix && folder.title != nil &&
                      (folder.season != nil || peers.count > 3)))
            }
            for (index, candidate) in zip(group, numbers) {
                let hasPeers = candidate.flatMap { supported[$0.kind] } == true
                result[index] = video(entries[index], folder: folder, number: candidate, supported: hasPeers)
            }
        }
        reconcile(&result)
        linkSubtitles(entries, &result)
        return result
    }

    private static func video(_ entry: Entry, folder: Folder, number: SequenceNumber?, supported: Bool) -> MediaName {
        var item = MediaName(path: entry.path, role: .movie)
        let name = entry.stem
        let parent = entry.folder.split(separator: "/").last?.lowercased() ?? ""
        if Pattern.sample.first(name) != nil || ["sample", "samples"].contains(parent) {
            item.role = .sample
            return item
        }
        if Pattern.extra.first(name) != nil || ["extras", "bonus", "trailers"].contains(parent) && Pattern.pair.first(name) == nil {
            item.role = .extra
            item.flag(.special)
            return item
        }
        let marker = name.seasonMarker
        let pair = Pattern.pair.first(name)
        let explicit = pair?.number(1) ?? pair?.number(2) ?? marker?.number(1) ?? marker?.number(2)
        item.season = explicit ?? folder.season
        if let explicit, let season = folder.season, season != explicit { item.flag(.seasonConflict) }
        if explicit == nil && folder.inferred { item.flag(.inferredSeason) }

        let years = Pattern.year.all(name).filter { !$0.before.trimmed.isEmpty }
        item.year = years.first?.number(1)
        item.folderYear = folder.year
        var title = name
        if let pair {
            item.role = .episode
            item.episode = pair.number(3)
            item.episodeEnd = pair.number(4)
            title = Pattern.leadingTag.replace(pair.before).separatorsTrimmed
            // Some releases repeat the episode as a sortable prefix or suffix.
            if let m = Pattern.leading.first(title), !m.after.trimmed.isEmpty,
               Pattern.dottedTitle.first(title) == nil,
               (m.number(1) == item.episode && m[1].hasPrefix("0") || supported && number?.kind == .prefix) {
                title = m.after
            }
            if let m = Pattern.trailing.first(title.trimmed), m[1].count == 3, m.number(1) == item.episode,
               !m.before.trimmed.isEmpty { title = m.before }
        } else if let m = Pattern.partTotal.first(name) {
            item.role = .part
            item.part = m.number(1)
            item.partCount = m.number(2)
            title = m.before
        } else if let m = Pattern.part.first(name) {
            item.role = .part
            item.part = m.number(1) ?? m.number(2)
            title = m.before
        } else if let m = Pattern.fraction.first(name), supported || folder.title != nil {
            item.role = .review
            item.unresolvedNumber = m[1]
            item.flag(.fractionalNumber)
            title = m.before
        } else if let m = Pattern.episode.first(name) ?? Pattern.serialPrefix.first(name)
                    ?? Pattern.serialSuffix.first(name) ?? Pattern.serialTotal.first(name) {
            item.role = .episode
            item.episode = m.number(1)
            if m.hit.numberOfRanges > 2 { item.episodeEnd = m.number(2) }
            title = m.before.trimmed.isEmpty ? (folder.title ?? m.after) : m.before
            if let season = title.seasonMarker { title = season.before }
        } else if let number, supported || number.kind == .range ||
                    (item.season != nil && number.supportedBySeason(marker)) {
            item.role = .episode
            item.episode = number.value
            item.episodeEnd = number.end
            title = number.title ?? ""
            if let season = title.seasonMarker { title = season.before }
            if number.kind == .range { item.year = nil }
            if number.kind == .bare, item.season == nil, folder.year == nil {
                item.role = .review
                item.unresolvedNumber = number.raw
                item.episode = nil
                item.flag(.ambiguousNumber)
            }
            if number.kind == .prefix, let root = folder.title,
               !title.key.hasPrefix(root.key), !root.key.hasPrefix(title.key) {
                title = root
            }
            if number.kind == .range && title.count <= 3 { title = folder.title ?? title }
            if Pattern.mistypedZero.first(name) != nil { item.flag(.ambiguousNumber) }
        } else if item.season != nil || Pattern.numberOnly.first(name) != nil && name.count < 4 {
            item.role = .review
            title = marker?.before ?? name
            item.flag(.missingEpisode)
        }

        if item.role == .movie && item.year != nil { title = Pattern.listIndex.replace(title) }
        item.title = title.cleanTitle ?? folder.title
        if item.role == .episode, let root = folder.title, let season = item.season,
           ((folder.inferred && explicit == nil) || item.title?.key == root.key + String(season)) { item.title = root }
        if item.title == nil { item.flag(.missingTitle) }
        if let t = item.title, Pattern.shortCode.first(t) != nil, (t == t.uppercased() || t.count <= 2), item.season == nil {
            item.flag(.shortTitle)
        }
        switch item.role {
        case .episode:
            if let n = item.episode, pair == nil, let interval = folder.interval,
               interval.contains(n), interval.lowerBound > 1 || interval.upperBound >= 100 || number?.raw.count == 4 {
                item.absolute = n
                item.episode = nil
                item.flag(.absoluteNumber)
            }
            if item.season == nil { item.flag(.missingSeason) }
            if item.episodeEnd != nil { item.flag(.multipleEpisodes) }
            if item.episode == 0 || item.season == 0 { item.flag(.special) }
        case .movie, .part:
            if item.year == nil && folder.year == nil { item.flag(.missingYear) }
            if let year = item.year, let other = folder.year, year != other { item.flag(.yearConflict) }
            if years.count > 1 || (years.isEmpty && Pattern.year.first(name) != nil) { item.flag(.ambiguousYear) }
        default: break
        }
        return item
    }

    private static func reconcile(_ items: inout [MediaName]) {
        let parts = items.indices.filter { items[$0].role == .part }
        for group in Dictionary(grouping: parts, by: { (items[$0].title ?? "").key + "/" + String(items[$0].year ?? 0) }).values {
            let numbers = group.compactMap { items[$0].part }.sorted()
            let complete = group.count > 1 && numbers == Array(1...group.count)
            for i in group {
                if complete && items[i].partCount == nil { items[i].partCount = group.count }
                if !complete || items[i].partCount != group.count { items[i].flag(.ambiguousPart) }
            }
        }

        let episodes = items.indices.filter { items[$0].role == .episode }
        if !episodes.isEmpty {
            for i in items.indices where items[i].role == .movie || items[i].role == .part {
                items[i].flag(.mixedContent)
            }
        }
        let numbered = episodes.filter { items[$0].season != nil && items[$0].episode != nil }
        let byNumber = Dictionary(grouping: numbered) { index in
            "\(items[index].season ?? 0)/\(items[index].episode ?? 0)"
        }
        for group in byNumber.values where group.count > 1 {
            for index in group { items[index].flag(.duplicateNumber) }
        }
    }

    private static let languageTag = Pattern(#"(?:^|[ ._\[(\-])(rus|eng|ukr|fra|ger|deu|jpn|ita|spa|ru|en|uk|рус|англ)(?=$|[\] )._-])"#)
    private static let forcedTag = Pattern(#"(?:^|[ \[._-])(?:forced|форс(?:ированные)?)(?=$|[\] ._-])"#)
    private static let sidecarSuffix = Pattern(#"(?:[ _.\[\]-]+(?:rus|eng|ukr|ger|deu|fra|spa|ita|jpn|ru|en|uk|рус|англ|forced|full|sdh|cc|\d{1,2})[\]]?)+$"#)

    private static func linkSubtitles(_ entries: [Entry], _ result: inout [MediaName]) {
        let subs = result.indices.filter { result[$0].role == .subtitle }
        guard !subs.isEmpty else { return }
        let videos = entries.indices.filter { entries[$0].isVideo && ![.sample, .extra].contains(result[$0].role) }
        let byStem = Dictionary(grouping: videos) { entries[$0].stem.key }
        for index in subs {
            let sub = entries[index]
            let stem = sidecarSuffix.replace(sub.stem)
            let exact = byStem[sub.stem.key] ?? byStem[stem.key] ?? []
            let local = exact.filter { entries[$0].folder == sub.folder }
            let matches = local.isEmpty ? exact : local
            var video: Int?
            if matches.count == 1 {
                video = matches[0]
            } else if matches.isEmpty, let m = Pattern.pair.first(sub.stem) {
                let season = m.number(1) ?? m.number(2)
                let candidates = videos.filter {
                    result[$0].season == season && result[$0].episode == m.number(3) && result[$0].episodeEnd == m.number(4)
                }
                if candidates.count == 1 { video = candidates[0] }
            } else if matches.isEmpty, let i = videos.first, videos.count == 1,
                      !stem.key.isEmpty && entries[i].stem.key.hasPrefix(stem.key) || languageTag.first(stem)?[0] == stem {
                video = i
            }
            result[index].videoIndex = video
            if video == nil { result[index].flag(.unmatchedSubtitle) }
            let directory = sub.folder.split(separator: "/").last.map(String.init) ?? ""
            // Language codes inside a shared video stem usually describe its audio tracks.
            var tags = sub.stem
            if let video, sub.stem.lowercased().hasPrefix(entries[video].stem.lowercased()) {
                tags = String(sub.stem.dropFirst(entries[video].stem.count))
            }
            let code = languageTag.first(directory)?[1] ?? languageTag.all(tags).last?[1]
            let aliases = ["ru": "rus", "рус": "rus", "en": "eng", "англ": "eng", "uk": "ukr", "ger": "deu"]
            result[index].language = code.map { aliases[$0.lowercased()] ?? $0.lowercased() }
            result[index].forced = forcedTag.first(tags) != nil
        }
    }
}
