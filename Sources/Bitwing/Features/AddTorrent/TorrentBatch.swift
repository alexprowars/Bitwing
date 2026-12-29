import Foundation
import Observation
import TorrentKit

@MainActor @Observable
final class TorrentBatch {
    struct Entry: Identifiable {
        enum Phase: Equatable {
            case waiting, ready, sending, accepted, duplicate
            case failed(String), uncertain
        }
        let id = UUID()
        let url: URL
        var draft: TorrentDraft?
        var included = true
        var phase = Phase.waiting
        var submissionIssue: String?
        var selected: Bool { phase == .ready && included && (draft?.selectedCount ?? 0) > 0 }
        var problem: Bool {
            switch phase {
            case .failed, .uncertain: true
            default: false
            }
        }
        var retryable: Bool {
            if case .failed = phase { return true }
            return false
        }
    }

    private(set) var entries = [Entry]()
    private(set) var authorized = false
    private(set) var revision = UUID()
    private(set) var attempted = false
    private(set) var sending = false
    var reviewID: UUID?

    var active: Bool { !entries.isEmpty }
    var waiting: Int { entries.count { $0.phase == .waiting } }
    var accepted: Int { entries.count { $0.phase == .accepted } }
    var count: Int { entries.count { $0.selected } }
    var hasProblems: Bool { entries.contains(where: \.problem) }
    var canSubmit: Bool { authorized && !sending && waiting == 0 && count > 0 && bytes != nil }
    var reviewDraft: TorrentDraft? { entries.first { $0.id == reviewID && $0.phase == .ready }?.draft }
    var bytes: Int64? {
        var total: Int64 = 0
        for entry in entries where entry.selected {
            let (next, overflow) = total.addingReportingOverflow(entry.draft?.selectedBytes ?? 0)
            if overflow { return nil }
            total = next
        }
        return total
    }

    func append(_ files: [URL], authorized: Bool) {
        guard !attempted, !sending else { return }
        var known = Set(entries.map { $0.url.standardizedFileURL })
        for url in files where url.isFileURL && TorrentDrop.supported(url) && known.insert(url.standardizedFileURL).inserted {
            entries.append(Entry(url: url))
        }
        self.authorized = authorized
        revision = UUID()
    }

    func switchServer() {
        guard active && !attempted else { return }
        authorized = false
        reviewID = nil
        for index in entries.indices { entries[index].phase = .waiting }
        revision = UUID()
    }

    func authorize() {
        authorized = true
        revision = UUID()
    }

    func retry(_ id: UUID) {
        guard !sending, let index = entries.firstIndex(where: { $0.id == id && $0.retryable }) else { return }
        entries[index].phase = .waiting
        revision = UUID()
    }

    func select(_ id: UUID?, included: Bool) {
        for index in entries.indices where entries[index].phase == .ready && (id == nil || entries[index].id == id) {
            entries[index].included = included
        }
    }

    func deselect(_ ids: Set<UUID>) {
        for index in entries.indices where entries[index].phase == .ready && ids.contains(entries[index].id) {
            entries[index].included = false
        }
    }

    func setPriority(_ priority: FilePriority, indices: Set<Int>) {
        guard let index = entries.firstIndex(where: { $0.id == reviewID && $0.phase == .ready }) else { return }
        entries[index].draft?.setPriority(priority, indices: indices)
        entries[index].included = true
    }

    func prepare(using api: API) async {
        guard authorized && !sending else { return }
        let token = revision
        var known = Set<String>()
        for entry in entries where entry.phase == .ready || entry.phase == .accepted || entry.phase == .uncertain {
            if let draft = entry.draft { known.formUnion(draft.torrentIDs) }
        }
        for index in entries.indices where entries[index].phase == .waiting {
            guard !Task.isCancelled, token == revision else { return }
            do {
                let input = try await Source.open(entries[index].url)
                guard !Task.isCancelled, token == revision else { return }
                guard var draft = try await api.preview(input) else { throw ClientError.metadata }
                guard !Task.isCancelled, token == revision else { return }
                if !known.isDisjoint(with: draft.torrentIDs) {
                    entries[index].phase = .duplicate
                    continue
                }
                known.formUnion(draft.torrentIDs)
                if let old = entries[index].draft { draft.restoreSelection(from: old) }
                entries[index].draft = draft
                entries[index].phase = .ready
            } catch {
                guard !Task.isCancelled, token == revision else { return }
                entries[index].phase = .failed(Store.describe(error))
            }
        }
    }

    func send(using api: API, options: DownloadOptions, plans: [UUID: MediaPlan] = [:],
              progress: MediaProgress = MediaProgress()) async {
        guard canSubmit else { return }
        sending = true
        attempted = true
        reviewID = nil
        defer { sending = false }
        // Each draft has its own file order. Insert in reverse when prepending to preserve display order.
        var targets = entries.indices.filter { entries[$0].selected }
        if options.queueTop { targets.reverse() }
        for index in targets {
            guard let draft = entries[index].draft else { continue }
            entries[index].phase = .sending
            do {
                if let plan = plans[entries[index].id] {
                    try await progress.add(draft, options: options, plan: plan, using: api)
                } else {
                    try await api.add(draft, options: options)
                }
                entries[index].phase = .accepted
            } catch let error as ClientError where error == .expired || error == .addRejected || error == .emptySelection {
                entries[index].phase = .failed(Store.describe(error))
            } catch let error as MediaSubmissionError {
                entries[index].submissionIssue = error.localizedDescription
                entries[index].phase = .uncertain
                break
            } catch let error as MediaError {
                entries[index].phase = .failed(error.localizedDescription)
            } catch ClientError.unauthorized {
                entries[index].phase = .failed(ClientError.unauthorized.localizedDescription)
                break
            } catch {
                // A lost response can mean a successful add. Never replay it or the rest of the batch automatically.
                entries[index].phase = .uncertain
                break
            }
        }
    }
}
