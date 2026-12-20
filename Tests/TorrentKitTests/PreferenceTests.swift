import Foundation
import Testing
@testable import TorrentKit

private func snapshot(_ json: String) throws -> ServerPreferences {
    try JSONDecoder().decode(ServerPreferences.self, from: Data(json.utf8))
}

@Test func preferenceCatalogIsCompleteAndLocalized() throws {
    let source = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Resources/en.lproj/Localizable.strings")
    let english = try #require(try PropertyListSerialization.propertyList(
        from: Data(contentsOf: source), format: nil
    ) as? [String: String])
    let pages = PreferencePage.all
    #expect(pages.count == 7)
    var keys = Set<String>()
    for page in pages {
        #expect(english[page.title] != nil)
        for group in page.groups {
            #expect(english[group.title] != nil)
            if let note = group.note { #expect(english[note] != nil) }
            for field in group.fields {
                #expect(keys.insert(field.id).inserted)
                #expect(english[field.title] != nil)
                if let parent = field.requires {
                    #expect(group.fields.contains { $0.id == parent })
                    #expect(keys.contains(parent) && parent != field.id)
                }
                if case .choice(let options) = field.control {
                    #expect(Set(options.map(\.id)).count == options.count)
                    for option in options { #expect(english[option.title] != nil) }
                }
            }
        }
    }
}

@Test func preferenceSnapshotOmitsSecretsAndUnknownData() throws {
    let data = try snapshot("""
        {"web_ui_api_key":"secret","proxy_password":"secret","dyndns_password":"secret",
         "web_ui_password":"secret","mail_notification_password":"secret","autorun_program":"secret",
         "new_object":{"test":true},"dht":"wrong type","pex":true,"max_ratio":null,
         "add_stopped_enabled":true,"add_to_top_of_queue":true}
        """)
    #expect(data.values["web_ui_api_key"] == nil)
    #expect(data.values["web_ui_password"] == nil)
    #expect(data.values["autorun_program"] == nil)
    #expect(data.values["dht"] == nil)
    #expect(data.values["new_object"] == nil)
    #expect(data.values["max_ratio"] == nil)
    #expect(!data.values.values.contains(.string("secret")))
    #expect(data.downloadDefaults.queueTop)
    #expect(!data.downloadDefaults.start)
    var draft = PreferenceDraft(data)
    draft.set("web_ui_api_key", "ignored")
    draft.set("up_limit", "300")
    #expect(try draft.patch().isEmpty)
    draft.set("pex", "false")
    #expect(try draft.patch() == ["pex": .bool(false)])
    #expect(throws: ClientError.response) { try snapshot(#"{"other":true}"#) }
}

@Test func ratesAndScheduleUseServerUnitsAndAtomicClockPairs() throws {
    let data = try snapshot("""
        {"dl_limit":1024,"up_limit":0,"alt_up_limit":2500,"scheduler_enabled":true,
         "schedule_from_hour":7,"schedule_from_min":5,"schedule_to_hour":22,"schedule_to_min":0,
         "scheduler_days":0,"disk_queue_size":8192,"torrent_file_size_limit":10485760}
        """)
    var draft = PreferenceDraft(data)
    #expect(draft.text("dl_limit") == "1")
    #expect(draft.text("schedule_from_hour") == "07:05")
    #expect(draft.text("disk_queue_size") == "8")
    #expect(draft.text("torrent_file_size_limit") == "10")
    draft.set("alt_up_limit", draft.text("alt_up_limit"))
    draft.set("dl_limit", "1,5")
    draft.set("up_limit", "000")
    draft.set("schedule_from_hour", "07:45")
    draft.set("scheduler_days", "2")
    #expect(try draft.patch() == ["dl_limit": .integer(1536), "schedule_from_hour": .integer(7),
                                  "schedule_from_min": .integer(45), "scheduler_days": .integer(2)])
    let conflict = try snapshot(#"{"schedule_from_hour":8,"schedule_from_min":5,"scheduler_enabled":true,"dl_limit":1024,"scheduler_days":0}"#)
    #expect(try draft.conflicts(with: conflict) == ["schedule_from_hour"])
    draft.set("schedule_from_hour", "24:05")
    #expect(draft.issues["schedule_from_hour"] != nil)
    draft.set("scheduler_enabled", "false")
    #expect(try draft.patch() == ["dl_limit": .integer(1536), "scheduler_enabled": .bool(false)])
}

@Test func seedingThresholdsAndTypedChoices() throws {
    let data = try snapshot("""
        {"max_ratio_enabled":false,"max_ratio":-1,"max_seeding_time_enabled":true,"max_seeding_time":120,
         "max_inactive_seeding_time_enabled":false,"max_inactive_seeding_time":-1,"share_limits_mode":"MatchAll",
         "max_ratio_act":0,"auto_tmm_enabled":true}
        """)
    var draft = PreferenceDraft(data)
    draft.set("max_ratio_enabled", "true")
    #expect(try draft.patch()["max_ratio"] == .integer(1))
    draft.set("max_ratio", "1,75")
    draft.set("max_seeding_time", "50")
    draft.set("max_seeding_time_enabled", "false")
    draft.set("max_inactive_seeding_time_enabled", "true")
    draft.set("max_ratio_act", "3")
    draft.set("share_limits_mode", "MatchAny")
    draft.set("auto_tmm_enabled", "false")
    #expect(draft.affectsFiles)
    #expect(try draft.patch() == [
        "max_ratio_enabled": .bool(true), "max_ratio": .decimal(1.75),
        "max_seeding_time_enabled": .bool(false), "max_inactive_seeding_time_enabled": .bool(true),
        "max_inactive_seeding_time": .integer(60), "max_ratio_act": .integer(3),
        "share_limits_mode": .string("MatchAny"), "auto_tmm_enabled": .bool(false)
    ])
    draft.set("max_ratio_enabled", "false")
    #expect(try draft.patch()["max_ratio"] == nil)
}

@Test func preferencesRejectInvalidEditsAndAllowReverting() throws {
    let server = try snapshot(#"{"web_ui_port":9090,"outgoing_ports_min":10,"outgoing_ports_max":20,"max_connec":12,"encryption":0,"dl_limit":60}"#)
    var draft = PreferenceDraft(server)
    for (field, invalid) in [("web_ui_port", "65536"), ("web_ui_port", "1.5"), ("dl_limit", "-2"),
                             ("dl_limit", "nan"), ("dl_limit", ""), ("dl_limit", "2147483648"),
                             ("max_connec", "0"), ("encryption", "99"), ("outgoing_ports_min", "22")] {
        draft.set(field, invalid)
        #expect(draft.issues[field] != nil)
        #expect(throws: ClientError.response) { try draft.patch() }
        draft.set(field, PreferenceDraft(server).text(field))
        #expect(draft.changedKeys.isEmpty)
    }
    draft.set("web_ui_port", "9999")
    #expect(draft.changesAccess)
    #expect(try draft.conflicts(with: snapshot(#"{"web_ui_port":9090,"dl_limit":99}"#)).isEmpty)
    #expect(try draft.conflicts(with: snapshot(#"{"web_ui_port":9091}"#)) == ["web_ui_port"])
}

@Test func watchedFolderDestinationRoundTripAndValidation() throws {
    let data = try snapshot(#"{"scan_dirs":{"/a":0,"/b":1,"/c":"/store"}}"#)
    var draft = PreferenceDraft(data)
    #expect(draft.folders.map(\.destination) == [.same, .standard, .custom])
    #expect(draft.changedKeys.isEmpty)
    draft.folders.append(WatchedFolder())
    #expect(draft.issues["scan_dirs"] != nil)
    draft.folders[3].source = "/a"
    #expect(draft.issues["scan_dirs"] != nil)
    draft.folders[3].source = "/d"
    let patch = try draft.patch()
    #expect(draft.affectsFiles)
    let roundTrip = try JSONDecoder().decode(ServerPreferences.self, from: JSONEncoder().encode(patch))
    #expect(roundTrip.values["scan_dirs"] == .folders([
        "/a": .same, "/b": .standard, "/c": .custom("/store"), "/d": .standard
    ]))
    // Preserve a future unknown directory format by omitting the whole field.
    let other = try snapshot(#"{"scan_dirs":{"/a":3},"pex":true}"#)
    #expect(other.values["scan_dirs"] == nil)
}

@Test func enablingFeaturesValidatesPathsAndProtectsSeedingActions() throws {
    let baseline = try snapshot("""
        {"use_https":false,"web_ui_https_cert_path":"","web_ui_https_key_path":"",
         "max_ratio":-1,"max_ratio_enabled":false,"max_ratio_act":0}
        """)
    var draft = PreferenceDraft(baseline)
    draft.set("use_https", "true")
    #expect(Set(draft.issues.keys) == ["web_ui_https_cert_path", "web_ui_https_key_path"])
    draft.set("web_ui_https_cert_path", "/etc/test.crt")
    draft.set("web_ui_https_key_path", "/etc/test.key")
    #expect(draft.issues.isEmpty)
    draft.set("use_https", "false")
    #expect(draft.changedKeys.isEmpty)
    draft.set("max_ratio_enabled", "true")
    let destructive = try snapshot(#"{"max_ratio":-1,"max_ratio_enabled":false,"max_ratio_act":3}"#)
    #expect(try draft.conflicts(with: destructive) == ["max_ratio_act"])
    draft.set("max_ratio_act", "3")
    #expect(draft.willDeleteContent)
}

@Test func changingServerInterfaceClearsStaleAddress() throws {
    var draft = try PreferenceDraft(snapshot(#"{"current_network_interface":"en0","current_interface_address":"127.0.0.1"}"#))
    draft.set("current_network_interface", "en1")
    #expect(try draft.patch() == ["current_network_interface": .string("en1"), "current_interface_address": .string("")])
    #expect(draft.changesAccess)
    draft.set("current_network_interface", "en0")
    #expect(draft.changedKeys.isEmpty)
}
