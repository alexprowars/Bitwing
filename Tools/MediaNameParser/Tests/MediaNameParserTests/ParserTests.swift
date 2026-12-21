import Testing
import MediaNameParser

@Test func parseWithoutFilesystem() {
    let result = MediaNameParser.parse(["A.B/Season 3/05.mkv", "A.B/Season 3/01.mkv"])
    #expect(result.map(\.title) == ["A B", "A B"])
    #expect(result.map(\.season) == [3, 3])
    #expect(result.map(\.episode) == [5, 1])
}

@Test func searchTitleDropsTagsWithoutDamagingNumbers() {
    let names = ["[Team].Name.S01E01.mkv", "[Group]Name [S01E02].mkv",
                 "03.Name (Alias).s01.e03.mkv", "01. Name.1999.mkv"]
    #expect(MediaNameParser.parse(names).map(\.title) == Array(repeating: "Name", count: 4))
}

@Test func seasonMarkerCannotDoubleAsEpisode() {
    let result = MediaNameParser.parse(["Title.Season 03.mkv", "Show/Season 04/Episode 05.mkv"])
    #expect(result[0].season == 3 && result[0].episode == nil && result[0].review)
    #expect(result[1].title == "Show" && result[1].episode == 5 && result[1].season == 4)
}

@Test func genericLanguageTagsAndOrder() {
    let names = ["Show.S02E03.rus.eng.mp4", "Show.S02E03.rus.eng.srt", "Show.S02E03.rus.eng.rus.forced.srt"]
    let a = MediaNameParser.parse(names)
    let b = MediaNameParser.parse(names.reversed())
    #expect(a[1].language == nil)
    #expect(a[2].language == "rus" && a[2].forced == true)
    #expect(a[2].videoIndex == 0 && b[0].videoIndex == 2)
}
