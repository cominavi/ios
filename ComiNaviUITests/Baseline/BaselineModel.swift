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

    var testLanguage: UITestLanguage {
        switch self {
        case .english: .english
        case .japanese: .japanese
        case .simplifiedChinese: .simplifiedChinese
        }
    }
}

/// The system appearance a shot is taken in (`XCUIDevice.shared.appearance`).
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
    case localized(en: String, ja: String, zhHans: String)
    /// The first of these that matches.
    case anyOf([BaselineSelector])

    /// Driver selectors (`SnapshotDriver.find`) to try in order.
    func alternatives(in language: BaselineLanguage) -> [[String]] {
        switch self {
        case .id(let value): [["id", value]]
        case .prefix(let value): [["prefix", value]]
        case .label(let value): [["label", value]]
        case .text(let value): [["text", value]]
        case .localized(let en, let ja, let zhHans):
            switch language {
            case .english: [["label", en]]
            case .japanese: [["label", ja]]
            case .simplifiedChinese: [["label", zhHans]]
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
        case .localized(let en, _, _): "label \(en) (localized)"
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
    /// A slow drag across 35 % of the element (or the app), held at the end
    /// so the scroll view does not fling: the same drag gives the same offset.
    case swipe(BaselineDirection, in: BaselineSelector? = nil)
    /// A fast drag across 70 % of the element, released without a hold, so
    /// a paging scroll view moves on by one page instead of snapping back.
    case flick(BaselineDirection, in: BaselineSelector? = nil)
    /// Drags up until the element is fully between the navigation bar and
    /// the tab bar (or its top is, when it is taller than that).
    case scrollUntilVisible(BaselineSelector, in: BaselineSelector? = nil, maxSwipes: Int = 12)
    /// Drags up until the frames on screen stop moving.
    case scrollToEnd(in: BaselineSelector? = nil, maxSwipes: Int = 15)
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
    /// Also masks the system keyboard and the inside of the focused field
    /// (the caret blinks).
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

    func showingGPSWarning() -> BaselineLaunch {
        var launch = self
        launch.skipsGPSWarning = false
        return launch
    }
}

/// The test method that shoots a state. Each method stays well under the
/// per-test limits and can be run alone.
enum BaselineGroup: String, Sendable {
    case mapScope, mapCallouts, mapSearch, mapCircleSheet, mapDestination, mapLocation, mapLoading
    case circleBasics, circlePlans, circleFavorites, circleEnrichment, circleLoading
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
    /// False when a change of appearance could end the state (an open menu)
    /// or it does not last (a "Copied" mark): the other appearance is then
    /// shot from its own launch instead of by switching in place.
    let switchesAppearanceInPlace: Bool
    let note: String

    init(
        _ id: String,
        _ group: BaselineGroup,
        _ start: Start,
        steps: [BaselineStep] = [],
        mask: BaselineMask,
        settle: BaselineSettle = .standard,
        layoutSensitive: Bool,
        switchesAppearanceInPlace: Bool = true,
        note: String = ""
    ) {
        self.id = id
        self.group = group
        self.start = start
        self.steps = steps
        self.mask = mask
        self.settle = settle
        self.layoutSensitive = layoutSensitive
        self.switchesAppearanceInPlace = switchesAppearanceInPlace
        self.note = note
    }
}

enum BaselineCatalog {
    static let all: [BaselineState] = BaselineMapStates.all + BaselineCircleStates.all

    static func state(_ id: String) -> BaselineState? {
        all.first { $0.id == id }
    }
}
