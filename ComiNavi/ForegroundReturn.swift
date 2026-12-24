import SwiftUI

/// Tells a return to the app from a moment under Control Centre or a system
/// alert. Both end in `.active`, and SwiftUI reports `.inactive` between
/// `.background` and `.active`, so one change alone does not tell them apart.
struct ForegroundReturn {
    private var wasInBackground = false

    /// Takes each change of the scene phase, in order. True on the change to
    /// `.active` that ends a stay in the background.
    mutating func isReturn(from previous: ScenePhase, to phase: ScenePhase) -> Bool {
        if previous == .background { wasInBackground = true }
        guard phase == .active, wasInBackground else { return false }
        wasInBackground = false
        return true
    }
}
