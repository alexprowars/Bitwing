import Foundation

package enum PreferenceSaveError: Error {
    case conflict(Set<String>)
    case unverified
    case different(Set<String>, ServerPreferences)
}

/// A draft lives only for the lifetime of the sheet. Keep partially typed numbers
/// separate from the server snapshot so an invalid input can never become zero.
package struct PreferenceDraft: Sendable {
    private let baseline: [String: PreferenceValue]
    private var edits = [String: String]()
    package var folders: [WatchedFolder] = []

    private static let requiredPaths: Set<String> = [
        "save_path", "temp_path", "web_ui_address", "proxy_ip", "torrent_files_backup_dir",
        "torrent_files_finished_backup_dir", "web_ui_https_cert_path", "web_ui_https_key_path",
        "alternative_webui_path", "ip_filter_path", "file_log_path"
    ]
    private static let limits = ["max_ratio", "max_seeding_time", "max_inactive_seeding_time"]

    package init(_ server: ServerPreferences) {
        baseline = server.values
        revert()
    }

    package mutating func revert() {
        edits.removeAll()
        if case .folders(let entries) = baseline["scan_dirs"] {
            folders = entries.sorted { $0.key < $1.key }.map { WatchedFolder(source: $0.key, target: $0.value) }
        }
    }

    package func supports(_ field: PreferenceField) -> Bool {
        guard baseline[field.id] != nil else { return false }
        if let key = field.requires, baseline[key] == nil { return false }
        if let key = Self.limits.first(where: { field.id == $0 + "_enabled" }) {
            return baseline[key] != nil
        }
        return true
    }

    package func isEnabled(_ field: PreferenceField) -> Bool {
        guard let parent = field.requires, let dependency = PreferenceField.byKey[parent] else { return true }
        return isEnabled(dependency) && (parent == "proxy_type" ? text(parent) != "None" : text(parent) == "true")
    }

    package func text(_ key: String) -> String {
        if let edit = edits[key] { return edit }
        guard let value = baseline[key] else { return "" }
        switch PreferenceField.byKey[key]?.control {
        case .number(_, _, let scale) where scale > 1:
            guard case .integer(let raw) = value else { return "" }
            if raw.isMultiple(of: scale) { return String(raw / scale) }
            return String(Double(raw) / Double(scale))
        case .clock:
            guard case .integer(let hour) = value, let minuteKey = PreferenceField.byKey[key]?.minutesKey,
                  case .integer(let minute) = baseline[minuteKey] else { return "" }
            return String(format: "%02d:%02d", hour, minute)
        default:
            if Self.limits.contains(key), value.text.hasPrefix("-") { return "" }
            return value.text
        }
    }

    package mutating func set(_ key: String, _ input: String) {
        guard let field = PreferenceField.byKey[key], supports(field), isEnabled(field) else { return }
        edits[key] = input
        // qBittorrent enables a limit by setting its value. Sending just "enabled" has no effect.
        if let limit = Self.limits.first(where: { key == $0 + "_enabled" }),
           input == "true", text(limit).isEmpty {
            edits[limit] = limit == "max_ratio" ? "1" : "60"
        }
        if key == "current_network_interface", baseline["current_interface_address"] != nil {
            edits["current_interface_address"] = baseline[key]?.text == input
                ? baseline["current_interface_address"]?.text : ""
        }
    }

    private func value(_ field: PreferenceField) -> PreferenceValue? {
        let raw = text(field.id)
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch field.control {
        case .toggle:
            return Bool(raw).map(PreferenceValue.bool)
        case .text, .lines, .password, .interface, .address:
            if Self.requiredPaths.contains(field.id), clean.isEmpty { return nil }
            return .string(raw)
        case .choice(let options):
            guard options.contains(where: { $0.id == raw }) else { return nil }
            switch baseline[field.id] {
            case .integer: return Int(raw).map(PreferenceValue.integer)
            case .bool: return Bool(raw).map(PreferenceValue.bool)
            case .string: return .string(raw)
            default: return nil
            }
        case .ratio:
            guard let ratio = Self.number(clean), (0...Double(Int32.max)).contains(ratio) else { return nil }
            if let integer = Int(exactly: ratio) { return .integer(integer) }
            return .decimal(ratio)
        case .number(let bounds, _, let scale):
            guard let number = Self.number(clean),
                  let scaled = Int(exactly: number * Double(scale)),
                  (bounds.lowerBound * scale...bounds.upperBound * scale).contains(scaled) else { return nil }
            return .integer(scaled)
        case .clock:
            guard let pair = time(field.id) else { return nil }
            return .integer(pair.hour)
        case .folders:
            var entries = [String: WatchedFolder.Target]()
            for folder in folders {
                let source = folder.source.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !source.isEmpty, entries[source] == nil,
                      folder.destination != .custom || !folder.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { return nil }
                entries[source] = folder.target
            }
            return .folders(entries)
        }
    }

    private static func number(_ string: String) -> Double? {
        guard string.allSatisfy({ "-+0123456789.,".contains($0) }),
              let value = Double(string.replacingOccurrences(of: ",", with: ".")), value.isFinite else { return nil }
        return value
    }

    package func time(_ key: String) -> (hour: Int, minute: Int)? {
        let parts = text(key).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        return (h, m)
    }

    package var changedKeys: Set<String> {
        var changed = Set<String>()
        var candidates = Set(edits.keys)
        if baseline["scan_dirs"] != nil { candidates.insert("scan_dirs") }
        for key in candidates {
            guard let field = PreferenceField.byKey[key], isEnabled(field) else { continue }
            if value(field) != baseline[key] {
                changed.insert(key)
            } else if case .clock = field.control, let clock = time(key),
                      baseline[field.minutesKey] != .integer(clock.minute) {
                changed.insert(key)
            }
        }
        return changed
    }

    package var issues: [String: String] {
        let changed = changedKeys
        var result = [String: String]()
        for key in changed {
            guard let field = PreferenceField.byKey[key], value(field) == nil else { continue }
            switch field.control {
            case .number(let range, _, _):
                result[key] = L("Допустимый диапазон от %@ до %@.", range.lowerBound, range.upperBound)
            case .ratio: result[key] = L("Укажите рейтинг от нуля, например 1,5.")
            case .folders: result[key] = L("Проверьте пути. Папки не должны повторяться.")
            default: result[key] = L("Проверьте значение.")
            }
        }
        // Enabling a feature can make a previously blank folder or certificate path mandatory.
        for key in Self.requiredPaths {
            guard let field = PreferenceField.byKey[key], let parent = field.requires,
                  changed.contains(parent), supports(field), isEnabled(field) else { continue }
            if value(field) == nil { result[key] = L("Заполните поле перед включением.") }
        }
        for key in ["max_connec", "max_connec_per_torrent", "max_uploads", "max_uploads_per_torrent"]
        where changed.contains(key) {
            if let field = PreferenceField.byKey[key], value(field) == .integer(0) {
                result[key] = L("Укажите −1 или положительное число.")
            }
        }
        if !changed.isDisjoint(with: ["outgoing_ports_min", "outgoing_ports_max"]),
           let first = Int(text("outgoing_ports_min")), let last = Int(text("outgoing_ports_max")), first > last {
            result["outgoing_ports_min"] = L("Первый порт не может быть больше последнего.")
        }
        return result
    }

    /// The form is a sparse JSON patch. The only unchanged values sent are required clock companions.
    func patch() throws -> [String: PreferenceValue] {
        guard issues.isEmpty else { throw ClientError.response }
        var result = [String: PreferenceValue]()
        for key in changedKeys {
            guard let field = PreferenceField.byKey[key], let encoded = value(field) else {
                throw ClientError.response
            }
            result[key] = encoded
            if case .clock = field.control, let time = time(key) {
                result[field.minutesKey] = .integer(time.minute)
            }
        }
        return result
    }

    /// Check only overlapping edits. Another client may have changed unrelated settings.
    func conflicts(with latest: ServerPreferences) throws -> Set<String> {
        let patch = try patch()
        var keys = Set(patch.keys)
        for key in patch.keys {
            var parent = PreferenceField.byKey[key]?.requires
            while let id = parent {
                keys.insert(id)
                parent = PreferenceField.byKey[id]?.requires
            }
            if let limit = Self.limits.first(where: { key == $0 + "_enabled" }) { keys.insert(limit) }
        }
        // A concurrent switch from “stop” to “delete with files” changes what a new limit means.
        if changesSeedingLimits { keys.formUnion(["max_ratio_act", "share_limits_mode"]) }
        for pair: Set<String> in [["current_network_interface", "current_interface_address"],
                                  ["outgoing_ports_min", "outgoing_ports_max"]] where !keys.isDisjoint(with: pair) {
            keys.formUnion(pair)
        }
        return Set(keys.filter { key in
            guard latest.values[key] != baseline[key] else { return false }
            guard let desired = patch[key] else { return true }
            return latest.values[key] != desired
        })
    }

    func unconfirmed(in latest: ServerPreferences) throws -> Set<String> {
        try Set(patch().compactMap { key, expected in
            if case .password = PreferenceField.byKey[key]?.control { return nil }
            return latest.values[key] == expected ? nil : key
        })
    }

    package var changesAccess: Bool {
        !changedKeys.isDisjoint(with: ["web_ui_address", "web_ui_port", "web_ui_upnp", "use_https",
            "web_ui_https_cert_path", "web_ui_https_key_path", "web_ui_clickjacking_protection_enabled",
            "web_ui_csrf_protection_enabled", "web_ui_secure_cookie_enabled", "web_ui_host_header_validation_enabled",
            "web_ui_domain_list", "web_ui_use_custom_http_headers_enabled", "web_ui_custom_http_headers",
            "web_ui_reverse_proxy_enabled", "web_ui_reverse_proxies_list", "alternative_webui_enabled",
            "alternative_webui_path", "ssrf_mitigation", "validate_https_tracker_certificate",
            "current_network_interface", "current_interface_address", "proxy_ip", "proxy_type",
            "mail_notification_smtp", "dyndns_service"])
    }

    private var changesSeedingLimits: Bool {
        changedKeys.contains { $0.hasPrefix("max_ratio") || $0.contains("seeding_time") || $0 == "share_limits_mode" }
    }

    package var willDeleteContent: Bool { text("max_ratio_act") == "3" && changesSeedingLimits }

    package var affectsFiles: Bool {
        let keys = changedKeys
        if !keys.isDisjoint(with: ["auto_delete_mode", "delete_torrent_content_files", "save_path", "temp_path",
            "temp_path_enabled", "torrent_content_remove_option", "remove_torrent_file_backup", "scan_dirs"]) { return true }
        return ["1", "3"].contains(text("max_ratio_act")) && changesSeedingLimits
    }
}
