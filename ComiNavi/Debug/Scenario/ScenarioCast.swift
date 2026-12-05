#if DEBUG
import CryptoKit
import Foundation

/// One person in the scenario world. Mika is the signed-in user; the others
/// are friends whose edits come from their own Automerge replicas.
struct ScenarioMember: Hashable, Sendable {
    let key: String
    let displayName: String
    /// 32 lowercase hex characters, the shape of a ComiNavi public user ID.
    let userID: String
    /// The hue of the generated avatar, 0...1.
    let hue: Double
    let hasAvatar: Bool

    init(_ key: String, _ displayName: String, hue: Double, hasAvatar: Bool = true) {
        self.key = key
        self.displayName = displayName
        userID = ScenarioID.userID(key)
        self.hue = hue
        self.hasAvatar = hasAvatar
    }

    /// The relative URL the service returns for an avatar.
    var avatarURL: URL? {
        hasAvatar ? Self.avatarURL(userID: userID) : nil
    }

    static func avatarURL(userID: String) -> URL {
        URL(string: "/api/v2/users/\(userID)/avatar")!
    }
}

enum ScenarioCast {
    static let mika = ScenarioMember("mika", "Mika", hue: 0.95)
    static let aoi = ScenarioMember("aoi", "Aoi", hue: 0.58)
    static let ren = ScenarioMember("ren", "Ren", hue: 0.08)
    static let hina = ScenarioMember("hina", "Hina", hue: 0.36)
    static let sora = ScenarioMember("sora", "Sora", hue: 0.74)
    /// Yuki has no picture, so screens show the empty-avatar state too.
    static let yuki = ScenarioMember("yuki", "Yuki", hue: 0.14, hasAvatar: false)

    static let all = [mika, aoi, ren, hina, sora, yuki]
    /// Kai was in Summer Run and left.
    static let kai = ScenarioMember("kai", "Kai", hue: 0.48)
    static let former = [kai]
}

/// Deterministic identifiers, so every launch builds the same world.
enum ScenarioID {
    static func userID(_ key: String) -> String {
        Insecure.MD5.hash(data: Data("scenario:\(key)".utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    /// A version-4-shaped UUID derived from `seed`.
    static func uuid(_ seed: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("scenario-uuid:\(seed)".utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x40
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    static func lowercaseUUID(_ seed: String) -> String {
        uuid(seed).uuidString.lowercased()
    }

    /// 64 lowercase hex characters, the shape of a notification event ID.
    static func eventID(_ seed: String) -> String {
        SHA256.hash(data: Data("scenario-event:\(seed)".utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
#endif
