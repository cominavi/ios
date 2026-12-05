import Foundation

/// Settles the conflicts that need no person (design §3.6, §9.4): the same
/// value written twice, the same circle or want added twice with nothing
/// overlapping, and a removal racing an edit.
///
/// Exactly one device acts on each: the one that authored the candidate
/// with the greatest change hash (`isDesignatedHere`). It sends the same
/// explicit operation a person would, once, and only while the plan is in
/// sync. A conflict that stays open for ten minutes after this device first
/// saw it in sync, because the designated device is away, becomes a one-tap
/// decision for anyone ("Combine Lists"). The first-seen times outlive a
/// relaunch, so reopening the app does not restart the ten minutes; a new
/// decision appears only while the plan is in sync.
@MainActor
@Observable
final class SharedPlanAutomaticResolver {
    /// The write that settles one conflict.
    enum Settlement: Equatable, Sendable {
        /// Keep one candidate's value (`resolveDocumentConflict`).
        case selectCandidate(conflictID: String, changeHash: String)
        /// Combine two copies of a circle, keeping the one added first.
        case combineCircle(SharedPlanCircleKey, keeping: UUID)
        /// Combine two copies of a want, keeping the one added first.
        case combineNeed(SharedPlanCircleKey, needID: UUID, keeping: UUID)
    }

    /// What the store knows about one plan when its board or sync changes.
    struct Input: Equatable, Sendable {
        let comiketNo: Int
        let resolutions: [SharedPlanBoard.AutomaticResolution]
        /// The plan's sync session is up to date with the server.
        let isInSync: Bool
        /// This device may write to the plan.
        let canWrite: Bool
    }

    /// How long a conflict stays automatic before anyone may settle it.
    static let fallbackDelay: TimeInterval = 10 * 60

    /// Conflicts nobody settled within ten minutes in sync, by plan. The
    /// plan shows them as one-tap decisions.
    private(set) var unsettledConflictIDs: [String: Set<String>] = [:]

    /// Where the first-seen times are kept between launches.
    struct Storage {
        let defaults: UserDefaults
        let key: String
    }

    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let storage: Storage?
    @ObservationIgnored private var firstSeenInSync: [String: [String: Date]] = [:] {
        didSet { if firstSeenInSync != oldValue { save() } }
    }
    @ObservationIgnored private var isInSync: [String: Bool] = [:]
    @ObservationIgnored private var sent: [String: Set<String>] = [:]
    @ObservationIgnored private var wakeUps: [String: Task<Void, Never>] = [:]

    /// With no `storage`, the first-seen times last as long as the resolver,
    /// as in tests and scenarios.
    init(clock: @escaping @MainActor () -> Date = { Date() }, storage: Storage? = nil) {
        self.clock = clock
        self.storage = storage
        if let storage,
           let stored = storage.defaults.dictionary(forKey: storage.key) as? [String: [String: Double]]
        {
            firstSeenInSync = stored.mapValues { $0.mapValues(Date.init(timeIntervalSince1970:)) }
        }
    }

    private func save() {
        guard let storage else { return }
        let plans = firstSeenInSync.filter { !$0.value.isEmpty }
        if plans.isEmpty {
            storage.defaults.removeObject(forKey: storage.key)
        } else {
            storage.defaults.set(plans.mapValues { $0.mapValues(\.timeIntervalSince1970) }, forKey: storage.key)
        }
    }

    /// Records what is open and returns the settlements this device should
    /// send now. Each conflict is sent at most once; a failed send is left
    /// to the ten-minute fallback rather than retried in a loop.
    func examine(planID: String, _ input: Input) -> [Settlement] {
        let open = Set(input.resolutions.map(\.id))
        firstSeenInSync[planID] = firstSeenInSync[planID]?.filter { open.contains($0.key) }
        sent[planID] = sent[planID]?.intersection(open)
        isInSync[planID] = input.isInSync

        var settlements: [Settlement] = []
        if input.isInSync, input.canWrite {
            for resolution in input.resolutions
            where resolution.isDesignatedHere && sent[planID]?.contains(resolution.id) != true {
                guard let settlement = Self.settlement(for: resolution, comiketNo: input.comiketNo)
                else { continue }
                sent[planID, default: []].insert(resolution.id)
                settlements.append(settlement)
            }
        }
        if input.isInSync {
            let now = clock()
            var seen = firstSeenInSync[planID] ?? [:]
            for id in open where seen[id] == nil { seen[id] = now }
            firstSeenInSync[planID] = seen
        }
        reevaluate(planID: planID)
        return settlements
    }

    /// Moves conflicts past their ten minutes into `unsettledConflictIDs`
    /// and waits for the next one.
    func reevaluate(planID: String) {
        let now = clock()
        let seen = firstSeenInSync[planID] ?? [:]
        var due = Set(seen.filter { now.timeIntervalSince($0.value) >= Self.fallbackDelay }.keys)
        let current = unsettledConflictIDs[planID] ?? []
        // A stale copy, such as the one read at launch before the plan
        // syncs, may hold conflicts that were settled elsewhere.
        if isInSync[planID] != true { due.formIntersection(current) }
        if current != due { unsettledConflictIDs[planID] = due.isEmpty ? nil : due }

        wakeUps[planID]?.cancel()
        wakeUps[planID] = nil
        let next = seen.values
            .map { $0.addingTimeInterval(Self.fallbackDelay) }
            .filter { $0 > now }
            .min()
        if let next {
            let delay = next.timeIntervalSince(now)
            wakeUps[planID] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.reevaluate(planID: planID)
            }
        }
    }

    /// Forgets a plan, for example after leaving it.
    func forget(planID: String) {
        wakeUps[planID]?.cancel()
        wakeUps[planID] = nil
        firstSeenInSync[planID] = nil
        isInSync[planID] = nil
        sent[planID] = nil
        unsettledConflictIDs[planID] = nil
    }

    /// Forgets every plan and what is stored, when the account's data is
    /// cleared.
    func forgetAll() {
        for planID in Set(firstSeenInSync.keys).union(unsettledConflictIDs.keys).union(wakeUps.keys) {
            forget(planID: planID)
        }
        firstSeenInSync = [:]
        if let storage { storage.defaults.removeObject(forKey: storage.key) }
    }

    /// The write that settles a case of §3.6, whoever sends it.
    nonisolated static func settlement(
        for resolution: SharedPlanBoard.AutomaticResolution,
        comiketNo: Int
    ) -> Settlement? {
        let conflict = resolution.conflict
        switch resolution.kind {
        case .equalValues:
            guard let first = conflict.candidates.min(by: { $0.changeHash < $1.changeHash })
            else { return nil }
            return .selectCandidate(conflictID: conflict.conflictID, changeHash: first.changeHash)
        case .keep, .removalStands:
            let keeps = resolution.kind == .keep
            let candidate = conflict.candidates
                .filter { candidate in
                    let isActive = presenceState(candidate.value) == "active"
                    return keeps ? isActive : !isActive
                }
                .min { $0.changeHash < $1.changeHash }
            return candidate.map {
                .selectCandidate(conflictID: conflict.conflictID, changeHash: $0.changeHash)
            }
        case .combine:
            guard let wcID = resolution.wcID,
                  let circle = SharedPlanCircleKey(comiketNo: comiketNo, wcID: wcID),
                  let oldest = resolution.oldestRootOperationID
            else { return nil }
            if let needID = resolution.needID {
                return .combineNeed(circle, needID: needID, keeping: oldest)
            }
            return .combineCircle(circle, keeping: oldest)
        }
    }

    nonisolated static func presenceState(_ value: SharedPlanJSONValue) -> String? {
        switch value {
        case .string(let state): state
        case .object(let fields): fields["state"]?.stringValue
        default: nil
        }
    }
}
