import Foundation

/// UserDefaults values that belong to one ComiNavi account on this iPhone,
/// like the account's on-device database: the person's choices about their
/// X results, the notification reminder and Circle.ms copying. Each key
/// carries the storage namespace and the public user ID, so another account
/// on the same iPhone never reads them, and deleting the account removes
/// them with its other data.
enum AccountDefaults {
    static func key(
        _ name: String,
        publicUserID: String,
        namespace: String = AppEnvironment.current.storageNamespace
    ) -> String {
        prefix(publicUserID: publicUserID, namespace: namespace) + name
    }

    /// Removes every value of one account. Other accounts' values and the
    /// device's own settings stay.
    static func removeAll(
        publicUserID: String,
        namespace: String = AppEnvironment.current.storageNamespace,
        defaults: UserDefaults = .standard
    ) {
        let prefix = prefix(publicUserID: publicUserID, namespace: namespace)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            defaults.removeObject(forKey: key)
        }
    }

    /// Ends with a separator, so one user ID is never the start of another.
    private static func prefix(publicUserID: String, namespace: String) -> String {
        "cominavi.account.\(namespace).\(publicUserID)/"
    }
}
