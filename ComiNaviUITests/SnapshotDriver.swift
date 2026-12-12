import XCTest

/// Finds elements in one accessibility snapshot and taps them by coordinate.
///
/// XCUITest's element queries wait for the app to go idle before each lookup.
/// While the map keeps rendering, that wait can take tens of seconds per query
/// (docs/simulator-automation.md). A snapshot of the whole tree is one round
/// trip, and a coordinate tap does not wait for idle at all.
///
/// `AgentDriverTests` (the long-lived agent driver) and the screenshot
/// baseline (`ComiNaviUITests/Baseline/`) both drive the app through this.
@MainActor
struct SnapshotDriver {
    let app: XCUIApplication

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    func snapshot() throws -> any XCUIElementSnapshot {
        try app.snapshot()
    }

    /// Selector forms: `id <identifier>`, `prefix <identifier prefix>`,
    /// `label <label>`, `text <substring>`. The remainder after the kind keeps
    /// its spaces.
    func find(_ selector: some Collection<String>, in root: any XCUIElementSnapshot) throws -> (any XCUIElementSnapshot)? {
        guard let kind = selector.first, selector.count >= 2 else {
            throw Failure("selector must be id|prefix|label|text <value>")
        }
        let value = selector.dropFirst().joined(separator: " ")
        let matches: (any XCUIElementSnapshot) -> Bool = switch kind {
        case "id": { $0.identifier == value }
        case "prefix": { $0.identifier.hasPrefix(value) }
        case "label": { $0.label == value }
        case "text": { $0.label.localizedCaseInsensitiveContains(value) }
        default: throw Failure("selector kind must be id, prefix, label or text")
        }
        return firstMatch(in: root, where: matches)
    }

    /// The first element, in tree order, that matches and has a frame.
    /// An element on screen wins over one that is off screen.
    func firstMatch(
        in root: any XCUIElementSnapshot,
        where matches: (any XCUIElementSnapshot) -> Bool
    ) -> (any XCUIElementSnapshot)? {
        var stack: [any XCUIElementSnapshot] = [root]
        var fallback: (any XCUIElementSnapshot)?
        while let node = stack.popLast() {
            if matches(node), !node.frame.isEmpty {
                // Prefer a hittable-looking element on screen.
                if app.frame.intersects(node.frame) { return node }
                fallback = fallback ?? node
            }
            stack.append(contentsOf: node.children.reversed())
        }
        return fallback
    }

    /// Every element of the tree, depth first.
    func allElements(in root: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] {
        var result: [any XCUIElementSnapshot] = []
        var stack: [any XCUIElementSnapshot] = [root]
        while let node = stack.popLast() {
            result.append(node)
            stack.append(contentsOf: node.children.reversed())
        }
        return result
    }

    /// Polls snapshots until the selector matches, then returns its frame.
    func resolve(_ selector: some Collection<String>, timeout: TimeInterval) throws -> (CGRect, String) {
        let deadline = Date().addingTimeInterval(timeout)
        let text = selector.joined(separator: " ")
        repeat {
            if let node = try find(selector, in: snapshot()) {
                return (node.frame, "\(Self.name(of: node.elementType)) \(text)")
            }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        throw Failure("not found after \(timeout)s: \(text)")
    }

    func coordinate(_ point: CGPoint) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x, dy: point.y))
    }

    func tap(at point: CGPoint) {
        coordinate(point).tap()
    }

    // MARK: - Tree output

    /// Same line shape as Scripts/sim/ax-flatten.py, so agents read one format.
    func treeLines(all: Bool = false) throws -> [String] {
        var lines: [String] = []
        flatten(try snapshot(), into: &lines, all: all)
        return lines
    }

    private func flatten(_ node: any XCUIElementSnapshot, into lines: inout [String], all: Bool) {
        let interactive: Set<XCUIElement.ElementType> = [
            .button, .textField, .searchField, .secureTextField, .switch, .slider,
            .cell, .link, .tab, .radioButton, .toggle, .popUpButton, .menuItem,
        ]
        let value = (node.value as? CustomStringConvertible)?.description ?? ""
        let frame = node.frame
        let interesting = !node.label.isEmpty || !value.isEmpty || !node.identifier.isEmpty
            || interactive.contains(node.elementType)
        if all || (interesting && frame.width > 0 && frame.height > 0) {
            var parts = [Self.name(of: node.elementType)]
            if !node.label.isEmpty { parts.append(Self.quoted(node.label)) }
            if !value.isEmpty { parts.append("value=" + Self.quoted(value)) }
            if !node.identifier.isEmpty { parts.append("id=" + node.identifier) }
            if node.isSelected { parts.append("selected") }
            if !node.isEnabled { parts.append("disabled") }
            parts.append(String(
                format: "@ %g,%g %gx%g  center=(%g,%g)",
                frame.minX.rounded(), frame.minY.rounded(), frame.width.rounded(), frame.height.rounded(),
                frame.midX.rounded(), frame.midY.rounded()
            ))
            lines.append(parts.joined(separator: " "))
        }
        for child in node.children {
            flatten(child, into: &lines, all: all)
        }
    }

    private static func quoted(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text], options: [.withoutEscapingSlashes])) ?? Data()
        let array = String(data: data, encoding: .utf8) ?? "[\"\"]"
        return String(array.dropFirst().dropLast())
    }

    nonisolated static func name(of type: XCUIElement.ElementType) -> String {
        let names: [XCUIElement.ElementType: String] = [
            .application: "Application", .window: "Window", .other: "Other", .group: "Group",
            .button: "Button", .staticText: "StaticText", .textField: "TextField",
            .searchField: "SearchField", .secureTextField: "SecureTextField", .image: "Image",
            .cell: "Cell", .link: "Link", .switch: "Switch", .toggle: "Toggle", .slider: "Slider",
            .scrollView: "ScrollView", .table: "Table", .collectionView: "CollectionView",
            .navigationBar: "NavigationBar", .tabBar: "TabBar", .tab: "Tab", .toolbar: "Toolbar",
            .alert: "Alert", .sheet: "Sheet", .radioButton: "RadioButton", .popUpButton: "PopUpButton",
            .menuItem: "MenuItem", .map: "Map", .keyboard: "Keyboard", .key: "Key",
            .progressIndicator: "ProgressIndicator", .activityIndicator: "ActivityIndicator",
            .webView: "WebView", .segmentedControl: "SegmentedControl", .picker: "Picker",
        ]
        return names[type] ?? "Element\(type.rawValue)"
    }
}
