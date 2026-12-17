import Observation
import SwiftUI

@MainActor
@Observable
final class AppHapticFeedback {
    enum Cue: Equatable, Sendable {
        case copyConfirmation
        case completion
        case warning
        case error

        var sensoryFeedback: SensoryFeedback {
            switch self {
            case .copyConfirmation:
                // A light impact was too weak to notice on a copy
                // (owner feedback 2026-12-18, cominavi/cominavi#108 W6.4).
                .success
            case .completion:
                .success
            case .warning:
                .warning
            case .error:
                .error
            }
        }
    }

    struct Event: Equatable, Sendable {
        let sequence: UInt64
        let cue: Cue?
    }

    private(set) var event = Event(sequence: 0, cue: nil)

    func play(_ cue: Cue) {
        event = Event(sequence: event.sequence &+ 1, cue: cue)
    }
}

extension EnvironmentValues {
    @Entry var appHapticFeedback: AppHapticFeedback? = nil
}
