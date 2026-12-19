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

    static let all: [BaselineState] = [
        BaselineState(
            "G01-plan-rejected-item", .sweepPlans, .after("P22-plan-unsent"),
            steps: [
                .scrollUntilVisible(.id(BaselineSweepStates.standRow)),
                .tap(.id(BaselineSweepStates.standRow)),
                .wait(.id("shared-plan-recovery-details")),
            ],
            mask: .none, layoutSensitive: true
        ),
        BaselineState(
            "G02-plan-recovery-options", .sweepPlans, .after("G01-plan-rejected-item"),
            steps: [.tap(.id("shared-plan-recovery-details")), .wait(.id("shared-plan-unsent"))],
            mask: .none, layoutSensitive: true
        ),
    ]
}
