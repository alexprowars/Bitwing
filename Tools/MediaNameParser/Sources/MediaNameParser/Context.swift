import Foundation

struct Entry {
    let path: String
    let folder: String
    let stem: String
    let ext: String
    let discType: String?

    static let video: Set<String> = ["avi", "mkv", "mp4", "m4v", "mpg", "ts", "mov", "m2ts", "webm", "wmv", "mpeg", "flv"]
    static let subs: Set<String> = ["srt", "ass", "ssa", "sub", "vtt", "idx", "sup"]

    init(_ path: String) {
        self.path = path
        var parts = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
        let file = parts.popLast() ?? ""
        folder = parts.joined(separator: "/")
        if let dot = file.lastIndex(of: ".") {
            stem = String(file[..<dot])
            ext = file[file.index(after: dot)...].lowercased()
        } else {
            stem = file
            ext = ""
        }
        let dirs = parts.map { $0.uppercased() }
        if dirs.contains("BDMV") || dirs.contains("CERTIFICATE") {
            discType = "BDMV"
        } else if dirs.contains("VIDEO_TS") {
            discType = "VIDEO_TS"
        } else {
            discType = ext == "iso" ? "ISO" : nil
        }
    }

    var isVideo: Bool { discType == nil && Self.video.contains(ext) }
}

struct Folder {
    var title: String?
    var season: Int?
    var year: Int?
    var interval: ClosedRange<Int>?
    var inferred = false

    init(_ path: String) {
        for component in path.split(separator: "/").reversed() {
            let name = String(component)
            let marker = name.seasonMarker
            if season == nil { season = marker?.number(1) ?? marker?.number(2) }
            let range = Pattern.numericRange.first(name)
            if let range, let start = range.number(1), let end = range.number(2), start < end,
               (start < 1880 || range[0] == name), interval == nil {
                interval = start...end
            }
            if range?[0] == name || Pattern.numberOnly.first(name) != nil { continue }
            if year == nil { year = Pattern.year.all(name).first { !$0.before.trimmed.isEmpty }?.number(1) }
            let prefix = marker?.before ?? Pattern.season.first(name)?.before ?? name
            let candidate = Pattern.numericRange.first(prefix)?.before ?? prefix
            if title == nil, let text = candidate.cleanTitle, !["sub", "subs", "subtitles"].contains(text.key) {
                title = text
            }
        }
    }

    /// Sibling folders such as Show-1 and Show-2 provide a tentative season only.
    static func contexts(_ entries: [Entry]) -> [String: Folder] {
        let groups = Dictionary(grouping: entries.filter(\.isVideo), by: \.folder)
        var folders = groups.mapValues { Folder($0[0].folder) }
        var siblings: [String: [(String, Int, String)]] = [:]
        for (path, group) in groups {
            guard group.count > 1, let folder = folders[path], folder.season == nil,
                  let title = folder.title, let m = Pattern.folderNumber.first(title),
                  let n = m.number(2), n > 0, m[1].key.count > 1 else { continue }
            let parent = path.split(separator: "/").dropLast().joined(separator: "/")
            let key = parent + "/" + m[1].key
            siblings[key, default: []].append((path, n, m[1].trimmed))
        }
        for group in siblings.values where Set(group.map { $0.1 }).count > 1 {
            for (path, number, title) in group {
                folders[path]?.season = number
                folders[path]?.title = title
                folders[path]?.inferred = true
            }
        }
        return folders
    }
}

/// Weak numeric patterns need support from other paths, a season or a range.
struct SequenceNumber {
    let value: Int
    let end: Int?
    let title: String?
    enum Kind { case range, bare, prefix, suffix, attached }
    let kind: Kind
    let raw: String

    func supportedBySeason(_ marker: Pattern.Match?) -> Bool {
        if kind == .bare || raw.hasPrefix("0") { return true }
        guard marker != nil, raw.count <= 2 else { return false }
        return kind == .suffix || kind == .prefix && title?.seasonMarker != nil
    }

    init?(_ name: String, folder: Folder) {
        guard Pattern.fraction.first(name) == nil else { return nil }
        let basic = Pattern.mistypedZero.replace(Pattern.tagTail.replace(name).trimmed, with: "0")
        let first = Pattern.leading.first(basic)
        guard first != nil || basic.seasonMarker?.after != "" else { return nil }
        let tail = Pattern.trailing.first(basic)
        let year = Pattern.year.first(basic)
        if let m = tail, let n = m.number(1), folder.interval?.contains(n) == true,
           m[1].count >= 3 || (folder.interval?.lowerBound ?? 0) > 1 {
            self.init(match: m, title: m.before, kind: .range)
        } else if let m = first {
            self.init(match: m, title: m.after, kind: m.after.isEmpty ? .bare : .prefix)
        } else if let m = tail, m[1].count < 4, year?.after.hasPrefix("-") != true, !["720", "480", "576"].contains(m[1]) {
            self.init(match: m, title: m.before, kind: .suffix)
        } else if let m = Pattern.attached.first(basic), let n = m.number(2) {
            self.init(value: n, end: nil, title: m[1], kind: .attached, raw: m[2])
        } else {
            let stem = Pattern.tech.first(basic)?.before ?? basic
            let prefix = Pattern.year.first(stem)?.before ?? stem
            guard let m = Pattern.trailing.first(prefix.trimmed), m[1].count < 4,
                  prefix.trimmed.seasonMarker?.after != "" else { return nil }
            self.init(match: m, title: m.before, kind: .suffix)
        }
    }

    private init?(match: Pattern.Match, title: String, kind: Kind) {
        guard let n = match.number(1) else { return nil }
        self.init(value: n, end: match.number(2), title: title.cleanTitle, kind: kind, raw: match[1])
    }

    private init(value: Int, end: Int?, title: String?, kind: Kind, raw: String) {
        self.value = value
        self.end = end
        self.title = title
        self.kind = kind
        self.raw = raw
    }
}
