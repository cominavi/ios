import CoreGraphics
import Foundation

// The layout guard (cominavi/cominavi#110): rules that find, in one
// accessibility tree, the defects a person sees on a screenshot. The rules
// are pure functions of an `AuditNode` tree, so LayoutAuditTests checks each
// one on a small tree without a simulator, and LayoutGuardUITests runs them
// on every state of the app.

/// One element of an accessibility snapshot, as plain data. A guard run
/// writes the trees of the states it visits in this form; a test builds them
/// by hand.
struct AuditNode: Codable, Equatable {
    /// The `SnapshotDriver.name` of the element type: `StaticText`, `Button`.
    var type: String
    var label: String = ""
    var identifier: String = ""
    var value: String = ""
    var frame: CGRect
    var children: [AuditNode] = []

    init(
        _ type: String,
        _ label: String = "",
        id identifier: String = "",
        value: String = "",
        frame: CGRect,
        children: [AuditNode] = []
    ) {
        self.type = type
        self.label = label
        self.identifier = identifier
        self.value = value
        self.frame = frame
        self.children = children
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        identifier = try container.decodeIfPresent(String.self, forKey: .identifier) ?? ""
        value = try container.decodeIfPresent(String.self, forKey: .value) ?? ""
        frame = try container.decode(CGRect.self, forKey: .frame)
        children = try container.decodeIfPresent([AuditNode].self, forKey: .children) ?? []
    }

    /// A short name for a finding: the type, the identifier and the label.
    var name: String {
        var parts = [type]
        if !identifier.isEmpty { parts.append("#" + identifier) }
        if !label.isEmpty { parts.append("\"" + String(label.prefix(40)) + "\"") }
        return parts.joined(separator: " ")
    }
}

/// What the guard found wrong in one state.
struct AuditFinding: Codable, Equatable, CustomStringConvertible {
    enum Rule: String, Codable, CaseIterable {
        /// A floating element (toast, callout, chip, badge, menu, keyboard)
        /// or a sibling covers text or a control of another element.
        case overlap
        /// Text or a control leaves the window.
        case offWindow = "off-window"
        /// Text or a control lies under the status bar, the Dynamic Island
        /// or the home indicator, outside any scrolling content.
        case unsafeArea = "unsafe-area"
        /// Text reaches past the side of the card, row or sheet that holds
        /// it, where the card's own edge cuts it or another column starts.
        case offContainer = "off-container"
        /// A label's text does not fit: an ellipsis or a cut line.
        case truncated
        /// A label's line ends inside a Latin or katakana word or after a
        /// hyphen, or its last line holds one or two characters.
        case brokenWord = "broken-word"
        /// A raw catalog key or a format placeholder such as `%@` is on screen.
        case rawKey = "raw-key"
        /// An English catalog string shows in another language.
        case untranslated
    }

    let rule: Rule
    /// The element at fault, as `AuditNode.name` gives it.
    let element: String
    /// The other element, for an overlap.
    let other: String?
    let detail: String

    var description: String {
        "[\(rule.rawValue)] \(element)" + (other.map { " × \($0)" } ?? "") + ": \(detail)"
    }
}

/// What the rules need besides the tree.
struct AuditContext {
    /// The app's window in the frames' space.
    var window: CGRect
    /// The safe area in the frames' space, from the app's layout probe; nil
    /// when the app runs without it.
    var safeArea: CGRect?
    /// The language of the run: `en`, `ja`, `zh-Hans`, `zh-Hant`, `ko`.
    var language: String
    var strings: StringCatalogIndex?
    /// The state scrolls its content to the end (a baseline id that ends in
    /// `-end`): content under chrome at the bottom can no longer come out.
    var scrolledToEnd = false
}

enum LayoutAudit {
    /// Elements that show text or take a tap. Containers (cells, groups,
    /// scroll views) are not checked themselves: their children are.
    static let contentTypes: Set<String> = [
        "StaticText", "Button", "Link", "TextField", "SearchField", "SecureTextField",
        "Switch", "Toggle", "Slider", "SegmentedControl", "Tab", "MenuItem",
        "RadioButton", "PopUpButton", "Image",
    ]
    /// Content that moves under the bars when it scrolls: being under a bar,
    /// or partly off screen, is how it looks mid-scroll.
    static let scrollingTypes: Set<String> = [
        "ScrollView", "Table", "CollectionView", "WebView", "Map",
    ]
    /// The map canvases: the venue pans and zooms under the chrome, so what
    /// is drawn on it may lie under a control, past the edge or under the
    /// status bar. It is checked only against itself (two hall marks that
    /// collide).
    static let canvasIDs: Set<String> = ["unified-map-canvas", "campus-map-canvas", "interactive-map-canvas"]
    /// The marks drawn on the map canvas (hall badges, facilities). They are
    /// not children of the canvas element in the accessibility tree.
    static let canvasPrefixes = ["map-venue-badge-", "map-venue-facility-"]
    /// The event layer's features (`map-event-feature-<kind>.<id>`): marks,
    /// areas and routes. `map-event-feature-callout` and its texts are not.
    static let canvasFeaturePrefix = "map-event-feature-"
    /// A canvas element larger than this on a side is an area (a hall's
    /// use, a queue, a route), not a mark: areas overlap by nature.
    static let markSize: CGFloat = 64
    /// A mark's element is its tap area, at least 44 pt
    /// (`MapChromeLayout.controlSize`) around the drawn icon of about 20 pt.
    /// Two marks collide when their drawn icons do, not their tap areas.
    static let markTapInset: CGFloat = 12

    static func isGrabber(_ element: Placed) -> Bool {
        element.node.type == "Button" && grabberLabels.contains(element.node.label)
    }

    /// The drawn pill of a grabber: the top 12 pt of its frame.
    static func grabberPill(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: min(frame.height, 12))
    }

    /// One scroll view is inside the other, or both are the same.
    static func nested(_ a: [Int]?, _ b: [Int]?) -> Bool {
        guard let a, let b else { return false }
        return Array(a.prefix(b.count)) == b || Array(b.prefix(a.count)) == a
    }

    static func drawnMark(_ frame: CGRect) -> CGRect {
        frame.insetBy(dx: min(markTapInset, frame.width / 2 - 1), dy: min(markTapInset, frame.height / 2 - 1))
    }

    static func isCanvas(_ identifier: String) -> Bool {
        canvasIDs.contains(identifier)
            || canvasPrefixes.contains { identifier.hasPrefix($0) }
            || (identifier.hasPrefix(canvasFeaturePrefix) && identifier.contains("."))
    }
    /// Bars float over scrolling content by design.
    static let barTypes: Set<String> = ["NavigationBar", "TabBar", "Toolbar", "Keyboard"]
    /// The system's sheet grabber, a button at the top edge of a sheet, by
    /// its label in each app language. Sheet content scrolls under it as it
    /// scrolls under a bar.
    static let grabberLabels: Set<String> = ["Sheet Grabber", "シートグラバー", "시트 손잡이", "表单控制柄", "表單控點"]
    /// The keyboard and the suggestion bar above it, which is not part of the
    /// `Keyboard` element.
    static let keyboardIDs: Set<String> = ["inputView", "SystemInputAssistantView"]

    /// The smallest overlap that counts, in points on each side: frames of
    /// neighbours often touch or overlap by a hairline.
    static let overlapSlack: CGFloat = 3
    /// Two buttons whose frames overlap by less than this on one side share a
    /// strip of tap area (a column of tab items 58 pt tall, 50 pt apart); what
    /// they show does not touch.
    static let tapAreaSliver: CGFloat = 10
    /// An image this large on each side is a picture (a lightbox photo, a
    /// cover); controls float over a picture by design.
    static let pictureSize: CGFloat = 120
    /// Elements this small on each side are glyphs: an avatar in a stack of
    /// avatars (28 pt on the plan's header), a check badge on an avatar.
    /// They overlap by design.
    static let glyphSize: CGFloat = 28

    /// An element with what the rules need to know about where it is.
    struct Placed {
        let node: AuditNode
        /// Indices from the root: an ancestor's path is a prefix.
        let path: [Int]
        /// The frame clipped to the window and to every scrolling ancestor.
        let visible: CGRect
        /// The innermost scrolling ancestor's path, if any.
        let scroller: [Int]?
        let inBar: Bool
        let inKeyboard: Bool
        /// Drawn on the map canvas.
        let inCanvas: Bool
        let types: [String]

        func isAncestor(of other: Placed) -> Bool {
            other.path.count > path.count && Array(other.path.prefix(path.count)) == path
        }
    }

    static func findings(in root: AuditNode, context: AuditContext) -> [AuditFinding] {
        let placed = place(root, window: context.window)
        var findings: [AuditFinding] = []
        findings += overlaps(
            placed, window: context.window, safeArea: context.safeArea, scrolledToEnd: context.scrolledToEnd
        )
        findings += offWindow(placed, window: context.window)
        findings += offContainer(placed, window: context.window)
        if let safeArea = context.safeArea {
            findings += unsafeArea(placed, safeArea: safeArea)
        }
        findings += truncations(placed)
        if let strings = context.strings {
            findings += text(placed, language: context.language, strings: strings)
        }
        return findings
    }

    // MARK: - Placing

    static func place(_ root: AuditNode, window: CGRect) -> [Placed] {
        var result: [Placed] = []
        func walk(
            _ node: AuditNode, path: [Int], clip: CGRect, scroller: [Int]?,
            inBar: Bool, inKeyboard: Bool, inCanvas: Bool, types: [String]
        ) {
            let isKeyboard = node.type == "Keyboard" || keyboardIDs.contains(node.identifier)
            let isCanvas = isCanvas(node.identifier)
            let inKeyboard = inKeyboard || isKeyboard
            let inCanvas = inCanvas || isCanvas
            let visible = node.frame.isEmpty ? .null : node.frame.intersection(clip)
            result.append(Placed(
                node: node, path: path, visible: visible, scroller: scroller,
                inBar: inBar || inKeyboard || (node.type == "Button" && grabberLabels.contains(node.label)),
                inKeyboard: inKeyboard, inCanvas: inCanvas, types: types
            ))
            let scrolls = scrollingTypes.contains(node.type)
            // A list cell clips its children too: XCUITest keeps a stale
            // frame (the list's top) for the content of a cell scrolled out
            // of view, while the cell's own frame is right (M17, row 21452).
            let clips = scrolls || node.type == "Cell"
            let childClip = clips && !node.frame.isEmpty ? clip.intersection(node.frame) : clip
            for (index, child) in node.children.enumerated() {
                walk(
                    child, path: path + [index], clip: childClip,
                    scroller: scrolls ? path : scroller,
                    inBar: inBar || barTypes.contains(node.type),
                    inKeyboard: inKeyboard,
                    inCanvas: inCanvas,
                    types: types + [node.type]
                )
            }
        }
        walk(
            root, path: [], clip: window, scroller: nil,
            inBar: false, inKeyboard: false, inCanvas: false, types: []
        )
        return result
    }

    /// Content that may run off the edge or under a bar: it scrolls, or it
    /// is drawn on the map.
    private static func moves(_ element: Placed) -> Bool {
        element.scroller != nil || element.inCanvas
    }

    private static func isShown(_ element: Placed) -> Bool {
        !element.visible.isNull && element.visible.width >= 2 && element.visible.height >= 2
    }

    private static func isContent(_ element: Placed) -> Bool {
        guard contentTypes.contains(element.node.type), !element.inKeyboard, isShown(element) else { return false }
        // An image without a label is decoration (a glass background, a
        // divider); with one it is an icon that means something.
        if element.node.type == "Image" { return !element.node.label.isEmpty }
        // The probe is a test hook, not content.
        return element.node.identifier != probeIdentifier
    }

    static let probeIdentifier = "ui-testing-layout-probe"

    // MARK: - Overlap

    static func overlaps(
        _ placed: [Placed], window: CGRect = .infinite, safeArea: CGRect? = nil, scrolledToEnd: Bool = false
    ) -> [AuditFinding] {
        let byPath = Dictionary(placed.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        /// The visible frame of an element's scroll view.
        func scrollArea(_ element: Placed) -> CGRect? { element.scroller.flatMap { byPath[$0]?.visible } }
        /// The visible frames of every scroll view that holds an element: a
        /// carousel's page also moves with the list around the carousel.
        func scrollAreas(_ element: Placed) -> [CGRect] {
            (0 ..< element.path.count).compactMap { byPath[Array(element.path.prefix($0))] }
                .filter { scrollingTypes.contains($0.node.type) }
                .map(\.visible)
        }
        /// The nearest cell that holds an element.
        func cell(_ element: Placed) -> Placed? {
            (0 ..< element.path.count).reversed().lazy
                .compactMap { byPath[Array(element.path.prefix($0))] }
                .first { $0.node.type == "Cell" }
        }
        /// A section's header that pins to the top of its list while the
        /// rows scroll under it: one text across the list in a cell of its
        /// own, or in a header view that is a child of the list itself (a
        /// UITableView section header, M18).
        func pinnedHeader(_ element: Placed) -> Bool {
            guard element.node.type == "StaticText", let area = scrollArea(element) else { return false }
            let holder = cell(element) ?? byPath[Array(element.path.dropLast())].flatMap { parent in
                parent.node.type == "Other" && byPath[Array(parent.path.dropLast())]?.node.type == "Table" ? parent : nil
            }
            guard let holder else { return false }
            return element.node.frame.width >= area.width - 1 && element.node.frame == holder.node.frame
        }
        let content = placed.filter(isContent)
        // The outermost keyboard element: the keyboard with its suggestions.
        let keyboards = placed.filter { element in
            (element.node.type == "Keyboard" || keyboardIDs.contains(element.node.identifier)) && isShown(element)
                && !placed.contains { $0.inKeyboard && $0.isAncestor(of: element) }
        }
        var findings: [AuditFinding] = []
        // A bottom tab bar starts above its buttons. At the end of a
        // scroll, even the part above their hit areas can hide a row.
        if scrolledToEnd {
            for bar in placed where bar.node.type == "TabBar" && isShown(bar)
                && bar.visible.minY > window.midY && bar.visible.width > bar.visible.height {
                for item in content where item.scroller != nil && !item.inBar && !item.inCanvas {
                    guard !item.visible.intersection(bar.visible).isEmpty else { continue }
                    findings.append(AuditFinding(
                        rule: .overlap, element: item.node.name, other: bar.node.name,
                        detail: "the scrolled content ends at \(item.visible.maxY) below the tab bar's top at \(bar.visible.minY)"
                    ))
                }
            }
        }
        for i in content.indices {
            for j in content.indices where j > i {
                let a = content[i], b = content[j]
                if a.isAncestor(of: b) || b.isAncestor(of: a) { continue }
                let overlap = a.visible.intersection(b.visible)
                guard !overlap.isNull, overlap.width >= overlapSlack, overlap.height >= overlapSlack else { continue }
                // The sheet's grabber draws its pill at the top of a 24 pt
                // tap area; a title under the pill is not under the grabber.
                if [a, b].contains(where: isGrabber) {
                    let pills = [a, b].map { isGrabber($0) ? grabberPill($0.visible) : $0.visible }
                    let drawn = pills[0].intersection(pills[1])
                    guard !drawn.isNull, drawn.width >= overlapSlack, drawn.height >= overlapSlack else { continue }
                }
                // The map moves under its chrome; its marks only collide
                // with each other.
                if a.inCanvas != b.inCanvas { continue }
                if a.inCanvas {
                    if [a, b].contains(where: { $0.node.frame.width > markSize || $0.node.frame.height > markSize }) {
                        continue
                    }
                    // Two features at one point draw as one mark with one
                    // label (the West/South entrance and its afternoon slot,
                    // M47): the tap opens both.
                    let gap = max(abs(a.node.frame.midX - b.node.frame.midX), abs(a.node.frame.midY - b.node.frame.midY))
                    if gap < 1 { continue }
                    let drawn = drawnMark(a.node.frame).intersection(drawnMark(b.node.frame))
                    guard !drawn.isNull, drawn.width >= overlapSlack, drawn.height >= overlapSlack else { continue }
                    findings.append(AuditFinding(
                        rule: .overlap, element: a.node.name, other: b.node.name,
                        detail: "the drawn marks in \(format(drawnMark(a.node.frame))) and "
                            + "\(format(drawnMark(b.node.frame))) overlap by \(format(drawn.size))"
                    ))
                    continue
                }
                if a.node.type == "Button", b.node.type == "Button" {
                    if min(overlap.width, overlap.height) < tapAreaSliver { continue }
                    // On compact phones adjacent system tabs share horizontal
                    // hit area even when their icons and labels are clear.
                    if a.types.contains("TabBar"), a.path.dropLast() == b.path.dropLast(),
                       overlap.width < min(a.visible.width, b.visible.width) / 2 { continue }
                }
                if [a, b].allSatisfy({ $0.visible.width <= glyphSize && $0.visible.height <= glyphSize }) { continue }
                if [a, b].contains(where: {
                    $0.node.type == "Image" && $0.node.frame.width >= pictureSize && $0.node.frame.height >= pictureSize
                }) { continue }
                // Content that scrolls passes under what does not scroll
                // with it: a bar, a toast, a floating button, a pinned
                // header with a scroll view of its own. A scroll view inside
                // another (a carousel in a list) is one layout: checked.
                // At the end of the content, what is under chrome at the
                // bottom can never come out (#110 PA2).
                // Content mid-scroll under a bar (a navigation bar, the
                // sheet's grabber), which the system places.
                if a.scroller != b.scroller, a.inBar != b.inBar, (a.inBar ? b : a).scroller != nil { continue }
                // The chrome must lie inside the scroll view that passes
                // under it: a scrolling card that runs into chrome at its
                // edge (the callout over the compass) collides.
                if a.scroller != b.scroller, !nested(a.scroller, b.scroller),
                   [(a, b), (b, a)].contains(where: { over, under in
                       scrollAreas(under).contains { contains($0, over.visible) }
                   }) {
                    let fixed = [a, b].first { $0.scroller == nil }
                    let moving = [a, b].first { $0.scroller != nil }
                    let inside = safeArea ?? window
                    if scrolledToEnd, let fixed, let moving, fixed.visible.minY > window.midY,
                       inside.contains(CGPoint(x: fixed.visible.midX, y: fixed.visible.midY)), !fixed.inKeyboard {
                        findings.append(AuditFinding(
                            rule: .overlap, element: moving.node.name, other: fixed.node.name,
                            detail: "the end of the scrolled content stays under \(format(fixed.visible)) "
                                + "(\(format(overlap.size)) of \(format(moving.visible)))"
                        ))
                    }
                    continue
                }
                // A list's pinned section header over the rows under it.
                if a.scroller == b.scroller, [a, b].contains(where: pinnedHeader),
                   cell(a)?.path != cell(b)?.path { continue }
                // A control laid over its own card (a row button over the
                // row's texts) contains them; that is how the row is made.
                // A toast that floats over a scrolling row is not part of it.
                if a.scroller == b.scroller,
                   contains(a.visible, b.visible) || contains(b.visible, a.visible) { continue }
                findings.append(AuditFinding(
                    rule: .overlap, element: a.node.name, other: b.node.name,
                    detail: "frames \(format(a.visible)) and \(format(b.visible)) overlap by \(format(overlap.size))"
                ))
            }
        }
        // The keyboard covers the field being typed into, or another field
        // that does not scroll out from under it. Floating chrome (map
        // controls) under the keyboard while a person types is expected.
        let fields: Set<String> = ["TextField", "SearchField", "SecureTextField"]
        for keyboard in keyboards {
            for element in content where fields.contains(element.node.type) && !moves(element) && !element.inBar {
                let overlap = keyboard.visible.intersection(element.visible)
                guard !overlap.isNull, overlap.width >= overlapSlack, overlap.height >= overlapSlack else { continue }
                findings.append(AuditFinding(
                    rule: .overlap, element: element.node.name, other: "Keyboard",
                    detail: "the keyboard \(format(keyboard.visible)) covers \(format(element.visible))"
                ))
            }
        }
        return findings
    }

    private static func contains(_ outer: CGRect, _ inner: CGRect) -> Bool {
        outer.insetBy(dx: -1, dy: -1).contains(inner)
    }

    // MARK: - Window and safe area

    /// Text, a control or a labeled icon that does not scroll and reaches
    /// past the window's edge. Scrolling content is meant to run off the edge.
    /// Text that reaches 4 pt or more past the left or right side of the
    /// element that holds it (C21 at AX5: "High confidence" runs past the
    /// sheet's trailing edge). Only a holder narrower than the window
    /// counts: a full-width group is the screen, not a card.
    static func offContainer(_ placed: [Placed], window: CGRect) -> [AuditFinding] {
        let byPath = Dictionary(placed.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        return placed.compactMap { element in
            guard element.node.type == "StaticText", isShown(element), !element.inCanvas, !element.inKeyboard,
                  let holder = byPath[Array(element.path.dropLast())],
                  !holder.node.frame.isEmpty, holder.node.frame.width < window.width - 1,
                  !scrollingTypes.contains(holder.node.type)
            else { return nil }
            let text = element.node.frame, box = holder.node.frame
            // A text as wide as the window is a row (a list's section
            // header), not the extent of its words.
            guard text.width < window.width - 1 else { return nil }
            let past = max(box.minX - text.minX, text.maxX - box.maxX)
            guard past >= 4 else { return nil }
            return AuditFinding(
                rule: .offContainer, element: element.node.name, other: holder.node.name,
                detail: "frame \(format(text)) reaches \(Int(past.rounded())) pt past \(format(box))"
            )
        }
    }

    static func offWindow(_ placed: [Placed], window: CGRect) -> [AuditFinding] {
        placed.filter { element in
            isContent(element) && !moves(element)
                && !window.insetBy(dx: -1, dy: -1).contains(element.node.frame)
        }.map { element in
            AuditFinding(
                rule: .offWindow, element: element.node.name, other: nil,
                detail: "frame \(format(element.node.frame)) leaves the window \(format(window))"
            )
        }
    }

    /// Text or a control that does not scroll and lies under the status bar
    /// or the home indicator. The system places the bars. Only the top and
    /// bottom edges count: on the folded iPhone Duo the status bar is a
    /// column on the right whose inset runs the full height, and the app's
    /// tab bar stands in it below the clock on purpose.
    static func unsafeArea(_ placed: [Placed], safeArea: CGRect) -> [AuditFinding] {
        let fixed = placed.filter { element in
            isContent(element) && !moves(element) && !element.inBar
                && (element.visible.minY < safeArea.minY - 1 || element.visible.maxY > safeArea.maxY + 1)
        }.map { element in
            AuditFinding(
                rule: .unsafeArea, element: element.node.name, other: nil,
                detail: "frame \(format(element.visible)) leaves the safe area \(format(safeArea))"
            )
        }
        // Scrolling text or a control that shows wholly beside the safe
        // area: on the folded Duo, under the status column (E14 at AX5: a
        // long count pushes the filter chip there). A row that only runs
        // under the column, from inside the safe area, is not.
        let beside = placed.filter { element in
            isContent(element) && element.scroller != nil && !element.inCanvas && !element.inBar
                && isShown(element) && element.visible.width >= overlapSlack
                && (element.visible.minX >= safeArea.maxX - 1 || element.visible.maxX <= safeArea.minX + 1)
        }.map { element in
            AuditFinding(
                rule: .unsafeArea, element: element.node.name, other: nil,
                detail: "frame \(format(element.visible)) shows only beside the safe area \(format(safeArea))"
            )
        }
        return fixed + beside
    }

    // MARK: - Truncation

    /// The probe's value: the labels the app found cut.
    struct ProbeLabel: Decodable {
        let kind: String
        let text: String
        let frame: [Int]
        let owner: String
        let lines: Int
        let at: String?
    }

    static func probeLabels(in placed: [Placed]) -> [ProbeLabel] {
        guard let probe = placed.first(where: { $0.node.identifier == probeIdentifier }),
              let data = probe.node.value.data(using: .utf8)
        else { return [] }
        return (try? JSONDecoder().decode([ProbeLabel].self, from: data)) ?? []
    }

    static func truncations(_ placed: [Placed]) -> [AuditFinding] {
        probeLabels(in: placed).map { label in
            let element = "UILabel" + (label.owner.isEmpty ? "" : " #" + label.owner) + " \"\(label.text.prefix(40))\""
            let frame = label.frame.map(String.init).joined(separator: ",")
            if label.kind == "broken-word" {
                return AuditFinding(
                    rule: .brokenWord, element: element, other: nil,
                    detail: "a line breaks inside a word: \(label.at ?? "?") (frame \(frame))"
                )
            }
            return AuditFinding(
                rule: .truncated, element: element, other: nil,
                detail: "the text needs more room than \(frame) (\(label.lines == 0 ? "any" : String(label.lines)) lines)"
            )
        }
    }

    // MARK: - Text

    static func text(_ placed: [Placed], language: String, strings: StringCatalogIndex) -> [AuditFinding] {
        var findings: [AuditFinding] = []
        var seen: Set<String> = []
        for element in placed where !element.inKeyboard && isShown(element) {
            let node = element.node
            guard node.identifier != probeIdentifier else { continue }
            for text in [node.label, node.value] where !text.isEmpty && seen.insert(text).inserted {
                // The whole text, for the allowlist: the element's name cuts
                // a long label ("…, 8:46 PM, Day 1 West").
                func within(_ part: String) -> String { part == text ? "" : " in \"\(text)\"" }
                if let problem = strings.rawKeyProblem(in: text) {
                    findings.append(AuditFinding(rule: .rawKey, element: node.name, other: nil, detail: problem))
                } else if let english = strings.untranslatedEnglish(in: text, language: language) {
                    findings.append(AuditFinding(
                        rule: .untranslated, element: node.name, other: nil,
                        detail: "\"\(english)\" is English; the \(language) catalog has its own text" + within(english)
                    ))
                } else if let english = strings.englishWords(in: text, language: language) {
                    findings.append(AuditFinding(
                        rule: .untranslated, element: node.name, other: nil,
                        detail: "\"\(english)\" is English words in \(language); the data has no \(language) name"
                            + within(english)
                    ))
                } else if let hall = japaneseHallName(in: text, language: language) {
                    findings.append(AuditFinding(
                        rule: .untranslated, element: node.name, other: nil,
                        detail: "\"\(hall)\" is the catalog's Japanese hall name; \(language) names the hall its own way"
                            + within(hall)
                    ))
                }
            }
        }
        return findings
    }

    /// A hall as the catalog writes it ("東123", "西12", "Day 1 · 東7")
    /// outside Japanese. The app names halls through `BigSightVenue` and
    /// the catalog ("East 1–3", "동 1–3홀", "东1–3馆", "東1–3館"); a hall
    /// character right before its number and without 館 is the raw value.
    /// Chinese writes 西 and 南 (and 東 in zh-Hant) too, so there only the
    /// missing 館 or 馆 counts. A whole Japanese address ("1日目 西2ホール
    /// あ01a", for staff and signs) is Japanese on purpose: ホール follows.
    static func japaneseHallName(in text: String, language: String) -> String? {
        let pattern: String
        switch language {
        case "ja": return nil
        case "zh-Hans", "zh-Hant": pattern = #"[東西南][0-9][0-9–-]*(?![0-9–-]*[館馆ホ])"#
        default: pattern = #"[東西南][0-9][0-9–-]*(?![0-9–-]*ホ)"#
        }
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return String(text[range])
    }

    // MARK: - Formatting

    static func format(_ rect: CGRect) -> String {
        "\(Int(rect.minX.rounded())),\(Int(rect.minY.rounded())) \(Int(rect.width.rounded()))x\(Int(rect.height.rounded()))"
    }

    static func format(_ size: CGSize) -> String {
        "\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
    }
}
