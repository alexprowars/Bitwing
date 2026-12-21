public struct MediaName: Encodable, Sendable {
    public enum Role: String, Encodable, Sendable {
        case movie, episode, part, sample, extra, subtitle, disc, other, review
    }

    public enum Issue: String, Encodable, Sendable {
        case missingTitle, shortTitle, missingYear, yearConflict, ambiguousYear
        case missingSeason, seasonConflict, inferredSeason, missingEpisode
        case absoluteNumber, ambiguousNumber, fractionalNumber, multipleEpisodes
        case special, mixedContent, duplicateNumber, ambiguousPart, unmatchedSubtitle
    }

    public let path: String
    public internal(set) var role: Role
    public internal(set) var title: String?
    public internal(set) var year: Int?
    public internal(set) var folderYear: Int?
    public internal(set) var season: Int?
    public internal(set) var episode: Int?
    public internal(set) var episodeEnd: Int?
    public internal(set) var absolute: Int?
    public internal(set) var unresolvedNumber: String?
    public internal(set) var part: Int?
    public internal(set) var partCount: Int?
    public internal(set) var discType: String?
    public internal(set) var language: String?
    public internal(set) var forced: Bool?
    /// Index in the original array, including sidecars. Never an external file ID.
    public internal(set) var videoIndex: Int?
    public internal(set) var issues: [Issue] = []
    public var review: Bool { !issues.isEmpty }

    mutating func flag(_ issue: Issue) {
        if !issues.contains(issue) { issues.append(issue) }
    }
}
