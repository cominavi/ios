#if DEBUG
import UIKit

/// `-cominavi-ui-testing-layout-probe` adds one accessibility element that
/// tells the layout guard (`ComiNaviUITests/Guard`, cominavi/cominavi#110)
/// what XCUITest cannot see:
///
/// - Its frame is the safe area of the scene, in screen points, so the guard
///   knows where the status bar, the Dynamic Island and the home indicator are
///   on any device, folded or unfolded.
/// - Its value is a JSON list of the visible `UILabel`s whose text does not
///   fit (an ellipsis, or lines cut off) or whose lines break inside a word.
///   The accessibility label of such a label is still the whole text, so the
///   snapshot alone never shows the cut. The list is made when the snapshot
///   reads the value.
///
/// The element lives in its own window above the app, so a modal sheet, which
/// hides the elements behind it, never hides the probe. The window takes no
/// touches, never becomes key, and is created after the app's own window, so
/// code that looks for the first or the key window still finds the app's.
/// Without the flag nothing is added.
@MainActor
enum LayoutProbeForUITesting {
    static let argument = "-cominavi-ui-testing-layout-probe"
    static let identifier = "ui-testing-layout-probe"
    static let isEnabled = ProcessInfo.processInfo.arguments.contains(argument)

    private static var windows: [ObjectIdentifier: UIWindow] = [:]
    private static var observer: NSObjectProtocol?

    /// Call once at launch. Adds the probe to each scene when it activates.
    static func installIfRequested() {
        guard isEnabled, observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: UIScene.didActivateNotification,
            object: nil,
            queue: .main
        ) { notification in
            // The notification is not Sendable; its scene's identity is.
            guard let activated = (notification.object as? UIWindowScene).map(ObjectIdentifier.init) else { return }
            MainActor.assumeIsolated {
                let scene = UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .first { ObjectIdentifier($0) == activated }
                if let scene { install(in: scene) }
            }
        }
    }

    private static func install(in scene: UIWindowScene) {
        let key = ObjectIdentifier(scene)
        guard windows[key] == nil else { return }
        let window = ProbeWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.isUserInteractionEnabled = false
        window.backgroundColor = .clear
        // A 1 pt window in the corner: it draws nothing and covers nothing.
        window.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        window.rootViewController = nil
        let probe = ProbeElement(frame: window.bounds)
        window.addSubview(probe)
        window.isHidden = false
        windows[key] = window
    }

    // MARK: - Labels

    /// A label whose text does not fit, or wraps inside a word.
    struct LabelProblem: Encodable {
        /// `truncated`: an ellipsis or a cut line. `broken-word`: a line
        /// ends inside a Latin or katakana word, or after a hyphen
        /// ("Kokusai-" over "tenjijo Station"), or the last line holds one
        /// or two characters ("か？").
        let kind: String
        let text: String
        /// The label's frame in screen points: x, y, width, height.
        let frame: [Int]
        /// The accessibility identifier of the label or its nearest
        /// ancestor that has one, so the guard can name the element.
        let owner: String
        let lines: Int
        /// For a broken word: the end of the line and the start of the next,
        /// or the orphan on the last line.
        let at: String?
    }

    /// Every visible label in the scene's other windows that does not fit
    /// or breaks a word.
    static func labelProblems(in scene: UIWindowScene?) -> [LabelProblem] {
        guard let scene else { return [] }
        var result: [LabelProblem] = []
        for window in scene.windows where !(window is ProbeWindow) && !window.isHidden {
            collect(in: window, window: window, into: &result)
            if result.count >= 60 { break }
        }
        return result
    }

    private static func collect(in view: UIView, window: UIWindow, into result: inout [LabelProblem]) {
        guard !view.isHidden, view.alpha > 0.01, result.count < 60 else { return }
        if let label = view as? UILabel {
            result += problems(of: label, in: window)
        }
        for subview in view.subviews {
            collect(in: subview, window: window, into: &result)
        }
    }

    private static func problems(of label: UILabel, in window: UIWindow) -> [LabelProblem] {
        let bounds = label.bounds
        guard bounds.width > 1, bounds.height > 1,
              let text = label.attributedText?.string ?? label.text, !text.isEmpty,
              label.convert(bounds, to: nil).intersects(window.bounds)
        else { return [] }
        // The same space as the element frames of an XCUITest snapshot.
        let frame = UIAccessibility.convertToScreenCoordinates(bounds, in: label)
        var owner = ""
        var current: UIView? = label
        while let view = current, owner.isEmpty {
            owner = view.accessibilityIdentifier ?? ""
            current = view.superview
        }
        func problem(_ kind: String, at: String? = nil) -> LabelProblem {
            LabelProblem(
                kind: kind,
                text: String(text.prefix(120)),
                frame: [frame.minX, frame.minY, frame.width, frame.height].map { Int($0.rounded()) },
                owner: owner,
                lines: label.numberOfLines,
                at: at
            )
        }
        var found: [LabelProblem] = []
        // The room the whole text needs at the label's width, on any number
        // of lines. More height than the label has means a line is cut or
        // the last line ends in an ellipsis. A label that shrinks its font
        // to fit is cut only when even its smallest font is too wide on one
        // line (the X handle at AX5: "@ka…428" at 70 %).
        if label.adjustsFontSizeToFitWidth, label.numberOfLines == 1, let font = label.font {
            let smallest = font.withSize(font.pointSize * max(label.minimumScaleFactor, 0.01))
            let attributed = NSMutableAttributedString(attributedString: label.attributedText ?? NSAttributedString(string: text))
            attributed.addAttribute(.font, value: smallest, range: NSRange(location: 0, length: attributed.length))
            let width = attributed.boundingRect(
                with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin], context: nil
            ).width
            if width > bounds.width + 1 {
                found.append(problem("truncated"))
            }
        } else if !label.adjustsFontSizeToFitWidth {
            let needed = label.textRect(
                forBounds: CGRect(x: 0, y: 0, width: bounds.width, height: .greatestFiniteMagnitude),
                limitedToNumberOfLines: 0
            )
            let shown = label.textRect(forBounds: bounds, limitedToNumberOfLines: label.numberOfLines)
            if needed.height > shown.height + 1 || needed.width > bounds.width + 1 {
                found.append(problem("truncated"))
            }
        }
        if label.numberOfLines != 1, let at = brokenWord(in: label, text: text) {
            found.append(problem("broken-word", at: at))
        }
        return found
    }

    /// Where the label's lines end inside a Latin or katakana word or after
    /// a hyphen, or the orphan on its last line, laid out as the label lays
    /// them out: its text, font and width.
    private static func brokenWord(in label: UILabel, text: String) -> String? {
        let attributed = NSMutableAttributedString(
            attributedString: label.attributedText ?? NSAttributedString(string: text, attributes: [.font: label.font as Any])
        )
        // Lay the lines out as the label does: UIKit's line break strategy
        // (.pushOut in .standard) moves a word down to keep a short last
        // line from standing alone. Without it the probe saw "GPSモードを /
        // 使用" where the screen shows "GPSモード / を使用" (M38, ja, AX5).
        let whole = NSRange(location: 0, length: attributed.length)
        attributed.enumerateAttribute(.paragraphStyle, in: whole) { value, range, _ in
            let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle
                ?? NSMutableParagraphStyle()
            if value == nil {
                style.alignment = label.textAlignment
                style.lineBreakStrategy = label.lineBreakStrategy
            }
            style.lineBreakMode = .byWordWrapping
            attributed.addAttribute(.paragraphStyle, value: style, range: range)
        }
        // TextKit 2 breaks lines as the label draws them (Japanese by
        // phrase); TextKit 1's typesetter does not.
        let content = NSTextContentStorage()
        content.attributedString = attributed
        let layout = NSTextLayoutManager()
        content.addTextLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.textContainer = container
        let storage = attributed
        let characters = Array(storage.string.utf16)
        var breaks: [Int] = []
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) { fragment in
            let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            for line in fragment.textLineFragments {
                breaks.append(start + line.characterRange.upperBound)
            }
            return true
        }
        func isLatinLetter(_ unit: UInt16) -> Bool {
            (65 ... 90).contains(unit) || (97 ... 122).contains(unit) || (0xC0 ... 0x24F).contains(unit)
        }
        // Katakana and the long vowel mark: a loanword or a name ("デー" over
        // "タ"). Japanese may break between kanji or kana, not inside these.
        func isKatakana(_ unit: UInt16) -> Bool { (0x30A1 ... 0x30FC).contains(unit) }
        func isCJK(_ unit: UInt16) -> Bool { (0x3040 ... 0x9FFF).contains(unit) || (0xAC00 ... 0xD7A3).contains(unit) }
        // A title or a button whose last line holds one or two characters
        // ("か？" alone): an orphan. A paragraph keeps the system's breaks.
        if (2 ... 3).contains(breaks.count), characters.contains(where: isCJK) {
            let lastStart = breaks[breaks.count - 2]
            let last = (storage.string as NSString)
                .substring(from: lastStart)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !last.isEmpty, last.count <= 2 {
                return "⏎" + last + " (alone on the last line)"
            }
        }
        for end in breaks.dropLast() where end > 0 && end < characters.count {
            let before = characters[end - 1], after = characters[end]
            let hyphen = before == 0x2D || before == 0x2010
            if hyphen || (isLatinLetter(before) && isLatinLetter(after)) || (isKatakana(before) && isKatakana(after)) {
                let string = storage.string as NSString
                let head = string.substring(with: NSRange(location: max(0, end - 12), length: min(12, end)))
                let tail = string.substring(with: NSRange(location: end, length: min(12, characters.count - end)))
                return head + "⏎" + tail
            }
        }
        return nil
    }

    // MARK: - Views

    private final class ProbeWindow: UIWindow {
        override var canBecomeKey: Bool { false }
    }

    private final class ProbeElement: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = true
            accessibilityIdentifier = LayoutProbeForUITesting.identifier
            accessibilityLabel = "Layout probe"
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        /// The scene's safe area in screen points: the app's main window
        /// has the scene's insets, and this 1 pt window does not.
        override var accessibilityFrame: CGRect {
            get {
                guard let scene = window?.windowScene,
                      let main = scene.windows.first(where: { !($0 is ProbeWindow) })
                else { return .zero }
                return UIAccessibility.convertToScreenCoordinates(main.bounds.inset(by: main.safeAreaInsets), in: main)
            }
            set {}
        }

        override var accessibilityValue: String? {
            get {
                let labels = LayoutProbeForUITesting.labelProblems(in: window?.windowScene)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                return (try? encoder.encode(labels)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            }
            set {}
        }
    }
}
#endif
