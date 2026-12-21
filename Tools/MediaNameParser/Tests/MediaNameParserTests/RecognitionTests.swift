import Testing
import MediaNameParser

private func parse(_ paths: String...) -> [MediaName] { MediaNameParser.parse(paths) }

@Test func seasonAndEpisodeMarkers() {
    for name in ["Season 3/Series.S03E12", "Series.S03_Е12", "Series.s03.e12",
                 "Series [3х12]", "Series.03x12", "Series/3 сезон/Серия 12",
                 "Series/Season_03/E12 - First", "Series.03.sezon.12.serija.iz.15",
                 "Series.S03/12. Series.S03.2025.WEB-DL"] {
        let x = parse(name + ".mkv")[0]
        #expect(x.title == "Series", "\(name)")
        #expect(x.season == 3 && x.episode == 12, "\(name)")
        #expect(!x.review, "\(name)")
    }
}

@Test func numericTitles() {
    for (name, title, year) in [("2001.A.Space.Odyssey.1968.1080p", "2001 A Space Odyssey", 1968),
                                 ("1917.2019.WEB-DL", "1917", 2019),
                                 ("1408.2007", "1408", 2007), ("K-9.1989", "K-9", 1989),
                                 ("Dual.2022.720p", "Dual", 2022), ("12.Angry.Men.1957", "12 Angry Men", 1957)] {
        let x = parse(name + ".mp4")[0]
        #expect(x.title == title && x.year == year && x.role == .movie, "\(name)")
    }
    #expect(parse("12.12.12.S01E12.mkv")[0].title == "12.12.12")
    #expect(parse("Мост.1080p.x265.mkv")[0].year == nil)
}

@Test func partsVersusSequels() {
    let a = parse("Saga.4.1998.avi", "Saga.3.1992.avi")
    #expect(a.map(\.role) == [.movie, .movie])
    #expect(a.map(\.title) == ["Saga 4", "Saga 3"])
    let b = parse("Saga.2.of.2.avi", "Saga.1.of.2.avi")
    #expect(b.map(\.part) == [2, 1])
    #expect(b.map(\.partCount) == [2, 2])
    let c = parse("One.CD1.avi", "Two.CD2.avi")
    #expect(c.allSatisfy { $0.issues.contains(.ambiguousPart) })
}

@Test func keepHyphenatedTitleAcrossSeasons() {
    let paths = ["8 сезон/Stargate SG-1. Season 8 (2004) 17-18.avi",
                 "8 сезон/Stargate SG-1. Season 8 (2005) 10.avi"]
    let a = MediaNameParser.parse(paths)
    #expect(a.map(\.title) == ["Stargate SG-1", "Stargate SG-1"])
    #expect(a.map(\.season) == [8, 8])
    #expect(a.map(\.episode) == [17, 10])
    #expect(a[0].episodeEnd == 18 && a[0].review)
}

@Test func conflictsNeverRenumberSilently() {
    let a = parse("Show/S02/Show.S03E01.mkv", "Other.S03E01.mkv", "Show.S02E01E02.avi")
    #expect(a[0].season == 3 && a[0].issues.contains(.seasonConflict))
    #expect(a[0].issues.contains(.duplicateNumber) && a[1].issues.contains(.duplicateNumber))
    #expect(a[2].episode == 1 && a[2].episodeEnd == 2 && a[2].review)
    #expect(parse("Show.S01-04/07.mkv")[0].season == nil)
}

@Test func noAssumedSeasonOrYear() {
    let a = parse("Show/2000-2043/Show 2019.mkv", "Show/2000-2043/Show 2020.mkv")
    #expect(a.map(\.absolute) == [2019, 2020])
    #expect(a.allSatisfy { $0.season == nil && $0.year == nil && $0.review })
    let b = parse("01. Драма 2022.mkv", "02. Драма 2022.mkv")
    #expect(b.map(\.episode) == [1, 2])
    #expect(b.allSatisfy { $0.season == nil && $0.title == "Драма" && $0.review })
    #expect(parse("Драма/Драма - 01.5 [480p].mkv")[0].unresolvedNumber == "01.5")
}

@Test func preserveSidecarsAndDiscs() {
    let a = parse("A/Subs/Film.forced_[rus].srt", "A/Film.avi", "A/sample.avi",
                  "B/VIDEO_TS/VTS_01_1.VOB", "C/BDMV/STREAM/00001.m2ts", "D.iso", "Cover.jpg")
    #expect(a.map(\.role) == [.subtitle, .movie, .sample, .disc, .disc, .disc, .other])
    #expect(a[0].language == "rus" && a[0].forced == true && a[0].videoIndex == 1)
    let b = parse("A/Film.mkv", "B/Film.mkv", "C/Film.eng.srt")
    #expect(b[2].videoIndex == nil && b[2].review)
    #expect(parse("Show.S01E00.Extra.mkv")[0].role == .extra)
    #expect(parse("Extras/Extras.S01E01.mkv")[0].role == .episode)
}

@Test func degenerateInputs() {
    #expect(MediaNameParser.parse([]).isEmpty)
    let a = parse("", "/", ".unknown", "a.txt", "a.torrent")
    #expect(a.allSatisfy { $0.role == .other })
}
