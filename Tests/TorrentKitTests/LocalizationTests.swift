import Foundation
import Testing
@testable import TorrentKit

@Test func languagesHaveMatchingStringsAndPlaceholders() throws {
    let base = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Resources")
    func catalog(_ language: String) throws -> [String: String] {
        let data = try Data(contentsOf: base.appending(path: language + ".lproj/Localizable.strings"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(plist as? [String: String])
    }
    let ru = try catalog("ru")
    let en = try catalog("en")
    #expect(ru.keys == en.keys)
    for (key, value) in en {
        #expect(!value.isEmpty)
        #expect(key.components(separatedBy: "%@").count == value.components(separatedBy: "%@").count)
    }
    #expect(en["Добавить в начало очереди"] == "Add to top of queue")
    #expect(ru["Скачать сперва крайние части"] == "Скачать сперва крайние части")
}
