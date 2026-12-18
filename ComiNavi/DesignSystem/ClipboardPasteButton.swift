import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The app's one system paste control: a `UIPasteControl` with the shared
/// tint and shape, at least 44 pt tall.
///
/// SwiftUI's `PasteButton` sizes itself to about 34 pt and ignores both
/// `.controlSize` and `.frame`, so it stayed under the 44 pt hit area. This
/// view hosts the same system control and gives it the minimum height, so
/// every paste control in the app has one size. Use it instead of a bare
/// `PasteButton`.
///
/// `ClipboardPasteButton(accessibilityIdentifier: "…") { strings in … }`
///
/// In a settings row whose title says what pasting does, pass
/// `style: .rowAccessory`: a grey capsule reading "Paste" in the accent
/// colour at its own height, centred in a 44 pt hit area.
///
/// The system dims the control while the clipboard holds no text, so a
/// dim "Paste" means there is nothing to paste.
struct ClipboardPasteButton: UIViewRepresentable {
    enum Style {
        /// The paste glyph and "Paste" in white on the accent colour.
        case prominent
        /// "Paste" in the accent colour on a grey capsule.
        case rowAccessory
    }

    var accessibilityIdentifier: String?
    var style: Style
    let onPaste: ([String]) -> Void
    /// Read so that SwiftUI updates and measures the control again when
    /// the text size changes (cominavi/cominavi#110 PA14).
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        accessibilityIdentifier: String? = nil,
        style: Style = .prominent,
        onPaste: @escaping ([String]) -> Void
    ) {
        self.accessibilityIdentifier = accessibilityIdentifier
        self.style = style
        self.onPaste = onPaste
    }

    func makeCoordinator() -> PasteTarget {
        PasteTarget()
    }

    func makeUIView(context: Context) -> PasteControlHost {
        let configuration = UIPasteControl.Configuration()
        switch style {
        case .prominent:
            configuration.displayMode = .iconAndLabel
            configuration.cornerStyle = .fixed
            configuration.cornerRadius = Radius.control
            // The control draws a white title on its tint. See
            // `Color.whiteTitleTint`.
            configuration.baseBackgroundColor = UIColor(Color.whiteTitleTint)
            configuration.baseForegroundColor = .white
        case .rowAccessory:
            configuration.displayMode = .labelOnly
            configuration.cornerStyle = .capsule
            configuration.baseBackgroundColor = Self.rowAccessoryBackground
            configuration.baseForegroundColor = Self.rowAccessoryForeground
        }
        let control = HitAreaPasteControl(configuration: configuration)
        control.target = context.coordinator
        return PasteControlHost(
            control: control,
            fillsHeight: style == .prominent,
            measuresLabel: style == .rowAccessory,
            backing: style == .rowAccessory ? Self.rowAccessoryBackground : nil
        )
    }

    func updateUIView(_ host: PasteControlHost, context: Context) {
        context.coordinator.onPaste = onPaste
        host.control.accessibilityIdentifier = accessibilityIdentifier
        if host.measuredTypeSize != dynamicTypeSize {
            host.measuredTypeSize = dynamicTypeSize
            host.invalidateIntrinsicContentSize()
            host.setNeedsLayout()
        }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView host: PasteControlHost,
        context: Context
    ) -> CGSize? {
        // Measure at the environment's text size. The host's own traits can
        // still hold the previous size when SwiftUI asks: after the text got
        // smaller, the capsule kept its large size and squeezed the row's
        // title into a column (cominavi/cominavi#110 PA14).
        let traits = host.traitCollection.modifyingTraits {
            $0.preferredContentSizeCategory = UIContentSizeCategory(dynamicTypeSize)
        }
        let natural = host.naturalSize(traits: traits)
        return CGSize(width: natural.width, height: max(natural.height, HitArea.minimum))
    }

    /// The row accessory's capsule: opaque system grey, so the system can
    /// check the control's contrast against a solid fill.
    static let rowAccessoryBackground = UIColor.systemGray5

    /// The accent: dark olive in light mode, lime in dark mode. Both read at
    /// 4.5:1 or more on `rowAccessoryBackground` (`ClipboardPasteButtonTests`).
    static let rowAccessoryForeground = UIColor(named: "AccentColor") ?? .tintColor

    /// Holds the paste control, centred at its own height when it does not
    /// fill the host, so the host's 44 pt is the hit area around it.
    final class PasteControlHost: UIView {
        let control: HitAreaPasteControl
        private let fillsHeight: Bool
        /// Measure the capsule from the "Paste" title, never from the
        /// control. A label-only control reports no size of its own, or,
        /// after a larger text size, the size it had then: the capsule
        /// kept its large size after the text got smaller again and
        /// squeezed the row's title into a column (cominavi/cominavi#110
        /// PA14).
        private let measuresLabel: Bool
        /// The text size of the last update from SwiftUI.
        var measuredTypeSize: DynamicTypeSize?
        /// A capsule of the control's own fill behind it. The system fades
        /// the whole control while the clipboard holds no text, which left
        /// only a ghost of the capsule; with this behind it, the capsule
        /// stays and only "Paste" dims, as a disabled button does. It sits
        /// behind the control, so it never covers the secure control.
        private let backing: UIView?

        init(control: HitAreaPasteControl, fillsHeight: Bool, measuresLabel: Bool = false, backing: UIColor? = nil) {
            self.control = control
            self.fillsHeight = fillsHeight
            self.measuresLabel = measuresLabel
            self.backing = backing.map { color in
                let view = UIView()
                view.backgroundColor = color
                view.isUserInteractionEnabled = false
                return view
            }
            super.init(frame: .zero)
            if let backingView = self.backing { addSubview(backingView) }
            addSubview(control)
            // The capsule's height follows the text size: lay it out again
            // when the text size changes.
            registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (host: Self, _) in
                host.invalidateIntrinsicContentSize()
                host.setNeedsLayout()
            }
        }

        override var intrinsicContentSize: CGSize {
            naturalSize()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        /// The control's own size. A label-only control reports no size
        /// of its own (zero by both `intrinsicContentSize` and
        /// `sizeThatFits`), so its capsule is measured from the system's
        /// "Paste" title instead.
        /// `traits` defaults to the host's own.
        func naturalSize(traits: UITraitCollection? = nil) -> CGSize {
            if measuresLabel { return Self.labelCapsuleSize(traits: traits ?? traitCollection) }
            let intrinsic = control.intrinsicContentSize
            if intrinsic.width > 0, intrinsic.height > 0 { return intrinsic }
            let fitted = control.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: HitArea.minimum))
            if fitted.width > 0, fitted.height > 0 { return fitted }
            return Self.labelCapsuleSize(traits: traits ?? traitCollection)
        }

        /// A capsule around the system's "Paste" title in the body font,
        /// the height of a system capsule button, scaled with Dynamic Type.
        static func labelCapsuleSize(traits: UITraitCollection) -> CGSize {
            let title = Bundle(for: UIApplication.self).localizedString(forKey: "Paste", value: "Paste", table: nil)
            let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
            let metrics = UIFontMetrics(forTextStyle: .body)
            let width = (title as NSString).size(withAttributes: [.font: font]).width
            return CGSize(
                width: ceil(width + metrics.scaledValue(for: 28, compatibleWith: traits)),
                height: ceil(metrics.scaledValue(for: 34, compatibleWith: traits))
            )
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let height = fillsHeight
                ? bounds.height
                : min(naturalSize().height, bounds.height)
            control.frame = CGRect(
                x: 0,
                y: (bounds.height - height) / 2,
                width: bounds.width,
                height: height
            )
            backing?.frame = control.frame
            backing?.layer.cornerRadius = height / 2
            // The capsule takes touches across the host's full height.
            control.verticalHitOutset = (bounds.height - height) / 2
        }
    }

    /// A paste control whose touches reach past its drawn shape, up to the
    /// 44 pt of its host.
    final class HitAreaPasteControl: UIPasteControl {
        var verticalHitOutset: CGFloat = 0

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            bounds.insetBy(dx: 0, dy: -verticalHitOutset).contains(point)
        }
    }

    /// Receives the paste from the control and hands the strings to SwiftUI.
    final class PasteTarget: UIResponder {
        var onPaste: ([String]) -> Void = { _ in }

        override init() {
            super.init()
            pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
        }

        override func paste(itemProviders: [NSItemProvider]) {
            let providers = itemProviders.filter { $0.canLoadObject(ofClass: NSString.self) }
            guard !providers.isEmpty else { return }
            let onPaste = onPaste
            Task { @MainActor in
                var strings: [String] = []
                for provider in providers {
                    if let string = await Self.loadString(from: provider) {
                        strings.append(string)
                    }
                }
                guard !strings.isEmpty else { return }
                onPaste(strings)
            }
        }

        private static func loadString(from provider: NSItemProvider) async -> String? {
            await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                    continuation.resume(returning: object as? String)
                }
            }
        }
    }
}
