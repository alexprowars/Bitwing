import Foundation
import Observation
import TorrentKit

/// State owned by the settings window. The queue stays usable while settings are open.
@MainActor @Observable
final class SettingsSession {
    // SwiftUI can still read or write a row after the window closes or the profile changes.
    // Bind rows to this editor so they keep their own draft when the session detaches it.
    @MainActor @Observable final class Editor {
        var draft: PreferenceDraft

        init(_ draft: PreferenceDraft) { self.draft = draft }
    }

    private struct Target: Hashable {
        let id: UUID
        let base: URL

        init(_ connection: Connection) {
            id = connection.id
            base = connection.base
        }
    }

    private struct Pending {
        let draft: PreferenceDraft
        let reloadRequired: Bool
    }

    private var target: Target?
    private var pending: [Target: Pending] = [:]
    private(set) var sessionID: UUID?
    private(set) var loading = false
    private(set) var saving = false
    private(set) var error: String?
    private(set) var applied = false
    private(set) var sentPassword = false
    private(set) var reloadRequired = false
    private(set) var editor: Editor?
    var draft: PreferenceDraft? {
        get { editor?.draft }
        set { editor = newValue.map(Editor.init) }
    }

    var dirty: Bool { draft?.changedKeys.isEmpty == false }
    var hasOtherDrafts: Bool { !pending.isEmpty }
    var hasUnsavedChanges: Bool { dirty || hasOtherDrafts }

    func canSave(to store: Store) -> Bool {
        guard let draft, let connection = store.connection else { return false }
        return !loading && !saving && !reloadRequired && dirty && draft.issues.isEmpty &&
            store.canManage && sessionID == store.sessionID && target == Target(connection)
    }

    /// Keep edits separate even if two profiles have the same display name, or a profile's URL changes.
    func select(_ connection: Connection?, session: UUID) {
        guard session != sessionID else { return }
        if let target, let draft, dirty {
            pending[target] = Pending(draft: draft, reloadRequired: reloadRequired)
        }
        let next = connection.map(Target.init)
        let restored = next.flatMap { pending.removeValue(forKey: $0) }
        target = next
        sessionID = session
        draft = restored?.draft
        reloadRequired = restored?.reloadRequired ?? false
        error = reloadRequired ? L("Обновите настройки перед сохранением.") : nil
        applied = false
        loading = false
        saving = false
    }

    func forgetRemovedProfiles(_ profiles: [Connection]) {
        let available = Set(profiles.map(Target.init))
        pending = pending.filter { available.contains($0.key) }
    }

    func close() {
        sessionID = nil
        target = nil
        pending.removeAll()
        draft = nil
        error = nil
        applied = false
        loading = false
        reloadRequired = false
    }

    func discard() {
        draft?.revert()
        applied = false
        if !reloadRequired { error = nil }
    }

    func load(from store: Store) async {
        let session = store.sessionID
        guard let api = store.api, store.online, sessionID == session, !loading, !saving else { return }
        loading = true
        defer { if sessionID == session { loading = false } }
        do {
            let response = try await api.preferences()
            guard !Task.isCancelled, store.sessionID == session, sessionID == session else { return }
            draft = PreferenceDraft(response)
            error = nil
            applied = false
            reloadRequired = false
        } catch {
            if !Task.isCancelled, sessionID == session { self.error = Store.describe(error) }
        }
    }

    func save(to store: Store) async {
        guard let changes = draft, let sessionID, canSave(to: store) else { return }
        saving = true
        defer { saving = false }
        error = nil
        applied = false
        do {
            let actual = try await store.applyPreferences(changes, session: sessionID)
            guard self.sessionID == sessionID, store.sessionID == sessionID else { return }
            draft = PreferenceDraft(actual)
            sentPassword = changes.changedKeys.contains { $0.hasSuffix("_password") }
            applied = true
        } catch PreferenceSaveError.conflict(let keys) {
            reloadRequired = true
            error = L("Другие клиенты изменили настройки, связанные с «%@». Обновите значения перед сохранением.", name(of: keys))
        } catch PreferenceSaveError.different(let keys, let actual) {
            draft = PreferenceDraft(actual)
            error = L("Сервер изменил или отклонил «%@». Показаны фактические значения.", name(of: keys))
        } catch PreferenceSaveError.unverified {
            reloadRequired = true
            error = L("Не удалось проверить результат. Проверьте подключение и обновите настройки.")
        } catch {
            self.error = Store.describe(error)
        }
    }

    private func name(of keys: Set<String>) -> String {
        keys.sorted().compactMap { key in
            PreferenceField.byKey[key] ?? PreferenceField.byKey[key.replacingOccurrences(of: "_min", with: "_hour")]
        }.first.map { L($0.title) } ?? L("Настройки сервера")
    }
}
