import Foundation

package struct ServerStats: Sendable {
    package private(set) var peers, ioJobs, announces: Int?
    package private(set) var buffers, queuedBytes, wasted: Int64?
    package private(set) var readHits, readOverload, writeOverload, queueTime, latency: Double?

    mutating func apply(_ patch: ServerChanges) {
        peers = patch.total_peer_connections ?? peers
        ioJobs = patch.queued_io_jobs ?? ioJobs
        announces = patch.queued_tracker_announces ?? announces
        wasted = patch.total_wasted_session ?? wasted
        buffers = patch.total_buffers_size ?? buffers
        queuedBytes = patch.total_queued_size ?? queuedBytes
        readHits = patch.read_cache_hits?.value ?? readHits
        readOverload = patch.read_cache_overload?.value ?? readOverload
        writeOverload = patch.write_cache_overload?.value ?? writeOverload
        latency = patch.request_latency?.value ?? latency
        queueTime = patch.average_time_queue?.value ?? queueTime
    }
}

package struct SpeedSample: Identifiable, Sendable {
    package let id: Date
    package let down, up: Int64
    package let segment: Int
}

package struct SpeedHistory: Sendable {
    package private(set) var samples: [SpeedSample] = []
    package init() {}

    package mutating func record(at date: Date, down: Int64, up: Int64) {
        if let latest = samples.last, date < latest.id { samples.removeAll() }
        var segment = samples.last?.segment ?? 0
        if let latest = samples.last {
            let gap = date.timeIntervalSince(latest.id)
            if gap > 10 { segment += 1 }
            if gap < 1 { samples.removeLast() }
        }
        samples.append(.init(id: date, down: max(0, down), up: max(0, up), segment: segment))
        let start = date.addingTimeInterval(-3600)
        if let first = samples.firstIndex(where: { $0.id >= start }), first > 0 { samples.removeFirst(first) }
    }
}
