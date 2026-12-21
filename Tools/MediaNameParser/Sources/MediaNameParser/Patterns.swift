import Foundation

/// All expressions are fixed, compiled once and shared between releases.
struct Pattern: Sendable {
    private let regex: NSRegularExpression

    init(_ expression: String) {
        regex = try! NSRegularExpression(pattern: expression, options: [.caseInsensitive])
    }

    struct Match {
        let input: String
        let hit: NSTextCheckingResult

        subscript(_ index: Int) -> String {
            guard let range = Range(hit.range(at: index), in: input) else { return "" }
            return String(input[range])
        }

        func number(_ index: Int) -> Int? { Int(self[index]) }
        var before: String { (input as NSString).substring(to: hit.range.location) }
        var after: String { (input as NSString).substring(from: NSMaxRange(hit.range)) }
    }

    func first(_ s: String) -> Match? {
        regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)).map { Match(input: s, hit: $0) }
    }

    func all(_ s: String) -> [Match] {
        regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { Match(input: s, hit: $0) }
    }

    func replace(_ s: String, with text: String = "") -> String {
        regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: text)
    }

    static let year = Pattern(#"(?<![\p{L}0-9])((?:18[89]|19[0-9]|20[0-9])\d)(?![\p{L}0-9])"#)
    static let listIndex = Pattern(#"^0\d{1,2}[ ._]+(?=\p{L})"#)
    static let leadingTag = Pattern(#"^(?:\s*\[[^]]+\][._ ]*)+"#)
    static let quality = #"(?:web[ ._-]?(?:dl|rip)|(?:uhd)?bd(?:remux|rip)|(?:hd|dvd|blu[ .-]?ray|(?:sa|pd|hd|ip|vh)?tv)rip|(?:sa|pd|hd|ip)tv|blu[ .-]?ray|satri{1,2}p|vhsrip|dvb|dvd[59]|camrip|telesync|avc|hevc|divx|xvid|[xh][. ]?26[45]|aac|ac3|hdr10?|remux|rip)(?:rip|avc)?(?:\d{3,4}[ipр]?)?"#
    static let tech = Pattern(#"(?<![\p{L}0-9])(?:"# + quality +
        #"|(?:360|400|480|576|720|1080|1440|2160|4320)[ipр]|(?:720|1080|2160)|\d{1,2}[.]\d{2}gb|(?:rus|eng|ukr|dub|dvo|mvo|dual|amzn|nf|atvp|kpk|files-x|generalfilm|megapeer|torrents[.]ru|open[. ]matte))(?![\p{L}0-9])"#)
    static let packedTech = Pattern(#"(?:Ext)?(?:WEB[.-]?DL(?:Rip)?|BDRip|HDRip)\d{3,4}[pр].*$"#)
    static let author = Pattern(#"(?:[ _]by[ ._]|[.]от[ _]|[.]by[.]|_\d[.]\d{2}_).*$"#)
    static let edition = Pattern(#"[ ._-]+(?:DC|Unrated|TC[ ._-]+Remastered[ ._-]+Edition(?:[ ._-]+EU)?|extended(?:[ ._-]cut)?|director['’]?s[ ._-]cut)$"#)
    static let dots = Pattern(#"[._\s]+"#)
    static let dottedTitle = Pattern(#"^\d+(?:\.\d+){2,}$"#)
    static let letters = Pattern(#"[\p{L}0-9]"#)
    static let compact = Pattern(#"[^\p{L}0-9]+"#)
    static let shortCode = Pattern(#"^[a-z]{1,3}$"#)
    static let numberOnly = Pattern(#"^\d{1,4}$"#)
    static let numericRange = Pattern(#"(?<!\d)(\d{1,4})\s*[-–]\s*(\d{1,4})(?!\d)"#)

    // Complete markers override inferred numbers. Homoglyphs are common in mixed keyboards.
    static let pair = Pattern(#"(?:[sс](\d{1,2})[ ._-]*[eе]|(?<![\p{L}\d])(\d{1,2})[xх])(\d{1,4})(?!\d)(?:(?:[eе]|[-–&+][eе]?)(\d{1,3})(?!\d))?"#)
    static let season = Pattern(#"(?<![\p{L}\d])(?:(?:[sс]|season|sezon|сезон)[ ._-]*(\d{1,2})|(?<!-)(\d{1,2})[ ._-]*(?:сезон|sezon|season))(?![\p{L}\d])"#)
    static let nextSeason = Pattern(#"^[ ._]*[-–][ ._]*[sс]?\d{1,2}(?!\d)"#)
    static let previousSeason = Pattern(#"(?<!\d)\d{1,2}[ ._]*[-–][ ._]*$"#)
    static let episode = Pattern(#"(?<![\p{L}\d])(?:ep(?:isode)?|[eе])[ ._-]*(\d{1,4})(?![\p{L}\d])(?:[-–][eе]?(\d{1,3})(?!\d))?"#)
    static let serial = #"(?:сер(?:и[яий])?|ser(?:i(?:ja|ya|a|i|j|y)?)?)"#
    static let serialSuffix = Pattern(#"(?<!\d)(\d{1,4})(?:[-–](\d{1,3}))?[., _)-]*"# + serial + #"(?!\p{L})"#)
    static let serialPrefix = Pattern(#"(?<!\p{L})"# + serial + #"[ ._-]*(\d{1,3})(?!\d)"#)
    static let serialTotal = Pattern(#"(?<!\d)(\d{1,4})[ ._-]+(?:iz|из)[ ._-]+\d{1,4}(?!\d)"#)
    static let partTotal = Pattern(#"(?<!\d)(\d{1,2})[ ._-]+(?:of|(?:chast|часть)[ ._-]+(?:iz|из))[ ._-]+(\d{1,2})(?!\d)"#)
    static let part = Pattern(#"(?<![\p{L}\d])(?:part|pt|cd|disc|disk|часть|chast)[ ._-]*(\d{1,2})(?![\p{L}\d])|--(\d{1,2})--"#)
    static let fraction = Pattern(#"(?<!\d)(\d{1,3}\.5)(?=[ \[]|$)"#)
    static let mistypedZero = Pattern(#"^[oо](?=\d[ ._])"#)
    static let leading = Pattern(#"^(\d{1,3})(?:[-–](\d{1,3}))?(?:[ ._]+|$)"#)
    static let trailing = Pattern(#"(?:^|[ ._(\-])(\d{1,4})(?:[-–](\d{1,3}))?[eе]?[ )\]._-]*$"#)
    static let attached = Pattern(#"^(\p{L}{2,4})(\d{3})$"#)
    static let folderNumber = Pattern(#"^(.+?)[ ._-]*(\d{1,2})$"#)
    static let parentheses = Pattern(#"\s*\([^()]*\)\s*$"#)
    static let tagTail = Pattern(#"\s*\[[^]]+\].*$"#)
    static let sample = Pattern(#"(?<!\p{L})(?:sample|сэмпл|семпл)(?!\p{L})"#)
    static let folderTitle = Pattern(#"^(?:season|сезон|sezon)[ ._-]*\d{1,2}$"#)
    static let extra = Pattern(#"(?<!\p{L})(?:extra|bonus|trailer|интервью|трейлер|фильм[. _]+о[. _]+(?:фильме|сериале)|fil['’]?m[. _]+[oj][. _]+(?:fil['’]?me|seriale)|behind[. _]the[. _]scenes|making[. _]of)(?!\p{L})"#)
}

extension String {
    var separatorsTrimmed: String { trimmingCharacters(in: CharacterSet(charactersIn: " ._-")) }
    var trimmed: String { trimmingCharacters(in: CharacterSet(charactersIn: " ._-()[]{}!,–—\t\n")) }
    var key: String { Pattern.compact.replace(lowercased()) }

    var cleanTitle: String? {
        var s = Pattern.leadingTag.replace(self)
        s = Pattern.packedTech.replace(s)
        if let m = Pattern.tech.all(s).first(where: { !$0.before.trimmed.isEmpty }) { s = m.before }
        if let m = Pattern.year.all(s).first(where: { !$0.before.trimmed.isEmpty }) { s = m.before }
        s = Pattern.author.replace(s)
        s = s.separatorsTrimmed
        if let m = Pattern.parentheses.first(s), !m.before.trimmed.isEmpty { s = m.before }
        s = Pattern.edition.replace(s.trimmed).trimmed
        guard Pattern.letters.first(s) != nil, Pattern.folderTitle.first(s) == nil else { return nil }
        if Pattern.tech.first(s)?.before == "", Pattern.year.first(self) == nil { return nil }
        return Pattern.dottedTitle.first(s) != nil ? s : Pattern.dots.replace(s, with: " ")
    }

    var seasonMarker: Pattern.Match? {
        guard let m = Pattern.season.first(self), Pattern.nextSeason.first(m.after) == nil,
              Pattern.previousSeason.first(m.before) == nil else { return nil }
        return m
    }
}
