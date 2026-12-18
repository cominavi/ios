import XCTest

/// The states the layout guard checks besides those of the screenshot
/// baseline (`BaselineCatalog`, which the sweep sessions of
/// cominavi/cominavi#110 extend to Explore, Shared Plans and Profile).
///
/// A defect that a person had to point out, on a screen the baseline does not
/// reach, gets a state here that shows it, so the guard keeps catching it.
/// The ids start with `G`, so they never clash with the baseline's.
enum LayoutGuardStates {
    static let catalog: [BaselineState] = BaselineCatalog.all + all

    static let all: [BaselineState] = []
}
