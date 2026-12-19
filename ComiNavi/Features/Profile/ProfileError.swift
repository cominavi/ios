import Foundation

/// What can go wrong while editing the name or photo, in the words that the
/// Account page shows. Profile copy never borrows Shared Plans errors.
enum ProfileError: Error, Equatable, Sendable {
    case nameEmpty
    case nameTooLong
    case notSignedIn
    case notSavedOnDevice
    case nameNotSaved
    case photoNotUsable
    case photoUnreadable
    case nameSavedPhotoNotUsable
}

extension ProfileError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .nameEmpty:
            String(localized: "Enter a name.", table: "Profile")
        case .nameTooLong:
            String(localized: "Use 80 characters or fewer.", table: "Profile")
        case .notSignedIn:
            String(localized: "Sign in again to make changes", table: "Profile")
        case .notSavedOnDevice:
            // "device": the error has no main actor to ask which one it is on
            // (cominavi/cominavi#110 PA24).
            String(localized: "This change couldn't be saved on this device.", table: "Profile")
        case .nameNotSaved:
            String(localized: "Your name couldn't be saved.", table: "Profile")
        case .photoNotUsable:
            String(localized: "This photo couldn't be used. Try another one.", table: "Profile")
        case .photoUnreadable:
            String(localized: "This photo couldn't be opened. Try another one.", table: "Profile")
        case .nameSavedPhotoNotUsable:
            String(localized: "Name saved. The photo couldn't be used.", table: "Profile")
        }
    }
}

/// The rules of the display name, shared by the field and the store.
enum ProfileNameRules {
    /// The service limit, counted in Unicode scalars of the trimmed name.
    static let maximumLength = 80
    /// The counter appears above this length.
    static let counterThreshold = 60

    enum Validation: Equatable {
        case valid(String)
        case empty
        case tooLong
    }

    static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func length(_ value: String) -> Int {
        normalized(value).unicodeScalars.count
    }

    static func validate(_ value: String) -> Validation {
        let name = normalized(value)
        if name.isEmpty { return .empty }
        if name.unicodeScalars.count > maximumLength { return .tooLong }
        return .valid(name)
    }

    static func showsCounter(_ value: String) -> Bool {
        length(value) > counterThreshold
    }
}

/// The Name field on Account: what it shows and the message under it.
///
/// Return ends editing, and the name saves when the field loses focus or
/// the page closes, once. While the name is too long, Return does nothing:
/// the field keeps the keyboard and the text, so the person can shorten it.
/// A name left empty or too long when focus leaves goes back to the saved
/// name, and the footer says why until the person types again. Only typing
/// clears that message: the reset itself, or the saved name arriving from
/// the service, never does.
struct ProfileNameEditor: Equatable {
    private(set) var draft: String
    private(set) var message: ProfileError?
    /// The person typed since the last commit, so leaving the page has
    /// something to save. Committing twice for one edit sends nothing twice.
    private(set) var hasUnsavedEdits = false

    init(saved: String) {
        draft = saved
    }

    /// True while Return should leave the field as it is.
    var ignoresReturn: Bool {
        ProfileNameRules.validate(draft) == .tooLong
    }

    /// The person typed in the field.
    mutating func edit(_ text: String) {
        guard text != draft else { return }
        draft = text
        hasUnsavedEdits = true
        if message == .nameEmpty || message == .nameTooLong { message = nil }
    }

    /// The field lost focus, by Return or otherwise, or the page closed.
    /// Returns the name to send, if the person typed since the last commit
    /// and the name is valid and differs from the saved one.
    mutating func commit(saved: String) -> String? {
        guard hasUnsavedEdits else { return nil }
        hasUnsavedEdits = false
        switch ProfileNameRules.validate(draft) {
        case .empty:
            message = .nameEmpty
            draft = saved
            return nil
        case .tooLong:
            draft = saved
            message = .nameTooLong
            return nil
        case .valid(let name):
            message = nil
            draft = name
            return name == saved ? nil : name
        }
    }

    /// Esc on a hardware keyboard.
    mutating func restore(saved: String) {
        draft = saved
        message = nil
        hasUnsavedEdits = false
    }

    /// The saved name changed while the person was not typing.
    mutating func savedNameChanged(to name: String) {
        draft = name
        hasUnsavedEdits = false
    }

    mutating func show(_ error: ProfileError) {
        message = error
    }
}
