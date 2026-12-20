import Foundation

/// Only explicitly supported keys can enter the editor or its outgoing patch.
package struct PreferenceField: Identifiable, Sendable {
    package struct Option: Sendable, Identifiable {
        package let id: String
        package let title: String

        init(_ value: String, _ title: String) {
            self.id = value
            self.title = title
        }
    }

    package enum Control: Sendable {
        case toggle, text, lines, password, clock, folders, interface, address
        case choice([Option])
        case number(ClosedRange<Int>, unit: String = "", scale: Int = 1)
        case ratio
    }

    package let id: String
    package let title: String
    package let control: Control
    package let requires: String?

    init(_ key: String, _ title: String, _ control: Control = .toggle, when requires: String? = nil) {
        id = key
        self.title = title
        self.control = control
        self.requires = requires
    }

    var minutesKey: String { id.replacingOccurrences(of: "_hour", with: "_min") }

    func accepts(_ value: PreferenceValue) -> Bool {
        switch (control, value) {
        case (.toggle, .bool), (.choice, .integer), (.choice, .string), (.choice, .bool),
             (.number, .integer), (.ratio, .integer), (.ratio, .decimal), (.clock, .integer),
             (.text, .string), (.lines, .string), (.interface, .string), (.address, .string),
             (.folders, .folders): true
        default: false
        }
    }

    package static func matches(_ title: String, query: String) -> Bool {
        title.localizedStandardContains(query) || AppLanguage.en.localized(title).localizedStandardContains(query)
    }

    package static let byKey = Dictionary(uniqueKeysWithValues:
        PreferencePage.all.flatMap(\.groups).flatMap(\.fields).map { ($0.id, $0) }
    )
}

package struct PreferenceGroup: Sendable, Identifiable {
    package let title: String
    package let note: String?
    package let fields: [PreferenceField]
    package var id: String { title }

    init(_ title: String, note: String? = nil, _ fields: [PreferenceField]) {
        self.title = title
        self.note = note
        self.fields = fields
    }
}

package struct PreferencePage: Sendable, Identifiable {
    package let title: String
    package let icon: String
    package let groups: [PreferenceGroup]
    package var id: String { title }

    init(_ title: String, _ icon: String, _ groups: [PreferenceGroup]) {
        self.title = title
        self.icon = icon
        self.groups = groups
    }
}

package struct NetworkInterface: Decodable, Sendable {
    package let name: String
    package let value: String
}
