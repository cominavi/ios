import XCTest

// The vocabulary the screenshot baseline declares its states in. The states
// themselves are in BaselineMapStates.swift and BaselineCircleStates.swift;
// BaselineEngine.swift launches, drives, settles and shoots them. See
// docs/uikit-baseline.md.

/// A language the baseline is shot in. The raw value is the directory name
/// and the `BASELINE_LANGUAGES` token.
enum BaselineLanguage: String, CaseIterable, Sendable {
    case english = "en"
    case japanese = "ja"
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case korean = "ko"

    /// The languages of a run that names none: the three the UIKit
    /// baseline compares. The visual sweep names all five.
    static let defaults: [BaselineLanguage] = [.english, .japanese, .simplifiedChinese]

    var testLanguage: UITestLanguage {
        switch self {
        case .english: .english
        case .japanese: .japanese
        case .simplifiedChinese: .simplifiedChinese
        case .traditionalChinese: .traditionalChinese
        case .korean: .korean
        }
    }
}

/// The system appearance a shot is taken in. The host sets it on the
/// simulator before the run (`xcrun simctl ui <udid> appearance`).
enum BaselineAppearance: String, CaseIterable, Sendable {
    case light
    case dark

    var device: XCUIDevice.Appearance {
        switch self {
        case .light: .light
        case .dark: .dark
        }
    }
}

/// How a step finds an element: from one accessibility snapshot, never
/// through an XCUITest query (see `SnapshotDriver`).
indirect enum BaselineSelector: Sendable, CustomStringConvertible {
    case id(String)
    /// The first element whose identifier starts with this, such as the
    /// first `shinagaki-post-expand-<post>` whose post id the fixture chose.
    case prefix(String)
    case label(String)
    /// A label substring, case-insensitive.
    case text(String)
    /// An exact label in each language, for elements without an identifier
    /// (menu rows, loading text). The values come from the string catalogs.
    /// A state that uses one without `zhHant` and `ko` fails in those
    /// languages; prefer an identifier.
    case localized(en: String, ja: String, zhHans: String, zhHant: String? = nil, ko: String? = nil)
    /// A label substring in each language, case-insensitive, for a row whose
    /// label goes on with a value ("Who Owes Whom, You owe ¥1,000").
    case localizedText(en: String, ja: String, zhHans: String, zhHant: String, ko: String)
    /// The first of these that matches.
    case anyOf([BaselineSelector])

    /// Driver selectors (`SnapshotDriver.find`) to try in order.
    func alternatives(in language: BaselineLanguage) -> [[String]] {
        switch self {
        case .id(let value): [["id", value]]
        case .prefix(let value): [["prefix", value]]
        case .label(let value): [["label", value]]
        case .text(let value): [["text", value]]
        case .localized(let en, let ja, let zhHans, let zhHant, let ko):
            switch language {
            case .english: [["label", en]]
            case .japanese: [["label", ja]]
            case .simplifiedChinese: [["label", zhHans]]
            case .traditionalChinese: zhHant.map { [["label", $0]] } ?? []
            case .korean: ko.map { [["label", $0]] } ?? []
            }
        case .localizedText(let en, let ja, let zhHans, let zhHant, let ko):
            switch language {
            case .english: [["text", en]]
            case .japanese: [["text", ja]]
            case .simplifiedChinese: [["text", zhHans]]
            case .traditionalChinese: [["text", zhHant]]
            case .korean: [["text", ko]]
            }
        case .anyOf(let selectors): selectors.flatMap { $0.alternatives(in: language) }
        }
    }

    var description: String {
        switch self {
        case .id(let value): "id \(value)"
        case .prefix(let value): "prefix \(value)"
        case .label(let value): "label \(value)"
        case .text(let value): "text \(value)"
        case .localized(let en, _, _, _, _): "label \(en) (localized)"
        case .localizedText(let en, _, _, _, _): "text \(en) (localized)"
        case .anyOf(let selectors): selectors.map(\.description).joined(separator: " | ")
        }
    }
}

/// The direction the finger moves. `up` reveals what is further down.
enum BaselineDirection: String, Sendable {
    case up, down, left, right
}

/// One action on the way to a state. Taps are coordinate taps on the
/// element's frame from a snapshot; every wait polls snapshots.
enum BaselineStep: Sendable {
    case tap(BaselineSelector)
    case longPress(BaselineSelector)
    /// Types into the field that has keyboard focus.
    case type(String)
    case wait(BaselineSelector, timeout: TimeInterval = 20)
    case waitGone(BaselineSelector, timeout: TimeInterval = 20)
    /// Waits until no keyboard is on screen.
    case waitKeyboardGone(timeout: TimeInterval = 20)
    /// A slow drag across 35 % of the element (or the app), held at the end
    /// so the scroll view does not fling: the same drag gives the same offset.
    case swipe(BaselineDirection, in: BaselineSelector? = nil)
    /// A fast drag across 70 % of the element, released without a hold, so
    /// a paging scroll view moves on by one page instead of snapping back.
    case flick(BaselineDirection, in: BaselineSelector? = nil)
    /// Drags up until the element is fully between the navigation bar and
    /// the tab bar (or its top is, when it is taller than that). With
    /// `clearOf`, the band ends at the top of that element too: a floating
    /// button over the page, which would take a tap meant for a row under it.
    case scrollUntilVisible(
        BaselineSelector,
        in: BaselineSelector? = nil,
        maxSwipes: Int = 12,
        clearOf: BaselineSelector? = nil
    )
    /// When the element is taller than the band between the bars, drags up
    /// until its top is at the top of the band, so as much of it shows as
    /// fits. Does nothing to an element that fits the band.
    case showTopOfTall(BaselineSelector)
    /// Drags up until the element's bottom has gone under the navigation
    /// bar (or the element has left the accessibility tree). Does nothing
    /// when it already has.
    case scrollUntilAbove(BaselineSelector, maxSwipes: Int = 12)
    /// Drags up until the frames on screen stop moving.
    case scrollToEnd(in: BaselineSelector? = nil, maxSwipes: Int = 15)
    /// Drags down until the frames on screen stop moving: back to the top
    /// of a list that a pushed page left scrolled. A lazy list drops rows
    /// far above the screen from the tree, so `scrollUntilVisible` cannot
    /// find them there.
    case scrollToTop(in: BaselineSelector? = nil, maxSwipes: Int = 15)
    /// Drags a sheet's top edge (its grabber) to the top of the screen.
    case dragSheetToTop(BaselineSelector)
    case orientation(UIDeviceOrientation)
}

/// Which pixels the comparison ignores. Every rectangle is written to the
/// sidecar JSON in pixels; `Scripts/uikit-baseline/compare` reads it there.
struct BaselineMask: Sendable, CustomStringConvertible {
    enum Canvas: String, Sendable {
        /// Nothing on the map canvas is masked.
        case none
        /// The map canvas, minus the chrome drawn over it. MapLibre tiles
        /// are remote and arrive at varying times.
        case full = "canvas"
        /// `full`, limited to the strip above the top edge of the sheet.
        case aboveSheet = "canvas+sheet"
        /// `full`, but the manual compass overlay stays compared.
        case keepCompassOverlay = "overlay-keep"
    }

    var canvas: Canvas
    /// Also masks the system keyboard. The state must show it: the engine
    /// waits for it before settling and fails the state when it never comes.
    /// The focused field stays compared; its blinking caret is within the
    /// settle loop's `BaselineSettle.caretPixels`.
    var keyboard = false

    static let none = BaselineMask(canvas: .none)
    static let canvas = BaselineMask(canvas: .full)
    static let canvasAboveSheet = BaselineMask(canvas: .aboveSheet)
    static let overlayKeep = BaselineMask(canvas: .keepCompassOverlay)

    var withKeyboard: BaselineMask {
        var mask = self
        mask.keyboard = true
        return mask
    }

    var description: String {
        canvas.rawValue + (keyboard ? " +kbd" : "")
    }
}

/// When the screen counts as still enough to shoot.
struct BaselineSettle: Sendable {
    /// The unmasked pixels must stay the same between two shots and for at
    /// least this long.
    var stableFor: TimeInterval = 0.5
    /// After this the last shot is kept and the sidecar says `settled: false`.
    var cap: TimeInterval = 10
    /// Above zero: no settle loop. Takes this many shots right away (for a
    /// state that reverts by itself); the comparison accepts a match on any.
    var immediateShots = 0

    static let standard = BaselineSettle()
    /// The map: the team scenario seeds favourites a moment after the map is
    /// up, and tiles keep arriving under the mask.
    static let map = BaselineSettle(stableFor: 2, cap: 20)
    /// How many pixels may differ between two shots that count as the same
    /// in a state with a keyboard, where the focused field's caret blinks.
    /// The caret is about 2 x 24 pt (6 x 72 = 432 pixels at 3x), and a glass
    /// panel next to the field refracts it along its near edge; 1000 covers
    /// both. Other states allow no differing pixel.
    static let caretPixels = 1000
    static func immediate(_ shots: Int) -> BaselineSettle {
        BaselineSettle(immediateShots: shots)
    }
}

/// How a chain of states starts: launch arguments, the first tab, and what
/// to wait for before the first step.
struct BaselineLaunch: Sendable {
    var arguments: [String]
    var tab: UITestTab
    var ready: [BaselineSelector]
    var readyTimeout: TimeInterval = 180
    /// Passes `-cominavi.onboarding.completed.gps-location-mode-warning-v1
    /// YES`, so choosing GPS mode does not show the outdoor warning.
    var skipsGPSWarning = true
    /// The app's environment. `TZ` fixes the time zone, so the dates the
    /// app formats in the local time zone (the post dates of the circle
    /// enrichment fixture) are the same whatever the simulator uses.
    var environment = ["TZ": "Asia/Tokyo"]

    func adding(_ more: [String]) -> BaselineLaunch {
        var launch = self
        launch.arguments += more
        return launch
    }

    func waiting(for ready: [BaselineSelector], timeout: TimeInterval = 180) -> BaselineLaunch {
        var launch = self
        launch.ready = ready
        launch.readyTimeout = timeout
        return launch
    }

    /// Passes the GPS warning's onboarding key as NO, so the warning shows
    /// whatever an earlier run stored.
    func showingGPSWarning() -> BaselineLaunch {
        var launch = self.adding(["-cominavi.onboarding.completed.gps-location-mode-warning-v1", "NO"])
        launch.skipsGPSWarning = false
        return launch
    }
}

/// The test method that shoots a state. Each method stays well under the
/// per-test limits and can be run alone.
enum BaselineGroup: String, Sendable {
    case mapScope, mapCallouts, mapSearch, mapCircleSheet, mapDestination, mapLocation, mapLoading
    /// The visual sweep's Map states (BaselineMapSweepStates), outside the 80.
    case mapSweep
    /// The layout guard's own states (`LayoutGuardStates`): the defects
    /// of cominavi/cominavi#110 the baseline does not reach. The baseline
    /// shoots none of them.
    case guardCases
    case circleBasics, circlePlans, circleFavorites, circleEnrichment, circleLoading
    /// The visual sweep (cominavi/cominavi#110): Explore and Shared Plans.
    case sweepExplore, sweepPlans
    case profileRoot, profileAccount, profilePages, profileTools, appEntry
}

/// One screenshot state of docs/uikit-baseline.md.
struct BaselineState: Sendable {
    enum Start: Sendable {
        case launch(BaselineLaunch)
        /// Continues in the same app from the end of that state's steps.
        /// When that state was not just shot, its chain is replayed first.
        case after(String)
    }

    /// The inventory number and name, such as `M22-map-sheet-ab`. It names
    /// the PNG and is what `BASELINE_STATES` matches.
    let id: String
    let group: BaselineGroup
    let start: Start
    let steps: [BaselineStep]
    let mask: BaselineMask
    let settle: BaselineSettle
    /// Also shot on the iPhone Duo and at accessibility text sizes.
    let layoutSensitive: Bool
    let note: String

    init(
        _ id: String,
        _ group: BaselineGroup,
        _ start: Start,
        steps: [BaselineStep] = [],
        mask: BaselineMask,
        settle: BaselineSettle = .standard,
        layoutSensitive: Bool,
        note: String = ""
    ) {
        self.id = id
        self.group = group
        self.start = start
        self.steps = steps
        self.mask = mask
        self.settle = settle
        self.layoutSensitive = layoutSensitive
        self.note = note
    }
}

enum BaselineCatalog {
    static let all: [BaselineState] = BaselineMapStates.all + BaselineCircleStates.all
        + BaselineMapSweepStates.all + BaselineSweepStates.all + BaselineProfileStates.all

    static func state(_ id: String) -> BaselineState? {
        all.first { $0.id == id }
    }
}
