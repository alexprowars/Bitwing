import Foundation
import Testing
@testable import TorrentKit

private func delta(_ s: String) throws -> Changes {
    try JSONDecoder().decode(Changes.self, from: Data(s.utf8))
}

@Test func incrementalUpdates() throws {
    var library = Library()
    try library.apply(delta(#"{"rid":1,"full_update":true,"torrents":{"a":{"name":"A","state":"downloading","progress":0.2,"category":"Fedora","tags":"linux, iso"},"b":{"name":"B"}},"server_state":{"dl_info_speed":100,"free_space_on_disk":9876543210}}"#))
    try library.apply(delta(#"{"rid":2,"torrents_removed":["b"],"torrents":{"a":{"state":"stoppedUP","progress":1,"category":"","tags":""}},"server_state":{"dl_info_speed":0}}"#))
    let item = try #require(library.items["a"])
    #expect(item.isComplete && item.isStopped)
    #expect(item.name == "A" && item.category.isEmpty && item.tags.isEmpty)
    #expect(library.items.count == 1 && library.downloadRate == 0)
    #expect(library.freeSpace == 9876543210)
    try library.apply(delta(#"{"rid":3}"#))
    #expect(library.rid == 3 && library.items["a"] == item)
    try library.apply(delta(#"{"rid":1,"full_update":true}"#))
    #expect(library.items.isEmpty && library.freeSpace == nil)
}

@Test func downloadModesFollowIndependentServerUpdates() throws {
    var library = Library()
    try library.apply(delta(#"{"rid":1,"full_update":true,"torrents":{"a":{"seq_dl":true,"f_l_piece_prio":false}}}"#))
    #expect(library.items["a"]?.sequential == true)
    #expect(library.items["a"]?.firstLast == false)
    try library.apply(delta(#"{"rid":2,"torrents":{"a":{"f_l_piece_prio":true}}}"#))
    #expect(library.items["a"]?.sequential == true)
    try library.apply(delta(#"{"rid":3,"torrents":{"a":{"seq_dl":false}}}"#))
    #expect(library.items["a"]?.sequential == false)
    #expect(library.items["a"]?.firstLast == true)
    try library.apply(delta(#"{"rid":4,"full_update":true,"torrents":{"a":{"name":"A"}}}"#))
    #expect(library.items["a"]?.sequential == nil && library.items["a"]?.firstLast == nil)
}

@Test func filterStates() throws {
    var library = Library()
    try library.apply(delta(#"{"rid":1,"full_update":true,"torrents":{"a":{"name":"Test","state":"stalledUP","progress":1,"tags":"linux, iso","category":"Test"},"b":{"state":"forcedDL","dlspeed":1200}}}"#))
    let item = try #require(library.items["a"])
    #expect(Filter.complete.accepts(item))
    #expect(Filter.status(.stalled).accepts(item))
    #expect(Filter.category("Test").accepts(item))
    #expect(Filter.tag("iso").accepts(item))
    #expect(!Filter.active.accepts(item))
    #expect(library.items.values.filter(Filter.active.accepts).count == 1)
}

@Test func onlyAnnounceNewCompletionsOnCurrentServer() throws {
    var library = Library()
    let initial = try delta(#"{"rid":1,"full_update":true,"torrents":{"a":{"progress":1},"b":{"progress":0.8,"name":"Linux"},"c":{"progress":0.3,"state":"checkingDL"}}}"#)
    let done = try delta(#"{"rid":2,"torrents":{"a":{"progress":1},"b":{"progress":1},"c":{"state":"stoppedUP","progress":1},"d":{"progress":1}}}"#)
    let refresh = try delta(#"{"rid":3,"full_update":true,"torrents":{"b":{"name":"Linux","progress":1}}}"#)
    #expect(library.apply(initial).isEmpty)
    #expect(library.apply(done).map(\.name) == ["Linux"])
    #expect(library.apply(done).isEmpty)
    #expect(library.apply(refresh).isEmpty)
    library = Library()
    #expect(library.apply(refresh).isEmpty)
    #expect(library.apply(initial).isEmpty)
    #expect(library.apply(refresh).map(\.id) == ["b"])
}

@Test func shortDownloadsBetweenPollsNeedCompletionEvidence() throws {
    var library = Library()
    let initial = try delta(#"{"rid":1,"full_update":true,"torrents":{"a":{"added_on":10,"completion_on":12,"progress":1}}}"#)
    let next = try delta(#"{"rid":2,"torrents":{"b":{"added_on":15,"completion_on":15,"progress":1},"c":{"added_on":16,"completion_on":-1,"progress":1}}}"#)
    #expect(library.apply(initial).isEmpty)
    #expect(library.apply(next).map(\.id) == ["b"])
    #expect(library.apply(next).isEmpty)
    let removed = try delta(#"{"rid":3,"torrents_removed":["d"],"torrents":{"d":{"added_on":17,"completion_on":18,"progress":1}}}"#)
    #expect(library.apply(removed).isEmpty)
}

@Test func webStatusAndLabelsFollowIncrementalChanges() throws {
    var library = Library()
    try library.apply(delta(#"""
        {"rid":1,"full_update":true,"tags":["work","removed"],"categories":{"archive":{},"video":{}},
        "torrents":{"a":{"state":"forcedDL","category":"linux","tags":"iso","force_start":true,
        "dl_limit":500,"up_limit":100,"ratio_limit":1.5},"b":{"state":"stalledDL"},"c":{"state":"forcedUP"}},
        "server_state":{"dht_nodes":283,"connection_status":"connected","global_ratio":"0.07",
        "dl_info_data":193000,"up_info_data":42,"alltime_dl":1000,"alltime_ul":70,"free_space_on_disk":12,
        "use_alt_speed_limits":true,"dl_rate_limit":800,"up_rate_limit":600}}
        """#))
    #expect(library.activeDownloads == 1)
    #expect(library.items["a"]?.forced == true)
    #expect(library.items["a"]?.downloadLimit == 500)
    #expect(library.globalRatio == 0.07)
    #expect(library.alternate && library.connectionStatus == "connected")
    try library.apply(delta(#"""
        {"rid":2,"tags_removed":["removed"],"tags":["new"],"categories_removed":["video"],
        "torrents":{"a":{"progress":1,"state":"forcedUP"}},"server_state":{"global_ratio":0.08,
        "use_alt_speed_limits":false,"free_space_on_disk":-1}}
        """#))
    #expect(library.activeDownloads == 0)
    #expect(library.items["a"]?.shareLimits.ratio == 1.5)
    #expect(library.items["a"]?.uploadLimit == 100)
    #expect(library.availableTags == ["iso", "new", "work"])
    #expect(library.availableCategories == ["archive", "linux"])
    #expect(library.globalRatio == 0.08 && !library.alternate)
    #expect(library.dhtNodes == 283 && library.sessionDownload == 193000 && library.sessionUpload == 42)
    #expect(library.downloadLimit == 800 && library.uploadLimit == 600 && library.freeSpace == nil)
    try library.apply(delta(#"{"rid":3,"full_update":true}"#))
    #expect(library.availableTags.isEmpty && library.dhtNodes == 0 && library.sessionDownload == 0)
}

@Test func queuePositionsAndMagnetLinksSurviveDeltas() throws {
    var library = Library()
    let magnetA = "magnet:?xt=urn:btih:" + String(repeating: "a", count: 40) + "&dn=A+B&tr=https%3A%2F%2Ftest.invalid%2Fa"
    let magnetB = "magnet:?xt=urn:btmh:1220" + String(repeating: "f", count: 64)
    try library.apply(delta("""
        {"rid":1,"full_update":true,"server_state":{"queueing":true},"torrents":{
         "a":{"name":"../dir:x.torrent","magnet_uri":"\(magnetA)","priority":2},
         "b":{"name":"B","magnet_uri":"\(magnetB)","priority":1}}}
        """))
    #expect(library.queueingEnabled == true && library.items["a"]?.queuePosition == 2)
    try library.apply(delta(#"{"rid":2,"torrents":{"a":{"priority":1},"b":{"priority":2}}}"#))
    let a = try #require(library.items["a"])
    let b = try #require(library.items["b"])
    #expect(a.queuePosition == 1 && b.queuePosition == 2)
    #expect(try Transfer.magnets(for: [b, a]) == magnetB + "\n" + magnetA)
    #expect(a.exportName == "-dir-x.torrent" && b.exportName == "B.torrent")
    try library.apply(delta(#"{"rid":3,"server_state":{"queueing":false},"torrents":{"a":{"priority":-1,"magnet_uri":""}}}"#))
    #expect(library.queueingEnabled == false && library.items["a"]?.queuePosition == nil)
    let missing = try #require(library.items["a"])
    #expect(throws: TransferFailure.noMagnet) { try Transfer.magnets(for: [b, missing]) }
}
