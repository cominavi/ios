import Foundation

/// One change to the person's name or photo that is waiting for the service.
///
/// A change is sent with a request ID and a base revision. Once it may have
/// reached the service it is replayed with exactly those values, so a lost
/// response can never apply it twice or apply a different payload under the
/// same request ID.
struct PendingProfileChange: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case displayName
        case avatarUpload
        case avatarDelete
    }

    /// What a change edits. An upload and a removal both edit the photo, so a
    /// newer one replaces an older one that was never sent.
    enum Subject: Hashable, Sendable {
        case name
        case photo
    }

    let kind: Kind
    let requestID: UUID
    let userID: String
    /// The profile revision the change was first sent against. Nil until the
    /// first send, so a photo queued behind a name takes the revision that
    /// the name's acknowledgement produced.
    var baseRevision: Int?
    /// True from the moment before the first send. The change may then have
    /// reached the service, so it is never replaced, only replayed.
    var hasBeenSent: Bool
    let displayName: String?
    let avatarData: Data?
    let contentType: String?

    var subject: Subject { kind == .displayName ? .name : .photo }

    static func displayName(_ value: String, userID: String) -> Self {
        Self(
            kind: .displayName,
            requestID: UUID(),
            userID: userID,
            baseRevision: nil,
            hasBeenSent: false,
            displayName: value,
            avatarData: nil,
            contentType: nil
        )
    }

    static func avatarUpload(_ data: Data, contentType: String, userID: String) -> Self {
        Self(
            kind: .avatarUpload,
            requestID: UUID(),
            userID: userID,
            baseRevision: nil,
            hasBeenSent: false,
            displayName: nil,
            avatarData: data,
            contentType: contentType
        )
    }

    static func avatarDelete(userID: String) -> Self {
        Self(
            kind: .avatarDelete,
            requestID: UUID(),
            userID: userID,
            baseRevision: nil,
            hasBeenSent: false,
            displayName: nil,
            avatarData: nil,
            contentType: nil
        )
    }

    init(
        kind: Kind,
        requestID: UUID,
        userID: String,
        baseRevision: Int?,
        hasBeenSent: Bool,
        displayName: String?,
        avatarData: Data?,
        contentType: String?
    ) {
        self.kind = kind
        self.requestID = requestID
        self.userID = userID
        self.baseRevision = baseRevision
        self.hasBeenSent = hasBeenSent
        self.displayName = displayName
        self.avatarData = avatarData
        self.contentType = contentType
    }

    private enum CodingKeys: String, CodingKey {
        case kind, requestID, userID, baseRevision, hasBeenSent
        case displayName, avatarData, contentType
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        kind = try values.decode(Kind.self, forKey: .kind)
        requestID = try values.decode(UUID.self, forKey: .requestID)
        userID = try values.decode(String.self, forKey: .userID)
        baseRevision = try values.decodeIfPresent(Int.self, forKey: .baseRevision)
        // The single-change record of earlier builds had a base revision from
        // the start and may have been sent, so it is replayed as sent.
        hasBeenSent = try values.decodeIfPresent(Bool.self, forKey: .hasBeenSent)
            ?? (baseRevision != nil)
        displayName = try values.decodeIfPresent(String.self, forKey: .displayName)
        avatarData = try values.decodeIfPresent(Data.self, forKey: .avatarData)
        contentType = try values.decodeIfPresent(String.self, forKey: .contentType)
    }
}

/// The order and replacement rules of the profile outbox. Pure, so the rules
/// are tested without a service.
///
/// - At most one change per subject is waiting to be sent. A newer change
///   replaces it only while it was never sent; a sent change stays, and the
///   newer one waits behind it.
/// - A change that may already have reached the service is sent first.
/// - Otherwise a name goes before a photo.
struct ProfileChangeQueue: Equatable, Sendable {
    private(set) var changes: [PendingProfileChange]

    init(_ changes: [PendingProfileChange] = []) {
        self.changes = changes
    }

    var isEmpty: Bool { changes.isEmpty }
    var count: Int { changes.count }

    var next: PendingProfileChange? {
        changes.first(where: \.hasBeenSent)
            ?? changes.first(where: { $0.subject == .name })
            ?? changes.first
    }

    /// The newest change of `subject`, which is what the person last chose.
    func latest(_ subject: PendingProfileChange.Subject) -> PendingProfileChange? {
        changes.last { $0.subject == subject }
    }

    /// The newest change of `subject` that may already have reached the service.
    func sent(_ subject: PendingProfileChange.Subject) -> PendingProfileChange? {
        changes.last { $0.subject == subject && $0.hasBeenSent }
    }

    mutating func enqueue(_ change: PendingProfileChange) {
        if let index = changes.firstIndex(where: {
            $0.subject == change.subject && !$0.hasBeenSent
        }) {
            changes[index] = change
        } else {
            changes.append(change)
        }
    }

    /// Drops the change of `subject` that was never sent, if any.
    mutating func removeUnsent(_ subject: PendingProfileChange.Subject) {
        changes.removeAll { $0.subject == subject && !$0.hasBeenSent }
    }

    mutating func removeAll(_ subject: PendingProfileChange.Subject) {
        changes.removeAll { $0.subject == subject }
    }

    mutating func remove(_ requestID: UUID) {
        changes.removeAll { $0.requestID == requestID }
    }

    /// Records that the change is about to be sent against `baseRevision`.
    /// A change that was sent before keeps its first base revision.
    mutating func markSent(_ requestID: UUID, baseRevision: Int) {
        guard let index = changes.firstIndex(where: { $0.requestID == requestID }),
              !changes[index].hasBeenSent
        else { return }
        changes[index].baseRevision = baseRevision
        changes[index].hasBeenSent = true
    }
}
