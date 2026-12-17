import Foundation

/// Your own changes show the `clock` glyph only when they are late: while
/// the plan is offline, or once a change has waited `delay` seconds for
/// the server (§5.3.3). A change that the server takes at once never draws
/// a glyph, which only flashed and said nothing (owner feedback 2026-12-18).
struct SharedPlanUnsentGrace: Equatable {
    static let delay: TimeInterval = 5

    /// When each pending operation was first seen on this device.
    private(set) var since: [UUID: Date] = [:]

    /// Remembers new pending operations and forgets acknowledged ones.
    mutating func update(pending: Set<UUID>, now: Date) {
        since = since.filter { pending.contains($0.key) }
        for id in pending where since[id] == nil {
            since[id] = now
        }
    }

    func isLate(_ id: UUID, offline: Bool, now: Date) -> Bool {
        if offline { return true }
        guard let first = since[id] else { return false }
        return now.timeIntervalSince(first) >= Self.delay
    }

    /// The next moment a pending operation turns late, if one is still early.
    func nextDeadline(now: Date) -> Date? {
        since.values
            .map { $0.addingTimeInterval(Self.delay) }
            .filter { $0 > now }
            .min()
    }
}
