import Foundation

/// What a Profile page says when an action fails. Only words the app wrote
/// reach the page: a server's message, or the system's text for an
/// unexpected error, is replaced by a sentence about the action.
enum ProfileFailure {
    enum Action {
        case signOut
        case deleteAccount
        case linkCirclems
        case turnOffNotifications
        case discardChanges

        var sentence: String {
            switch self {
            case .signOut:
                String(localized: "You weren't signed out. Try again.", table: "Profile")
            case .deleteAccount:
                String(localized: "Your account wasn't deleted. Try again.", table: "Profile")
            case .linkCirclems:
                String(localized: "Circle.ms wasn't linked. Try again.", table: "Profile")
            case .turnOffNotifications:
                String(localized: "Notifications weren't turned off. Try again.", table: "Profile")
            case .discardChanges:
                String(localized: "The changes weren't discarded. Try again.", table: "Profile")
            }
        }
    }

    /// The sentence for a failed action: being offline, an error the app
    /// describes itself, or else what did not happen.
    static func message(for error: any Error, after action: Action) -> String {
        detail(for: error) ?? action.sentence
    }

    /// The reason, when it is one the app can put in its own words; nil
    /// for anything else, such as a server's message.
    static func detail(for error: any Error) -> String? {
        if isOffline(error) {
            return String(localized: "You're offline. Connect to the internet and try again.", table: "Profile")
        }
        switch error {
        case let error as ProfileError:
            return error.errorDescription
        case let error as CirclemsAuthorizationFlowError:
            return error.errorDescription
        case let error as CominaviServiceError:
            switch error {
            case .notLoggedIn, .authenticationStorageUnavailable, .logoutPending,
                 .accountDeletionPending, .circlemsCredentialTransferPending:
                return error.errorDescription
            default:
                return nil
            }
        default:
            return nil
        }
    }

    static func isOffline(_ error: any Error) -> Bool {
        guard let error = error as? URLError else { return false }
        return offlineCodes.contains(error.code)
    }

    private static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet,
        .networkConnectionLost,
        .dataNotAllowed,
        .internationalRoamingOff,
        .cannotFindHost,
        .cannotConnectToHost,
        .timedOut,
    ]
}
