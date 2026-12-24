import CryptoKit
import Foundation
import Observation

struct CominaviProfileIdentity: Codable, Equatable, Sendable {
    let provider: String
    let environment: String?
    let providerUserID: String?
    let email: String?

    var stableID: String {
        [provider, environment, providerUserID, email]
            .compactMap { $0 }
            .joined(separator: "\u{1f}")
    }

    private enum CodingKeys: String, CodingKey {
        case provider, environment, providerUserID, email
    }

    init(
        provider: String,
        environment: String? = nil,
        providerUserID: String? = nil,
        email: String? = nil
    ) {
        self.provider = provider
        self.environment = environment
        self.providerUserID = providerUserID
        self.email = email
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        provider = try values.decode(String.self, forKey: .provider)
        environment = try values.decodeIfPresent(String.self, forKey: .environment)
        email = try values.decodeIfPresent(String.self, forKey: .email)
        if let string = try? values.decode(String.self, forKey: .providerUserID) {
            providerUserID = string
        } else if let integer = try? values.decode(Int64.self, forKey: .providerUserID) {
            providerUserID = String(integer)
        } else {
            providerUserID = nil
        }
    }
}

struct CominaviUserProfile: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var displayName: String
    var avatarURL: URL?
    var revision: Int
    var identities: [CominaviProfileIdentity]
    var displayNameExplicitlyEdited: Bool?
    var avatarExplicitlyEdited: Bool?
    /// The profile revision at which this device last saw the photo change.
    /// The avatar URL is the same for every photo of a person, so the image
    /// cache is keyed by this value: a name change keeps the cached photo,
    /// and a new photo gets a new key. Set by `CominaviProfileStore`.
    var avatarVersion: Int? = nil
}

protocol CominaviProfileServicing: Sendable {
    func fetchProfile() async throws -> CominaviUserProfile
    /// The profile that came with the session on this device, without a
    /// request. Nil when nobody is signed in.
    func storedUserProfile() async -> CominaviUserProfile?
    func updateDisplayName(
        _ displayName: String,
        baseRevision: Int,
        requestID: UUID
    ) async throws -> CominaviUserProfile
    func uploadAvatar(
        _ data: Data,
        contentType: String,
        baseRevision: Int,
        requestID: UUID
    ) async throws -> CominaviUserProfile
    func deleteAvatar(
        baseRevision: Int,
        requestID: UUID
    ) async throws -> CominaviUserProfile
}

extension CominaviProfileServicing {
    func storedUserProfile() async -> CominaviUserProfile? { nil }
}

protocol CominaviAvatarLoading: Sendable {
    func loadAvatarData(from url: URL) async throws -> Data
}

protocol CominaviProfileMutationPersisting: Sendable {
    func load(userID: String) throws -> Data?
    func save(_ data: Data, userID: String) throws
    func clear(userID: String) throws
}

struct FileCominaviProfileMutationStore: CominaviProfileMutationPersisting {
    let directory: URL

    func load(userID: String) throws -> Data? {
        let url = fileURL(userID: userID)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    func save(_ data: Data, userID: String) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let url = fileURL(userID: userID)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }

    func clear(userID: String) throws {
        let url = fileURL(userID: userID)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    private func fileURL(userID: String) -> URL {
        let digest = SHA256.hash(data: Data(userID.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return directory.appendingPathComponent("profile-mutation-\(digest).json")
    }
}

final class InMemoryCominaviProfileMutationStore: @unchecked Sendable,
    CominaviProfileMutationPersisting
{
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    func load(userID: String) -> Data? {
        lock.withLock { values[userID] }
    }

    func save(_ data: Data, userID: String) {
        lock.withLock { values[userID] = data }
    }

    func clear(userID: String) {
        lock.withLock { values[userID] = nil }
    }
}

