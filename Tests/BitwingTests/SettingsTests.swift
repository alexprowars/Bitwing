import Foundation
import Testing
import TorrentKit
@testable import Bitwing

private func settingsConnection(_ host: String, id: UUID = UUID()) throws -> Connection {
    try Connection(id: id, name: "Test", base: #require(URL(string: "https://\(host)")),
                   authentication: .anonymous)
}

private func settingsDraft() throws -> PreferenceDraft {
    let json = #"{"dl_limit":1024,"scan_dirs":{"/in":0},"add_to_top_of_queue":false}"#
    return try PreferenceDraft(JSONDecoder().decode(ServerPreferences.self, from: Data(json.utf8)))
}

@Test @MainActor func draftsFollowTheirProfileAndEndpointWhileSettingsAreOpen() throws {
    let settings = SettingsSession()
    let a = try settingsConnection("a.invalid")
    let b = try settingsConnection("b.invalid")
    let first = UUID()
    settings.select(a, session: first)
    settings.draft = try settingsDraft()
    let firstBinding = try #require(settings.draftBinding)
    firstBinding.wrappedValue.set("dl_limit", "300")
    settings.select(a, session: first)
    #expect(settings.dirty)
    settings.select(b, session: UUID())
    #expect(settings.draft == nil)
    #expect(settings.hasOtherDrafts)
    #expect(settings.hasUnsavedChanges)
    settings.draft = try settingsDraft()
    settings.draft?.set("dl_limit", "400")
    firstBinding.wrappedValue.set("dl_limit", "500")
    settings.select(try settingsConnection("new.invalid", id: a.id), session: UUID())
    #expect(settings.draft == nil)
    settings.select(a, session: UUID())
    #expect(settings.draft?.text("dl_limit") == "300")
    settings.select(b, session: UUID())
    #expect(settings.draft?.text("dl_limit") == "400")
    settings.close()
    #expect(!settings.hasUnsavedChanges)
    #expect(settings.draft == nil)
    settings.select(a, session: UUID())
    #expect(settings.draft == nil)
}

@Test @MainActor func closingSettingsDetachesBindingsFromTheNextDraft() throws {
    let settings = SettingsSession()
    let profile = try settingsConnection("local.invalid")
    let session = UUID()
    settings.select(profile, session: session)
    settings.draft = try settingsDraft()
    let binding = try #require(settings.draftBinding)
    binding.wrappedValue.set("dl_limit", "300")
    #expect(settings.draft?.text("dl_limit") == "300")

    settings.close()
    #expect(binding.wrappedValue.text("dl_limit") == "300")
    binding.wrappedValue.set("dl_limit", "400")
    #expect(settings.draft == nil)

    settings.select(profile, session: session)
    settings.draft = try settingsDraft()
    binding.wrappedValue.set("dl_limit", "500")
    #expect(settings.draft?.text("dl_limit") == "1")
    #expect(!settings.hasUnsavedChanges)
}

@Test @MainActor func discardRestoresFieldsAndFoldersWithoutWriting() throws {
    let settings = SettingsSession()
    let profile = try settingsConnection("local.invalid")
    settings.select(profile, session: UUID())
    settings.draft = try settingsDraft()
    settings.draft?.set("dl_limit", "invalid")
    settings.draft?.set("add_to_top_of_queue", "true")
    settings.draft?.folders.removeAll()
    #expect(settings.dirty)
    #expect(!settings.canSave(to: Store()))
    settings.discard()
    #expect(!settings.hasUnsavedChanges)
    #expect(settings.draft?.text("dl_limit") == "1")
    #expect(settings.draft?.text("add_to_top_of_queue") == "false")
    #expect(settings.draft?.folders.first?.source == "/in")
}

@Test @MainActor func removalDropsOnlyDetachedServerDraft() throws {
    let settings = SettingsSession()
    let old = try settingsConnection("old.invalid")
    let other = try settingsConnection("other.invalid")
    settings.select(old, session: UUID())
    settings.draft = try settingsDraft()
    settings.draft?.set("dl_limit", "50")
    settings.select(nil, session: UUID())
    #expect(settings.hasOtherDrafts)
    settings.forgetRemovedProfiles([other])
    #expect(!settings.hasUnsavedChanges)
    settings.select(old, session: UUID())
    #expect(settings.draft == nil)
}

@Test func localSettingsAreSearchableAlongsideServerFields() {
    #expect(GeneralSection.matching("") == Set(GeneralSection.allCases))
    #expect(GeneralSection.matching("Основные") == Set(GeneralSection.allCases))
    #expect(GeneralSection.matching("оформление") == [.interface])
    #expect(GeneralSection.matching("звук") == [.notifications])
    #expect(GeneralSection.matching(".torrent") == [.handlers])
    #expect(GeneralSection.matching("dl_limit").isEmpty)
}
