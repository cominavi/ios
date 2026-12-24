import Accelerate
import UIKit
import XCTest

/// What one capture run shoots and where it writes, from the environment.
/// The host passes each variable with a `TEST_RUNNER_` prefix, which
/// xcodebuild strips (Scripts/uikit-baseline/capture sets them).
struct BaselineConfiguration {
    /// `BASELINE_DIR`: the host directory the PNGs and sidecars go to.
    let directory: URL
    /// `BASELINE_STATES`: ids or id prefixes, comma-separated (`M22`, `C1`,
    /// `M22-map-sheet-ab`); `@layout` selects the layout-sensitive states.
    /// Empty: every state.
    let stateFilter: [String]
    let languages: [BaselineLanguage]
    /// `BASELINE_APPEARANCES`: the one appearance of this run, `light` or
    /// `dark` (unset: `light`). The host sets the simulator to it before the
    /// run (`xcrun simctl ui <udid> appearance`); the engine never switches
    /// it and fails the run when the simulator is in the other appearance.
    /// Scripts/uikit-baseline/capture runs one xcodebuild per appearance.
    let appearance: BaselineAppearance
    /// `BASELINE_CONTENT_SIZE`: a `UIContentSizeCategory` name such as
    /// `UICTContentSizeCategoryAccessibilityXL` (or `AccessibilityXL`).
    /// Unset: `UICTContentSizeCategoryL`, passed explicitly.
    let contentSize: String?
    /// `BASELINE_EXTRA_ARGS`: app arguments appended last (space-separated),
    /// such as the debug switch that turns on a UIKit screen.
    let extraArguments: [String]
    let commit: String
    let device: String

    static let defaultContentSize = "UICTContentSizeCategoryL"

    /// Nil when `BASELINE_DIR` is unset: the capture is opt-in.
    static func fromEnvironment() throws -> BaselineConfiguration? {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["BASELINE_DIR"], !path.isEmpty else { return nil }
        func list(_ name: String) -> [String] {
            (environment[name] ?? "").split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        let languageTokens = list("BASELINE_LANGUAGES")
        let languages = try (languageTokens.isEmpty ? BaselineLanguage.defaults.map(\.rawValue) : languageTokens)
            .map { token in
                guard let language = BaselineLanguage(rawValue: token) else {
                    throw SnapshotDriver.Failure("BASELINE_LANGUAGES: unknown language \(token); use en, ja, zh-Hans, zh-Hant, ko")
                }
                return language
            }
        let appearanceTokens = list("BASELINE_APPEARANCES")
        guard appearanceTokens.count <= 1 else {
            throw SnapshotDriver.Failure(
                "BASELINE_APPEARANCES: one appearance per run, not \(appearanceTokens.joined(separator: ","))"
            )
        }
        let appearanceToken = appearanceTokens.first ?? BaselineAppearance.light.rawValue
        guard let appearance = BaselineAppearance(rawValue: appearanceToken) else {
            throw SnapshotDriver.Failure("BASELINE_APPEARANCES: unknown appearance \(appearanceToken); use light or dark")
        }
        let contentSize = environment["BASELINE_CONTENT_SIZE"].flatMap { name -> String? in
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return nil }
            return trimmed.hasPrefix("UICTContentSizeCategory") ? trimmed : "UICTContentSizeCategory" + trimmed
        }
        let device = environment["BASELINE_DEVICE"] ?? environment["SIMULATOR_DEVICE_NAME"] ?? "device"
        return BaselineConfiguration(
            directory: URL(fileURLWithPath: path),
            stateFilter: list("BASELINE_STATES"),
            languages: languages,
            appearance: appearance,
            contentSize: contentSize,
            extraArguments: (environment["BASELINE_EXTRA_ARGS"] ?? "").split(separator: " ").map(String.init),
            commit: environment["BASELINE_COMMIT"] ?? "unknown",
            device: Self.pathComponent(device)
        )
    }

    func selects(_ state: BaselineState) -> Bool {
        // `@all`: every state, the sweep's included (the layout guard).
        if stateFilter.contains("@all") { return true }
        // The sweep's states are outside the 80: only `@sweep` or a token
        // longer than the bare `M` (M5, M46-sweep-campus-event) picks them.
        if state.group == .mapSweep {
            return stateFilter.contains { token in
                token == "@sweep" || (token.count > 1 && state.id.hasPrefix(token))
            }
        }
        guard !stateFilter.isEmpty else { return true }
        return stateFilter.contains { token in
            token == "@layout" ? state.layoutSensitive : state.id == token || state.id.hasPrefix(token)
        }
    }

    /// `<device>/<lang>-<appearance>[-<content size>]`
    func folder(_ language: BaselineLanguage) -> URL {
        var name = "\(language.rawValue)-\(appearance.rawValue)"
        if let contentSize {
            name += "-" + contentSize.replacingOccurrences(of: "UICTContentSizeCategory", with: "")
        }
        return directory.appendingPathComponent(device).appendingPathComponent(name)
    }

    static func pathComponent(_ text: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return String(text.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
    }
}

/// Launches, drives, settles and shoots the states of one group, in every
/// language of the configuration and in its one appearance.
///
/// Launches are kept few: a state that starts `.after` the state just shot
/// continues in the same app.
///
/// With an inspector, the engine reaches the same states and hands each one
/// to it instead of shooting it: the layout guard (`ComiNaviUITests/Guard`)
/// checks the states this way, its own included.
@MainActor
final class BaselineEngine {
    /// Looks at the app once it has reached a state. A thrown error fails
    /// the state as a failed step does.
    typealias Inspector = @MainActor (BaselineState, XCUIApplication, BaselineLanguage) throws -> Void

    private let configuration: BaselineConfiguration
    private let catalog: [BaselineState]
    private let inspector: Inspector?
    private var app: XCUIApplication?
    /// Taps and drags are offset from the window, not the app (`coordinate`).
    private var windowAnchored: Bool?
    /// The state the running app is at, when it was reached without error.
    private var position: String?
    private var language = BaselineLanguage.english
    private(set) var shots = 0
    private(set) var failures: [String] = []

    init(
        configuration: BaselineConfiguration,
        catalog: [BaselineState] = BaselineCatalog.all,
        inspector: Inspector? = nil
    ) {
        self.configuration = configuration
        self.catalog = catalog
        self.inspector = inspector
    }

    private var driver: SnapshotDriver {
        get throws {
            guard let app else { throw SnapshotDriver.Failure("the app is not running") }
            return SnapshotDriver(app: app)
        }
    }

    // MARK: - Run

    func run(_ group: BaselineGroup) throws {
        let states = catalog.filter { $0.group == group && configuration.selects($0) }
        let filter = configuration.stateFilter.isEmpty ? "all" : configuration.stateFilter.joined(separator: ",")
        print("BASELINE \(group.rawValue): BASELINE_STATES \(filter) selects \(states.count) states: "
            + (states.isEmpty ? "none" : states.map(\.id).joined(separator: " ")))
        guard !states.isEmpty else {
            throw XCTSkip("BASELINE_STATES selects no state of \(group.rawValue)")
        }
        // Apps launched right after an in-test appearance switch can still
        // come up in the old appearance, so the host sets it before the run
        // and the engine only checks it. A simulator that never had its
        // appearance set reports `unspecified`, which is light.
        let device = XCUIDevice.shared.appearance
        guard device == configuration.appearance.device
            || (device == .unspecified && configuration.appearance == .light)
        else {
            throw SnapshotDriver.Failure(
                "the simulator is not in \(configuration.appearance.rawValue) appearance; "
                    + "set it with xcrun simctl ui <udid> appearance \(configuration.appearance.rawValue)"
            )
        }
        defer { XCUIDevice.shared.orientation = .portrait }
        for language in configuration.languages {
            self.language = language
            position = nil
            app?.terminate()
            app = nil
            for state in states {
                do {
                    let reachStarted = Date()
                    try reach(state)
                    if let inspector {
                        try inspector(state, driver.app, language)
                    } else {
                        try shoot(state, reachSeconds: Date().timeIntervalSince(reachStarted))
                    }
                    position = state.id
                } catch {
                    fail(state, error: error)
                    position = nil
                    app?.terminate()
                    app = nil
                }
            }
        }
        app?.terminate()
        app = nil
    }

    // MARK: - Reaching a state

    /// The states from the launch to this one, launch first.
    private func chain(of state: BaselineState) throws -> [BaselineState] {
        var chain = [state]
        var current = state
        while case .after(let parentID) = current.start {
            guard let parent = catalog.first(where: { $0.id == parentID }) else {
                throw SnapshotDriver.Failure("\(current.id) continues after \(parentID), which is not declared")
            }
            guard !chain.contains(where: { $0.id == parent.id }) else {
                throw SnapshotDriver.Failure("\(state.id) has a cycle through \(parent.id)")
            }
            chain.insert(parent, at: 0)
            current = parent
        }
        return chain
    }

    private func reach(_ state: BaselineState) throws {
        let chain = try chain(of: state)
        if let position, let app, app.state == .runningForeground,
           let index = chain.firstIndex(where: { $0.id == position }), index < chain.count - 1 {
            for link in chain[(index + 1)...] {
                try perform(link.steps)
            }
            return
        }
        guard case .launch(let launch) = chain[0].start else {
            throw SnapshotDriver.Failure("\(chain[0].id) has no launch")
        }
        try start(launch)
        for link in chain {
            try perform(link.steps)
        }
    }

    private func start(_ launch: BaselineLaunch) throws {
        app?.terminate()
        XCUIDevice.shared.orientation = .portrait
        var arguments = launch.arguments
        if launch.skipsGPSWarning {
            arguments += ["-cominavi.onboarding.completed.gps-location-mode-warning-v1", "YES"]
        }
        arguments += [
            "-UIPreferredContentSizeCategoryName",
            configuration.contentSize ?? BaselineConfiguration.defaultContentSize,
        ]
        arguments += configuration.extraArguments
        let app = XCUIApplication.cominavi(arguments, language: language.testLanguage, initialTab: launch.tab)
        app.launchEnvironment.merge(launch.environment) { _, new in new }
        self.app = app
        windowAnchored = nil
        app.launch()
        for selector in launch.ready {
            _ = try resolve(selector, timeout: launch.readyTimeout)
        }
    }

    // MARK: - Steps

    private func perform(_ steps: [BaselineStep]) throws {
        for step in steps {
            try perform(step)
        }
    }

    private func perform(_ step: BaselineStep) throws {
        let driver = try self.driver
        switch step {
        case .tap(let selector):
            let frame = try resolve(selector, timeout: 20)
            try coordinate(CGPoint(x: frame.midX, y: frame.midY)).tap()
        case .longPress(let selector):
            let frame = try resolve(selector, timeout: 20)
            try coordinate(CGPoint(x: frame.midX, y: frame.midY)).press(forDuration: 1.0)
        case .type(let text):
            try requireKeyboard()
            driver.app.typeText(text)
        case .wait(let selector, let timeout):
            _ = try resolve(selector, timeout: timeout)
        case .waitKeyboardGone(let timeout):
            let deadline = Date().addingTimeInterval(timeout)
            while try driver.firstMatch(in: driver.snapshot(), where: { $0.elementType == .keyboard }) != nil {
                guard Date() < deadline else {
                    throw SnapshotDriver.Failure("the keyboard is still up after \(timeout)s")
                }
                Thread.sleep(forTimeInterval: 0.2)
            }
        case .waitGone(let selector, let timeout):
            let deadline = Date().addingTimeInterval(timeout)
            while try find(selector, in: driver.snapshot()) != nil {
                guard Date() < deadline else {
                    throw SnapshotDriver.Failure("still present after \(timeout)s: \(selector)")
                }
                Thread.sleep(forTimeInterval: 0.2)
            }
        case .swipe(let direction, let container):
            try swipe(direction, in: container)
        case .flick(let direction, let container):
            try swipe(direction, in: container, fraction: 0.7, velocity: .fast, hold: 0)
        case .scrollUntilVisible(let selector, let container, let declaredSwipes, let overlay):
            let maxSwipes = swipeBudget(declaredSwipes)
            for _ in 0 ... maxSwipes {
                let root = try driver.snapshot()
                let limit = try overlay.flatMap { try find($0, in: root) }?.frame.minY
                if let node = try find(selector, in: root) {
                    if isVisible(node.frame, in: root, above: limit) { return }
                    if let distance = dragDown(toShow: node.frame, in: root, above: limit) {
                        try swipe(.down, in: container, distance: distance)
                        continue
                    }
                }
                try swipe(.up, in: container)
            }
            throw SnapshotDriver.Failure("not visible after \(maxSwipes) swipes: \(selector)")
        case .showTopOfTall(let selector):
            // Drags of at most 35 % of the app, as `swipe` makes, so a drag
            // from the centre stays on screen.
            for _ in 0 ..< 4 {
                let root = try driver.snapshot()
                guard let node = try find(selector, in: root) else {
                    throw SnapshotDriver.Failure("not found: \(selector)")
                }
                let (top, bottom) = visibleBand(in: root)
                let frame = node.frame
                // More than 12 pt, so the drag is never taken for a tap.
                guard frame.height > bottom - top, frame.minY > top + 12 else { return }
                let limit = appFrame(in: root).height * 0.35
                try swipe(.up, in: nil, distance: min(frame.minY - top, limit))
            }
        case .scrollUntilAbove(let selector, let declaredSwipes):
            let maxSwipes = swipeBudget(declaredSwipes)
            for _ in 0 ... maxSwipes {
                let root = try driver.snapshot()
                guard let node = try find(selector, in: root) else { return }
                if node.frame.maxY < visibleBand(in: root).top { return }
                try swipe(.up, in: nil)
            }
            throw SnapshotDriver.Failure("not above the navigation bar after \(maxSwipes) swipes: \(selector)")
        case .scrollToEnd(let container, let declaredSwipes):
            try scrollUntilStill(.up, in: container, declaredSwipes: declaredSwipes)
        case .scrollToTop(let container, let declaredSwipes):
            try scrollUntilStill(.down, in: container, declaredSwipes: declaredSwipes)
        case .dragSheetToTop(let selector):
            let frame = try resolve(selector, timeout: 20)
            let start = CGPoint(x: frame.midX, y: frame.minY + 8)
            try coordinate(start).press(
                forDuration: 0.1,
                thenDragTo: coordinate(CGPoint(x: frame.midX, y: 80)),
                withVelocity: .slow,
                thenHoldForDuration: 0.5
            )
        case .orientation(let orientation):
            // On a device whose app is on a second display (the unfolded
            // iPhone Duo), a landscape shot would come from the main display,
            // which is the cover. Such a state fails instead.
            if orientation.isLandscape, let app, BaselineShot.otherScreen(showing: app) != nil {
                throw SnapshotDriver.Failure(
                    "rotating is not supported while the app is on a second display (the unfolded iPhone Duo)"
                )
            }
            XCUIDevice.shared.orientation = orientation
        }
    }

    /// Swipes until the frames on screen stop moving.
    private func scrollUntilStill(
        _ direction: BaselineDirection,
        in container: BaselineSelector?,
        declaredSwipes: Int
    ) throws {
        var last = try layoutSignature()
        for _ in 0 ..< swipeBudget(declaredSwipes) {
            try swipe(direction, in: container)
            let next = try layoutSignature()
            if next == last { return }
            last = next
        }
    }

    /// The swipes a scroll step may take. The declared counts fit the default
    /// text size; at the accessibility sizes the pages are several times as
    /// long (C16's description is 18 screens at AccessibilityXL, C26's page 7),
    /// so 12 swipes of 35 % stop short of the element, and `scrollToEnd` would
    /// stop short of the end without failing. Those sizes get five times as many.
    private func swipeBudget(_ declared: Int) -> Int {
        let accessibilitySize = configuration.contentSize?.hasPrefix("UICTContentSizeCategoryAccessibility") ?? false
        return accessibilitySize ? declared * 5 : declared
    }

    private func find(_ selector: BaselineSelector, in root: any XCUIElementSnapshot) throws -> (any XCUIElementSnapshot)? {
        let driver = try self.driver
        for alternative in selector.alternatives(in: language) {
            if let node = try driver.find(alternative, in: root) { return node }
        }
        return nil
    }

    private func resolve(_ selector: BaselineSelector, timeout: TimeInterval) throws -> CGRect {
        let driver = try self.driver
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let node = try find(selector, in: driver.snapshot()) { return node.frame }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        throw SnapshotDriver.Failure("not found after \(timeout)s: \(selector)")
    }

    private func requireKeyboard() throws {
        // The first keyboard of a language can take over 10 s to come up
        // (zh-Hans: M27 once missed it at 10 s).
        let deadline = Date().addingTimeInterval(30)
        repeat {
            let root = try driver.snapshot()
            if try driver.firstMatch(in: root, where: { $0.elementType == .keyboard }) != nil { return }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        throw SnapshotDriver.Failure("no keyboard after 30s; nothing has keyboard focus")
    }

    /// A slow drag across 35 % of the container, held at the end so nothing
    /// flings: the same drag leaves the same scroll offset.
    private func swipe(
        _ direction: BaselineDirection,
        in container: BaselineSelector?,
        fraction: CGFloat = 0.35,
        velocity: XCUIGestureVelocity = .slow,
        hold: TimeInterval = 0.3,
        distance points: CGFloat? = nil
    ) throws {
        let driver = try self.driver
        let area = try container.map { try resolve($0, timeout: 20) } ?? appFrame(in: driver.snapshot())
        let center = CGPoint(x: area.midX, y: area.midY)
        let vertical = points ?? area.height * fraction
        let horizontal = points ?? area.width * fraction
        let distance: CGVector = switch direction {
        case .up: CGVector(dx: 0, dy: -vertical)
        case .down: CGVector(dx: 0, dy: vertical)
        case .left: CGVector(dx: -horizontal, dy: 0)
        case .right: CGVector(dx: horizontal, dy: 0)
        }
        // A horizontal flick starts off centre so it stays inside the area.
        let start = CGPoint(x: center.x - distance.dx / 2, y: center.y - distance.dy / 2)
        try coordinate(fraction > 0.5 ? start : center).press(
            forDuration: 0.05,
            thenDragTo: coordinate(
                fraction > 0.5
                    ? CGPoint(x: start.x + distance.dx, y: start.y + distance.dy)
                    : CGPoint(x: center.x + distance.dx, y: center.y + distance.dy)
            ),
            withVelocity: velocity,
            thenHoldForDuration: hold
        )
    }

    /// Between the navigation bar and the tab bar: the frame fits, or, when
    /// it is taller than that, its top is in it.
    /// `limit`, when given, lowers the band's bottom to it: the top of a
    /// floating button.
    private func isVisible(_ frame: CGRect, in root: any XCUIElementSnapshot, above limit: CGFloat? = nil) -> Bool {
        guard app != nil, !frame.isEmpty else { return false }
        let (top, bottom) = visibleBand(in: root, above: limit)
        guard frame.minY >= top - 1 else { return false }
        return frame.maxY <= bottom + 1 || (frame.height > bottom - top && frame.minY < bottom)
    }

    /// The band `isVisible` checks against: below the navigation bar, above
    /// the tab bar.
    private func visibleBand(
        in root: any XCUIElementSnapshot,
        above limit: CGFloat? = nil
    ) -> (top: CGFloat, bottom: CGFloat) {
        let elements = (try? driver.allElements(in: root)) ?? []
        let screen = appFrame(in: root)
        let top = elements.filter { $0.elementType == .navigationBar }.map(\.frame.maxY).max()
            ?? screen.minY + 60
        let bottom = elements.filter { $0.elementType == .tabBar }.map(\.frame.minY).min()
            ?? screen.maxY - 34
        return (top, min(bottom, limit ?? bottom))
    }

    /// How far to drag down to show an element that fits the band but lies
    /// above it, where no swipe up would ever show it. A swipe can carry an
    /// element there from below on a short screen: the unfolded iPhone Duo
    /// is 669 pt tall, its band 553 pt, and a swipe moves 234 pt, so the
    /// 516 pt shinagaki gallery is skipped over. The drag centres the element
    /// in the band. Nil when the element is not above the band or does not
    /// fit it; a step that met that case failed before, so steps that passed
    /// scroll as they did.
    private func dragDown(
        toShow frame: CGRect,
        in root: any XCUIElementSnapshot,
        above limit: CGFloat? = nil
    ) -> CGFloat? {
        let (top, bottom) = visibleBand(in: root, above: limit)
        guard frame.height <= bottom - top, frame.minY < top - 1 else { return nil }
        // At least 12 pt, so the drag is never taken for a tap.
        return max((top + bottom) / 2 - frame.midY, 12)
    }

    /// The app's frame in the space of the element frames. On the unfolded
    /// iPhone Duo `XCUIApplication.frame` stays portrait (669 × 951) while
    /// the app and every element frame lie landscape (951 × 669) on the
    /// inner display; its window has the landscape frame. Everywhere else
    /// this is the app's frame.
    private func appFrame(in root: any XCUIElementSnapshot) -> CGRect {
        let frame = root.frame
        // The largest window: the layout guard's probe adds a 1 pt one.
        guard !XCUIDevice.shared.orientation.isLandscape, frame.height > frame.width,
              let window = root.children.filter({ $0.elementType == .window })
                  .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
              window.frame.width > window.frame.height
        else { return frame }
        return window.frame
    }

    /// A point in the element frames' space. On the unfolded iPhone Duo a
    /// point offset from the app (`SnapshotDriver.coordinate`) never reaches
    /// it, because the app's frame is portrait there, so the point is offset
    /// from the window instead. Everywhere else it is offset from the app.
    /// Whether it is the window is read once per launch.
    private func coordinate(_ point: CGPoint) throws -> XCUICoordinate {
        let driver = try self.driver
        if windowAnchored == nil {
            let root = try driver.snapshot()
            windowAnchored = appFrame(in: root) != root.frame
        }
        guard windowAnchored == true else { return driver.coordinate(point) }
        return driver.app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x, dy: point.y))
    }

    /// The frames of every identified element: unchanged after a drag means
    /// the scroll view is at its end.
    private func layoutSignature() throws -> [String] {
        let driver = try self.driver
        return driver.allElements(in: try driver.snapshot())
            .filter { !$0.identifier.isEmpty }
            .map { "\($0.identifier)@\(Int($0.frame.minX)),\(Int($0.frame.minY))" }
    }

    // MARK: - Masks

    /// Map chrome drawn over the canvas: compared, never masked.
    private static let chromeIDs: Set<String> = [
        "global-event-day-banner", "map-venue-selector", "map-genre-button", "map-search-button",
        "map-search-field", "map-search-summary", "map-search-clear", "map-go-to-space-button",
        "map-search-results", "map-search-empty", "map-level-switcher", "map-legend-toggle",
        "map-legend-items", "map-event-feature-callout", "where-am-i-button",
        "current-location-button", "find-table-button", "map-compass-button", "map-data-attribution-button",
        "map-campus-hint", "map-basemap-status", "gps-location-permission-recovery", "map-retry-button",
        "copy-destination-button", "clear-destination-button", "gps-location-warning-confirm",
    ]
    private static let chromePrefixes = ["map-level-", "map-search-result-"]
    private static let chromeTypes: Set<XCUIElement.ElementType> = [
        .tabBar, .navigationBar, .alert, .sheet, .menu, .keyboard,
    ]
    private static let canvasIDs: Set<String> = ["unified-map-canvas", "campus-map-canvas"]
    private static let sheetIDs = ["map-circle-sheet", "where-am-i-flow", "current-location-sheet"]

    struct MaskRect {
        let rect: CGRect
        let reason: String
    }

    /// The masked rectangles in points, from a fresh snapshot.
    private func maskRects(_ mask: BaselineMask) throws -> [MaskRect] {
        let driver = try self.driver
        let root = try driver.snapshot()
        let elements = driver.allElements(in: root).filter { !$0.frame.isEmpty }
        var result: [MaskRect] = []
        if mask.canvas != .none {
            var canvases = elements.filter { Self.canvasIDs.contains($0.identifier) }.map(\.frame)
            let sheet = Self.sheetIDs.lazy.compactMap({ id in elements.first { $0.identifier == id } }).first
            // A modal sheet takes the map out of the accessibility tree: the
            // canvas and the chrome over it are gone from the snapshot. Then
            // the whole screen outside the sheet is masked, chrome included
            // (M01 and the other states without a sheet compare that chrome).
            let hidden = canvases.isEmpty && sheet != nil
            if hidden {
                canvases = [appFrame(in: root)]
            }
            // With the map hidden, the screen beside and below the sheet is
            // map too, so the whole screen minus the sheet stays masked.
            if mask.canvas == .aboveSheet, !hidden, let sheet {
                canvases = canvases.map { frame in
                    var limited = frame
                    limited.size.height = max(0, min(frame.maxY, sheet.frame.minY) - frame.minY)
                    return limited
                }.filter { !$0.isEmpty }
            }
            var holes = hidden ? [] : elements.filter { element in
                Self.chromeIDs.contains(element.identifier)
                    || Self.chromePrefixes.contains { element.identifier.hasPrefix($0) }
                    || Self.chromeTypes.contains(element.elementType)
            }.map(\.frame)
            holes += elements.filter { Self.sheetIDs.contains($0.identifier) }.map(\.frame)
            if mask.canvas == .keepCompassOverlay {
                holes += elements.filter { $0.identifier == "manual-compass-overlay" }.map(\.frame)
            }
            let reason = mask.canvas.rawValue + (hidden ? " (map hidden by the sheet)" : "")
            for canvas in canvases {
                result += Self.subtract(holes, from: canvas).map { MaskRect(rect: $0, reason: reason) }
            }
        }
        if mask.keyboard {
            result += elements.filter { $0.elementType == .keyboard }.map { MaskRect(rect: $0.frame, reason: "keyboard") }
        }
        return result
    }

    /// `base` minus every hole, as disjoint rectangles: the grid of all hole
    /// edges, keeping the cells that no hole covers, merged along each row.
    nonisolated static func subtract(_ holes: [CGRect], from base: CGRect) -> [CGRect] {
        let holes = holes.map { $0.intersection(base) }.filter { !$0.isNull && !$0.isEmpty }
        guard !holes.isEmpty else { return [base] }
        let xs = Array(Set([base.minX, base.maxX] + holes.flatMap { [$0.minX, $0.maxX] })).sorted()
        let ys = Array(Set([base.minY, base.maxY] + holes.flatMap { [$0.minY, $0.maxY] })).sorted()
        var result: [CGRect] = []
        for (top, bottom) in zip(ys, ys.dropFirst()) {
            var run: CGRect?
            for (left, right) in zip(xs, xs.dropFirst()) {
                let cell = CGRect(x: left, y: top, width: right - left, height: bottom - top)
                let center = CGPoint(x: cell.midX, y: cell.midY)
                if holes.contains(where: { $0.contains(center) }) {
                    if let finished = run { result.append(finished) }
                    run = nil
                } else {
                    run = run.map { $0.union(cell) } ?? cell
                }
            }
            if let finished = run { result.append(finished) }
        }
        return result
    }

    // MARK: - Shooting

    private struct Capture {
        let shot: BaselineShot
        let settled: Bool
        let seconds: TimeInterval
    }

    /// `reachSeconds`: how long the launch and the steps to this state took,
    /// for the sidecar.
    private func shoot(_ state: BaselineState, reachSeconds: TimeInterval) throws {
        let app = try driver.app
        let folder = configuration.folder(language)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A state with a keyboard mask shows the keyboard. Before it is up
        // the screen can hold still long enough to settle.
        if state.mask.keyboard { try requireKeyboard() }
        // The focused field's caret blinks in a state with a keyboard.
        let allowedPixels = state.mask.keyboard ? BaselineSettle.caretPixels : 0
        let started = Date()
        var captures: [Capture] = []
        var masks = try maskRects(state.mask)
        if state.settle.immediateShots > 0 {
            for _ in 0 ..< state.settle.immediateShots {
                captures.append(Capture(shot: BaselineShot(app), settled: false, seconds: Date().timeIntervalSince(started)))
            }
        } else {
            var previous: MaskedPixels?
            var lastChange = Date()
            var result: Capture?
            while result == nil {
                let shot = BaselineShot(app)
                var pixels = MaskedPixels(shot.image, masking: masks.map(\.rect))
                let now = Date()
                if let previous, previous.matches(pixels, tolerance: 2, allowedPixels: allowedPixels) {
                    if now.timeIntervalSince(lastChange) >= state.settle.stableFor {
                        result = Capture(shot: shot, settled: true, seconds: now.timeIntervalSince(started))
                    }
                } else {
                    lastChange = now
                    // The frames under the masks may still be moving (the
                    // keyboard rising, a sheet settling): read them again.
                    let moved = try maskRects(state.mask)
                    if moved.map(\.rect) != masks.map(\.rect) {
                        masks = moved
                        pixels = MaskedPixels(shot.image, masking: masks.map(\.rect))
                    }
                }
                if result == nil, now.timeIntervalSince(started) >= state.settle.cap {
                    result = Capture(shot: shot, settled: false, seconds: now.timeIntervalSince(started))
                }
                previous = pixels
                if result == nil { Thread.sleep(forTimeInterval: 0.1) }
            }
            captures.append(result!)
            // Frames can move while the screen settles (a sheet rising).
            masks = try maskRects(state.mask)
        }

        let names = captures.indices.map { $0 == 0 ? state.id : "\(state.id).alt\($0)" }
        for (capture, name) in zip(captures, names) {
            try capture.shot.png.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
        }
        let image = captures[0].shot.image
        let scale = image.scale
        let pixelSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let sidecar: [String: Any] = [
            "state": state.id,
            "group": state.group.rawValue,
            "device": configuration.device,
            "language": language.rawValue,
            "appearance": configuration.appearance.rawValue,
            "timeZone": app.launchEnvironment["TZ"] ?? "",
            "contentSize": configuration.contentSize ?? BaselineConfiguration.defaultContentSize,
            "commit": configuration.commit,
            "extraArguments": configuration.extraArguments,
            "launchArguments": app.launchArguments,
            "mask": state.mask.description,
            "masks": masks.map { mask in
                let rect = Self.pixelRect(mask.rect, scale: scale, within: pixelSize)
                return [
                    "x": Int(rect.minX), "y": Int(rect.minY),
                    "width": Int(rect.width), "height": Int(rect.height),
                    "reason": mask.reason,
                ] as [String: Any]
            }.filter { ($0["width"] as? Int ?? 0) > 0 && ($0["height"] as? Int ?? 0) > 0 },
            "pixelWidth": Int(pixelSize.width),
            "pixelHeight": Int(pixelSize.height),
            "scale": scale,
            "settled": captures[0].settled,
            "settleSeconds": (captures[0].seconds * 10).rounded() / 10,
            "reachSeconds": (reachSeconds * 10).rounded() / 10,
            "alternates": names.dropFirst().map { $0 + ".png" },
            "layoutSensitive": state.layoutSensitive,
            "note": state.note,
            "capturedAt": ISO8601DateFormatter().string(from: Date()),
        ]
        let data = try JSONSerialization.data(withJSONObject: sidecar, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: folder.appendingPathComponent(state.id + ".json"), options: .atomic)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(state.id + ".failed.txt"))
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(state.id + ".failed.png"))
        shots += captures.count
    }

    /// Points to whole pixels, rounded outward and clipped to the image.
    /// A rectangle wholly outside the image (an element off screen, or a
    /// portrait frame in a landscape shot) comes back empty, never null:
    /// a null rectangle's infinite origin would trap in `Int(_:)`.
    nonisolated static func pixelRect(_ rect: CGRect, scale: CGFloat, within size: CGSize) -> CGRect {
        guard !rect.isNull, !rect.isInfinite,
              [rect.minX, rect.minY, rect.maxX, rect.maxY].allSatisfy(\.isFinite)
        else { return .zero }
        let minX = (rect.minX * scale).rounded(.down), minY = (rect.minY * scale).rounded(.down)
        let maxX = (rect.maxX * scale).rounded(.up), maxY = (rect.maxY * scale).rounded(.up)
        let clipped = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .intersection(CGRect(origin: .zero, size: size))
        return clipped.isNull ? .zero : clipped
    }

    // MARK: - Failures

    private func fail(_ state: BaselineState, error: Error) {
        let message = "\(state.id) [\(language.rawValue)-\(configuration.appearance.rawValue)]: \(error)"
        failures.append(message)
        let folder = configuration.folder(language)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A shot of this state from an earlier run into the same folder
        // would otherwise be compared as if this run had taken it.
        let stale = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { name in
            name == state.id + ".png" || name == state.id + ".json" || name.hasPrefix(state.id + ".alt")
        }
        for name in stale {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        var report = message + "\n\nArguments: \(app?.launchArguments.joined(separator: " ") ?? "-")\n\nTree:\n"
        if let app, app.state == .runningForeground {
            report += ((try? SnapshotDriver(app: app).treeLines()) ?? []).joined(separator: "\n")
            try? BaselineShot(app).png
                .write(to: folder.appendingPathComponent(state.id + ".failed.png"), options: .atomic)
        }
        try? Data(report.utf8).write(to: folder.appendingPathComponent(state.id + ".failed.txt"), options: .atomic)
    }
}

/// One screenshot of the app, upright.
///
/// In landscape `XCUIApplication.screenshot()` crops the landscape screen
/// with the portrait frame, so a landscape shot is taken of the whole
/// screen and turned to match the element frames, which are in landscape.
///
/// On the unfolded iPhone Duo the app is on the inner display, which is not
/// `XCUIScreen.main` (the cover display), and `XCUIApplication.screenshot()`
/// is black there. That display is shot instead, drawn upright: its
/// framebuffer is portrait and the app and its element frames are landscape.
struct BaselineShot {
    let image: UIImage
    let png: Data

    @MainActor
    init(_ app: XCUIApplication) {
        let orientation = XCUIDevice.shared.orientation
        if !orientation.isLandscape, let screen = Self.otherScreen(showing: app) {
            let raw = screen.screenshot().image
            let format = UIGraphicsImageRendererFormat()
            format.scale = raw.scale
            format.opaque = true
            let upright = UIGraphicsImageRenderer(size: raw.size, format: format).image { _ in
                raw.draw(at: .zero)
            }
            image = upright
            png = upright.pngData() ?? Data()
            return
        }
        guard orientation.isLandscape else {
            let shot = app.screenshot()
            image = shot.image
            png = shot.pngRepresentation
            return
        }
        let raw = XCUIScreen.main.screenshot().image
        guard let cgImage = raw.cgImage, cgImage.height > cgImage.width else {
            image = raw
            png = raw.pngData() ?? Data()
            return
        }
        // The framebuffer stays portrait: with the device in landscape left
        // the content lies a quarter turn clockwise in it.
        let turned = UIImage(
            cgImage: cgImage,
            scale: raw.scale,
            orientation: orientation == .landscapeLeft ? .left : .right
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = raw.scale
        format.opaque = true
        let upright = UIGraphicsImageRenderer(size: turned.size, format: format).image { _ in
            turned.draw(at: .zero)
        }
        image = upright
        png = upright.pngData() ?? Data()
    }

    /// The display the app is on when that is not `XCUIScreen.main`: the
    /// one whose screenshot has the app's size, in either orientation.
    /// Chosen once per test run; the posture does not change during one.
    @MainActor
    static func otherScreen(showing app: XCUIApplication) -> XCUIScreen? {
        if let chosen = chosenScreen { return chosen.screen }
        let screens = XCUIScreen.screens
        var chosen: XCUIScreen?
        if screens.count > 1 {
            func dimensions(_ size: CGSize) -> [Int] {
                [Int(size.width.rounded()), Int(size.height.rounded())].sorted()
            }
            let appSize = dimensions(app.frame.size)
            let showing = screens.first { dimensions($0.screenshot().image.size) == appSize }
            if let showing, showing != XCUIScreen.main { chosen = showing }
        }
        chosenScreen = ChosenScreen(screen: chosen)
        return chosen
    }

    private struct ChosenScreen { let screen: XCUIScreen? }
    @MainActor private static var chosenScreen: ChosenScreen?
}

/// A screenshot's RGBA pixels with the masked rectangles cleared, so two
/// shots compare equal when only masked pixels differ.
struct MaskedPixels: Equatable {
    private let bytes: Data

    init(_ image: UIImage, masking rects: [CGRect]) {
        guard let cgImage = image.cgImage else {
            bytes = Data()
            return
        }
        let width = cgImage.width, height = cgImage.height
        var buffer = Data(count: width * height * 4)
        let scale = CGFloat(width) / max(image.size.width, 1)
        buffer.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            let size = CGSize(width: width, height: height)
            for rect in rects {
                let pixels = BaselineEngine.pixelRect(rect, scale: scale, within: size)
                guard !pixels.isEmpty else { continue }
                for row in Int(pixels.minY) ..< Int(pixels.maxY) {
                    let start = (row * width + Int(pixels.minX)) * 4
                    memset(raw.baseAddress! + start, 0, Int(pixels.width) * 4)
                }
            }
        }
        bytes = buffer
    }

    /// Equal, or at most `allowedPixels` pixels have a channel that differs
    /// by more than `tolerance`. The settle loop passes a tolerance of 2/255:
    /// Liquid Glass over an animating map (a search highlight under a
    /// results list) shifts chrome pixels by a level or two forever, so a
    /// screen that only does that has settled. It passes
    /// `BaselineSettle.caretPixels` for a state with a keyboard, where the
    /// caret blinks, and 0 otherwise.
    func matches(_ other: MaskedPixels, tolerance: UInt8, allowedPixels: Int = 0) -> Bool {
        if bytes == other.bytes { return true }
        guard bytes.count == other.bytes.count, !bytes.isEmpty else { return false }
        let count = bytes.count
        var lhs = [Float](repeating: 0, count: count)
        var rhs = [Float](repeating: 0, count: count)
        bytes.withUnsafeBytes { vDSP.convertElements(of: $0.bindMemory(to: UInt8.self), to: &lhs) }
        other.bytes.withUnsafeBytes { vDSP.convertElements(of: $0.bindMemory(to: UInt8.self), to: &rhs) }
        let difference = vDSP.absolute(vDSP.subtract(lhs, rhs))
        if allowedPixels == 0 { return vDSP.maximum(difference) <= Float(tolerance) }
        // The largest channel difference of each RGBA pixel.
        let pixelCount = count / 4
        var largest = [Float](repeating: 0, count: pixelCount)
        difference.withUnsafeBufferPointer { channels in
            largest.withUnsafeMutableBufferPointer { out in
                let base = channels.baseAddress!, result = out.baseAddress!
                vDSP_vmax(base, 4, base + 1, 4, result, 1, vDSP_Length(pixelCount))
                vDSP_vmax(result, 1, base + 2, 4, result, 1, vDSP_Length(pixelCount))
                vDSP_vmax(result, 1, base + 3, 4, result, 1, vDSP_Length(pixelCount))
            }
        }
        // The differences are whole numbers: clipping to tolerance...tolerance+1
        // and subtracting the tolerance leaves 1 for each differing pixel.
        let limit = Float(tolerance)
        let differing = vDSP.sum(vDSP.add(-limit, vDSP.clip(largest, to: limit ... limit + 1)))
        return Int(differing.rounded()) <= allowedPixels
    }
}
